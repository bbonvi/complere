--- Ghost text rendering via extmarks
--- @module complere.renderer

local M = {}

M._state = {
  ns_id = nil,
  mark_id = nil,
  bufnr = nil,
  text = nil,
  augroup = nil,
  keymaps = {},
  accept_until = 0, -- skip dismiss until this timestamp (vim.loop.now())
  accepting = false, -- true during accept to suppress TextChangedI
  -- Spinner state
  spinner_timer = nil,
  spinner_frame = 1,
  spinner_bufnr = nil,
  spinner_row = nil,
  spinner_col = nil,
}

-- Braille spinner frames
local SPINNER_FRAMES = { '⠋', '⠙', '⠹', '⠸', '⠼', '⠴', '⠦', '⠧', '⠇', '⠏' }

--- Initialize namespace (called once)
function M._init_namespace()
  if not M._state.ns_id then
    M._state.ns_id = vim.api.nvim_create_namespace('complere_ghost')
  end
  return M._state.ns_id
end

--- Setup highlight group for ghost text
function M._setup_highlight()
  vim.api.nvim_set_hl(0, 'ComplereGhost', {
    fg = '#6c7086',
    italic = true,
    default = true,
  })
  vim.api.nvim_set_hl(0, 'ComplereSpinner', {
    fg = '#89b4fa',
    default = true,
  })
end

--- Show ghost text at cursor position
--- @param text string Completion text to display (may be multiline)
function M.show(text)
  if not text or text == '' then
    return
  end

  M._init_namespace()
  M.clear()

  local bufnr = vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end

  local cfg = require('complere.config').get()
  local insert_mode = cfg and cfg.insert_mode or 'replace'

  local cursor = vim.api.nvim_win_get_cursor(0)
  local row = cursor[1] - 1
  local col = cursor[2]
  local line = vim.api.nvim_get_current_line()
  local line_len = #line

  -- Trim trailing whitespace for display only (raw text stored for accept)
  local display_text = text:gsub('%s+$', '')
  if display_text == '' then
    return
  end

  -- Split text into lines
  local lines = vim.split(display_text, '\n', { plain = true })
  local first_line = lines[1] or ''

  -- Build virt_lines for lines 2+ (if any)
  local virt_lines = {}
  for i = 2, #lines do
    table.insert(virt_lines, { { lines[i], 'ComplereGhost' } })
  end

  if insert_mode == 'continue' then
    -- Continue mode: insert after cursor
    local opts = {
      virt_text = { { first_line, 'ComplereGhost' } },
      virt_text_pos = 'inline',
    }
    if #virt_lines > 0 then
      opts.virt_lines = virt_lines
    end

    M._state.mark_id = vim.api.nvim_buf_set_extmark(bufnr, M._state.ns_id, row, col, opts)

    -- Overlay text after cursor with spaces to hide it
    if col < line_len then
      local after_cursor = line:sub(col + 1)
      local padding = string.rep(' ', #after_cursor)
      vim.api.nvim_buf_set_extmark(bufnr, M._state.ns_id, row, col, {
        end_col = line_len,
        virt_text = { { padding, 'Normal' } },
        virt_text_pos = 'overlay',
      })
    end
  else
    -- Replace mode: replace entire current line
    local opts = {
      virt_text = { { first_line, 'ComplereGhost' } },
      virt_text_pos = 'overlay',
    }
    if #virt_lines > 0 then
      opts.virt_lines = virt_lines
    end

    M._state.mark_id = vim.api.nvim_buf_set_extmark(bufnr, M._state.ns_id, row, 0, opts)

    -- Overlay rest of line with spaces to hide it
    if line_len > #first_line then
      local padding = string.rep(' ', line_len - #first_line)
      vim.api.nvim_buf_set_extmark(bufnr, M._state.ns_id, row, #first_line, {
        end_col = line_len,
        virt_text = { { padding, 'Normal' } },
        virt_text_pos = 'overlay',
      })
    end
  end

  M._state.bufnr = bufnr
  M._state.text = text
end

--- Clear ghost text and reset state
function M.clear()
  M.hide_spinner()
  local bufnr = M._state.bufnr
  local ns_id = M._state.ns_id

  M._state.mark_id = nil
  M._state.bufnr = nil
  M._state.text = nil

  if bufnr and ns_id and vim.api.nvim_buf_is_valid(bufnr) then
    vim.api.nvim_buf_clear_namespace(bufnr, ns_id, 0, -1)
  end
end

--- Render current spinner frame at saved position
local function render_spinner_frame()
  local state = M._state
  if not state.spinner_bufnr or not vim.api.nvim_buf_is_valid(state.spinner_bufnr) then
    return
  end

  local ns_id = M._init_namespace()
  -- Clear previous spinner extmark
  vim.api.nvim_buf_clear_namespace(state.spinner_bufnr, ns_id, 0, -1)

  local frame = SPINNER_FRAMES[state.spinner_frame]
  vim.api.nvim_buf_set_extmark(state.spinner_bufnr, ns_id, state.spinner_row, state.spinner_col, {
    virt_text = { { ' ' .. frame, 'ComplereSpinner' } },
    virt_text_pos = 'inline',
  })
end

--- Show loading spinner at cursor position
function M.show_spinner()
  M._init_namespace()
  M.hide_spinner()

  local bufnr = vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end

  local cursor = vim.api.nvim_win_get_cursor(0)
  M._state.spinner_bufnr = bufnr
  M._state.spinner_row = cursor[1] - 1
  M._state.spinner_col = cursor[2]
  M._state.spinner_frame = 1

  render_spinner_frame()

  -- Animate at ~10fps
  M._state.spinner_timer = vim.loop.new_timer()
  M._state.spinner_timer:start(0, 80, vim.schedule_wrap(function()
    if not M._state.spinner_timer then
      return
    end
    M._state.spinner_frame = (M._state.spinner_frame % #SPINNER_FRAMES) + 1
    render_spinner_frame()
  end))
end

--- Hide loading spinner
function M.hide_spinner()
  if M._state.spinner_timer then
    M._state.spinner_timer:stop()
    M._state.spinner_timer:close()
    M._state.spinner_timer = nil
  end

  if M._state.spinner_bufnr and vim.api.nvim_buf_is_valid(M._state.spinner_bufnr) then
    local ns_id = M._init_namespace()
    vim.api.nvim_buf_clear_namespace(M._state.spinner_bufnr, ns_id, 0, -1)
  end

  M._state.spinner_bufnr = nil
  M._state.spinner_row = nil
  M._state.spinner_col = nil
  M._state.spinner_frame = 1
end

--- Accept ghost text and insert into buffer
--- @return boolean accepted True if text was inserted
function M.accept()
  if not M._state.text then
    return false
  end
  local text = M._state.text
  M.clear()
  -- Skip dismiss for 100ms after accept (cursor moves, mode changes during multiline)
  M._state.accept_until = vim.loop.now() + 100
  -- Suppress TextChangedI during buffer modifications
  M._state.accepting = true

  local cfg = require('complere.config').get()
  local insert_mode = cfg and cfg.insert_mode or 'replace'

  local cursor = vim.api.nvim_win_get_cursor(0)
  local row = cursor[1]
  local col = cursor[2]

  -- Split completion into lines
  local raw_lines = vim.split(text, '\n', { plain = true })

  if insert_mode == 'continue' then
    -- Continue mode: insert after cursor
    local line = vim.api.nvim_get_current_line()
    local before = line:sub(1, col)
    local after = line:sub(col + 1)

    if #raw_lines == 1 then
      -- Single line: insert between before and after
      vim.api.nvim_set_current_line(before .. raw_lines[1] .. after)
      vim.api.nvim_win_set_cursor(0, { row, col + #raw_lines[1] })
    else
      -- Multiline: first line completes current, last line gets 'after', middle lines as-is
      local new_lines = { before .. raw_lines[1] }
      for i = 2, #raw_lines - 1 do
        new_lines[i] = raw_lines[i]
      end
      new_lines[#raw_lines] = raw_lines[#raw_lines] .. after

      vim.api.nvim_buf_set_lines(0, row - 1, row, false, new_lines)

      -- Auto-indent new lines (not first line, it keeps existing indent)
      local last_lnum = row + #new_lines - 1
      for lnum = row + 1, last_lnum do
        vim.cmd(string.format('silent! %dnormal! ==', lnum))
      end

      -- Move cursor to end of inserted text on last line (before 'after')
      local last_line = vim.api.nvim_buf_get_lines(0, last_lnum - 1, last_lnum, false)[1] or ''
      vim.api.nvim_win_set_cursor(0, { last_lnum, #last_line - #after })
    end
  else
    -- Replace mode: replace entire current line, strip AI indentation
    local lines = {}
    for i = 1, #raw_lines do
      lines[i] = raw_lines[i]:gsub('^%s+', '')
    end

    vim.api.nvim_buf_set_lines(0, row - 1, row, false, lines)

    -- Auto-indent all inserted lines using = operator (respects indentexpr)
    local last_lnum = row + #lines - 1
    for lnum = row, last_lnum do
      vim.cmd(string.format('silent! %dnormal! ==', lnum))
    end

    -- Move cursor to end of last inserted line
    local last_line = vim.api.nvim_buf_get_lines(0, last_lnum - 1, last_lnum, false)[1] or ''
    vim.api.nvim_win_set_cursor(0, { last_lnum, #last_line })
  end

  vim.schedule(function()
    M._state.accepting = false
  end)

  return true
end

--- Check if ghost text is pending
--- @return boolean has_pending
function M.has_pending()
  return M._state.text ~= nil
end

--- Check if a completion request is in-flight (spinner visible)
--- @return boolean is_loading
function M.is_loading()
  return M._state.spinner_timer ~= nil
end

--- Check if accept is in progress (suppresses TextChangedI)
--- @return boolean is_accepting
function M.is_accepting()
  return M._state.accepting
end

--- Clear ghost text and invalidate pending requests
local function dismiss()
  -- Skip dismiss during accept grace period
  if vim.loop.now() < M._state.accept_until then
    return
  end
  M.clear()
  require('complere.engine').invalidate()
  require('complere.debounce').cancel()
end

--- Setup autocmds for auto-dismiss
function M._setup_autocmds()
  if M._state.augroup then
    return
  end
  M._state.augroup = vim.api.nvim_create_augroup('complere_ghost', { clear = true })

  vim.api.nvim_create_autocmd('InsertCharPre', {
    group = M._state.augroup,
    callback = dismiss,
  })

  vim.api.nvim_create_autocmd('InsertLeave', {
    group = M._state.augroup,
    callback = dismiss,
  })

  vim.api.nvim_create_autocmd('CursorMovedI', {
    group = M._state.augroup,
    callback = dismiss,
  })
end

--- Teardown autocmds
function M._teardown_autocmds()
  if M._state.augroup then
    vim.api.nvim_del_augroup_by_id(M._state.augroup)
    M._state.augroup = nil
  end
end

--- Setup keybindings
--- @param cfg table Config with keymaps.accept and keymaps.dismiss
function M._setup_keymaps(cfg)
  local accept_key = cfg.keymaps and cfg.keymaps.accept or '<C-l>'
  local dismiss_key = cfg.keymaps and cfg.keymaps.dismiss or '<C-]>'

  vim.keymap.set('i', accept_key, function()
    if M.has_pending() then
      M.accept()
    elseif not M.is_loading() then
      require('complere.engine').trigger()
    end
  end, { desc = 'Accept or request Complere completion' })
  table.insert(M._state.keymaps, { mode = 'i', lhs = accept_key })

  vim.keymap.set('i', dismiss_key, function()
    M.clear()
  end, { desc = 'Dismiss Complere completion' })
  table.insert(M._state.keymaps, { mode = 'i', lhs = dismiss_key })
end

--- Teardown keymaps
function M._teardown_keymaps()
  for _, km in ipairs(M._state.keymaps) do
    pcall(vim.keymap.del, km.mode, km.lhs)
  end
  M._state.keymaps = {}
end

--- Full setup: highlight, autocmds, keymaps
--- @param cfg table Config
function M.setup(cfg)
  M._init_namespace()
  M._setup_highlight()
  M._setup_autocmds()
  M._setup_keymaps(cfg)
end

--- Full teardown: clear ghost text, remove autocmds and keymaps
function M.teardown()
  M.clear()
  M._teardown_autocmds()
  M._teardown_keymaps()
end

return M
