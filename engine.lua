--- Completion engine orchestration
--- Wires autocmds → debounce → context → prompt → http → callback
--- @module complere.engine

local debounce = require("complere.debounce")
local context = require("complere.context")
local prompt = require("complere.prompt")
local http = require("complere.http")
local config = require("complere.config")
local logger = require("complere.logger")
local renderer = require("complere.renderer")

local M = {}

M._autocmd_id = nil
M._request_gen = 0

--- Check if completion should run in this buffer
--- @param bufnr number Buffer number
--- @return boolean
local function should_complete(bufnr)
  -- Block non-normal buffers (terminal, nofile, quickfix, prompt, help, etc.)
  local buftype = vim.bo[bufnr].buftype
  if buftype ~= "" then
    return false
  end

  -- Block command-line window
  if vim.fn.getcmdwintype() ~= "" then
    return false
  end

  -- Check filetype blocklist
  local cfg = config.get()
  if cfg and cfg.disabled_filetypes then
    local ft = vim.bo[bufnr].filetype
    if cfg.disabled_filetypes[ft] then
      return false
    end
  end

  return true
end

--- Parse completion text from OpenAI response body
--- @param body string Raw response body
--- @return string? text Completion text
--- @return string? error Error message if parsing failed
function M._parse_completion(body)
  local ok, data = pcall(vim.fn.json_decode, body)
  if not ok or not data.choices or #data.choices == 0 then
    return nil, "invalid response"
  end
  local choice = data.choices[1]
  local text = choice.message and choice.message.content
  if not text then
    return nil, "no content in response"
  end
  return text
end

--- Strip suffix from completion that matches text after cursor
--- @param completion string Completion text
--- @param after string Text after cursor
--- @return string Completion with duplicate suffix removed
local function strip_duplicate_suffix(completion, after)
  if not after or after == "" then
    return completion
  end
  -- Find longest suffix of completion that is prefix of after
  local max_overlap = math.min(#completion, #after)
  for len = max_overlap, 1, -1 do
    local comp_suffix = completion:sub(-len)
    local after_prefix = after:sub(1, len)
    if comp_suffix == after_prefix then
      return completion:sub(1, -len - 1)
    end
  end
  return completion
end

--- Strip all leading whitespace from first line of completion
--- Neovim's autoindent handles indentation; we just need the content
--- @param completion string Completion text
--- @return string Completion with leading whitespace removed from first line
local function strip_leading_whitespace(completion)
  return completion:gsub("^[ \t]+", "")
end

--- Handle successful completion
--- @param text string Completion text
--- @param after string Text after cursor (for suffix dedup)
function M.on_completion(text, after)
  -- Strip control characters except newlines
  local cleaned = text:gsub("[%z\1-\9\11-\31]", "")
  -- Strip markdown code fences
  cleaned = cleaned:gsub("^```%w*\n?", ""):gsub("\n?```$", "")
  cleaned = cleaned:gsub("^`", ""):gsub("`$", "")
  cleaned = cleaned:gsub("^`", ""):gsub("`$", "")
  -- Collapse 2+ consecutive newlines into single newline
  cleaned = cleaned:gsub("\n\n+", "\n")
  -- Trim leading/trailing whitespace
  -- cleaned = vim.trim(cleaned)
  -- Remove duplicate suffix that matches text after cursor
  cleaned = strip_duplicate_suffix(cleaned, after)
  -- Trim trailing whitespace (after suffix dedup may expose more)
  cleaned = cleaned:gsub("%s+$", "")

  if cleaned ~= "" then
    renderer.show(cleaned)
  end
end

--- Invalidate pending requests (stale responses will be ignored)
function M.invalidate()
  M._request_gen = M._request_gen + 1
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

  -- Clear stale ghost text before new request
  renderer.clear()

  local bufnr = vim.api.nvim_get_current_buf()
  local ctx = context.extract(bufnr, cfg)

  -- Check min_chars threshold
  if cfg.min_chars > 0 and #ctx.current_line_before < cfg.min_chars then
    return
  end

  local messages = prompt.build(ctx, cfg)
  local body = prompt.build_body(messages, cfg)

  -- Capture text after cursor for suffix deduplication
  local after_cursor = ctx.current_line_after
  if #ctx.lines_after > 0 then
    after_cursor = after_cursor .. "\n" .. table.concat(ctx.lines_after, "\n")
  end

  logger.log_request(body)

  M._request_gen = M._request_gen + 1
  local gen = M._request_gen

  renderer.show_spinner()

  http.post({
    url = cfg.endpoint,
    headers = {
      ["Content-Type"] = "application/json",
      ["Authorization"] = "Bearer " .. cfg.api_key,
    },
    body = body,
    on_response = function(resp)
      renderer.hide_spinner()
      logger.log_response(resp.status, resp.body)
      if gen ~= M._request_gen then
        return
      end
      if resp.status ~= 200 then
        vim.notify("[complere] API error: " .. resp.status, vim.log.levels.WARN)
        return
      end
      local text, err = M._parse_completion(resp.body)
      if not text then
        vim.notify("[complere] Parse error: " .. err, vim.log.levels.WARN)
        return
      end
      M.on_completion(text, after_cursor)
    end,
    on_error = function(err)
      renderer.hide_spinner()
      logger.log_error(err)
      if gen ~= M._request_gen then
        return
      end
      vim.notify("[complere] Request error: " .. err, vim.log.levels.WARN)
    end,
  })
end

--- Attach autocmd for insert mode text changes
function M.attach()
  if M._autocmd_id then
    return
  end
  M._autocmd_id = vim.api.nvim_create_autocmd("TextChangedI", {
    callback = function()
      -- Skip during accept (accept triggers its own completion)
      if renderer.is_accepting() then
        return
      end
      local cfg = config.get()
      if not cfg then
        return
      end
      local bufnr = vim.api.nvim_get_current_buf()
      if not should_complete(bufnr) then
        return
      end
      debounce.schedule(M.trigger, cfg.debounce_ms, M.invalidate)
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
