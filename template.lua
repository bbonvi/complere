--- Mustache-style template engine for prompt construction
--- @module complere.template

local M = {}

--- Check if value is truthy for template conditionals
--- @param val any
--- @return boolean
local function is_truthy(val)
  if val == nil or val == false then
    return false
  end
  if type(val) == "string" and val == "" then
    return false
  end
  return true
end

--- Find innermost block of given type (no nested blocks of same type in content)
--- @param template string
--- @param tag string "if" or "unless"
--- @return table|nil {start, stop, var, content} or nil if none found
local function find_innermost_block(template, tag)
  local open_pattern = "{{#" .. tag .. "%s+([%w_]+)%s*}}"
  local close_pattern = "{{/" .. tag .. "}}"
  local nested_check = "{{#" .. tag

  -- Collect all opening tags
  local opens = {}
  local i = 1
  while true do
    local start, stop, var = template:find(open_pattern, i)
    if not start then break end
    table.insert(opens, { pos = start, endpos = stop, var = var })
    i = stop + 1
  end

  -- Find innermost: start from last opening tag (most likely innermost)
  for idx = #opens, 1, -1 do
    local open = opens[idx]
    local search_start = open.endpos + 1
    local close_start, close_end = template:find(close_pattern, search_start)
    if close_start then
      local content = template:sub(search_start, close_start - 1)
      if not content:find(nested_check, 1, true) then
        return {
          start = open.pos,
          stop = close_end,
          var = open.var,
          content = content,
        }
      end
    end
  end
  return nil
end

--- Process {{#if var}}...{{/if}} and {{#unless var}}...{{/unless}} blocks
--- Uses iterative innermost-first approach to handle nesting correctly
--- @param template string
--- @param vars table
--- @return string
local function process_conditionals(template, vars)
  local result = template

  -- Process all {{#if}} blocks
  while true do
    local block = find_innermost_block(result, "if")
    if not block then break end
    local replacement = is_truthy(vars[block.var]) and block.content or ""
    result = result:sub(1, block.start - 1) .. replacement .. result:sub(block.stop + 1)
  end

  -- Process all {{#unless}} blocks
  while true do
    local block = find_innermost_block(result, "unless")
    if not block then break end
    local replacement = is_truthy(vars[block.var]) and "" or block.content
    result = result:sub(1, block.start - 1) .. replacement .. result:sub(block.stop + 1)
  end

  return result
end

--- Parse role tags from rendered template content
--- Extracts <system>, <user>, <assistant> sections in order
--- @param content string Rendered template (after variable interpolation)
--- @return table|nil messages Array of {role, content} or nil if no tags found
function M.parse_messages(content)
  local messages = {}
  local roles = { "system", "user", "assistant" }

  -- Find all role tag positions
  local matches = {}
  for _, role in ipairs(roles) do
    local open_tag = "<" .. role .. ">"
    local close_tag = "</" .. role .. ">"
    local pos = 1
    while true do
      local open_start, open_end = content:find(open_tag, pos, true)
      if not open_start then
        break
      end
      local close_start, close_end = content:find(close_tag, open_end + 1, true)
      if not close_start then
        break
      end
      local inner = content:sub(open_end + 1, close_start - 1)
      table.insert(matches, { pos = open_start, role = role, content = inner })
      pos = close_end + 1
    end
  end

  if #matches == 0 then
    return nil
  end

  -- Sort by position to preserve order
  table.sort(matches, function(a, b)
    return a.pos < b.pos
  end)

  -- Build messages, skip empty content
  for _, m in ipairs(matches) do
    if m.content ~= "" then
      table.insert(messages, { role = m.role, content = m.content })
    end
  end

  return #messages > 0 and messages or nil
end

--- Render a template string with variable substitution
--- Supports:
---   {{var}}              - Variable interpolation (empty string if nil)
---   {{#if var}}...{{/if}}      - Include block if var is truthy
---   {{#unless var}}...{{/unless}} - Include block if var is falsy
---
--- @param template string Template string with mustache-style placeholders
--- @param vars table Variable name to value mapping
--- @return string Rendered template
function M.render(template, vars)
  vars = vars or {}

  -- Process conditionals first (may contain nested variables)
  local result = process_conditionals(template, vars)

  -- Interpolate {{var}} placeholders
  result = result:gsub("{{([%w_]+)}}", function(var)
    local val = vars[var]
    if val == nil then
      return ""
    end
    return tostring(val)
  end)

  return result
end

return M
