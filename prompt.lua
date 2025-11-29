--- Prompt construction for OpenAI chat/completions API
--- @module complere.prompt

local M = {}

--- Build OpenAI messages array from context
--- @param context table Context from context.extract()
--- @param config table Plugin config
--- @return table messages Array of {role, content} messages
function M.build(context, config)
  local before = table.concat(context.lines_before, '\n')
  if #before > 0 then
    before = before .. '\n'
  end
  before = before .. context.current_line_before

  local system =
    'You are a code completion assistant. Output ONLY the code that continues from the cursor. No explanations, no markdown, no extra text.'

  local user = string.format(
    'File: %s (%s)\n\nCode before cursor:\n```\n%s\n```\n\nComplete the code:',
    context.filename ~= '' and context.filename or 'untitled',
    context.filetype ~= '' and context.filetype or 'text',
    before
  )

  return {
    { role = 'system', content = system },
    { role = 'user', content = user },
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
    temperature = 0,
    stop = { '\n\n', '```' },
  })
end

return M
