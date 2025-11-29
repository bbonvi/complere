--- HTTP response parsing
--- @module complere.http.response

local M = {}

--- Parse HTTP response from raw string
--- @param raw string Raw HTTP response
--- @return table? response { status: number, headers: table, body: string }
--- @return string? error
function M.parse(raw)
  if not raw or #raw == 0 then
    return nil, 'empty response'
  end

  local header_end = raw:find('\r\n\r\n', 1, true)
  if not header_end then
    return nil, 'malformed response: no header terminator'
  end

  local header_block = raw:sub(1, header_end - 1)
  local body = raw:sub(header_end + 4)

  -- Parse status line
  local status_line = header_block:match('^([^\r\n]+)')
  if not status_line then
    return nil, 'malformed response: no status line'
  end

  local _, status_str = status_line:match('^HTTP/1%.%d (%d+) (.*)$')
  local status = tonumber(status_line:match('HTTP/1%.%d (%d+)'))
  if not status then
    return nil, 'malformed response: invalid status'
  end

  -- Parse headers
  local headers = {}
  for line in header_block:gmatch('\r\n([^\r\n]+)') do
    local key, value = line:match('^([^:]+):%s*(.*)$')
    if key then
      headers[key:lower()] = value
    end
  end

  return {
    status = status,
    headers = headers,
    body = body,
  }
end

--- Serialize response for thread pool return
--- Format: status\nheaders_json\nbody
--- @param status number
--- @param headers table
--- @param body string
--- @return string
function M.serialize(status, headers, body)
  -- Simple serialization for thread pool return
  -- Using \0 as separator since it won't appear in HTTP content
  local header_parts = {}
  for k, v in pairs(headers) do
    table.insert(header_parts, k .. ':' .. v)
  end
  local headers_str = table.concat(header_parts, '\n')
  return string.format('%d\0%s\0%s', status, headers_str, body)
end

--- Deserialize response from thread pool
--- @param serialized string
--- @return table? response { status: number, headers: table, body: string }
--- @return string? error
function M.deserialize(serialized)
  if not serialized or #serialized == 0 then
    return nil, 'empty serialized response'
  end

  -- Find separators using string.find (patterns with \0 are unreliable)
  local sep1 = serialized:find('\0', 1, true)
  if not sep1 then
    return nil, 'malformed serialized response: no first separator'
  end

  local sep2 = serialized:find('\0', sep1 + 1, true)
  if not sep2 then
    return nil, 'malformed serialized response: no second separator'
  end

  local status_str = serialized:sub(1, sep1 - 1)
  local headers_str = serialized:sub(sep1 + 1, sep2 - 1)
  local body = serialized:sub(sep2 + 1)

  local headers = {}
  if #headers_str > 0 then
    for line in headers_str:gmatch('[^\n]+') do
      local k, v = line:match('^([^:]+):(.*)$')
      if k then
        headers[k] = v
      end
    end
  end

  return {
    status = tonumber(status_str),
    headers = headers,
    body = body,
  }
end

return M
