-- Runs the spec named by KAGO_TEST_FILE inside the Neovim that tests/run.lua started for it.
local ok, err = xpcall(function()
  local MiniTest = require('mini.test')
  MiniTest.setup()
  local file = assert(vim.env.KAGO_TEST_FILE, 'KAGO_TEST_FILE is not set')
  MiniTest.run_file(file)
end, debug.traceback)

-- Cases run after this script returns and the reporter quits; an error before that would leave
-- Neovim waiting.
if not ok then
  io.stderr:write(tostring(err) .. '\n')
  vim.cmd('1cquit')
end
