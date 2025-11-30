--- Prompt construction for OpenAI chat/completions API
--- @module complere.prompt

local M = {}

-- Developer configuration
local SECTION_SEP = "\n" -- separator between sections (e.g., "\n\n" or "\n---\n")

-- Section builders: each returns string[] for its portion of the prompt
local sections = {}

--- Preamble: role and output format rules
function sections.preamble()
  return {
    "You are a blazing fast code completion assistant for a text editor.",
    "You take input, and continue the text exactly from where <|cursor|> ends.",
    "Output ONLY raw code or text, no markdown.",
    "Output only after <|cursor|>. Treat it as an actual editor cursor.",
    "Take into account context.",
  }
end

--- File info: filename and filetype
function sections.file_info(ctx)
  local filename = ctx.filename ~= "" and ctx.filename or "untitled"
  local filetype = ctx.filetype ~= "" and ctx.filetype or "text"
  return {
    string.format("File: %s (%s)", filename, filetype),
  }
end

--- Full buffer: complete file content with cursor marker
function sections.full_buffer(ctx)
  local before = table.concat(ctx.lines_before, "\n")
  if #before > 0 then
    before = before .. "\n"
  end
  before = before .. ctx.current_line_before

  local after = ctx.current_line_after
  if #ctx.lines_after > 0 then
    after = after .. "\n" .. table.concat(ctx.lines_after, "\n")
  end

  local buffer
  if #after > 0 then
    buffer = before .. "<|cursor|>" .. after
  else
    buffer = before .. "<|cursor|>"
  end

  return {
    "Full file:",
    "```",
    buffer,
    "```",
  }
end

--- Instructions: completion behavior rules
function sections.instructions()
  return {
    "Complete exactly after <|cursor|> marker.",
    "Take into consideration whitespaces.",
    "Include newline at the beginning ONLY if necessary in the context of the cursor.",
    "Output text only after <|cursor|>.",
    "Do not take the cursor marker literally, it's just an indicator of where the editor cursor is positioned.",
    "If presented with empty function/implementation, always try to solve it by filling in the working code.",
    "Do not blindly write comments or create noop implementations.",
    "Always solve a problem.",
    "Do not think inside comments.",
    "Make a oneliner if possible, do not try to complete everything.",
    "Do not repeat whats already in the file, before or after.",
    "Make meaningful completion:",
    "- Do not complete unnecessary symbols",
    "- Do not complete punctuation only",
    "- Do finish empty lines with meaningful text or code",
  }
end

--- Continuation: last few lines before cursor for precise continuation point
function sections.continuation(ctx)
  local recent_lines = {}
  local lines_before_count = #ctx.lines_before
  local start_idx = math.max(1, lines_before_count - 4) -- last 5 lines
  for i = start_idx, lines_before_count do
    table.insert(recent_lines, ctx.lines_before[i])
  end
  table.insert(recent_lines, ctx.current_line_before .. "<|cursor|>")

  return {
    table.concat(recent_lines, "\n"),
  }
end

-- Default slot configuration: sections assigned to top/middle/bottom
M.default_slots = {
  top = { "preamble", "file_info", "continuation" },
  middle = { "instructions" },
  bottom = { "full_buffer" },
}

--- Build OpenAI messages array from context
--- @param context table Context from context.extract()
--- @param config table Plugin config
--- @return table messages Array of {role, content} messages
function M.build(context, config)
  local slots = config.prompt_slots or M.default_slots
  local section_outputs = {}

  for _, slot_name in ipairs({ "top", "middle", "bottom" }) do
    local slot_sections = slots[slot_name] or {}
    for _, entry in ipairs(slot_sections) do
      local raw_text = entry:match("^raw:(.+)$")
      if raw_text then
        table.insert(section_outputs, raw_text)
      elseif sections[entry] then
        local lines = sections[entry](context, config)
        if #lines > 0 then
          table.insert(section_outputs, table.concat(lines, "\n"))
        end
      end
    end
  end

  return {
    { role = "system", content = table.concat(section_outputs, SECTION_SEP) },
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
      effort = "low",
    },
  })
end

return M
