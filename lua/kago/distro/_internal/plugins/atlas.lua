local M = {}

function M.setup()
  local azure_url = vim.env.AZURE_DEVOPS_ORG_URL
  local opts = {
    providers = {
      github = {},
      azure = azure_url and azure_url ~= '' and { base_url = azure_url } or nil,
    },
    keymaps = {
      ui = { next_panel_tab = ']t', previous_panel_tab = '[t' },
      picker = { toggle = '<C-l>' },
      pulls = {
        pipelines = { next_job = ']j', previous_job = '[j' },
        review = {
          next_comment = ']h',
          prev_comment = '[h',
          atlas = {
            next_hunk = ']c',
            prev_hunk = '[c',
            next_file = ']f',
            prev_file = '[f',
          },
        },
      },
    },
    pulls = {
      diff = { layout = 'side-by-side', explorer = { preview = true } },
    },
  }
  require('atlas').setup(opts)
  vim.keymap.set('n', '<Leader>ad', '<cmd>Atlas diff<CR>', { desc = 'Diff uncommitted changes' })
  vim.keymap.set('n', '<Leader>aD', function()
    -- Atlas compares a single ref with the working tree. A range stops at HEAD.
    local cwd = require('atlas.core.git').default_cwd()
    local base = vim
      .system({ 'git', 'merge-base', 'origin/HEAD', 'HEAD' }, { cwd = cwd, text = true })
      :wait()
    if base.code ~= 0 then
      vim.notify('No merge base of origin/HEAD and HEAD', vim.log.levels.ERROR)
      return
    end
    vim.cmd('Atlas diff ' .. vim.trim(assert(base.stdout)))
  end, { desc = 'Diff from the merge base to the working tree' })
  vim.keymap.set(
    'n',
    '<Leader>ar',
    '<cmd>Atlas review .<CR>',
    { desc = 'Review the PR of the current branch' }
  )
end

return M
