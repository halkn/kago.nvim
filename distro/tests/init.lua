-- Starts the distribution without any user config, for `mise run test-distro`.
-- The leaders differ from the author's, so a mapping or test that spells one out fails.
vim.g.mapleader = ';'
vim.g.maplocalleader = '\\'

vim.opt.runtimepath:prepend(vim.fn.getcwd())
vim.opt.runtimepath:append(assert(vim.env.KAGO_TEST_MINI_TEST, 'run the tests through mise'))

-- vim.pack asks before it installs plugins, and nobody can answer here.
local confirm = vim.fn.confirm
vim.fn.confirm = function()
  return 1
end
require('kago.distro').setup()
vim.fn.confirm = confirm
