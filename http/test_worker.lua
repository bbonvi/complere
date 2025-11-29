--- Worker validation test
--- Run: nvim --headless -c "lua require('complere.http.test_worker').run()" -c "qa"

local uv = vim.loop
local request = require('complere.http.request')
local response = require('complere.http.response')
local worker = require('complere.http.worker')

local M = {}

function M.run()
  print('=== Worker Validation Test ===')
  print('')

  local host = 'openrouter.ai'
  local port = '443'
  local path = '/api/v1/models'

  -- Build request using request module
  local req_str = request.serialize('GET', path, host, nil, nil)
  print('Request:')
  print(req_str:gsub('\r\n', '\\r\\n\n'))
  print('')

  -- Execute in thread pool
  local done = false
  local work = uv.new_work(worker.execute, function(data, err)
    done = true
    if err then
      print('ERROR: ' .. err)
      return
    end

    if not data then
      print('ERROR: no data returned')
      return
    end

    -- Deserialize using response module
    local resp, parse_err = response.deserialize(data)
    if not resp then
      print('ERROR deserializing: ' .. parse_err)
      return
    end

    print('Response:')
    print('  Status: ' .. resp.status)
    print('  Headers:')
    for k, v in pairs(resp.headers) do
      print('    ' .. k .. ': ' .. v:sub(1, 50))
    end
    print('  Body length: ' .. #resp.body .. ' bytes')
    print('')

    if resp.status == 200 then
      print('SUCCESS: Worker executed correctly in thread pool')
    else
      print('WARNING: Got HTTP ' .. resp.status)
    end
  end)

  work:queue(host, port, req_str, '10')

  -- Wait for completion
  while not done do
    uv.run('once')
  end
end

return M
