---@type vim.lsp.Config
local config = {
  cmd = require('kago.distro._internal.project_tool').cmd('rumdl'),
  filetypes = { 'markdown' },
  root_markers = {
    '.rumdl.toml',
    'rumdl.toml',
    'pyproject.toml',
    '.git',
  },
}

return config
