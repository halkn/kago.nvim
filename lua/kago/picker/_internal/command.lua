local M = {}

-- vim.system raises when the executable is missing. Report that like any other
-- failure, so callers have a single path for errors.
---@param cmd string[]
---@param on_exit fun(result: vim.SystemCompleted)
---@return vim.SystemObj?
function M.run(cmd, on_exit)
  local ok, job = pcall(vim.system, cmd, { text = true }, on_exit)
  if ok then
    return job
  end
  local stderr = tostring(job):gsub('^[^\n]-:%d+: ', '')
  vim.schedule(function()
    on_exit({ code = 127, signal = 0, stdout = '', stderr = stderr })
  end)
end

---@param name string
---@param result vim.SystemCompleted
---@return string
function M.error_text(name, result)
  local stderr = vim.trim(result.stderr or '')
  return stderr ~= '' and stderr or (name .. ' exited with code ' .. result.code)
end

return M
