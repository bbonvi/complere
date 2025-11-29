--- HTTP client with non-blocking I/O via libuv thread pool
--- @module complere.http

local uv = vim.loop
local request = require("complere.http.request")
local response = require("complere.http.response")
local worker = require("complere.http.worker")

local M = {}

--- Default timeout in seconds
M.DEFAULT_TIMEOUT = 10

--- Track pending requests
M._pending_count = 0

--- Parse URL into components
--- @param url string Full URL (e.g., "https://api.example.com:443/path")
--- @return table? components { scheme, host, port, path }
--- @return string? error
local function parse_url(url)
  -- Match scheme://host[:port][/path]
  local scheme, rest = url:match("^(https?)://(.+)$")
  if not scheme then
    return nil, "invalid url: missing scheme (http/https)"
  end

  -- Split host[:port] from path
  local host_port, path = rest:match("^([^/]+)(.*)$")
  if not host_port then
    return nil, "invalid url: missing host"
  end

  -- Default path
  if not path or path == "" then
    path = "/"
  end

  -- Split host and port
  local host, port = host_port:match("^([^:]+):(%d+)$")
  if not host then
    host = host_port
    port = scheme == "https" and "443" or "80"
  end

  return {
    scheme = scheme,
    host = host,
    port = port,
    path = path,
  }
end

--- Make an HTTP POST request (non-blocking)
--- @param opts table Request options
--- @param opts.url string Full URL
--- @param opts.headers table<string, string>? Additional headers
--- @param opts.body string? Request body
--- @param opts.timeout number? Timeout in seconds (default 30)
--- @param opts.on_response function(response) Called on success: { status, headers, body }
--- @param opts.on_error function(error) Called on error: string message
function M.post(opts)
  local url = opts.url
  local headers = opts.headers or {}
  local body = opts.body or ""
  local timeout = opts.timeout or M.DEFAULT_TIMEOUT
  local on_response = opts.on_response
  local on_error = opts.on_error

  -- Validate required options
  if not url then
    if on_error then
      on_error("missing url")
    end
    return
  end
  if not on_response then
    if on_error then
      on_error("missing on_response callback")
    end
    return
  end

  -- Parse URL
  local parsed, parse_err = parse_url(url)
  if not parsed then
    if on_error then
      on_error(parse_err)
    end
    return
  end

  -- Only HTTPS supported
  if parsed.scheme ~= "https" then
    if on_error then
      on_error("only https supported")
    end
    return
  end

  -- Build request
  local req_str = request.serialize("POST", parsed.path, parsed.host, headers, body)

  M._pending_count = M._pending_count + 1

  -- Queue worker
  local work = uv.new_work(worker.execute, function(data, err)
    M._pending_count = M._pending_count - 1
    -- Callback runs in fast context, schedule to main loop
    vim.schedule(function()
      if err then
        if on_error then
          on_error("worker: " .. err)
        end
        return
      end

      if not data then
        if on_error then
          on_error("worker: no response")
        end
        return
      end

      -- Deserialize response
      local resp, deser_err = response.deserialize(data)
      if not resp then
        if on_error then
          on_error("deserialize: " .. deser_err)
        end
        return
      end

      on_response(resp)
    end)
  end)

  work:queue(parsed.host, parsed.port, req_str, tostring(timeout))
end

--- Make an HTTP GET request (non-blocking)
--- @param opts table Request options (same as post, but body ignored)
function M.get(opts)
  local url = opts.url
  local headers = opts.headers or {}
  local timeout = opts.timeout or M.DEFAULT_TIMEOUT
  local on_response = opts.on_response
  local on_error = opts.on_error

  if not url then
    if on_error then
      on_error("missing url")
    end
    return
  end
  if not on_response then
    if on_error then
      on_error("missing on_response callback")
    end
    return
  end

  local parsed, parse_err = parse_url(url)
  if not parsed then
    if on_error then
      on_error(parse_err)
    end
    return
  end

  if parsed.scheme ~= "https" then
    if on_error then
      on_error("only https supported")
    end
    return
  end

  local req_str = request.serialize("GET", parsed.path, parsed.host, headers, nil)

  local work = uv.new_work(worker.execute, function(data, err)
    vim.schedule(function()
      if err then
        if on_error then
          on_error("worker: " .. err)
        end
        return
      end

      if not data then
        if on_error then
          on_error("worker: no response")
        end
        return
      end

      local resp, deser_err = response.deserialize(data)
      if not resp then
        if on_error then
          on_error("deserialize: " .. deser_err)
        end
        return
      end

      on_response(resp)
    end)
  end)

  work:queue(parsed.host, parsed.port, req_str, tostring(timeout))
end

--- Check if there are pending HTTP requests
--- @return boolean
function M.has_pending()
  return M._pending_count > 0
end

return M
