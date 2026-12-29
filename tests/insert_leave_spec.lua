-- Closing a prompt gives back the caller's cursor and mode. nvim_feedkeys(..., 'x') ends Insert mode
-- by itself, so these cases send real input to a child Neovim.
local eq = require('mini.test').expect.equality

---@type integer
local child

local function lua(code, ...)
  return vim.rpcrequest(child, 'nvim_exec_lua', code, { ... })
end

---@return string
local function mode()
  return vim.rpcrequest(child, 'nvim_get_mode').mode
end

---@param done fun(): boolean
---@param message string
local function wait(done, message)
  assert(vim.wait(5000, done, 10), message)
end

-- Opens a prompt with code and waits until it takes input.
---@param code string
local function open(code)
  lua(
    [[
      local open = assert(loadstring(...))
      vim.keymap.set({ 'n', 'i' }, '<F2>', open)
      _G.origin = vim.api.nvim_get_current_win()
    ]],
    code
  )
  vim.rpcrequest(child, 'nvim_input', '<F2>')
  wait(function()
    return mode() == 'i' and lua('return vim.api.nvim_get_current_win() ~= _G.origin')
  end, 'the prompt did not open')
end

-- Presses keys and returns the state once every one of them has been handled.
---@param keys string
---@return { cursor: integer[], mode: string, line: string, calls: any[] }
local function press(keys)
  lua([[
    _G.settled = false
    vim.keymap.set({ 'n', 'i' }, '<F12>', function() _G.settled = true end)
  ]])
  vim.rpcrequest(child, 'nvim_input', keys)
  -- A separate write, so that closing never sees the marker as typeahead.
  vim.wait(50)
  vim.rpcrequest(child, 'nvim_input', '<F12>')
  wait(function()
    return lua('return _G.settled')
  end, 'the keys were not handled')
  local state = lua([[
    return {
      cursor = vim.api.nvim_win_get_cursor(0),
      line = vim.api.nvim_get_current_line(),
      calls = _G.calls,
    }
  ]])
  state.mode = mode()
  return state
end

---@param cursor integer[]
local function set_cursor(cursor)
  lua('vim.api.nvim_win_set_cursor(0, ...)', cursor)
end

---@param state { cursor: integer[], mode: string }
---@param cursor integer[]
local function returns_to(state, cursor)
  eq({ cursor = cursor, mode = 'n' }, { cursor = state.cursor, mode = state.mode })
end

-- Terminal and prompt buffers control the mode themselves, so leaving a prompt for one must not end it.
---@param open_prompt fun()
local function keeps_mode_of_destination(open_prompt)
  for buftype, expected in pairs({ terminal = 't', prompt = 'i' }) do
    lua(
      [[
        local origin = vim.api.nvim_get_current_win()
        vim.cmd('botright new')
        if ... == 'terminal' then
          vim.api.nvim_open_term(0, {})
        else
          vim.bo.buftype = 'prompt'
        end
        local win = vim.api.nvim_get_current_win()
        vim.api.nvim_create_autocmd('WinEnter', { buf = 0, command = 'startinsert' })
        vim.keymap.set('i', '<F4>', function() vim.api.nvim_set_current_win(win) end)
        vim.api.nvim_set_current_win(origin)
      ]],
      buftype
    )
    open_prompt()
    vim.rpcrequest(child, 'nvim_input', '<F4>')
    vim.wait(100)
    eq({ buftype, expected }, { lua('return vim.bo.buftype'), mode() })
    vim.rpcrequest(child, 'nvim_input', '<C-Bslash><C-n>')
    wait(function()
      return mode():sub(1, 1) == 'n'
    end, 'the destination did not return to Normal mode')
    lua([[vim.api.nvim_set_current_win(_G.origin); vim.cmd('only')]])
  end
end

local INPUT = [[
  require('kago.input').input({ default = 'foo' }, function(value)
    table.insert(_G.calls, {
      value = value or 'cancelled',
      mode = vim.fn.mode(),
      cursor = vim.api.nvim_win_get_cursor(0),
    })
  end)
]]

-- Ways to leave a prompt for the previous window without closing it.
local WINDOW_KEYS = { '<Cmd>wincmd p<CR>', '<C-o><C-w>p' }

describe('closing a prompt in Insert mode', function()
  ---@type string
  local dir

  before_each(function()
    dir = vim.fn.tempname()
    vim.fn.mkdir(dir, 'p')
    dir = assert(vim.uv.fs_realpath(dir))
    vim.fn.writefile({ 'abcdefghij', 'second line', 'あいうえ' }, dir .. '/file')
    child = vim.fn.jobstart({
      vim.v.progpath,
      '--embed',
      '--headless',
      '-n',
      '-i',
      'NONE',
      '-u',
      'tests/minimal_init.lua',
    }, { rpc = true })
    assert(child > 0, 'could not start the child Neovim')
    lua(
      [[
        _G.calls = {}
        vim.cmd.edit(...)
        vim.api.nvim_win_set_cursor(0, { 1, 5 })
      ]],
      dir .. '/file'
    )
  end)

  after_each(function()
    vim.fn.jobstop(child)
    vim.fn.delete(dir, 'rf')
  end)

  describe('from the picker', function()
    it('keeps the cursor and returns to Normal mode', function()
      for _, keys in ipairs({ '<Esc>', '<C-c>', '<CR>', '<Insert><Esc>', '<C-o><Esc>' }) do
        open([[require('kago.picker').buffers()]])
        returns_to(press(keys), { 1, 5 })
      end
    end)

    it('keeps the cursor at either end of a line and on multibyte text', function()
      for _, cursor in ipairs({ { 1, 0 }, { 1, 9 }, { 3, 6 }, { 3, 9 } }) do
        set_cursor(cursor)
        open([[require('kago.picker').buffers()]])
        returns_to(press('<Esc>'), cursor)
      end
    end)

    it('keeps the cursor after picker.close()', function()
      open([[
        require('kago.picker').buffers()
        vim.keymap.set('i', '<F3>', require('kago.picker').close)
      ]])
      returns_to(press('<F3>'), { 1, 5 })
    end)

    it('keeps the cursor after ui_select, or where its callback puts it', function()
      open([[require('kago.picker').ui_select({ 'a' }, {}, function() end)]])
      returns_to(press('<CR>'), { 1, 5 })
      open([[
        require('kago.picker').ui_select({ 'a' }, {}, function()
          vim.api.nvim_win_set_cursor(0, { 2, 3 })
        end)
      ]])
      returns_to(press('<CR>'), { 2, 3 })
    end)

    it('still jumps to the selected line', function()
      open([[require('kago.picker').buf_lines()]])
      press('second')
      returns_to(press('<CR>'), { 2, 0 })
    end)

    it('keeps the cursor when moving to another window', function()
      for _, keys in ipairs(WINDOW_KEYS) do
        open([[require('kago.picker').buffers()]])
        returns_to(press(keys), { 1, 5 })
      end
    end)

    it('acts on the item the cursor was moved to', function()
      for _, case in ipairs({
        { 'a3', { '<C-n>', '<C-n>', '<CR>' } },
        { 'a2', { 'a', '<C-n>', '<CR>' } },
        { 'a3', { 'a', '<C-p>', '<CR>' } },
        { 'b1', { 'b', '<CR>' } },
        -- A query and the keys after it can arrive in one input.
        { 'a2', { 'a<C-n>', '<CR>' } },
        { 'a2', { 'a<C-n><CR>' } },
        { 'a3', { 'a<C-p>', '<CR>' } },
      }) do
        local choice, inputs = case[1], case[2]
        open([[
          require('kago.picker').ui_select({ 'a1', 'a2', 'a3', 'b1' }, {}, function(item)
            _G.calls = { item }
          end)
        ]])
        for _, keys in ipairs(inputs) do
          press(keys)
        end
        eq({ inputs, { choice } }, { inputs, lua('return _G.calls') })
      end
      for _, keys in ipairs({ '<C-v>', '<C-x>' }) do
        open([[require('kago.picker').buf_lines()]])
        press('<C-n>')
        eq({ 2, 0 }, press(keys).cursor)
        lua([[vim.cmd('only'); vim.api.nvim_win_set_cursor(0, { 1, 5 })]])
      end
    end)

    it('keeps the selected row when <Esc> returns to the tree', function()
      vim.fn.writefile({}, dir .. '/file2')
      vim.fn.writefile({}, dir .. '/file3')
      lua('vim.cmd.cd(...)', dir)
      lua([[require('kago.picker').open('tree')]])
      wait(function()
        return lua([[return vim.api.nvim_buf_line_count(0) == 3]])
      end, 'the tree was not loaded')
      vim.rpcrequest(child, 'nvim_input', '/')
      wait(function()
        return mode() == 'i'
      end, 'the prompt was not focused')
      press('<C-n><C-n>')
      local state = press('<Esc>')
      eq({ 3, 0 }, state.cursor)
      assert(state.line:find('file3', 1, true), 'the selection moved to another file')
    end)

    it('lets on_choice open an input', function()
      for keys, choice in pairs({ ['<CR>'] = 'a', ['<Esc>'] = 'nil', ['<C-c>'] = 'nil' }) do
        open([[
          require('kago.picker').ui_select({ 'a' }, {}, function(choice)
            require('kago.input').input({}, function(value)
              _G.calls = { tostring(choice), value }
            end)
          end)
        ]])
        eq('i', press(keys).mode)
        local state = press('new<CR>')
        returns_to(state, { 1, 5 })
        eq({ choice, 'new' }, state.calls)
      end
    end)

    it('lets on_choice open another ui_select', function()
      open([[
        local select = require('kago.picker').ui_select
        select({ 'a' }, {}, function(first)
          select({ 'b' }, {}, function(second)
            _G.calls = { first, second }
          end)
        end)
      ]])
      eq('i', press('<CR>').mode)
      local state = press('<CR>')
      returns_to(state, { 1, 5 })
      eq({ 'a', 'b' }, state.calls)
    end)

    it('lets on_choice start Insert mode', function()
      open([[require('kago.picker').ui_select({ 'a' }, {}, function() vim.cmd.startinsert() end)]])
      press('<CR>')
      eq('abcdeXfghij', press('X').line)
    end)

    it('does not affect later uses of Insert mode', function()
      open([[require('kago.picker').buffers()]])
      press('<Esc>')
      returns_to(press('i<Esc>'), { 1, 4 })
    end)
  end)

  describe('from the explorer filter', function()
    before_each(function()
      lua(
        [[
          local root = ...
          _G.open_filter = function()
            local explorer = require('kago.explorer')
            explorer.open({ root = root })
            vim.keymap.set('i', '<F3>', explorer.close)
            vim.api.nvim_feedkeys('/', 'm', false)
          end
        ]],
        dir
      )
    end)

    it('keeps the cursor when the filter closes the explorer', function()
      for _, keys in ipairs({ '<C-c>', '<F3>', '<Insert><C-c>', '<C-o><C-c>' }) do
        open('_G.open_filter()')
        returns_to(press(keys), { 1, 5 })
      end
    end)

    it('returns to Normal mode when moving to another window', function()
      open('_G.open_filter()')
      eq('n', press('<Cmd>wincmd l<CR>').mode)
      lua('require("kago.explorer").close()')
      set_cursor({ 1, 5 })
      open('_G.open_filter()')
      returns_to(press('<Cmd>call win_gotoid(' .. lua('return _G.origin') .. ')<CR>'), { 1, 5 })
    end)

    it('keeps the mode of a terminal or prompt buffer it is left for', function()
      keeps_mode_of_destination(function()
        open('_G.open_filter()')
      end)
    end)

    it('keeps the cursor when selecting the file already open', function()
      open('_G.open_filter()')
      press('file')
      wait(function()
        press('<CR>')
        return lua('return vim.api.nvim_get_current_win() == _G.origin')
      end, 'the result was not opened')
      returns_to(press('<Ignore>'), { 1, 5 })
    end)
  end)

  describe('from the input', function()
    it('keeps the cursor and cancels in Normal mode when moving to another window', function()
      for _, keys in ipairs(WINDOW_KEYS) do
        lua('_G.calls = {}')
        open(INPUT)
        press(keys)
        wait(function()
          return lua('return #_G.calls > 0')
        end, 'the input was not cancelled')
        local state = press('<Ignore>')
        returns_to(state, { 1, 5 })
        eq({ { value = 'cancelled', mode = 'n', cursor = { 1, 5 } } }, state.calls)
      end
    end)

    it('keeps the mode of a terminal or prompt buffer it is left for', function()
      keeps_mode_of_destination(function()
        open(INPUT)
      end)
    end)

    it('stays in Insert mode when another prompt takes over', function()
      open([[
        require('kago.input').input({}, function() end)
        vim.keymap.set('i', '<F3>', function()
          require('kago.picker').buffers()
        end)
      ]])
      eq('i', press('<F3>').mode)
      returns_to(press('<Esc>'), { 1, 5 })
    end)

    it('keeps the cursor and calls on_confirm once in Normal mode', function()
      for keys, value in pairs({
        ['<CR>'] = 'foo',
        ['<Esc>'] = 'cancelled',
        ['<C-c>'] = 'cancelled',
        ['<C-o><Esc>'] = 'cancelled',
      }) do
        lua('_G.calls = {}')
        open(INPUT)
        local state = press(keys)
        returns_to(state, { 1, 5 })
        eq({ { value = value, mode = 'n', cursor = { 1, 5 } } }, state.calls)
      end
    end)

    it('applies keys typed right after confirming to the caller window', function()
      open(INPUT)
      eq('abcdeghij', press('<CR>x').line)
    end)

    it('returns to Insert mode when opened from it', function()
      vim.rpcrequest(child, 'nvim_input', 'i')
      for _, prefix in ipairs({ '', '<C-o>' }) do
        lua('_G.calls = {}')
        vim.rpcrequest(child, 'nvim_input', prefix)
        open(INPUT)
        local state = press('<CR>')
        eq({ cursor = { 1, 5 }, mode = 'i' }, { cursor = state.cursor, mode = state.mode })
        eq({ { value = 'foo', mode = 'i', cursor = { 1, 5 } } }, state.calls)
      end
      open(INPUT)
      eq('i', press('<Cmd>wincmd p<CR>').mode)
    end)

    it('lets on_confirm open another input', function()
      open([[
        local input = require('kago.input').input
        input({}, function(first)
          input({}, function(second)
            _G.calls = { first, second }
          end)
        end)
      ]])
      press('one<CR>')
      local state = press('two<CR>')
      returns_to(state, { 1, 5 })
      eq({ 'one', 'two' }, state.calls)
    end)

    it('lets on_confirm start Insert mode', function()
      open([[require('kago.input').input({}, function() vim.cmd.startinsert() end)]])
      press('<CR>')
      eq('abcdeXfghij', press('X').line)
    end)
  end)
end)
