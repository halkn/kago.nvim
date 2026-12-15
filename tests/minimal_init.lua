vim.o.runtimepath = table.concat(
  vim.tbl_map(function(path)
    return vim.fn.escape(path, ',\\')
  end, {
    vim.fn.getcwd(),
    assert(vim.env.VIMRUNTIME),
    vim.fn.fnamemodify(vim.fn.resolve(vim.v.progpath), ':h:h') .. '/lib/nvim',
    vim.fn.getcwd() .. '/.deps/plenary.nvim',
  }),
  ','
)
vim.o.shadafile = 'NONE'
vim.o.swapfile = false
vim.o.shell = '/bin/sh'
vim.o.packpath = ''
vim.o.loadplugins = false
vim.env.NVIM_LOG_FILE = '/dev/null'

-- Luassert returns extra values from assert(value), breaking calls such as
-- nvim_win_get_cursor(assert(win)). Keep Lua's assert for the modules under test.
local lua_assert = assert
require('plenary.busted')
_G.assert = lua_assert
