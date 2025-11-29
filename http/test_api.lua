--- Public API validation test
--- Run: nvim --headless -c "lua require('complere.http.test_api').run()" -c "qa"

local uv = vim.loop
local http = require('complere.http')

local M = {}

function M.run()
  print('=== Public API Validation Test ===')
  print('')

  local done = false

  -- Test GET request
  print('Testing http.get()...')
  http.get({
    url = 'https://openrouter.ai/api/v1/models',
    timeout = 15,
    on_response = function(resp)
      done = true
      print('Response:')
      print('  Status: ' .. resp.status)
      print('  Headers:')
      for k, v in pairs(resp.headers) do
        print('    ' .. k .. ': ' .. tostring(v):sub(1, 50))
      end
      print('  Body length: ' .. #resp.body .. ' bytes')
      print('')

      if resp.status == 200 then
        print('SUCCESS: http.get() works correctly')
      else
        print('WARNING: Got HTTP ' .. resp.status)
      end
    end,
    on_error = function(err)
      done = true
      print('ERROR: ' .. err)
    end,
  })

  -- Wait for completion
  while not done do
    uv.run('once')
  end

  -- Test error handling
  print('')
  print('Testing error handling (invalid host)...')
  done = false

  http.get({
    url = 'https://invalid.nonexistent.host.test/path',
    timeout = 5,
    on_response = function(resp)
      done = true
      print('UNEXPECTED: Got response for invalid host')
    end,
    on_error = function(err)
      done = true
      print('Expected error: ' .. err)
      print('SUCCESS: Error handling works')
    end,
  })

  while not done do
    uv.run('once')
  end
end

return M
