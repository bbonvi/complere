-- Thread pool benchmark
-- Run: nvim --headless -c "lua require('complere.threadpool_bench').run()" -c "qa"

local uv = vim.loop

local M = {}

local HOST = 'openrouter.ai'
local PORT = '443'
local PATH = '/api/v1/models'

local function worker_fn(host, port, path)
  local ssl = require('ssl')
  local socket = require('socket')

  local t0 = socket.gettime()

  local sock = socket.tcp()
  sock:settimeout(10)
  local ok, err = sock:connect(host, tonumber(port))
  if not ok then
    return nil, 'TCP: ' .. (err or 'unknown')
  end
  local tcp_time = socket.gettime() - t0

  local t1 = socket.gettime()
  local wrapped, wrap_err = ssl.wrap(sock, {
    mode = 'client',
    protocol = 'tlsv1_2',
    verify = 'none',
    options = {'all'},
  })
  if not wrapped then
    sock:close()
    return nil, 'SSL wrap: ' .. (wrap_err or 'unknown')
  end
  wrapped:sni(host)
  local hs_ok, hs_err = wrapped:dohandshake()
  if not hs_ok then
    sock:close()
    return nil, 'Handshake: ' .. (hs_err or 'unknown')
  end
  local tls_time = socket.gettime() - t1

  local t2 = socket.gettime()
  local request = string.format(
    'GET %s HTTP/1.1\r\nHost: %s\r\nConnection: close\r\n\r\n',
    path, host
  )
  wrapped:send(request)

  local response = {}
  while true do
    local chunk, recv_err = wrapped:receive(8192)
    if chunk then
      table.insert(response, chunk)
    elseif recv_err == 'closed' then
      break
    else
      break
    end
  end
  wrapped:close()
  local io_time = socket.gettime() - t2

  local total = socket.gettime() - t0
  local body = table.concat(response)
  local status = body:match('HTTP/1%.1 (%d+)') or '0'

  return string.format('%s,%.3f,%.3f,%.3f,%.3f,%d',
    status, tcp_time * 1000, tls_time * 1000, io_time * 1000, total * 1000, #body)
end

function M.run()
  print('=== Thread Pool Benchmark ===')
  print('Target: https://' .. HOST .. PATH)
  print('')

  local results = {}
  local pending = 5

  for i = 1, 5 do
    local work = uv.new_work(worker_fn, function(data, err)
      pending = pending - 1
      if data then
        local status, tcp, tls, io, total, size = data:match('(%d+),([%d.]+),([%d.]+),([%d.]+),([%d.]+),(%d+)')
        table.insert(results, tonumber(total))
        print(string.format('Run %d... Total: %.3fms (TCP:%.0f TLS:%.0f IO:%.0f) %sB',
          #results, tonumber(total), tonumber(tcp), tonumber(tls), tonumber(io), size))
      else
        print('Run ... FAILED: ' .. tostring(err))
      end
    end)
    work:queue(HOST, PORT, PATH)
  end

  -- Run event loop until all complete
  while pending > 0 do
    uv.run('once')
  end

  if #results > 0 then
    print('')
    local sum = 0
    local min, max = results[1], results[1]
    for _, r in ipairs(results) do
      sum = sum + r
      if r < min then min = r end
      if r > max then max = r end
    end
    print(string.format('Results (n=%d):', #results))
    print(string.format('  Average: %.3f ms', sum / #results))
    print(string.format('  Min:     %.3f ms', min))
    print(string.format('  Max:     %.3f ms', max))
  end
end

return M
