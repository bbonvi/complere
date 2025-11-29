-- plenary.curl benchmark for comparison
-- Run: nvim --headless -c "lua require('complere.plenary_bench').run()" -c "qa"

local curl = require('plenary.curl')

local M = {}

local URL = 'https://openrouter.ai/api/v1/models'

local function measure_request()
  local t0 = vim.loop.hrtime()
  local response = curl.get(URL, {
    timeout = 10000,
  })
  local elapsed = (vim.loop.hrtime() - t0) / 1e6 -- Convert to ms

  if response.status == 200 then
    return elapsed, nil
  else
    return nil, 'HTTP ' .. (response.status or 'unknown')
  end
end

function M.run()
  print('=== plenary.curl Benchmark ===')
  print('Target: ' .. URL)
  print('')

  local results = {}
  local iterations = 5

  for i = 1, iterations do
    io.write('Run ' .. i .. '... ')
    io.flush()
    local elapsed, err = measure_request()
    if elapsed then
      table.insert(results, elapsed)
      print(string.format('%.3f ms', elapsed))
    else
      print('FAILED: ' .. err)
    end
    -- Small delay
    vim.loop.sleep(100)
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
    local avg = sum / #results

    print(string.format('Results (n=%d):', #results))
    print(string.format('  Average: %.3f ms', avg))
    print(string.format('  Min:     %.3f ms', min))
    print(string.format('  Max:     %.3f ms', max))
    print('')
    print('Note: This is full request (connect + TLS + send + receive)')
    print('Compare with luasec_bench which only measures connect + TLS')
  end
end

return M
