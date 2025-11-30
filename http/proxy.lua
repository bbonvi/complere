--- Async HTTP proxy client for daemon IPC
--- Uses persistent Unix socket connection with keep-alive
--- @module complere.http.proxy

local uv = vim.uv or vim.loop

local M = {}

-- XDG-compliant paths
local STATE_DIR = vim.fn.expand('~/.local/state/complere')
M.SOCKET_PATH = STATE_DIR .. '/complere-proxy.sock'
M.PID_PATH = STATE_DIR .. '/complere-proxy.pid'
M.LOG_PATH = STATE_DIR .. '/complere-proxy.log'
M.BINARY_PATH = vim.fn.expand('~/.local/bin/complere-proxy')

-- Connection states
local STATE_DISCONNECTED = 'disconnected'
local STATE_CONNECTING = 'connecting'
local STATE_CONNECTED = 'connected'

-- Default timeouts (milliseconds)
local CONNECT_TIMEOUT = 5000
local REQUEST_TIMEOUT = 30000
local SPAWN_TIMEOUT = 3000 -- max time to wait for daemon to start
local SPAWN_POLL_INTERVAL = 100 -- poll interval when waiting for socket

-- Health check settings
local HEALTH_CHECK_INTERVAL = 30000 -- 30s
local RECONNECT_BACKOFF_MAX = 30000 -- 30s max backoff

-- State
local state = STATE_DISCONNECTED
local pipe = nil
local read_buffer = ''
local pending_requests = {} -- id -> { callback, timeout_timer }
local request_counter = 0
local connect_callbacks = {} -- queued callbacks waiting for connection
local reconnect_enabled = true
local reconnect_timer = nil
local reconnect_backoff = 1000 -- ms, doubles on failure
local health_check_timer = nil
local daemon_job_id = nil -- jobstart handle for spawned daemon
local spawn_in_progress = false

-- Forward declarations for mutual recursion
local schedule_reconnect

--- Pack 4-byte big-endian length prefix
--- @param len number
--- @return string
local function pack_length(len)
  return string.char(
    bit.band(bit.rshift(len, 24), 0xFF),
    bit.band(bit.rshift(len, 16), 0xFF),
    bit.band(bit.rshift(len, 8), 0xFF),
    bit.band(len, 0xFF)
  )
end

--- Unpack 4-byte big-endian length prefix
--- @param bytes string
--- @return number
local function unpack_length(bytes)
  local b1, b2, b3, b4 = bytes:byte(1, 4)
  return bit.lshift(b1, 24) + bit.lshift(b2, 16) + bit.lshift(b3, 8) + b4
end

--- Generate unique request ID
--- @return string
local function generate_id()
  request_counter = request_counter + 1
  return string.format('%d-%d', vim.uv.hrtime(), request_counter)
end

--- Clear all pending requests with error
--- @param err string
local function clear_pending(err)
  for id, req in pairs(pending_requests) do
    if req.timeout_timer then
      req.timeout_timer:stop()
      req.timeout_timer:close()
    end
    vim.schedule(function()
      req.callback({ error = err })
    end)
  end
  pending_requests = {}
end

--- Handle disconnect
local function on_disconnect()
  local prev_state = state
  state = STATE_DISCONNECTED
  read_buffer = ''

  if pipe then
    if not pipe:is_closing() then
      pipe:close()
    end
    pipe = nil
  end

  -- Clear pending with disconnect error
  if prev_state == STATE_CONNECTED then
    clear_pending('connection lost')
    -- Schedule reconnect if enabled (unexpected disconnect)
    vim.schedule(function()
      schedule_reconnect()
    end)
  end

  -- Notify connect callbacks of failure
  for _, cb in ipairs(connect_callbacks) do
    vim.schedule(function()
      cb('disconnected')
    end)
  end
  connect_callbacks = {}
end

--- Process complete JSON response from buffer
--- @param json_str string
local function process_response(json_str)
  local ok, resp = pcall(vim.fn.json_decode, json_str)
  if not ok then
    return -- malformed response, ignore
  end

  local id = resp.id
  if not id then
    return -- no ID, can't correlate
  end

  local req = pending_requests[id]
  if not req then
    return -- no pending request, possibly timed out
  end

  -- Clean up
  pending_requests[id] = nil
  if req.timeout_timer then
    req.timeout_timer:stop()
    req.timeout_timer:close()
  end

  -- Invoke callback
  vim.schedule(function()
    req.callback(resp)
  end)
end

--- Process buffered data (called from main loop via vim.schedule)
local function process_buffer()
  while true do
    if #read_buffer < 4 then
      break -- need more data for length prefix
    end

    local msg_length = unpack_length(read_buffer:sub(1, 4))
    local total_length = 4 + msg_length

    if #read_buffer < total_length then
      break -- need more data for complete message
    end

    local json_str = read_buffer:sub(5, 4 + msg_length)
    read_buffer = read_buffer:sub(total_length + 1)

    process_response(json_str)
  end
end

--- Handle incoming data from daemon
--- @param data string|nil
local function on_read(err, data)
  if err then
    on_disconnect()
    return
  end

  if not data then
    -- EOF
    on_disconnect()
    return
  end

  read_buffer = read_buffer .. data

  -- Schedule processing on main loop (vim.fn.json_decode not allowed in fast context)
  vim.schedule(process_buffer)
end

--- Internal connect implementation
--- @param callback function(err)
local function do_connect(callback)
  if state ~= STATE_DISCONNECTED then
    if state == STATE_CONNECTED then
      callback(nil)
    else
      table.insert(connect_callbacks, callback)
    end
    return
  end

  state = STATE_CONNECTING
  table.insert(connect_callbacks, callback)

  pipe = uv.new_pipe(false)
  if not pipe then
    state = STATE_DISCONNECTED
    for _, cb in ipairs(connect_callbacks) do
      vim.schedule(function()
        cb('failed to create pipe')
      end)
    end
    connect_callbacks = {}
    return
  end

  -- Set up timeout
  local timeout_timer = uv.new_timer()
  timeout_timer:start(CONNECT_TIMEOUT, 0, function()
    timeout_timer:stop()
    timeout_timer:close()
    if state == STATE_CONNECTING then
      on_disconnect()
    end
  end)

  pipe:connect(M.SOCKET_PATH, function(err)
    timeout_timer:stop()
    timeout_timer:close()

    if err then
      state = STATE_DISCONNECTED
      if pipe and not pipe:is_closing() then
        pipe:close()
      end
      pipe = nil

      for _, cb in ipairs(connect_callbacks) do
        vim.schedule(function()
          cb(err)
        end)
      end
      connect_callbacks = {}
      return
    end

    state = STATE_CONNECTED
    read_buffer = ''
    reconnect_backoff = 1000 -- reset backoff on successful connect

    -- Start reading
    pipe:read_start(on_read)

    -- Notify all waiting callbacks
    for _, cb in ipairs(connect_callbacks) do
      vim.schedule(function()
        cb(nil)
      end)
    end
    connect_callbacks = {}
  end)
end

--- Send raw message to daemon
--- @param msg table
--- @param callback function(err)
local function send_message(msg, callback)
  if state ~= STATE_CONNECTED or not pipe then
    callback('not connected')
    return
  end

  local json_str = vim.fn.json_encode(msg)
  local wire_msg = pack_length(#json_str) .. json_str

  pipe:write(wire_msg, function(err)
    if err then
      on_disconnect()
    end
    callback(err)
  end)
end

---------------------------------------------------------------------------
-- Daemon Lifecycle
---------------------------------------------------------------------------

--- Check if socket file exists
--- @return boolean
local function socket_exists()
  return vim.fn.filereadable(M.SOCKET_PATH) == 1
end

--- Check if daemon binary exists
--- @return boolean
local function binary_exists()
  return vim.fn.filereadable(M.BINARY_PATH) == 1
end

--- Check if daemon process is running via PID file
--- @return boolean running, number? pid
local function check_daemon_process()
  if vim.fn.filereadable(M.PID_PATH) == 0 then
    return false, nil
  end

  local lines = vim.fn.readfile(M.PID_PATH)
  if #lines == 0 then
    return false, nil
  end

  local pid = tonumber(lines[1])
  if not pid then
    return false, nil
  end

  -- Check if process exists (signal 0)
  local result = vim.fn.system('kill -0 ' .. pid .. ' 2>/dev/null; echo $?')
  local exit_code = tonumber(vim.trim(result))
  return exit_code == 0, pid
end

--- Spawn daemon process
--- @param callback function(err) Called when daemon started or on error
local function spawn_daemon(callback)
  if spawn_in_progress then
    -- Queue callback for when spawn completes
    table.insert(connect_callbacks, callback)
    return
  end

  if not binary_exists() then
    callback('daemon binary not found: ' .. M.BINARY_PATH)
    return
  end

  spawn_in_progress = true

  -- Spawn daemon detached, redirecting stderr to log file
  local cmd = string.format('%s 2>>%s', M.BINARY_PATH, M.LOG_PATH)
  daemon_job_id = vim.fn.jobstart({ 'sh', '-c', cmd }, {
    detach = true,
    on_exit = function(_, exit_code, _)
      daemon_job_id = nil
      if exit_code ~= 0 then
        -- Daemon exited unexpectedly during startup
      end
    end,
  })

  if daemon_job_id <= 0 then
    spawn_in_progress = false
    callback('failed to spawn daemon')
    return
  end

  -- Poll for socket to become available
  local poll_count = 0
  local max_polls = SPAWN_TIMEOUT / SPAWN_POLL_INTERVAL
  local poll_timer = uv.new_timer()

  poll_timer:start(SPAWN_POLL_INTERVAL, SPAWN_POLL_INTERVAL, function()
    poll_count = poll_count + 1

    if socket_exists() then
      poll_timer:stop()
      poll_timer:close()
      spawn_in_progress = false
      vim.schedule(function()
        callback(nil)
      end)
      return
    end

    if poll_count >= max_polls then
      poll_timer:stop()
      poll_timer:close()
      spawn_in_progress = false
      vim.schedule(function()
        callback('timeout waiting for daemon socket')
      end)
    end
  end)
end

--- Clean up stale socket and pid files
local function cleanup_stale_files()
  pcall(os.remove, M.SOCKET_PATH)
  pcall(os.remove, M.PID_PATH)
end

--- Ensure daemon is running, spawn if needed
--- @param callback function(err) Called when daemon ready or on error
local function ensure_daemon(callback)
  local running, _ = check_daemon_process()

  -- Socket exists - verify process is actually alive
  if socket_exists() then
    if running then
      callback(nil)
      return
    end
    -- Stale socket from dead process, clean up
    cleanup_stale_files()
  end

  -- Process running but socket not yet created (race during startup)
  if running then
    local wait_timer = uv.new_timer()
    local wait_count = 0
    wait_timer:start(SPAWN_POLL_INTERVAL, SPAWN_POLL_INTERVAL, function()
      wait_count = wait_count + 1
      if socket_exists() then
        wait_timer:stop()
        wait_timer:close()
        vim.schedule(function()
          callback(nil)
        end)
        return
      end
      if wait_count >= 10 then -- 1 second max
        wait_timer:stop()
        wait_timer:close()
        vim.schedule(function()
          callback('daemon running but socket not available')
        end)
      end
    end)
    return
  end

  -- Spawn daemon
  spawn_daemon(callback)
end

---------------------------------------------------------------------------
-- Health Check
---------------------------------------------------------------------------

--- Stop health check timer
local function stop_health_check()
  if health_check_timer then
    health_check_timer:stop()
    health_check_timer:close()
    health_check_timer = nil
  end
end

--- Start periodic health check
local function start_health_check()
  stop_health_check()
  health_check_timer = uv.new_timer()
  health_check_timer:start(HEALTH_CHECK_INTERVAL, HEALTH_CHECK_INTERVAL, function()
    -- Skip if not connected or have pending requests
    if state ~= STATE_CONNECTED or next(pending_requests) ~= nil then
      return
    end

    vim.schedule(function()
      M.ping(function(ok, err)
        if not ok then
          -- Connection lost, will be handled by read callback
        end
      end)
    end)
  end)
end

--- Attempt reconnection with backoff
schedule_reconnect = function()
  if not reconnect_enabled then
    return
  end

  if reconnect_timer then
    return -- already scheduled
  end

  reconnect_timer = uv.new_timer()
  reconnect_timer:start(reconnect_backoff, 0, function()
    reconnect_timer:stop()
    reconnect_timer:close()
    reconnect_timer = nil

    vim.schedule(function()
      M.connect(function(err)
        if err then
          -- Increase backoff for next attempt
          reconnect_backoff = math.min(reconnect_backoff * 2, RECONNECT_BACKOFF_MAX)
        end
      end)
    end)
  end)
end

---------------------------------------------------------------------------
-- Public API
---------------------------------------------------------------------------

--- Connect to daemon asynchronously, spawning if needed
--- @param callback function(err) Called when connected or on error
function M.connect(callback)
  callback = callback or function() end

  -- Ensure daemon running first
  ensure_daemon(function(err)
    if err then
      callback(err)
      schedule_reconnect()
      return
    end
    do_connect(function(connect_err)
      if connect_err then
        schedule_reconnect()
      else
        start_health_check()
      end
      callback(connect_err)
    end)
  end)
end

--- Disconnect from daemon
function M.disconnect()
  reconnect_enabled = false
  stop_health_check()
  if reconnect_timer then
    reconnect_timer:stop()
    reconnect_timer:close()
    reconnect_timer = nil
  end
  on_disconnect()
end

--- Check connection state
--- @return boolean
function M.is_connected()
  return state == STATE_CONNECTED
end

--- Check if connecting
--- @return boolean
function M.is_connecting()
  return state == STATE_CONNECTING
end

--- Get current state
--- @return string 'disconnected'|'connecting'|'connected'
function M.get_state()
  return state
end

--- Make async request to daemon
--- @param opts table { method, url, headers?, body?, timeout? }
--- @param callback function(response) Called with { status, body, error?, cancelled? }
--- @return string request_id For cancellation
function M.request(opts, callback)
  local id = generate_id()
  local timeout = opts.timeout or REQUEST_TIMEOUT

  local msg = {
    type = 'request',
    id = id,
    method = opts.method or 'GET',
    url = opts.url,
    headers = opts.headers,
    body = opts.body,
  }

  -- Set up timeout timer
  local timeout_timer = uv.new_timer()

  -- Store pending request
  pending_requests[id] = {
    callback = callback,
    timeout_timer = timeout_timer,
  }

  -- Start timeout
  timeout_timer:start(timeout, 0, function()
    timeout_timer:stop()
    timeout_timer:close()

    local req = pending_requests[id]
    if req then
      pending_requests[id] = nil
      vim.schedule(function()
        callback({ error = 'timeout', id = id })
      end)
    end
  end)

  -- Ensure connected, then send
  local function do_send()
    send_message(msg, function(err)
      if err then
        -- Clean up on send failure
        local req = pending_requests[id]
        if req then
          pending_requests[id] = nil
          if req.timeout_timer then
            req.timeout_timer:stop()
            req.timeout_timer:close()
          end
          vim.schedule(function()
            callback({ error = 'send failed: ' .. err, id = id })
          end)
        end
      end
    end)
  end

  if state == STATE_CONNECTED then
    do_send()
  else
    M.connect(function(err)
      if err then
        local req = pending_requests[id]
        if req then
          pending_requests[id] = nil
          if req.timeout_timer then
            req.timeout_timer:stop()
            req.timeout_timer:close()
          end
          vim.schedule(function()
            callback({ error = 'connect failed: ' .. err, id = id })
          end)
        end
      else
        do_send()
      end
    end)
  end

  return id
end

--- Cancel a pending request
--- @param request_id string
function M.cancel(request_id)
  local req = pending_requests[request_id]
  if not req then
    return -- already completed or timed out
  end

  -- Send cancel message to daemon
  if state == STATE_CONNECTED and pipe then
    local cancel_msg = {
      type = 'cancel',
      id = request_id,
    }
    local json_str = vim.fn.json_encode(cancel_msg)
    local wire_msg = pack_length(#json_str) .. json_str
    pipe:write(wire_msg, function() end)
  end

  -- Clean up and invoke callback
  pending_requests[request_id] = nil
  if req.timeout_timer then
    req.timeout_timer:stop()
    req.timeout_timer:close()
  end

  vim.schedule(function()
    req.callback({ cancelled = true, id = request_id })
  end)
end

--- Check if there are pending requests
--- @return boolean
function M.has_pending()
  return next(pending_requests) ~= nil
end

--- Get count of pending requests
--- @return number
function M.pending_count()
  local count = 0
  for _ in pairs(pending_requests) do
    count = count + 1
  end
  return count
end

--- Send ping to check daemon health
--- @param callback function(ok, err)
function M.ping(callback)
  if state ~= STATE_CONNECTED then
    callback(false, 'not connected')
    return
  end

  local id = generate_id()
  local timeout_timer = uv.new_timer()

  pending_requests[id] = {
    callback = function(resp)
      if resp.error then
        callback(false, resp.error)
      else
        callback(true, nil)
      end
    end,
    timeout_timer = timeout_timer,
  }

  timeout_timer:start(5000, 0, function()
    timeout_timer:stop()
    timeout_timer:close()
    local req = pending_requests[id]
    if req then
      pending_requests[id] = nil
      vim.schedule(function()
        callback(false, 'ping timeout')
      end)
    end
  end)

  local msg = { type = 'ping', id = id }
  send_message(msg, function(err)
    if err then
      local req = pending_requests[id]
      if req then
        pending_requests[id] = nil
        if req.timeout_timer then
          req.timeout_timer:stop()
          req.timeout_timer:close()
        end
        vim.schedule(function()
          callback(false, err)
        end)
      end
    end
  end)
end

return M
