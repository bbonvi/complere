--- Apples-to-apples comparison: API vs plenary.curl
--- Run: nvim --headless -c "lua require('complere.bench.comparison_bench').run()"

local uv = vim.loop

local M = {}

local URL = 'https://openrouter.ai/api/v1/models'
local ITERATIONS = 30
local DELAY_MS = 100 -- 300ms between iterations to avoid rate limiting

-- Blocking sleep using luasocket
local function sleep_sec(sec)
  local socket = require('socket')
  socket.sleep(sec)
end

local function stats(results, name)
  if #results == 0 then
    print(string.format('%s: no results', name))
    return 0
  end
  local sum = 0
  local min, max = results[1], results[1]
  for _, r in ipairs(results) do
    sum = sum + r
    if r < min then min = r end
    if r > max then max = r end
  end
  local avg = sum / #results
  local sorted = {}
  for _, r in ipairs(results) do table.insert(sorted, r) end
  table.sort(sorted)
  local median = sorted[math.ceil(#sorted / 2)]

  print(string.format('%s (n=%d):', name, #results))
  print(string.format('  Median:  %.1f ms', median))
  print(string.format('  Average: %.1f ms', avg))
  print(string.format('  Min:     %.1f ms', min))
  print(string.format('  Max:     %.1f ms', max))
  return median
end

function M.run()
  print('=== Apples-to-Apples Comparison ===')
  print('Target: ' .. URL)
  print('Iterations: ' .. ITERATIONS)
  print('Delay between requests: ' .. DELAY_MS .. 'ms')
  print('')

  -- Run plenary.curl first
  print('Phase 1: plenary.curl (sequential)')
  local plenary_results = {}
  local curl = require('plenary.curl')

  for i = 1, ITERATIONS do
    local t0 = uv.hrtime()
    local response = curl.get(URL, { timeout = 15000 })
    local elapsed = (uv.hrtime() - t0) / 1e6

    if response and response.status == 200 then
      table.insert(plenary_results, elapsed)
      print(string.format('  [%d/%d] %.1f ms', i, ITERATIONS, elapsed))
    else
      print(string.format('  [%d/%d] FAILED: %s', i, ITERATIONS, response and response.status or 'nil'))
    end

    if i < ITERATIONS then
      sleep_sec(DELAY_MS / 1000)
    end
  end

  print('')
  print('Waiting 2s before http.lua test...')
  sleep_sec(2)
  print('')

  -- Run http.lua API
  print('Phase 2: http.lua API (sequential)')
  local http = require('complere.http')
  local api_results = {}

  for i = 1, ITERATIONS do
    local done = false
    local elapsed_ms = 0
    local result_msg = ''
    local t0 = uv.hrtime()

    http.get({
      url = URL,
      timeout = 15,
      on_response = function(resp)
        elapsed_ms = (uv.hrtime() - t0) / 1e6
        done = true
        if resp.status == 200 then
          table.insert(api_results, elapsed_ms)
          result_msg = string.format('%.1f ms', elapsed_ms)
        else
          result_msg = string.format('HTTP %d', resp.status)
        end
      end,
      on_error = function(err)
        elapsed_ms = (uv.hrtime() - t0) / 1e6
        done = true
        result_msg = string.format('ERROR: %s', err)
      end,
    })

    while not done do
      uv.run('once')
    end

    print(string.format('  [%d/%d] %s', i, ITERATIONS, result_msg))

    if i < ITERATIONS then
      sleep_sec(DELAY_MS / 1000)
    end
  end

  print('')
  print('=== Results ===')
  print('')

  local plenary_med = stats(plenary_results, 'plenary.curl')
  print('')
  local api_med = stats(api_results, 'http.lua API')

  print('')
  print('=== Comparison (Median) ===')
  if plenary_med > 0 and api_med > 0 then
    local improvement = (plenary_med - api_med) / plenary_med * 100
    print(string.format('Improvement: %.1f%%', improvement))
    print('')
    if improvement >= 30 then
      print('STATUS: PASS - exceeds 30% threshold')
    else
      print('STATUS: BELOW TARGET - needs optimization')
      print(string.format('Target: %.1f ms (30%% faster than %.1f ms)',
        plenary_med * 0.7, plenary_med))
    end
  end

  vim.cmd('qa!')
end

return M
