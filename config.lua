local M = {}

M.defaults = {
  endpoint = 'https://openrouter.ai/api/v1/chat/completions',
  api_key = nil,
  debounce_ms = 1000,
  keymaps = {
    accept = '<Tab>',
    dismiss = '<C-]>',
  },
}

M._current = nil

local function deep_merge(base, override)
  local result = {}
  for k, v in pairs(base) do
    if type(v) == 'table' and type(override[k]) == 'table' then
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

  if opts.endpoint ~= nil and type(opts.endpoint) ~= 'string' then
    return { ok = false, error = 'endpoint must be a string' }
  end

  if opts.api_key ~= nil and type(opts.api_key) ~= 'string' then
    return { ok = false, error = 'api_key must be a string' }
  end

  if opts.debounce_ms ~= nil and type(opts.debounce_ms) ~= 'number' then
    return { ok = false, error = 'debounce_ms must be a number' }
  end

  if opts.debounce_ms ~= nil and opts.debounce_ms < 0 then
    return { ok = false, error = 'debounce_ms must be >= 0' }
  end

  if opts.keymaps ~= nil and type(opts.keymaps) ~= 'table' then
    return { ok = false, error = 'keymaps must be a table' }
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
