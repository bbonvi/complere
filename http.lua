--- HTTP client via persistent daemon connection
--- @module complere.http

local proxy = require('complere.http.proxy')

local M = {}

--- Default timeout in seconds
M.DEFAULT_TIMEOUT = 10

--- Make an HTTP POST request (non-blocking)
--- @param opts table Request options
--- @param opts.url string Full URL
--- @param opts.headers table<string, string>? Additional headers
--- @param opts.body string? Request body
--- @param opts.timeout number? Timeout in seconds (default 10)
--- @param opts.on_response function(response) Called on success: { status, headers, body }
--- @param opts.on_error function(error) Called on error: string message
function M.post(opts)
  local url = opts.url
  local headers = opts.headers or {}
  local body = opts.body or ''
  local timeout = (opts.timeout or M.DEFAULT_TIMEOUT) * 1000 -- convert to ms
  local on_response = opts.on_response
  local on_error = opts.on_error

  if not url then
    if on_error then on_error('missing url') end
    return
  end
  if not on_response then
    if on_error then on_error('missing on_response callback') end
    return
  end

  proxy.request({
    method = 'POST',
    url = url,
    headers = headers,
    body = body,
    timeout = timeout,
  }, function(resp)
    if resp.error then
      if on_error then on_error(resp.error) end
      return
    end
    if resp.cancelled then
      if on_error then on_error('cancelled') end
      return
    end
    on_response({
      status = resp.status,
      headers = resp.headers or {},
      body = resp.body,
    })
  end)
end

--- Make an HTTP GET request (non-blocking)
--- @param opts table Request options (same as post, but body ignored)
function M.get(opts)
  local url = opts.url
  local headers = opts.headers or {}
  local timeout = (opts.timeout or M.DEFAULT_TIMEOUT) * 1000
  local on_response = opts.on_response
  local on_error = opts.on_error

  if not url then
    if on_error then on_error('missing url') end
    return
  end
  if not on_response then
    if on_error then on_error('missing on_response callback') end
    return
  end

  proxy.request({
    method = 'GET',
    url = url,
    headers = headers,
    timeout = timeout,
  }, function(resp)
    if resp.error then
      if on_error then on_error(resp.error) end
      return
    end
    if resp.cancelled then
      if on_error then on_error('cancelled') end
      return
    end
    on_response({
      status = resp.status,
      headers = resp.headers or {},
      body = resp.body,
    })
  end)
end

--- Check if there are pending HTTP requests
--- @return boolean
function M.has_pending()
  return proxy.has_pending()
end

return M
