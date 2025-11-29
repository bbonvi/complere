local M = {}

local config = require('complere.config')
local engine = require('complere.engine')
local renderer = require('complere.renderer')
local logger = require('complere.logger')

M.enabled = false
M._leave_autocmd = nil

function M._create_commands()
  vim.api.nvim_create_user_command('ComplereEnable', function()
    M.enable()
  end, {})

  vim.api.nvim_create_user_command('ComplereDisable', function()
    M.disable()
  end, {})

  vim.api.nvim_create_user_command('ComplereStatus', function()
    local status = M.enabled and 'enabled' or 'disabled'
    vim.notify('[complere] ' .. status, vim.log.levels.INFO)
  end, {})

  vim.api.nvim_create_user_command('ComplereLogs', function()
    logger.open_logs()
  end, {})
end

function M.setup(opts)
  opts = opts or {}

  if not opts.api_key then
    opts.api_key = vim.env.OPENROUTER_API_KEY
  end

  local result = config.validate(opts)
  if not result.ok then
    vim.notify('[complere] ' .. result.error, vim.log.levels.ERROR)
    return
  end

  config._set(result.config)
  M._create_commands()
  M.enable()
end

function M.enable()
  if M.enabled then
    return
  end
  M.enabled = true
  local cfg = config.get()
  renderer.setup(cfg)
  engine.attach()

  -- Force quit on Neovim exit if HTTP requests pending (avoids hang)
  if not M._leave_autocmd then
    M._leave_autocmd = vim.api.nvim_create_autocmd('VimLeavePre', {
      callback = function()
        M.disable()
        -- If HTTP requests still pending, force quit to avoid blocking
        local http = require('complere.http')
        if http.has_pending() then
          vim.cmd('cq')
        end
      end,
    })
  end

  vim.notify('[complere] enabled', vim.log.levels.INFO)
end

function M.disable()
  if not M.enabled then
    return
  end
  M.enabled = false
  renderer.teardown()
  engine.detach()
  vim.notify('[complere] disabled', vim.log.levels.INFO)
end

return M
