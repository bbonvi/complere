--- Minimal proxy client for benchmarking keep-alive daemon
--- @module complere.bench.proxy_client

local uv = vim.loop

local M = {}

--- Socket path for the daemon (XDG-compliant)
M.SOCKET_PATH = vim.fn.expand('~/.local/state/complere/complere-proxy.sock')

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

--- Create a new proxy client (blocking connect)
--- @return table? client { pipe = uv_pipe }
--- @return string? error
function M.connect()
  local pipe = uv.new_pipe(false)
  if not pipe then
    return nil, 'failed to create pipe'
  end

  -- Try to connect (async, but we'll wait)
  local connected = false
  local connect_err = nil

  pipe:connect(M.SOCKET_PATH, function(err)
    if err then
      connect_err = err
    else
      connected = true
    end
  end)

  -- Spin until connected or error
  local timeout = 5000 -- 5 seconds
  local start = uv.hrtime()
  while not connected and not connect_err do
    uv.run('once')
    if (uv.hrtime() - start) / 1e6 > timeout then
      pipe:close()
      return nil, 'connect timeout'
    end
  end

  if connect_err then
    pipe:close()
    return nil, connect_err
  end

  return { pipe = pipe }
end

--- Send request and receive response (blocking)
--- @param client table From connect()
--- @param method string HTTP method
--- @param url string Full URL
--- @return table? response { status, body, error }
--- @return string? error
function M.request(client, method, url)
  local pipe = client.pipe

  -- Build request JSON
  local req_json = vim.fn.json_encode({ method = method, url = url })
  local req_msg = pack_length(#req_json) .. req_json

  -- Send request
  local write_done = false
  local write_err = nil

  pipe:write(req_msg, function(err)
    write_err = err
    write_done = true
  end)

  -- Wait for write
  while not write_done do
    uv.run('once')
  end

  if write_err then
    return nil, 'write error: ' .. write_err
  end

  -- Read response
  local buffer = ''
  local response_length = nil
  local response_json = nil
  local read_err = nil

  pipe:read_start(function(err, data)
    if err then
      read_err = err
      pipe:read_stop()
      return
    end

    if data then
      buffer = buffer .. data

      -- Parse length prefix if not yet done
      if not response_length and #buffer >= 4 then
        response_length = unpack_length(buffer:sub(1, 4))
        buffer = buffer:sub(5)
      end

      -- Check if we have full response
      if response_length and #buffer >= response_length then
        response_json = buffer:sub(1, response_length)
        pipe:read_stop()
      end
    end
  end)

  -- Spin until response received or error
  local timeout = 30000 -- 30 seconds
  local start = uv.hrtime()
  while not response_json and not read_err do
    uv.run('once')
    if (uv.hrtime() - start) / 1e6 > timeout then
      pipe:read_stop()
      return nil, 'read timeout'
    end
  end

  if read_err then
    return nil, 'read error: ' .. read_err
  end

  -- Parse response
  local ok, resp = pcall(vim.fn.json_decode, response_json)
  if not ok then
    return nil, 'json decode error: ' .. tostring(resp)
  end

  return resp
end

--- Close the client connection
--- @param client table From connect()
function M.close(client)
  if client and client.pipe then
    client.pipe:close()
  end
end

return M
