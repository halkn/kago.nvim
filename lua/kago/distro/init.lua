local M = {}

---@class kago.distro.Status
---@field done boolean setup() ran to its end
---@field failures string[] parts that failed without stopping setup()

---@type kago.distro.Status
M.status = { done = false, failures = {} }

-- `distro/` holds the runtime files. It stays off 'runtimepath' until setup() so that installing the
-- plugin alone does not load them.
local function add_runtime_files()
  local source = vim.fs.abspath(assert(debug.getinfo(1, 'S')).source:sub(2))
  local distro = vim.fs.normalize(vim.fs.joinpath(vim.fs.dirname(source), '../../../distro'))
  vim.opt.runtimepath:prepend(distro)
  vim.opt.runtimepath:append(vim.fs.joinpath(distro, 'after'))
end

function M.setup()
  M.status = { done = false, failures = {} }
  add_runtime_files()
  require('kago.distro._internal.options').setup()
  require('kago.distro._internal.keymaps').setup()
  require('kago.distro._internal.autocmds').setup()
  M.status.done = true
end

return M
