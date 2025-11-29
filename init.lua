local M = {}

local config = require('complere.config')
local engine = require('complere.engine')

M.enabled = false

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
end

function M.enable()
  if M.enabled then
    return
  end
  M.enabled = true
  engine.attach()
  vim.notify('[complere] enabled', vim.log.levels.INFO)
end

function M.disable()
  if not M.enabled then
    return
  end
  M.enabled = false
  engine.detach()
  vim.notify('[complere] disabled', vim.log.levels.INFO)
end

return M
