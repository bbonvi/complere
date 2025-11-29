--- Debounce timer using vim.loop
--- @module complere.debounce

local uv = vim.loop

local M = {}

M._timer = nil
M._on_cancel = nil

--- Schedule a function to run after delay, cancelling any previous schedule
--- @param fn function Function to call
--- @param delay_ms number Delay in milliseconds
--- @param on_cancel function? Called when schedule is cancelled by new schedule
function M.schedule(fn, delay_ms, on_cancel)
  M.cancel()
  M._on_cancel = on_cancel
  M._timer = uv.new_timer()
  M._timer:start(delay_ms, 0, vim.schedule_wrap(function()
    M._timer:stop()
    M._timer:close()
    M._timer = nil
    M._on_cancel = nil
    fn()
  end))
end

--- Cancel any pending scheduled function
function M.cancel()
  if M._timer and not M._timer:is_closing() then
    M._timer:stop()
    M._timer:close()
    M._timer = nil
    if M._on_cancel then
      M._on_cancel()
      M._on_cancel = nil
    end
  end
end

return M
