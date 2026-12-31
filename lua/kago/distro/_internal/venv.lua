local M = {}

-- The .venv that has the tool. A config file of the tool can make a directory below the
-- project the root, so the search goes up, but not out of the repository.
---@param tool string
---@param root_dir string
---@return string?
local function find_venv(tool, root_dir)
  local top = vim.fs.root(root_dir, '.git') or root_dir
  local found = vim.fs.find(vim.fs.joinpath('.venv', 'bin', tool), {
    path = root_dir,
    upward = true,
    stop = vim.fs.dirname(top),
  })[1]
  return found and vim.fs.dirname(vim.fs.dirname(found))
end

-- For the servers of files that any project can have, such as Markdown: starts the version in the
-- .venv of the project, or else the one on PATH.
---@param tool string
---@return fun(dispatchers: vim.lsp.rpc.Dispatchers, config: vim.lsp.ClientConfig): vim.lsp.rpc.Client?
function M.cmd(tool)
  local args = { tool, 'server' }
  return function(dispatchers, config)
    local cmd = args
    local venv = config.root_dir and find_venv(tool, config.root_dir)
    if venv and vim.fn.executable('uv') == 1 then
      -- Without these options uv chooses the environment itself, from the workspace, its settings
      -- or .python-version, and may create or sync one because a file was opened.
      cmd = { 'uv', 'run', '--no-config', '--no-project', '--python', venv }
      vim.list_extend(cmd, args)
    elseif vim.fn.executable(tool) == 0 then
      -- Neovim skips the server silently, as it does for a missing command in a table.
      return nil
    end
    return vim.lsp.rpc.start(cmd, dispatchers, {
      cwd = config.cmd_cwd or config.root_dir,
      env = config.cmd_env,
      detached = config.detached,
    })
  end
end

return M
