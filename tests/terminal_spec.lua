-- Floating terminal behaviour, verified against a real pty.
local MiniTest = require('mini.test')
local eq = MiniTest.expect.equality

local terminal = require('kago.terminal')

-- Asking the probe instead of kago.terminal keeps a refused spawn (E903) the only reason to
-- skip, so every toggle error stays a failure. nvim 0.13.0 segfaults on exit once forkpty has
-- been refused, hence the child process and the marker rather than its exit code.
---@return string? reason nil when a pty is available
local function pty_refusal()
  local out = vim.fn.system({
    vim.v.progpath,
    '--headless',
    '-n',
    '-i',
    'NONE',
    '-u',
    'tests/minimal_init.lua',
    '-l',
    'tests/pty_probe.lua',
  })
  if out:find('KAGO_PTY_OK', 1, true) then
    return nil
  end
  local refused = out:match('KAGO_PTY_REFUSED[^\n]*')
  if not refused or not refused:find('E903', 1, true) then
    error('pty probe did not report a refused spawn: ' .. out, 0)
  end
  if vim.env.KAGO_TEST_REQUIRE_PTY == '1' then
    error('pty is required but unavailable: ' .. refused, 0)
  end
  return refused
end

describe('floating terminal', function()
  local refused = pty_refusal()

  before_each(function()
    if refused then
      MiniTest.skip(refused)
    end
  end)

  after_each(function()
    vim.cmd('stopinsert')
    vim.cmd('silent! only!')
    vim.cmd('silent! %bwipeout!')
  end)

  it('replaces an exited terminal and releases its old buffer', function()
    terminal.setup()
    terminal.toggle()
    local buf = vim.api.nvim_get_current_buf()
    assert(vim.api.nvim_win_get_config(0).zindex ~= nil, 'toggle must open a float')
    eq('terminal', vim.bo[buf].buftype)

    local job = math.floor(vim.b[buf].terminal_job_id)
    vim.fn.jobstop(job)
    assert(
      vim.wait(5000, function()
        return vim.fn.jobwait({ job }, 0)[1] ~= -1
      end),
      'terminal job did not exit'
    )
    terminal.toggle()
    terminal.toggle()
    assert(vim.api.nvim_get_current_buf() ~= buf, 'dead terminal should be replaced')
    assert(not vim.api.nvim_buf_is_valid(buf), 'dead terminal buffer was leaked')
    terminal.toggle()
  end)

  it('keeps a running shell when hidden and reopened', function()
    terminal.setup()
    terminal.toggle()
    local buf = vim.api.nvim_get_current_buf()
    local job = math.floor(vim.b[buf].terminal_job_id)
    terminal.toggle()
    assert(vim.api.nvim_buf_is_valid(buf))
    eq(-1, vim.fn.jobwait({ job }, 0)[1])
    terminal.toggle()
    eq(buf, vim.api.nvim_get_current_buf())
    eq(job, vim.b[buf].terminal_job_id)
    terminal.toggle()
  end)
end)
