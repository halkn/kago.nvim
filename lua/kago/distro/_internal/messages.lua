local M = {}

function M.setup()
  -- The default 'cmd' target keeps messages in a cmdline that is hidden at
  -- cmdheight=0; 'msg' shows them in a window that outlives the startup redraws.
  require('vim._core.ui2').enable({ msg = { targets = 'msg' } })
  -- Last: without ui2, cmdheight=0 would stop at a hit-enter prompt for every message.
  vim.o.cmdheight = 0
end

return M
