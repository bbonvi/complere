local M = {}

function M.check()
  vim.health.start('complere')

  local ok, _ = pcall(require, 'ssl')
  if ok then
    vim.health.ok('luasec available')
  else
    vim.health.error('luasec not found', 'Install: sudo pacman -S lua51-sec')
  end

  local config = require('complere.config')
  local cfg = config.get()
  if cfg then
    vim.health.ok('setup() called')
    if cfg.api_key and cfg.api_key ~= '' then
      vim.health.ok('API key configured')
    else
      vim.health.warn('API key not set', 'Set OPENROUTER_API_KEY or pass api_key in setup()')
    end
  else
    vim.health.warn('setup() not called yet')
  end
end

return M
