--- Prompt construction for OpenAI chat/completions API
--- Uses mustache-style template engine for prompt structure
--- @module complere.prompt

local template = require("complere.template")

local M = {}

--[[
Template Variables Reference:

Path variables:
  {{cwd}}           - Current working directory
  {{filepath}}      - Full absolute file path
  {{filepath_rel}}  - File path relative to cwd
  {{filename}}      - File name only (e.g., "init.lua")
  {{filetype}}      - Vim filetype (e.g., "lua", "python")
  {{file_ext}}      - File extension without dot (e.g., "lua")
  {{file_dir}}      - Directory containing the file

Position variables:
  {{row}}           - Current line number (1-indexed)
  {{col}}           - Current column (0-indexed)
  {{line_count}}    - Total lines in buffer

Content variables:
  {{full_buffer}}   - Complete file with <|REPLACE_ME|> marker inline at cursor
  {{full_buffer_linemarker}} - Complete file with <|REPLACE_ME|> on its own line
  {{assistant_prefill}} - Lines before cursor for assistant message prefill
  {{continuation}}  - Last 5 lines before cursor with marker
  {{continuation_after}} - Next 5 lines after cursor with marker
  {{current_line}}  - Full current line content
  {{current_line_before}} - Text before cursor on current line
  {{current_line_after}}  - Text after cursor on current line

Boolean variables (for {{#if}}/{{#unless}}):
  {{has_before}}    - True if there's content before cursor
  {{has_after}}     - True if there's content after cursor
  {{is_empty_line}} - True if current line is empty
  {{is_line_start}} - True if cursor is at line beginning
  {{is_line_end}}   - True if cursor is at line end
]]

-- --- Default prompt template
-- local DEFAULT_TEMPLATE = [[
-- <system>Replace <|REPLACE_ME|> line with useful code snippet. Do not output backticks. Output only raw replacement only. Output one narrow atomic snippet. Do not start with line breaks if not necessary.</system>
-- <user>File: "{{filename}}"
-- Code:
-- {{full_buffer}}</user>
-- ]]

-- local DEFAULT_TEMPLATE = [[
-- <system>Replace <|REPLACE_ME|> line with useful code snippet. Do not output backticks. Output only raw replacement. If required to finish a snippet, then output only that. Do not start with line breaks if not necessary. If its a comment, then finish a comment. Never output your though process process.
-- Your output must always start with this prefix (excluding backticks): `{{assistant_prefill}}`
--
-- File: "{{filename}}"
-- Code:
-- {{full_buffer_linemarker}}</system>
-- </assistant>]]
--
local DEFAULT_TEMPLATE = [[
<system>Insert text after <|REPLACE_ME|> line with useful code snippet, while respecting user provided input. Do not output backticks. Output only raw replacement. If required to finish a snippet, then output only that. If whitespace is required then include it. If its a comment, then finish it. Never output your though process.

File: "{{filename}}"
Code:
{{full_buffer}}</system>
</assistant>]]

--- Compute all template variables from context
--- @param ctx table Context from context.extract()
--- @param config table Plugin config
--- @return table vars Variable name to value mapping
local function compute_vars(ctx, config)
  local bufnr = vim.api.nvim_get_current_buf()

  -- Build full buffer with inline cursor marker
  local before = table.concat(ctx.lines_before, "\n")
  if #before > 0 then
    before = before .. "\n"
  end
  before = before .. ctx.current_line_before

  local after = ctx.current_line_after
  if #ctx.lines_after > 0 then
    after = after .. "\n" .. table.concat(ctx.lines_after, "\n")
  end

  local full_buffer = before .. "<|REPLACE_ME|>" .. after

  -- Build assistant prefill (N lines before cursor including partial current line)
  -- These lines will be removed from system message to avoid duplication
  local prefill_line_count = config.prefill_lines or 3
  local prefill_lines = {}

  -- prefill_start: index into lines_before where prefill begins
  -- We want (prefill_line_count - 1) complete lines + current line before cursor
  local prefill_start = math.max(1, #ctx.lines_before - prefill_line_count + 2)
  for i = prefill_start, #ctx.lines_before do
    table.insert(prefill_lines, ctx.lines_before[i])
  end
  table.insert(prefill_lines, ctx.current_line_before)

  local assistant_prefill = table.concat(prefill_lines, "\n")

  -- Build full buffer with line-level marker, excluding prefilled lines
  -- Only include lines_before up to (but not including) prefill_start
  local lines_before_for_system = {}
  for i = 1, prefill_start - 1 do
    table.insert(lines_before_for_system, ctx.lines_before[i])
  end

  local lines_before_str = table.concat(lines_before_for_system, "\n")
  if #lines_before_str > 0 then
    lines_before_str = lines_before_str .. "\n"
  end

  local lines_after_str = ""
  if #ctx.lines_after > 0 then
    lines_after_str = "\n" .. table.concat(ctx.lines_after, "\n")
  end

  -- Include text after cursor on current line for context
  local current_after = ctx.current_line_after
  if #current_after > 0 then
    current_after = "\n" .. current_after
  end

  local full_buffer_linemarker = lines_before_str .. "<|REPLACE_ME|>" .. current_after .. lines_after_str

  -- Build continuation (last 5 lines before cursor)
  local recent_lines = {}
  local lines_before_count = #ctx.lines_before
  local start_idx = math.max(1, lines_before_count - 4)
  for i = start_idx, lines_before_count do
    table.insert(recent_lines, ctx.lines_before[i])
  end
  table.insert(recent_lines, ctx.current_line_before)
  local continuation = table.concat(recent_lines, "\n")

  -- Build continuation_after (next 5 lines after cursor)
  local upcoming_lines = { ctx.current_line_after }
  local lines_after_count = #ctx.lines_after
  local end_idx = math.min(5, lines_after_count)
  for i = 1, end_idx do
    table.insert(upcoming_lines, ctx.lines_after[i])
  end
  local continuation_after = table.concat(upcoming_lines, "\n")

  -- Current line
  local current_line = ctx.current_line_before .. ctx.current_line_after

  return {
    -- Path variables (B.1)
    cwd = vim.fn.getcwd(),
    filepath = vim.fn.expand("%:p"),
    filepath_rel = vim.fn.expand("%:~:."),
    filename = ctx.filename ~= "" and ctx.filename or "untitled",
    filetype = ctx.filetype ~= "" and ctx.filetype or "text",
    file_ext = vim.fn.expand("%:e"),
    file_dir = vim.fn.expand("%:p:h"),

    -- Position variables (B.2)
    row = ctx.row,
    col = ctx.col,
    line_count = vim.api.nvim_buf_line_count(bufnr),

    -- Content variables (B.3)
    full_buffer = full_buffer,
    full_buffer_linemarker = full_buffer_linemarker,
    assistant_prefill = assistant_prefill,
    continuation = continuation,
    continuation_after = continuation_after,
    current_line = current_line,
    current_line_before = ctx.current_line_before,
    current_line_after = ctx.current_line_after,

    -- Boolean variables (B.4)
    has_before = #ctx.lines_before > 0 or #ctx.current_line_before > 0,
    has_after = #ctx.lines_after > 0 or #ctx.current_line_after > 0,
    is_empty_line = #current_line == 0,
    is_line_start = ctx.col == 0,
    is_line_end = #ctx.current_line_after == 0,
  }
end

--- Build OpenAI messages array from context
--- Supports role tags (<system>, <user>, <assistant>) in templates
--- Falls back to system+assistant format if no tags present
--- @param context table Context from context.extract()
--- @param config table Plugin config
--- @return table messages Array of {role, content} messages
function M.build(context, config)
  local vars = compute_vars(context, config)
  local prompt_template = config.prompt or DEFAULT_TEMPLATE
  local rendered = template.render(prompt_template, vars)

  local messages = template.parse_messages(rendered)
  if messages then
    return messages
  end

  return {
    { role = "system", content = rendered },
    { role = "assistant", content = vars.assistant_prefill },
  }
end

--- Build request body JSON for OpenAI API
--- @param messages table Messages from build()
--- @param config table Plugin config
--- @return string JSON request body
function M.build_body(messages, config)
  return vim.fn.json_encode({
    model = config.model,
    messages = messages,
    max_tokens = config.max_tokens,
    reasoning = {
      enabled = false,
      -- effort = "high",
    },
  })
end

return M
