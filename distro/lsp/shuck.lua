---@type vim.lsp.Config
return {
  cmd = require('kago.distro._internal.project_tool').cmd('shuck'),
  filetypes = { 'zsh', 'bash', 'sh' },
  root_markers = {
    '.shuck.toml',
    'shuck.toml',
    '.git',
  },
}
