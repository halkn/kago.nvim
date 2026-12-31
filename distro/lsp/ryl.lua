---@type vim.lsp.Config
local config = {
  cmd = require('kago.distro._internal.venv').cmd('ryl'),
  filetypes = { 'yaml' },
  root_markers = {
    '.ryl.toml',
    'ryl.toml',
    '.git',
  },
}

return config
