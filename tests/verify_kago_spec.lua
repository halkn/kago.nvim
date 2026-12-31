-- Runs the commands that the verify-kago skill gives, so that they keep working.
local eq = require('mini.test').expect.equality
local SKILL = '.claude/skills/verify-kago/'

---@param command string
---@return vim.SystemObj
local function sh(command)
  return vim.system({ 'sh', '-c', command }, { text = true, timeout = 30000 })
end

describe('the verify-kago skill', function()
  for _, path in ipairs(vim.fn.glob(SKILL .. 'features/*.md', false, true)) do
    it('runs the commands in ' .. vim.fs.basename(path), function()
      local text = table.concat(vim.fn.readfile(path), '\n')
      local commands = vim.iter(text:gmatch('```sh\n(.-)\n```')):totable()
      assert(#commands > 0, 'no commands found')
      -- Together, because each one spends most of its time waiting.
      for i, run in ipairs(vim.tbl_map(sh, commands)) do
        local result = run:wait()
        eq(0, result.code, { fail_reason = commands[i] .. '\n' .. result.stdout .. result.stderr })
      end
    end)
  end

  it('fails when the screen does not show the expected text', function()
    local drive = vim.fn.shellescape(vim.v.progpath)
      .. ' --clean -l '
      .. SKILL
      .. 'drive.lua --timeout=500 wait=alpha.txt'
    eq(1, sh(drive):wait().code)
  end)
end)
