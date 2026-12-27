vim.o.runtimepath = table.concat(
  vim.tbl_map(function(path)
    return vim.fn.escape(path, ',\\')
  end, {
    vim.fn.getcwd(),
    assert(vim.env.VIMRUNTIME),
    vim.fn.fnamemodify(vim.fn.resolve(vim.v.progpath), ':h:h') .. '/lib/nvim',
    vim.fn.getcwd() .. '/.deps/mini.test',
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
