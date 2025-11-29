# Complere

LLM-powered inline autocompletion plugin for Neovim. Focuses on ultra-low-latency by using a raw libuv HTTP client instead of standard approaches.

## Why

Existing AI completion plugins are slow. The bottleneck is often the HTTP client layer. Complere uses luasec+luasocket in libuv's thread pool with TCP_NODELAY to minimize latency.

## Status

- **Phase 1**: HTTP client — 35.4% faster than plenary.curl
- **Phase 2**: Plugin scaffolding — config, enable/disable, health check
- **Phase 3**: Completion engine — debounced triggering, context extraction, API requests

## Dependencies

- `lua51-sec` (Arch: `sudo pacman -S lua51-sec`)

## Usage

```lua
require('complere').setup({
  api_key = 'your-openrouter-key',  -- or set OPENROUTER_API_KEY env var
  model = 'google/gemini-2.5-flash-lite-preview-09-2025',
  debounce_ms = 1000,
})
```

Commands:
- `:ComplereEnable` — start completion engine
- `:ComplereDisable` — stop completion engine
- `:ComplereStatus` — show current state

## Config

```lua
{
  endpoint = 'https://openrouter.ai/api/v1/chat/completions',
  api_key = nil,                    -- required
  debounce_ms = 1000,               -- delay before triggering
  min_chars = 0,                    -- min chars before cursor to trigger
  context_lines_before = 50,        -- lines of context
  context_lines_after = 10,
  model = 'google/gemini-2.5-flash-lite-preview-09-2025',
  max_tokens = 128,
}
```
