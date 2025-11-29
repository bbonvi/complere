# Complere

LLM-powered inline autocompletion plugin for Neovim. Focuses on ultra-low-latency by using a raw libuv HTTP client instead of standard approaches.

## Why

Existing AI completion plugins are slow. The bottleneck is often the HTTP client layer. Complere uses luasec+luasocket in libuv's thread pool with TCP_NODELAY to minimize latency.

## Status

**Phase 1 complete**: HTTP client validated at **35.4% faster** than plenary.curl (median, n=50). Further optimizations possible.

## Dependencies

- `lua51-sec` (Arch: `sudo pacman -S lua51-sec`)

## Usage

```lua
local http = require('complere.http')

http.get({
  url = 'https://api.example.com/endpoint',
  timeout = 10,
  on_response = function(resp)
    print(resp.status, resp.body)
  end,
  on_error = function(err)
    print('Error:', err)
  end,
})

http.post({
  url = 'https://api.example.com/endpoint',
  headers = { ['Content-Type'] = 'application/json' },
  body = '{"key": "value"}',
  on_response = function(resp) end,
  on_error = function(err) end,
})
```
