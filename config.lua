local M = {}

M.defaults = {
  endpoint = "https://openrouter.ai/api/v1/chat/completions",
  api_key = nil,
  debounce_ms = 1000,
  keymaps = {
    accept = "<C-l>",
    dismiss = "<C-]>",
    toggle = "<C-\\>",
  },
  min_chars = 0,
  context_lines_before = 20,
  context_lines_after = 20,
  -- model = "google/gemini-2.5-flash-lite-preview-09-2025",
  -- model = "google/gemini-2.5-flash:latency",
  model = "anthropic/claude-haiku-4.5:latency",
  -- model = "deepseek/deepseek-v3.2:latency",
  max_tokens = 1000,
  debug = false,
  disabled_filetypes = {},
  prefill_lines = 1,
}

M._current = nil

local function deep_merge(base, override)
  local result = {}
  for k, v in pairs(base) do
    if type(v) == "table" and type(override[k]) == "table" then
      result[k] = deep_merge(v, override[k])
    elseif override[k] ~= nil then
      result[k] = override[k]
    else
      result[k] = v
    end
  end
  for k, v in pairs(override) do
    if result[k] == nil then
      result[k] = v
    end
  end
  return result
end

function M.validate(opts)
  opts = opts or {}

  if opts.endpoint ~= nil and type(opts.endpoint) ~= "string" then
    return { ok = false, error = "endpoint must be a string" }
  end

  if opts.api_key ~= nil and type(opts.api_key) ~= "string" then
    return { ok = false, error = "api_key must be a string" }
  end

  if opts.debounce_ms ~= nil and type(opts.debounce_ms) ~= "number" then
    return { ok = false, error = "debounce_ms must be a number" }
  end

  if opts.debounce_ms ~= nil and opts.debounce_ms < 0 then
    return { ok = false, error = "debounce_ms must be >= 0" }
  end

  if opts.keymaps ~= nil and type(opts.keymaps) ~= "table" then
    return { ok = false, error = "keymaps must be a table" }
  end

  if opts.min_chars ~= nil then
    if type(opts.min_chars) ~= "number" then
      return { ok = false, error = "min_chars must be a number" }
    end
    if opts.min_chars < 0 then
      return { ok = false, error = "min_chars must be >= 0" }
    end
  end

  if opts.context_lines_before ~= nil then
    if type(opts.context_lines_before) ~= "number" then
      return { ok = false, error = "context_lines_before must be a number" }
    end
    if opts.context_lines_before < 0 then
      return { ok = false, error = "context_lines_before must be >= 0" }
    end
  end

  if opts.context_lines_after ~= nil then
    if type(opts.context_lines_after) ~= "number" then
      return { ok = false, error = "context_lines_after must be a number" }
    end
    if opts.context_lines_after < 0 then
      return { ok = false, error = "context_lines_after must be >= 0" }
    end
  end

  if opts.model ~= nil and type(opts.model) ~= "string" then
    return { ok = false, error = "model must be a string" }
  end

  if opts.max_tokens ~= nil then
    if type(opts.max_tokens) ~= "number" then
      return { ok = false, error = "max_tokens must be a number" }
    end
    if opts.max_tokens < 1 then
      return { ok = false, error = "max_tokens must be >= 1" }
    end
  end

  if opts.disabled_filetypes ~= nil and type(opts.disabled_filetypes) ~= "table" then
    return { ok = false, error = "disabled_filetypes must be a table" }
  end

  if opts.prefill_lines ~= nil then
    if type(opts.prefill_lines) ~= "number" then
      return { ok = false, error = "prefill_lines must be a number" }
    end
    if opts.prefill_lines < 1 then
      return { ok = false, error = "prefill_lines must be >= 1" }
    end
  end

  local merged = deep_merge(M.defaults, opts)
  return { ok = true, config = merged }
end

function M._set(config)
  M._current = config
end

function M.get()
  return M._current
end

return M
