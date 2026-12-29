local M = {}

function M.setup()
  local group = vim.api.nvim_create_augroup('kago_distro', { clear = true })
  local autocmd = vim.api.nvim_create_autocmd

  autocmd('QuickFixCmdPost', {
    group = group,
    pattern = { 'make', 'grep', 'grepadd', 'vimgrep', 'vimgrepadd' },
    callback = function()
      vim.cmd.cwin()
    end,
  })

  -- Neovim's own TermOpen autocmd already turns off number and signcolumn.
  autocmd('TermOpen', {
    group = group,
    callback = function()
      -- A terminal opened in a hidden buffer runs this in a temporary window.
      if vim.fn.win_gettype() ~= 'autocmd' then
        vim.cmd.startinsert()
      end
    end,
  })

  autocmd({ 'TextYankPost', 'TextPutPost' }, {
    group = group,
    callback = function()
      vim.hl.hl_op({ timeout = 200 })
    end,
  })
end

return M
