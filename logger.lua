--- Debug logger for LLM requests/responses
--- @module complere.logger

local M = {}

M._log_file = nil

--- Get or create session log file path
--- @return string path
function M._get_log_path()
  if not M._log_file then
    local timestamp = os.date('%Y%m%d_%H%M%S')
    M._log_file = string.format('/tmp/complere_%s.log', timestamp)
    -- Create empty file
    local f = io.open(M._log_file, 'w')
    if f then
      f:write('# Complere debug log - ' .. os.date('%Y-%m-%d %H:%M:%S') .. '\n')
      f:close()
    end
  end
  return M._log_file
end

--- Write to log file
--- @param entry string
local function write_log(entry)
  local path = M._get_log_path()
  local f = io.open(path, 'a')
  if f then
    f:write(entry)
    f:close()
  end
end

--- Extract message content from request body for logging
--- @param body string JSON request body
--- @return string formatted log entry
local function format_request(body)
  local ok, data = pcall(vim.fn.json_decode, body)
  if not ok or not data then
    return body
  end

  local parts = {}
  table.insert(parts, string.format('model=%s tokens=%d temp=%s', data.model or '?', data.max_tokens or 0, data.temperature or '?'))

  if data.messages then
    for _, msg in ipairs(data.messages) do
      table.insert(parts, string.format('\n[%s]\n%s', msg.role, msg.content or ''))
    end
  end

  return table.concat(parts, '')
end

--- Extract content from response body for logging
--- @param body string JSON response body
--- @return string formatted log entry
local function format_response(body)
  local ok, data = pcall(vim.fn.json_decode, body)
  if not ok or not data then
    return body
  end

  local parts = {}

  -- Usage stats if present
  if data.usage then
    table.insert(parts, string.format('tokens: prompt=%d completion=%d', data.usage.prompt_tokens or 0, data.usage.completion_tokens or 0))
  end

  -- Extract content from choices
  if data.choices and data.choices[1] then
    local choice = data.choices[1]
    local content = ''
    if choice.message and choice.message.content then
      content = choice.message.content
    elseif choice.text then
      content = choice.text
    end
    table.insert(parts, string.format('\n[content]\n%s', content))
    if choice.finish_reason then
      table.insert(parts, string.format('\n[finish: %s]', choice.finish_reason))
    end
  elseif data.error then
    table.insert(parts, string.format('\n[error] %s', vim.fn.json_encode(data.error)))
  end

  return table.concat(parts, '')
end

--- Log a request
--- @param body string JSON request body
function M.log_request(body)
  local config = require('complere.config').get()
  if not config or not config.debug then
    return
  end

  local timestamp = os.date('%H:%M:%S')
  local formatted = format_request(body)
  local entry = string.format('\n>>> REQUEST %s\n%s\n', timestamp, formatted)
  write_log(entry)
end

--- Log a response
--- @param status number HTTP status
--- @param body string Response body
function M.log_response(status, body)
  local config = require('complere.config').get()
  if not config or not config.debug then
    return
  end

  local timestamp = os.date('%H:%M:%S')
  local formatted = format_response(body)
  local entry = string.format('\n<<< RESPONSE %s status=%d\n%s\n', timestamp, status, formatted)
  write_log(entry)
end

--- Log an error
--- @param err string Error message
function M.log_error(err)
  local config = require('complere.config').get()
  if not config or not config.debug then
    return
  end

  local timestamp = os.date('%Y-%m-%d %H:%M:%S')
  local entry = string.format('\n%s ERROR: %s\n', timestamp, err)
  write_log(entry)
end

--- Open log file in new tab
function M.open_logs()
  local path = M._get_log_path()
  vim.cmd('tabnew ' .. path)
  vim.cmd('setlocal autoread')
end

return M
