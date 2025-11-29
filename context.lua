--- Buffer context extraction for LLM prompting
--- @module complere.context

local M = {}

--- Extract buffer context around cursor
--- @param bufnr number Buffer number
--- @param config table Config with context_lines_before, context_lines_after
--- @return table context Structured context table
function M.extract(bufnr, config)
  local cursor = vim.api.nvim_win_get_cursor(0)
  local row, col = cursor[1], cursor[2] -- 1-indexed row, 0-indexed col
  local total_lines = vim.api.nvim_buf_line_count(bufnr)

  -- Handle empty buffer
  if total_lines == 0 then
    return {
      lines_before = {},
      current_line_before = '',
      current_line_after = '',
      lines_after = {},
      filetype = vim.bo[bufnr].filetype,
      filename = vim.fn.expand('%:t'),
      row = row,
      col = col,
    }
  end

  local start_line = math.max(1, row - config.context_lines_before)
  local end_line = math.min(total_lines, row + config.context_lines_after)

  local lines = vim.api.nvim_buf_get_lines(bufnr, start_line - 1, end_line, false)

  -- Current line split at cursor
  local current_line = vim.api.nvim_get_current_line()
  local before_cursor = current_line:sub(1, col)
  local after_cursor = current_line:sub(col + 1)

  -- Calculate indices within lines array
  local current_idx = row - start_line + 1

  -- Lines before current (all lines from start to before current)
  local lines_before = {}
  for i = 1, current_idx - 1 do
    lines_before[#lines_before + 1] = lines[i]
  end

  -- Lines after current
  local lines_after = {}
  for i = current_idx + 1, #lines do
    lines_after[#lines_after + 1] = lines[i]
  end

  return {
    lines_before = lines_before,
    current_line_before = before_cursor,
    current_line_after = after_cursor,
    lines_after = lines_after,
    filetype = vim.bo[bufnr].filetype,
    filename = vim.fn.expand('%:t'),
    row = row,
    col = col,
  }
end

return M
