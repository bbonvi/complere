--- HTTP worker for libuv thread pool
--- Runs in vim.loop.new_work() - cannot access vim.* APIs
--- @module complere.http.worker

local M = {}

--- Worker function that executes in thread pool
--- Must be a pure function with serializable arguments/return
--- @param host string
--- @param port string
--- @param request_str string Serialized HTTP request
--- @param timeout_sec number Connection timeout in seconds
--- @return string? serialized_response status\0headers\0body format
--- @return string? error Error message if failed
function M.execute(host, port, request_str, timeout_sec)
  local ssl = require('ssl')
  local socket = require('socket')

  timeout_sec = tonumber(timeout_sec) or 10

  -- TCP connection
  local sock = socket.tcp()
  sock:settimeout(timeout_sec)
  sock:setoption('tcp-nodelay', true)

  local ok, err = sock:connect(host, tonumber(port))
  if not ok then
    return nil, 'tcp_connect: ' .. (err or 'unknown')
  end

  -- TLS handshake
  local wrapped, wrap_err = ssl.wrap(sock, {
    mode = 'client',
    protocol = 'tlsv1_2',
    verify = 'none',
    options = { 'all', 'no_sslv2', 'no_sslv3' },
  })
  if not wrapped then
    sock:close()
    return nil, 'tls_wrap: ' .. (wrap_err or 'unknown')
  end

  wrapped:sni(host)
  wrapped:settimeout(timeout_sec)
  local hs_ok, hs_err = wrapped:dohandshake()
  if not hs_ok then
    sock:close()
    return nil, 'tls_handshake: ' .. (hs_err or 'unknown')
  end

  -- Send request
  local send_ok, send_err = wrapped:send(request_str)
  if not send_ok then
    wrapped:close()
    return nil, 'send: ' .. (send_err or 'unknown')
  end

  -- Receive response
  local chunks = {}
  while true do
    local chunk, recv_err, partial = wrapped:receive(8192)
    if chunk then
      table.insert(chunks, chunk)
    elseif partial and #partial > 0 then
      -- Partial data on EOF/error
      table.insert(chunks, partial)
      break
    elseif recv_err == 'closed' or recv_err == 'wantread' then
      break
    elseif recv_err and recv_err:find('eof', 1, true) then
      -- Handle various EOF errors (e.g., "unexpected eof while reading")
      break
    elseif recv_err == 'timeout' then
      if #chunks > 0 then
        break
      end
      wrapped:close()
      return nil, 'receive: timeout'
    else
      -- Unknown error - fail only if no data received
      if #chunks > 0 then
        break
      end
      wrapped:close()
      return nil, 'receive: ' .. (recv_err or 'unknown')
    end
  end
  wrapped:close()

  local raw_response = table.concat(chunks)
  if #raw_response == 0 then
    return nil, 'receive: empty response'
  end

  -- Parse response
  local header_end = raw_response:find('\r\n\r\n', 1, true)
  if not header_end then
    return nil, 'parse: no header terminator'
  end

  local header_block = raw_response:sub(1, header_end - 1)
  local raw_body = raw_response:sub(header_end + 4)

  -- Check for chunked transfer encoding
  local is_chunked = header_block:lower():find('transfer%-encoding:%s*chunked')
  local body
  if is_chunked then
    -- Decode chunked transfer encoding
    local decoded = {}
    local pos = 1
    while pos <= #raw_body do
      -- Read chunk size (hex)
      local line_end = raw_body:find('\r\n', pos, true)
      if not line_end then break end
      local size_hex = raw_body:sub(pos, line_end - 1)
      local chunk_size = tonumber(size_hex, 16)
      if not chunk_size or chunk_size == 0 then break end
      -- Read chunk data
      local chunk_start = line_end + 2
      local chunk_end = chunk_start + chunk_size - 1
      if chunk_end > #raw_body then break end
      table.insert(decoded, raw_body:sub(chunk_start, chunk_end))
      -- Skip trailing CRLF
      pos = chunk_end + 3
    end
    body = table.concat(decoded)
  else
    body = raw_body
  end

  -- Extract status
  local status = header_block:match('^HTTP/1%.%d (%d+)')
  if not status then
    return nil, 'parse: invalid status line'
  end

  -- Extract headers
  local header_parts = {}
  for line in header_block:gmatch('\r\n([^\r\n]+)') do
    local k, v = line:match('^([^:]+):%s*(.*)$')
    if k then
      table.insert(header_parts, k:lower() .. ':' .. v)
    end
  end
  local headers_str = table.concat(header_parts, '\n')

  -- Serialize for return (status\0headers\0body)
  return string.format('%s\0%s\0%s', status, headers_str, body)
end

return M
