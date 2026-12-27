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

return M
