-- Options that the distribution's own features rely on. Preferences stay in the user's config.
local M = {}

function M.setup()
  local o = vim.o

  o.termguicolors = true
  -- Matches the headless default, but the TUI asks the terminal and would follow its background.
  o.background = 'dark'

  o.cmdheight = 0
  -- The default 'cmd' target keeps messages in a cmdline that is hidden at
  -- cmdheight=0; 'msg' shows them in a window that outlives the startup redraws.
  require('vim._core.ui2').enable({ msg = { targets = 'msg' } })

  -- The insert-mode motions move past the end of the line.
  o.virtualedit = 'block,onemore'
  o.whichwrap = 'b,s,[,],<,>'

  o.autocomplete = true
  o.complete = '.,w'
  -- Without "menuone" a single match shows no menu, and <Tab> (keymaps.lua)
  -- cannot accept it. "noselect" keeps an LSP answer, which opens the menu by its
  -- own complete() call, from inserting its first item.
  o.completeopt = 'menu,menuone,noselect,popup,fuzzy'
  -- "match 1 of N" would pop up as a message on every <Tab> accept.
  vim.opt.shortmess:append('c')

  -- The delay before LSP references are highlighted.
  o.updatetime = 250

  if vim.fn.executable('rg') == 1 then
    -- The default appends -uu, which overrides the ignore rules of the user's ripgrep config.
    o.grepprg = 'rg --vimgrep'
  end

  vim.filetype.add({ extension = { gotmpl = 'gotmpl', gohtml = 'gotmpl' } })
end

return M
