local mini_test = vim.env.KAGO_TEST_MINI_TEST
assert(mini_test, 'KAGO_TEST_MINI_TEST is not set; run the tests through mise')

vim.o.runtimepath = table.concat(
  vim.tbl_map(function(path)
    return vim.fn.escape(path, ',\\')
  end, {
    vim.fn.getcwd(),
    assert(vim.env.VIMRUNTIME),
    vim.fn.fnamemodify(vim.fn.resolve(vim.v.progpath), ':h:h') .. '/lib/nvim',
    mini_test,
  }),
  ','
)
vim.o.shadafile = 'NONE'
vim.o.swapfile = false
vim.o.shell = '/bin/sh'
vim.o.packpath = ''
vim.o.loadplugins = false
vim.env.NVIM_LOG_FILE = '/dev/null'
-- A personal ripgrep config can turn on smart case or hidden files and hide a missing flag.
vim.env.RIPGREP_CONFIG_PATH = nil
