local M = {}

function M.check()
  vim.health.start('complere')

  -- Check daemon binary
  local proxy = require('complere.http.proxy')
  if vim.fn.filereadable(proxy.BINARY_PATH) == 1 then
    vim.health.ok('daemon binary: ' .. proxy.BINARY_PATH)
  else
    vim.health.error('daemon binary not found', {
      'Expected: ' .. proxy.BINARY_PATH,
      'Build with: ./scripts/build-daemon.sh',
    })
  end

  -- Check daemon socket (indicates daemon running)
  if vim.fn.filereadable(proxy.SOCKET_PATH) == 1 then
    vim.health.ok('daemon socket: ' .. proxy.SOCKET_PATH)
  else
    vim.health.info('daemon not running (will auto-start on first request)')
  end

  -- Check daemon PID file
  if vim.fn.filereadable(proxy.PID_PATH) == 1 then
    local lines = vim.fn.readfile(proxy.PID_PATH)
    if #lines > 0 then
      local pid = lines[1]
      local result = vim.fn.system('kill -0 ' .. pid .. ' 2>/dev/null; echo $?')
      local exit_code = tonumber(vim.trim(result))
      if exit_code == 0 then
        vim.health.ok('daemon process running (PID: ' .. pid .. ')')
      else
        vim.health.warn('stale PID file', 'Daemon may have crashed; will clean up on next start')
      end
    end
  end

  -- Check proxy connection state
  local state = proxy.get_state()
  if state == 'connected' then
    vim.health.ok('proxy: connected')
  elseif state == 'connecting' then
    vim.health.info('proxy: connecting')
  else
    vim.health.info('proxy: disconnected')
  end

  -- Check config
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

  -- Check plugin state
  local complere = require('complere')
  if complere.enabled then
    vim.health.ok('plugin enabled')
  else
    vim.health.info('plugin disabled')
  end

  -- Check renderer state
  local renderer = require('complere.renderer')
  if renderer.has_pending() then
    vim.health.info('ghost text pending')
  else
    vim.health.info('no ghost text pending')
  end
end

return M
