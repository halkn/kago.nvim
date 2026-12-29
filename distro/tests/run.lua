-- Tests the distribution inside the Neovim that has already started it. A user config runs the same
-- file against its own settings and plugin versions; CONTRIBUTING.md has the command.
local startup_messages = vim.api.nvim_exec2('messages', { output = true }).output
local dir = vim.fs.dirname(vim.fs.abspath(assert(debug.getinfo(1, 'S')).source:sub(2)))

-- The register provider is irrelevant here and fails without a system clipboard.
vim.o.clipboard = ''

local ok, err = xpcall(function()
  assert(
    not startup_messages:find('E%d+:') and not startup_messages:find('Error '),
    'startup failed:\n' .. startup_messages
  )
  -- A user config may catch an error from setup() and go on without the distribution.
  local status = require('kago.distro').status
  assert(status.done, 'kago.distro.setup() did not finish')
  assert(#status.failures == 0, 'setup failed:\n' .. table.concat(status.failures, '\n'))

  if #vim.api.nvim_get_runtime_file('lua/mini/test.lua', false) == 0 then
    vim.pack.add({ 'https://github.com/nvim-mini/mini.test' }, { confirm = false })
  end
  package.path = vim.fs.dirname(dir) .. '/?.lua;' .. package.path

  local MiniTest = require('mini.test')
  MiniTest.setup({ silent = true })

  local files = vim.fn.globpath(dir, 'test_*.lua', true, true)
  assert(#files > 0, 'no tests found in ' .. dir)
  MiniTest.run({
    collect = {
      emulate_busted = false,
      find_files = function()
        return files
      end,
    },
  })
end, debug.traceback)

-- Cases run after this script returns and the reporter quits; an error before that would leave
-- Neovim waiting.
if not ok then
  io.stderr:write(tostring(err) .. '\n')
  vim.cmd('1cquit')
end
