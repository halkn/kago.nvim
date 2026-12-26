-- Runs the spec named by KAGO_TEST_FILE inside the Neovim that tests/run.lua started for it.

-- mini.test keeps only the last of two cases, blocks or hooks that share a place, which would drop
-- tests without a failure. Turn such a duplicate into an error.
local function reject_duplicates()
  ---@type table<string, boolean>
  local block = {}

  ---@param key string
  local function claim(key)
    if block[key] then
      error('duplicate in the same block: ' .. key, 3)
    end
    block[key] = true
  end

  local describe, it = _G.describe, _G.it
  _G.describe = function(name, body)
    claim('"' .. name .. '"')
    local parent = block
    block = {}
    describe(name, body)
    block = parent
  end
  _G.it = function(name, body)
    claim('"' .. name .. '"')
    it(name, body)
  end
  for _, name in ipairs({ 'setup', 'before_each', 'after_each', 'teardown' }) do
    local hook = _G[name]
    _G[name] = function(body)
      claim(name)
      hook(body)
    end
  end
end

local ok, err = xpcall(function()
  local MiniTest = require('mini.test')
  MiniTest.setup()
  local file = assert(vim.env.KAGO_TEST_FILE, 'KAGO_TEST_FILE is not set')

  -- mini.test defines describe and the others right before it loads the spec with dofile, so that
  -- call is the only point where they can be wrapped.
  local lua_dofile = dofile
  _G.dofile = function(path)
    _G.dofile = lua_dofile
    reject_duplicates()
    return lua_dofile(path)
  end
  MiniTest.run_file(file)
  assert(dofile == lua_dofile, 'mini.test no longer loads specs with dofile')
end, debug.traceback)

-- Cases run after this script returns and the reporter quits; an error before that would leave
-- Neovim waiting.
if not ok then
  io.stderr:write(tostring(err) .. '\n')
  vim.cmd('1cquit')
end
