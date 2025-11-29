--- Completion engine orchestration
--- Wires autocmds → debounce → context → prompt → http → callback
--- @module complere.engine

local debounce = require('complere.debounce')
local context = require('complere.context')
local prompt = require('complere.prompt')
local http = require('complere.http')
local config = require('complere.config')

local M = {}

M._autocmd_id = nil

--- Parse completion text from OpenAI response body
--- @param body string Raw response body
--- @return string? text Completion text
--- @return string? error Error message if parsing failed
function M._parse_completion(body)
  local ok, data = pcall(vim.fn.json_decode, body)
  if not ok or not data.choices or #data.choices == 0 then
    return nil, 'invalid response'
  end
  local choice = data.choices[1]
  local text = choice.message and choice.message.content
  if not text then
    return nil, 'no content in response'
  end
  return text
end

--- Handle successful completion
--- Phase 4 will implement ghost text rendering
--- @param text string Completion text
function M.on_completion(text)
  -- Phase 4 will implement ghost text rendering
  -- For now, log for validation
  vim.notify('[complere] Completion: ' .. text:sub(1, 50), vim.log.levels.DEBUG)
end

--- Trigger completion request
--- Extracts context, builds prompt, sends HTTP request
function M.trigger()
  local cfg = config.get()
  if not cfg then
    return
  end

  -- Check API key
  if not cfg.api_key then
    return
  end

  local bufnr = vim.api.nvim_get_current_buf()
  local ctx = context.extract(bufnr, cfg)

  -- Check min_chars threshold
  if cfg.min_chars > 0 and #ctx.current_line_before < cfg.min_chars then
    return
  end

  local messages = prompt.build(ctx, cfg)
  local body = prompt.build_body(messages, cfg)

  http.post({
    url = cfg.endpoint,
    headers = {
      ['Content-Type'] = 'application/json',
      ['Authorization'] = 'Bearer ' .. cfg.api_key,
    },
    body = body,
    on_response = function(resp)
      if resp.status ~= 200 then
        vim.notify('[complere] API error: ' .. resp.status, vim.log.levels.WARN)
        return
      end
      local text, err = M._parse_completion(resp.body)
      if not text then
        vim.notify('[complere] Parse error: ' .. err, vim.log.levels.WARN)
        return
      end
      M.on_completion(text)
    end,
    on_error = function(err)
      vim.notify('[complere] Request error: ' .. err, vim.log.levels.WARN)
    end,
  })
end

--- Attach autocmd for insert mode text changes
function M.attach()
  if M._autocmd_id then
    return
  end
  M._autocmd_id = vim.api.nvim_create_autocmd('TextChangedI', {
    callback = function()
      local cfg = config.get()
      if not cfg then
        return
      end
      debounce.schedule(M.trigger, cfg.debounce_ms)
    end,
  })
end

--- Detach autocmd and cancel pending timers
function M.detach()
  if M._autocmd_id then
    vim.api.nvim_del_autocmd(M._autocmd_id)
    M._autocmd_id = nil
  end
  debounce.cancel()
end

return M
