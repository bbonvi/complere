# Project Knowledge

## Key Decisions

### HTTP via persistent Go daemon
Uses separate Go daemon (`complere-proxy`) with Unix socket IPC. Daemon maintains HTTP/2 keep-alive connections, eliminating per-request TLS handshake overhead. ~65% faster than per-request approaches.

### Auto-spawn with idle timeout
Daemon spawned on first request if not running. Auto-shuts down after 60s of no connections. PID file at `~/.local/state/complere/complere-proxy.pid` for stale process detection.

### Request cancellation
Lua client tracks pending requests by ID. Sends `cancel` message to daemon when request becomes stale (new keystroke invalidates old completion). Daemon propagates cancellation to in-flight HTTP via context.

### Request generation counter
Each trigger increments `_request_gen`. Response callbacks check if their gen matches current. Stale responses (from old requests) are silently ignored.

### Ghost text via extmarks
First line: `virt_text` with `virt_text_pos = 'inline'`. Additional lines: `virt_lines`. Text after cursor overlaid with spaces to hide it during preview.

### Auto-indent via normal! ==
Multiline accept strips model's whitespace, inserts raw lines, then runs `silent! {lnum}normal! ==` per line. Atomic operation, no feedkeys race conditions.

### Accept grace period
100ms window after accept where dismiss events are ignored. Prevents spurious dismissal during multiline insertion when cursor moves/mode changes.

## Daemon IPC Protocol

### Wire format
4-byte big-endian length prefix + JSON payload. Messages fit one of:
- `request`: `{ type, id, method, url, headers, body }`
- `cancel`: `{ type: "cancel", id }`
- `ping`/`pong`: health check
- `shutdown`: graceful daemon termination

### Connection lifecycle
Lua client uses `uv.new_pipe()` to connect to Unix socket. Single persistent connection per Neovim instance. Auto-reconnects with exponential backoff (max 30s) on disconnect.

### Paths
- Socket: `~/.local/state/complere/complere-proxy.sock`
- PID: `~/.local/state/complere/complere-proxy.pid`
- Log: `~/.local/state/complere/complere-proxy.log`
- Binary: `~/.local/bin/complere-proxy`

### Daemon metrics
Send SIGUSR1 to daemon for stats: requests total/active/canceled, connection reuse ratio. Useful for diagnosing keep-alive effectiveness.

## Gotchas

### Buffer filtering
Completions only trigger when `vim.bo.buftype == ''`. Terminal, quickfix, help, telescope, and command-line windows are auto-blocked.

### Dismiss on any movement
`InsertCharPre`, `InsertLeave`, `CursorMovedI` all clear ghost text and invalidate pending requests. Prevents stale completions from appearing.

### Debounce cancel callback
When debounce cancels a pending timer (new keystroke), it calls `engine.invalidate()`. This ensures any in-flight request from the old timer is marked stale.

### Log file location
Plugin logs: `/tmp/complere_{timestamp}.log` (per Neovim session). Daemon logs: `~/.local/state/complere/complere-proxy.log`. Opened with `:ComplereLogs`.

### Dependency: Go 1.21+
Required to build daemon binary. Run `./scripts/build-daemon.sh` to compile.
