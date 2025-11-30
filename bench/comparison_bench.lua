--- Apples-to-apples comparison: API vs plenary.curl vs daemon proxy
--- Run: nvim --headless -c "lua require('complere.bench.comparison_bench').run()"
--- Note: Start daemon before running: ./proxy/complere-proxy

local uv = vim.loop

local M = {}

local URL = "https://openrouter.ai/api/v1/models"
local ITERATIONS = 20
local DELAY_MS = 100 -- delay between iterations to avoid rate limiting

-- Blocking sleep using luasocket
local function sleep_sec(sec)
  local socket = require("socket")
  socket.sleep(sec)
end

local function stats(results, name)
  if #results == 0 then
    print(string.format("%s: no results", name))
    return 0
  end
  local sum = 0
  local min, max = results[1], results[1]
  for _, r in ipairs(results) do
    sum = sum + r
    if r < min then
      min = r
    end
    if r > max then
      max = r
    end
  end
  local avg = sum / #results
  local sorted = {}
  for _, r in ipairs(results) do
    table.insert(sorted, r)
  end
  table.sort(sorted)
  local median = sorted[math.ceil(#sorted / 2)]

  print(string.format("%s (n=%d):", name, #results))
  print(string.format("  Median:  %.1f ms", median))
  print(string.format("  Average: %.1f ms", avg))
  print(string.format("  Min:     %.1f ms", min))
  print(string.format("  Max:     %.1f ms", max))
  return median
end

function M.run()
  print("=== Apples-to-Apples Comparison ===")
  print("Target: " .. URL)
  print("Iterations: " .. ITERATIONS)
  print("Delay between requests: " .. DELAY_MS .. "ms")
  print("")

  -- Run plenary.curl first
  print("Phase 1: plenary.curl (sequential)")
  local plenary_results = {}
  local curl = require("plenary.curl")

  for i = 1, ITERATIONS do
    local t0 = uv.hrtime()
    local response = curl.get(URL, { timeout = 15000 })
    local elapsed = (uv.hrtime() - t0) / 1e6

    if response and response.status == 200 then
      table.insert(plenary_results, elapsed)
      print(string.format("  [%d/%d] %.1f ms", i, ITERATIONS, elapsed))
    else
      print(string.format("  [%d/%d] FAILED: %s", i, ITERATIONS, response and response.status or "nil"))
    end
    io.flush()

    if i < ITERATIONS then
      sleep_sec(DELAY_MS / 1000)
    end
  end

  print("")
  print("Waiting 2s before http.lua test...")
  sleep_sec(2)
  print("")

  -- Run http.lua API
  print("Phase 2: http.lua API (sequential)")
  local http = require("complere.http")
  local api_results = {}

  for i = 1, ITERATIONS do
    local done = false
    local elapsed_ms = 0
    local result_msg = ""
    local t0 = uv.hrtime()

    http.get({
      url = URL,
      timeout = 15,
      on_response = function(resp)
        elapsed_ms = (uv.hrtime() - t0) / 1e6
        done = true
        if resp.status == 200 then
          table.insert(api_results, elapsed_ms)
          result_msg = string.format("%.1f ms", elapsed_ms)
        else
          result_msg = string.format("HTTP %d", resp.status)
        end
      end,
      on_error = function(err)
        elapsed_ms = (uv.hrtime() - t0) / 1e6
        done = true
        result_msg = string.format("ERROR: %s", err)
      end,
    })

    while not done do
      uv.run("once")
      -- Process vim.schedule callbacks in headless mode
      vim.wait(1, function()
        return done
      end)
    end

    print(string.format("  [%d/%d] %s", i, ITERATIONS, result_msg))
    io.flush()

    if i < ITERATIONS then
      sleep_sec(DELAY_MS / 1000)
    end
  end

  print("")
  print("Waiting 2s before daemon test...")
  io.flush()
  sleep_sec(2)
  print("")

  -- Run daemon proxy (Phase 3)
  print("Phase 3: daemon proxy (keep-alive)")
  local proxy_client = require("complere.bench.proxy_client")
  local daemon_cold_result = nil
  local daemon_warm_results = {}

  -- Check if daemon is running
  local client, conn_err = proxy_client.connect()
  if not client then
    print("  SKIPPED: daemon not running (" .. tostring(conn_err) .. ")")
    print("  Start daemon: ./proxy/complere-proxy")
  else
    -- First request is "cold" (daemon may need to establish TLS)
    local t0 = uv.hrtime()
    local resp, req_err = proxy_client.request(client, "GET", URL)
    local elapsed = (uv.hrtime() - t0) / 1e6

    if req_err then
      print(string.format("  [cold] FAILED: %s", req_err))
    elseif resp.status == 200 then
      daemon_cold_result = elapsed
      print(string.format("  [cold] %.1f ms", elapsed))
    else
      print(string.format("  [cold] HTTP %d", resp.status))
    end

    sleep_sec(DELAY_MS / 1000)

    -- Subsequent requests are "warm" (reusing TLS connection)
    for i = 1, ITERATIONS do
      t0 = uv.hrtime()
      resp, req_err = proxy_client.request(client, "GET", URL)
      elapsed = (uv.hrtime() - t0) / 1e6

      if req_err then
        print(string.format("  [%d/%d] FAILED: %s", i, ITERATIONS, req_err))
      elseif resp.status == 200 then
        table.insert(daemon_warm_results, elapsed)
        print(string.format("  [%d/%d] %.1f ms", i, ITERATIONS, elapsed))
      else
        print(string.format("  [%d/%d] HTTP %d", i, ITERATIONS, resp.status))
      end
      io.flush()

      if i < ITERATIONS then
        sleep_sec(DELAY_MS / 1000)
      end
    end

    proxy_client.close(client)
  end

  print("")
  print("=== Results ===")
  print("")

  local plenary_med = stats(plenary_results, "plenary.curl")
  print("")
  local api_med = stats(api_results, "http.lua API")
  print("")

  local daemon_warm_med = 0
  if #daemon_warm_results > 0 then
    daemon_warm_med = stats(daemon_warm_results, "daemon (warm)")
    if daemon_cold_result then
      print(string.format("  Cold:    %.1f ms", daemon_cold_result))
    end
  end

  print("")
  print("=== Comparison (Median) ===")

  -- http.lua vs plenary.curl
  if plenary_med > 0 and api_med > 0 then
    local improvement = (plenary_med - api_med) / plenary_med * 100
    print(string.format("http.lua vs plenary.curl: %.1f%% faster", improvement))
  end

  -- daemon warm vs http.lua
  if api_med > 0 and daemon_warm_med > 0 then
    local improvement = (api_med - daemon_warm_med) / api_med * 100
    print(string.format("daemon (warm) vs http.lua: %.1f%% faster", improvement))
  end

  -- daemon warm vs plenary.curl
  if plenary_med > 0 and daemon_warm_med > 0 then
    local improvement = (plenary_med - daemon_warm_med) / plenary_med * 100
    print(string.format("daemon (warm) vs plenary.curl: %.1f%% faster", improvement))
  end

  -- Decision gate
  print("")
  print("=== Keep-Alive POC Decision ===")
  if api_med > 0 and daemon_warm_med > 0 then
    local improvement = (api_med - daemon_warm_med) / api_med * 100
    if improvement >= 50 then
      print(string.format("GO: %.1f%% improvement (>50%% target)", improvement))
      print("Proceed with full daemon implementation.")
    elseif improvement >= 30 then
      print(string.format("INVESTIGATE: %.1f%% improvement (30-50%% range)", improvement))
      print("Analyze bottlenecks before deciding.")
    else
      print(string.format("NO-GO: %.1f%% improvement (<30%% threshold)", improvement))
      print("Abandon daemon approach, explore alternatives.")
    end
  elseif daemon_warm_med == 0 then
    print("SKIPPED: daemon not tested")
  end

  vim.cmd("qa!")
end

return M
