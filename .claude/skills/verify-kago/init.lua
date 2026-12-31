-- Starts Neovim with the code of a checkout instead of the user's config. drive.lua and people share it.
local here = vim.fs.dirname(vim.fs.abspath(assert(debug.getinfo(1, 'S')).source:sub(2)))
---@type string
local source = vim.g.kago_verify_source or vim.fs.normalize(vim.fs.joinpath(here, '../../..'))
vim.opt.runtimepath:prepend(source)
vim.g.mapleader = ' '
vim.g.maplocalleader = ','

if vim.g.kago_verify_distro then
  local confirm = vim.fn.confirm
  if #vim.api.nvim_list_uis() == 0 then
    -- drive.lua starts without a UI. It must not download plugins, so refuse to install missing ones.
    vim.fn.confirm = function()
      return 2
    end
  end
  require('kago.distro').setup()
  vim.fn.confirm = confirm
  return
end

local explorer = require('kago.explorer')
explorer.setup()
vim.keymap.set('n', '<Leader>e', explorer.toggle)

local picker = require('kago.picker')
picker.setup()
vim.keymap.set('n', '<Leader>f', picker.files)
vim.keymap.set('n', '<Leader>b', picker.buffers)
vim.keymap.set('n', '<Leader>G', picker.grep)
vim.keymap.set('n', '<Leader>g', picker.git)
vim.keymap.set('n', '<Leader>l', picker.buf_lines)
vim.ui.select = picker.ui_select

vim.ui.input = require('kago.input').input
vim.keymap.set('n', '<Leader>i', function()
  vim.ui.input({ prompt = 'Name: ', default = 'foo' }, function(value)
    print('on_confirm: ' .. vim.inspect(value))
  end)
end)

local terminal = require('kago.terminal')
terminal.setup()
vim.keymap.set({ 'n', 't' }, '<C-t>', terminal.toggle)

require('kago.statusline').setup()
vim.o.statusline = "%!v:lua.require'kago.statusline'.render()"
vim.o.showmode = false
