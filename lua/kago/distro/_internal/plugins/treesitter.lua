local M = {}

M.parsers = {
  'bash',
  'go',
  'gomod',
  'gosum',
  'gowork',
  'gotmpl',
  'json',
  'python',
  'toml',
  'yaml',
}

-- install() reloads the parser table and fires `User TSUpdate` even when every
-- parser is installed, so it is only called for the missing ones.
local function ensure_parsers(ts)
  local installed = ts.get_installed()
  local missing = vim.tbl_filter(function(lang)
    return not vim.tbl_contains(installed, lang)
  end, M.parsers)
  if #missing > 0 then
    ts.install(missing)
  end
end

function M.setup()
  -- Loaded here, so that a missing plugin is reported as a failure of this part.
  local ts = require('nvim-treesitter')
  local group = vim.api.nvim_create_augroup('kago_distro_treesitter', { clear = true })
  vim.api.nvim_create_autocmd('FileType', {
    group = group,
    callback = function()
      pcall(vim.treesitter.start)
    end,
  })
  -- Checked at every start rather than on install: on a new machine the first vim.pack.add() of the
  -- user's config installs everything in the lockfile, before pack.lua can listen for it.
  if #vim.api.nvim_list_uis() > 0 then
    vim.schedule(function()
      ensure_parsers(ts)
    end)
  end
end

return M
