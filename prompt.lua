--- Prompt construction for OpenAI chat/completions API
--- @module complere.prompt

local M = {}

--- Build OpenAI messages array from context
--- @param context table Context from context.extract()
--- @param config table Plugin config
--- @return table messages Array of {role, content} messages
function M.build(context, config)
  -- Full buffer content (before cursor + after cursor)
  local before = table.concat(context.lines_before, "\n")
  if #before > 0 then
    before = before .. "\n"
  end
  before = before .. context.current_line_before

  local after = context.current_line_after
  if #context.lines_after > 0 then
    after = after .. "\n" .. table.concat(context.lines_after, "\n")
  end

  local full_buffer
  if #after > 0 then
    full_buffer = before .. "<|cursor|>" .. after
  else
    full_buffer = before .. "<|cursor|>"
  end

  -- Last few lines before cursor for precise continuation point
  local recent_lines = {}
  local lines_before_count = #context.lines_before
  local start_idx = math.max(1, lines_before_count - 4) -- last 5 lines
  for i = start_idx, lines_before_count do
    table.insert(recent_lines, context.lines_before[i])
  end
  table.insert(recent_lines, context.current_line_before .. "<|cursor|>")
  local continuation_point = table.concat(recent_lines, "\n")

  local file_info = string.format(
    "File: %s (%s)",
    context.filename ~= "" and context.filename or "untitled",
    context.filetype ~= "" and context.filetype or "text"
  )

  local system = string.format(
    "You are a blazing fast code completion assistant for a text editor. You take input, and continue exactly from where <|cursor|> ends. Output ONLY raw code, no markdown. Output only after <|cursor|>. Take take into account context.\n\n%s\n\nFull file (<|cursor|> marks cursor):\n```\n%s\n```\n\nComplete exactly from here (take into considration whitespaces. Include new line at the beginning, but ONLY if necessry and is required in the context of a cursor. Output text only after <|cursor|>. Do not take the cursor marker literally, its just an indicator of where the cursor is currently positione. Output text only after <|cursor|>. Do not take the cursor marker literally, its just an indicator of where the cursor is currently positioned. If presented with empty function/implementation always try to solve it, do not blindly write comments and do not fill create noop implementation. Always solve a problem. Do not think inside comments. Make a oneliner if possibe, do not try to complete everything.:\n%s",
    file_info,
    full_buffer,
    continuation_point
  )

  return {
    { role = "system", content = system },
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
    temperature = 0.8,
    stop = { "\n\n", "```" },
    reasoning = {
      effort = "low",
    },
  })
end

return M
