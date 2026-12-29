-- Connects the kago modules to keys, providers and options, which they leave to the caller.
local M = {}

function M.setup()
  local input = require('kago.input')
  local notify = require('kago.notify')
  local pairs_module = require('kago.pairs')
  local picker = require('kago.picker')
  local explorer = require('kago.explorer')
  local replace = require('kago.replace')
  local statusline = require('kago.statusline')
  local surround = require('kago.surround')
  local terminal = require('kago.terminal')
  local yankring = require('kago.yankring')

  vim.ui.input = input.input
  vim.ui.select = picker.ui_select

  notify.setup()
  vim.notify = notify.notify
  pairs_module.setup({
    mappings = {
      pairs = {
        ['('] = ')',
        ['['] = ']',
        ['{'] = '}',
      },
      quotes = { '"', "'", '`' },
      backspace = { '<BS>', '<C-h>' },
      cr = '<CR>',
    },
  })
  picker.setup()
  explorer.setup()
  -- The explorer takes the place of netrw. This only works before Neovim loads its own plugins.
  vim.g.loaded_netrwPlugin = 1
  replace.setup({ mappings = { replace = 'R' } })
  statusline.setup()
  vim.o.statusline = "%!v:lua.require'kago.statusline'.render()"
  -- The statusline shows the mode.
  vim.o.showmode = false
  surround.setup({ mappings = { add = 'sa', delete = 'sd', replace = 'sr' } })
  terminal.setup()
  yankring.setup({
    mappings = {
      paste_after = 'p',
      paste_before = 'P',
      paste_after_end = 'gp',
      paste_before_end = 'gP',
      cycle_prev = '<C-p>',
      cycle_next = '<C-n>',
      show = '<Leader>y',
    },
  })

  vim.keymap.set('n', '<Leader>e', explorer.toggle, { desc = 'explorer: toggle' })
  vim.keymap.set('n', '<Leader>f', picker.files, { desc = 'picker: files' })
  vim.keymap.set('n', '<Leader>b', picker.buffers, { desc = 'picker: buffers' })
  vim.keymap.set('n', '<Leader>G', picker.grep, { desc = 'picker: grep' })
  vim.keymap.set('n', '<Leader>g', picker.git, { desc = 'picker: git' })
  vim.keymap.set('n', '<Leader>l', picker.buf_lines, { desc = 'picker: buf_lines' })
  vim.keymap.set({ 'n', 't' }, '<C-t>', terminal.toggle, { desc = 'Toggle Terminal' })
  -- noremap: kago.replace also maps plain 'R', which `remap = true` would send this through.
  vim.keymap.set('n', 'RR', 'R', { desc = 'Replace mode' })

  vim.api.nvim_create_user_command('NotifyHistory', notify.show_history, {
    desc = 'Show notification history',
  })
end

return M
