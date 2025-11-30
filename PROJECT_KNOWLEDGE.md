# Project Knowledge

## Key Decisions

### HTTP via libuv thread pool
Uses `uv.new_work()` to run HTTP in background threads. Worker function is pure Lua (luasec+luasocket); cannot access `vim.*` APIs. All data must be serialized as strings. Trades complexity for non-blocking I/O without async callbacks.

### TCP_NODELAY
Enabled on all sockets. Disables Nagle's algorithm for lower latency at cost of more packets. ~35% faster than plenary.curl in benchmarks.

### Force quit on exit
`uv.new_work()` threads cannot be cancelled. If Neovim exits with pending HTTP, plugin calls `:cq` to force quit (non-zero exit). Without this, Neovim hangs until request times out.

### Request generation counter
Each trigger increments `_request_gen`. Response callbacks check if their gen matches current. Stale responses (from old requests) are silently ignored.

### Ghost text via extmarks
First line: `virt_text` with `virt_text_pos = 'inline'`. Additional lines: `virt_lines`. Text after cursor overlaid with spaces to hide it during preview.

### Auto-indent via normal! ==
Multiline accept strips model's whitespace, inserts raw lines, then runs `silent! {lnum}normal! ==` per line. Atomic operation, no feedkeys race conditions.

### Accept grace period
100ms window after accept where dismiss events are ignored. Prevents spurious dismissal during multiline insertion when cursor moves/mode changes.

## HTTP Thread Pool Internals

### Worker constraints
- Runs in `uv.new_work()` background thread
- Zero access to `vim.*`, Neovim APIs, or main loop
- Only `require()` works: luasec, luasocket, string, table
- Arguments and return values must be serializable strings

### Serialization format
Response serialized as: `status\0headers\0body`
- `\0` separator (null byte) won't appear in HTTP content
- Headers: newline-separated `key:value` pairs
- Main thread deserializes via `response.deserialize()`

### TLS configuration
```lua
ssl.wrap(sock, {
  mode = 'client',
  protocol = 'tlsv1_2',
  verify = 'none',  -- skip cert verification (simplicity)
  options = { 'all', 'no_sslv2', 'no_sslv3' },
})
wrapped:sni(host)  -- required for virtual hosts
```

### Chunked transfer handling
Worker decodes chunked transfer-encoding inline. Parses hex chunk sizes, concatenates data, handles trailing CRLF. Decoded body returned in serialized response.

### Timeout behavior
- `sock:settimeout(timeout_sec)` applies to all socket ops
- On timeout with partial data: return what we have
- On timeout with no data: return error

## Gotchas

### Buffer filtering
Completions only trigger when `vim.bo.buftype == ''`. Terminal, quickfix, help, telescope, and command-line windows are auto-blocked.

### Dismiss on any movement
`InsertCharPre`, `InsertLeave`, `CursorMovedI` all clear ghost text and invalidate pending requests. Prevents stale completions from appearing.

### Debounce cancel callback
When debounce cancels a pending timer (new keystroke), it calls `engine.invalidate()`. This ensures any in-flight request from the old timer is marked stale.

### Log file location
Debug logs written to `/tmp/complere_{timestamp}.log`. New file per Neovim session. Opened with `:ComplereLogs`.

### Dependency: lua51-sec
System package required (Arch: `sudo pacman -S lua51-sec`). Provides `require('ssl')` and `require('socket')` for TLS in worker thread.
