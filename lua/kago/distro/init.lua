local M = {}

---@class kago.distro.Status
---@field done boolean setup() ran to its end
---@field failures string[] parts that failed without stopping setup()

---@type kago.distro.Status
M.status = { done = false, failures = {} }

---@param paths string[]
---@param wanted string
---@return integer?
local function index_of(paths, wanted)
  wanted = vim.fs.normalize(wanted)
  for i, path in ipairs(paths) do
    if vim.fs.normalize(path) == wanted then
      return i
    end
  end
end

-- `distro/` holds the runtime files. It stays off 'runtimepath' until setup() so that installing the
-- plugin alone does not load them. Like :packadd, this puts them between the user's config directory
-- and its after/, so that the user's after/ files win. For lsp/<name>.lua the later file wins as well,
-- so a user overrides a server in after/lsp/ or with vim.lsp.config(), not in lsp/.
local function add_runtime_files()
  local source = vim.fs.abspath(assert(debug.getinfo(1, 'S')).source:sub(2))
  local distro = vim.fs.normalize(vim.fs.joinpath(vim.fs.dirname(source), '../../../distro'))
  local after = vim.fs.joinpath(distro, 'after')
  local config = vim.fn.stdpath('config')

  local paths = vim.tbl_filter(function(path)
    return path ~= distro and path ~= after
  end, vim.split(vim.o.runtimepath, ',', { plain = true }))
  table.insert(paths, (index_of(paths, config) or 0) + 1, distro)
  table.insert(paths, index_of(paths, vim.fs.joinpath(config, 'after')) or #paths + 1, after)
  vim.o.runtimepath = table.concat(paths, ',')
end

-- One broken part, such as an experimental Neovim API that moved, must not take the others with it.
---@param name string
local function setup_part(name)
  local ok, err = pcall(function()
    require('kago.distro._internal.' .. name).setup()
  end)
  if not ok then
    local failure = ('%s: %s'):format(name, tostring(err))
    table.insert(M.status.failures, failure)
    vim.notify('kago.distro: ' .. failure, vim.log.levels.ERROR)
  end
end

function M.setup()
  M.status = { done = false, failures = {} }
  add_runtime_files()
  setup_part('options')
  setup_part('messages')
  setup_part('keymaps')
  setup_part('autocmds')
  setup_part('lsp')
  setup_part('pack')
  setup_part('plugins.kanagawa')
  setup_part('plugins.treesitter')
  setup_part('plugins.dial')
  setup_part('plugins.gitsigns')
  setup_part('plugins.atlas')
  setup_part('modules')
  M.status.done = true
end

return M
