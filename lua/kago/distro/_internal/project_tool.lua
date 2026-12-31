local M = {}

-- The path to the tool in `dir`. A config file of the tool can make a directory below the project
-- the root, so the search goes up, but not out of the repository.
---@param tool string
---@param dir string
---@param root_dir string
---@return string?
local function find(tool, dir, root_dir)
  local top = vim.fs.root(root_dir, '.git') or root_dir
  return vim.fs.find(vim.fs.joinpath(dir, tool), {
    path = root_dir,
    upward = true,
    stop = vim.fs.dirname(top),
  })[1]
end

-- For the servers of files that any project can have, such as Markdown: starts the version in the
-- .venv or node_modules of the project, or else the one on PATH.
---@param tool string
---@return fun(dispatchers: vim.lsp.rpc.Dispatchers, config: vim.lsp.ClientConfig): vim.lsp.rpc.Client?
function M.cmd(tool)
  local args = { tool, 'server' }
  return function(dispatchers, config)
    local cmd = args
    local root_dir = config.root_dir
    local in_venv = root_dir and vim.fn.executable('uv') == 1 and find(tool, '.venv/bin', root_dir)
    local in_node_modules = root_dir and find(tool, 'node_modules/.bin', root_dir)
    if in_venv then
      -- Without these options uv chooses the environment itself, from the workspace, its settings
      -- or .python-version, and may create or sync one because a file was opened.
      local venv = vim.fs.dirname(vim.fs.dirname(in_venv))
      cmd = { 'uv', 'run', '--no-config', '--no-project', '--python', venv }
      vim.list_extend(cmd, args)
    elseif in_node_modules then
      -- Not through `pnpm exec`, which may install the dependencies, or download the pnpm version
      -- that the project pins, because a file was opened.
      cmd = { in_node_modules, 'server' }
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
