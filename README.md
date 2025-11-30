# Complere

LLM-powered inline autocompletion plugin for Neovim. Focuses on ultra-low-latency by using a raw libuv HTTP client instead of standard approaches.

## Why

Existing AI completion plugins are slow. The bottleneck is often the HTTP client layer. Complere uses luasec+luasocket in libuv's thread pool with TCP_NODELAY to minimize latency.

## Status

**Usable for daily driving.** Phases 1-4 complete.

- Ghost text completions with accept (`<C-l>`) / dismiss (`<C-]>`)
- Multiline support with auto-indentation
- Debounced triggering in insert mode
- 35% faster HTTP than plenary.curl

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
- `:ComplereLogs` — open debug log (requires `debug = true`)

## Config

```lua
{
  endpoint = 'https://openrouter.ai/api/v1/chat/completions',
  api_key = nil,                    -- required
  debounce_ms = 1000,               -- delay before triggering
  min_chars = 0,                    -- min chars before cursor to trigger
  context_lines_before = 50,        -- lines of context
  context_lines_after = 20,
  model = 'google/gemini-2.5-flash',
  max_tokens = 200,
  keymaps = {
    accept = '<C-l>',
    dismiss = '<C-]>',
  },
  debug = false,                    -- enable request/response logging
  disabled_filetypes = {},          -- filetypes to skip (e.g., {'markdown' = true})
}
```

Completions auto-disable in terminal buffers, command-line windows, and floating windows.

## Known Limitations

**Force quit on pending HTTP**: `uv.new_work` threads cannot be cancelled. If you quit Neovim while a request is in flight, the plugin calls `:cq` to force exit (non-zero exit code). Without this, Neovim hangs until the request times out. Tradeoff accepted for low-latency HTTP.
