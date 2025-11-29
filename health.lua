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

  local complere = require('complere')
  if complere.enabled then
    vim.health.ok('plugin enabled')
  else
    vim.health.info('plugin disabled')
  end

  local renderer = require('complere.renderer')
  if renderer.has_pending() then
    vim.health.info('ghost text pending')
  else
    vim.health.info('no ghost text pending')
  end
end

return M
