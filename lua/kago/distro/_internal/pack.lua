-- Installs and loads the other plugins. The lockfile of the user's config pins their versions.
local M = {}

local sources = {
  'emrearmagan/atlas.nvim',
  'lewis6991/gitsigns.nvim',
  'monaqa/dial.nvim',
  'nvim-tree/nvim-web-devicons',
  'nvim-treesitter/nvim-treesitter',
  'rebelot/kanagawa.nvim',
}

-- A parser has to match the queries of the plugin version. Parsers live outside the plugin, so they
-- also outlast it when it is deleted and installed again.
local function on_changed(ev)
  local kind, name = ev.data.kind, ev.data.spec.name
  if name ~= 'nvim-treesitter' or (kind ~= 'install' and kind ~= 'update') then
    return
  end
  if not ev.data.active then
    vim.cmd.packadd(name)
  end
  require('nvim-treesitter').update(nil, { summary = true })
end

function M.setup()
  -- Before add(), which fires the event for what it installs.
  vim.api.nvim_create_autocmd('PackChanged', {
    group = vim.api.nvim_create_augroup('kago_distro_pack', { clear = true }),
    callback = on_changed,
  })
  vim.pack.add(vim.tbl_map(function(source)
    return 'https://github.com/' .. source
  end, sources))
end

return M
