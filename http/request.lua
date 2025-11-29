--- HTTP/1.1 request serialization
--- @module complere.http.request

local M = {}

--- Serialize an HTTP request to a string
--- @param method string HTTP method (GET, POST, etc)
--- @param path string Request path (e.g., "/api/v1/chat")
--- @param host string Host header value
--- @param headers table<string, string>? Additional headers
--- @param body string? Request body
--- @return string HTTP request string
function M.serialize(method, path, host, headers, body)
  local lines = {
    string.format('%s %s HTTP/1.1', method, path),
    string.format('Host: %s', host),
  }

  if body and #body > 0 then
    table.insert(lines, string.format('Content-Length: %d', #body))
  end

  if headers then
    for k, v in pairs(headers) do
      local lk = k:lower()
      if lk ~= 'host' and lk ~= 'content-length' then
        table.insert(lines, string.format('%s: %s', k, v))
      end
    end
  end

  table.insert(lines, 'Connection: close')
  table.insert(lines, '')

  local request = table.concat(lines, '\r\n') .. '\r\n'
  if body and #body > 0 then
    request = request .. body
  end

  return request
end

return M
