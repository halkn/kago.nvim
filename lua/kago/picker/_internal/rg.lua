local command = require('kago.picker._internal.command')

local M = {}

-- rg lets the last matching glob win, so `.git` goes after the user's globs. The
-- pattern has no trailing `/*` because `.git` is a file in worktrees and submodules.
---@param cmd string[]
---@param exclude_globs string[]
function M.add_globs(cmd, exclude_globs)
  for _, glob in ipairs(exclude_globs) do
    vim.list_extend(cmd, { '--glob', glob })
  end
  vim.list_extend(cmd, { '--glob', '!**/.git' })
end

-- rg exits with 1 when nothing matched and with 2 on any error, including one
-- unreadable file among otherwise good results.
---@param cmd string[]
---@param callback kago.picker.Deliver
---@return kago.picker.Job?
function M.run(cmd, callback)
  return command.run(cmd, function(result)
    local items = {}
    for line in (result.stdout or ''):gmatch('[^\n]+') do
      items[#items + 1] = { text = line }
    end
    local err = result.code > 1 and command.error_text('rg', result) or nil
    vim.schedule(function()
      callback(items, err)
    end)
  end)
end

return M
