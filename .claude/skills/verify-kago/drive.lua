-- Sends real keys to a separate Neovim and prints what its screen shows. SKILL.md describes the steps.
local here = vim.fs.dirname(vim.fs.abspath(assert(debug.getinfo(1, 'S')).source:sub(2)))
local repo = vim.fs.normalize(vim.fs.joinpath(here, '../../..'))

-- How long the screen has to stay the same before it counts as the result of the keys.
local SETTLED_MS = 200

-- What each step waits for, or the action it takes.
---@type table<string, 'condition'|'action'>
local STEPS = {
  wait = 'condition',
  gone = 'condition',
  mode = 'condition',
  ['until'] = 'condition',
  keys = 'action',
  lua = 'action',
  show = 'action',
}

---@class verify.Options
---@field distro boolean
---@field source string
---@field cwd string?
---@field width integer
---@field height integer
---@field timeout integer Longest wait for one step, in ms

---@class verify.Step
---@field name string
---@field value string

---@class verify.State
---@field screen string[]
---@field cursor integer[] Row and column on the screen
---@field windows string[]
---@field buffer string[]
---@field messages string
---@field mode string

---@param line string
local function say(line)
  io.stdout:write(line, '\n')
  io.stdout:flush()
end

---@param args string[]
---@return verify.Options, verify.Step[]
local function parse(args)
  ---@type verify.Options
  local options = { distro = false, source = repo, width = 100, height = 24, timeout = 5000 }
  ---@type verify.Step[]
  local steps = {}
  for _, arg in ipairs(args) do
    ---@type string?, string?
    local name, value = arg:match('^([%w-]+)=(.*)$')
    value = value or ''
    if arg == '--distro' then
      options.distro = true
    elseif name == '--source' or name == '--cwd' then
      local dir = vim.fs.abspath(value)
      assert(vim.fn.isdirectory(dir) == 1, 'not a directory: ' .. dir)
      options[name:sub(3)] = dir
    elseif name == '--size' then
      ---@type string?, string?
      local width, height = value:match('^(%d+)x(%d+)$')
      assert(width and height, 'expected --size=100x24')
      options.width, options.height = vim.fn.str2nr(width), vim.fn.str2nr(height)
    elseif name == '--timeout' then
      options.timeout = vim.fn.str2nr(value)
      assert(options.timeout > 0, 'expected --timeout=5000')
    elseif arg == 'show' then
      steps[#steps + 1] = { name = 'show', value = '' }
    elseif name and STEPS[name] then
      steps[#steps + 1] = { name = name, value = value }
    else
      error('unknown argument: ' .. arg, 0)
    end
  end
  assert(#steps > 0, 'no steps given; see SKILL.md')
  return options, steps
end

-- A small Git repository, so that every run starts from the same files.
---@param dir string
local function create_fixture(dir)
  vim.fn.mkdir(dir .. '/src', 'p')
  vim.fn.writefile({ 'abcdefghij', 'second line', 'あいうえ' }, dir .. '/alpha.txt')
  vim.fn.writefile({ 'local beta = 1', 'return beta' }, dir .. '/src/beta.lua')
  vim.fn.writefile({ 'return "gamma"' }, dir .. '/src/gamma.lua')
  vim.fn.writefile({ '日本語のファイル' }, dir .. '/日本語abc.md')
  vim.fn.writefile({ 'hidden' }, dir .. '/.hidden')
  vim.fn.writefile({ 'ignored.log' }, dir .. '/.gitignore')
  vim.fn.writefile({ 'ignored' }, dir .. '/ignored.log')
  local identity = { '-c', 'user.name=verify', '-c', 'user.email=verify@example.invalid' }
  for _, command in ipairs({
    { 'init', '-q', '-b', 'main' },
    { 'add', '.' },
    vim.list_extend(identity, { 'commit', '-q', '-m', 'fixture' }),
  }) do
    local result =
      vim.system(vim.list_extend({ 'git' }, command), { cwd = dir, text = true }):wait()
    assert(result.code == 0, result.stderr)
  end
  vim.fn.writefile({ 'local beta = 2', 'return beta' }, dir .. '/src/beta.lua')
  vim.fn.writefile({ 'new' }, dir .. '/untracked.txt')
end

---@param options verify.Options
---@param tmp string
---@return integer channel
local function start(options, tmp)
  local xdg = options.distro and repo .. '/.test-distro' or tmp .. '/xdg'
  local env = {
    XDG_CONFIG_HOME = xdg .. '/config',
    XDG_DATA_HOME = xdg .. '/data',
    XDG_STATE_HOME = xdg .. '/state',
    XDG_CACHE_HOME = xdg .. '/cache',
    NVIM_APPNAME = 'nvim',
    NVIM_LOG_FILE = '/dev/null',
  }
  local command = { vim.v.progpath, '--embed', '-n', '-i', 'NONE' }
  if options.distro then
    -- Without a UI during setup() the distribution does not install the missing parsers.
    vim.list_extend(command, { '--headless', '--cmd', 'let g:kago_verify_distro = v:true' })
  else
    -- --clean also drops the directory where vim.pack installs plugins, which the distribution needs.
    command[#command + 1] = '--clean'
  end
  vim.list_extend(command, {
    '--cmd',
    ('let g:kago_verify_source = %s'):format(vim.fn.string(options.source)),
    '-u',
    here .. '/init.lua',
  })
  local channel = vim.fn.jobstart(command, { rpc = true, cwd = options.cwd, env = env })
  assert(channel > 0, 'could not start Neovim')
  return channel
end

-- Runs in the child.
local CAPTURE = [[
  -- Reads what is drawn already. Forcing a redraw here would hide that a module forgot one.
  local screen = {}
  for row = 1, vim.o.lines do
    local cells = {}
    for col = 1, vim.o.columns do
      cells[col] = vim.fn.screenstring(row, col)
    end
    screen[row] = (table.concat(cells):gsub('%s+$', ''))
  end
  local windows = {}
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    local buf = vim.api.nvim_win_get_buf(win)
    local cursor = vim.api.nvim_win_get_cursor(win)
    if not vim.api.nvim_win_get_config(win).hide then
      windows[#windows + 1] = ('%s %s ft=%s cursor=%d,%d line=%s'):format(
        win == vim.api.nvim_get_current_win() and '*' or ' ',
        vim.fn.fnamemodify(vim.api.nvim_buf_get_name(buf), ':.'),
        vim.bo[buf].filetype,
        cursor[1],
        cursor[2],
        vim.inspect(vim.api.nvim_buf_get_lines(buf, cursor[1] - 1, cursor[1], false)[1])
      )
    end
  end
  local here = vim.fn.screenpos(0, vim.fn.line('.'), vim.fn.col('.'))
  local first = math.max(0, vim.fn.line('.') - 6)
  local buffer = {}
  for i, line in ipairs(vim.api.nvim_buf_get_lines(0, first, first + 12, false)) do
    buffer[i] = ('%4d %s'):format(first + i, line)
  end
  return {
    screen = screen,
    cursor = { here.row, here.col },
    windows = windows,
    buffer = buffer,
    messages = vim.api.nvim_exec2('messages', { output = true }).output,
  }
]]

---@param options verify.Options
---@param steps verify.Step[]
---@param tmp string
local function drive(options, steps, tmp)
  if not options.cwd then
    options.cwd = tmp .. '/project'
    create_fixture(options.cwd)
  end
  local child = start(options, tmp)
  local pid = vim.fn.jobpid(child)
  -- A request to a child that waits for a key never returns, so end the child instead.
  local watchdog = assert(vim.uv.new_timer())
  local hung = false

  ---@param method string
  local function request(method, ...)
    watchdog:start(options.timeout * 2, 0, function()
      hung = true
      vim.uv.kill(pid, 'sigkill')
    end)
    local result = vim.rpcrequest(child, method, ...)
    watchdog:stop()
    return result
  end

  -- Waits until Neovim can run a request and returns the mode.
  ---@return string
  local function ready()
    -- Neovim answers nvim_get_mode only after it has handled the keys sent before.
    local mode = request('nvim_get_mode')
    vim.wait(options.timeout, function()
      mode = request('nvim_get_mode')
      return not mode.blocking
    end, 20)
    if mode.blocking then
      error(('Neovim waits for a key in mode %s; send it with keys='):format(mode.mode), 0)
    end
    return mode.mode
  end

  ---@return verify.State
  local function capture()
    local mode = ready()
    ---@type verify.State
    local state = request('nvim_exec_lua', CAPTURE, {})
    state.mode = mode
    return state
  end

  ---@return verify.State
  local function settled()
    local state = capture()
    local since = vim.uv.now()
    vim.wait(options.timeout, function()
      local latest = capture()
      if not vim.deep_equal(state, latest) then
        state, since = latest, vim.uv.now()
      end
      return vim.uv.now() - since >= SETTLED_MS
    end, 20)
    return state
  end

  local function show()
    local state = settled()
    say(('mode=%s screen_cursor=%d,%d'):format(state.mode, state.cursor[1], state.cursor[2]))
    say('screen:')
    for row, line in ipairs(state.screen) do
      say(('%3d|%s'):format(row, line))
    end
    say('windows (* is current):\n' .. table.concat(state.windows, '\n'))
    say('current buffer:\n' .. table.concat(state.buffer, '\n'))
    if state.messages ~= '' then
      say('messages:\n' .. state.messages)
    end
  end

  ---@param text string
  ---@return boolean
  local function on_screen(text)
    return table.concat(capture().screen, '\n'):find(text, 1, true) ~= nil
  end

  ---@type table<string, fun(value: string): boolean>
  local conditions = {
    wait = on_screen,
    gone = function(text)
      return not on_screen(text)
    end,
    mode = function(mode)
      return ready() == mode
    end,
    ['until'] = function(expression)
      ready()
      return request('nvim_exec_lua', 'return (' .. expression .. ') and true or false', {})
    end,
  }

  ---@type table<string, fun(value: string)>
  local actions = {
    show = show,
    keys = function(keys)
      request('nvim_input', keys)
    end,
    lua = function(code)
      ready()
      request('nvim_exec_lua', code, {})
    end,
  }

  local ok, err = pcall(function()
    -- Errors during startup end in a prompt that would swallow the first key.
    local function dismiss_prompt()
      vim.wait(options.timeout, function()
        local mode = request('nvim_get_mode')
        if mode.mode:sub(1, 1) == 'r' then
          request('nvim_input', '<CR>')
          return false
        end
        return not mode.blocking
      end, 20)
    end
    dismiss_prompt()
    request('nvim_ui_attach', options.width, options.height, { rgb = true })
    dismiss_prompt()
    local messages = capture().messages
    if messages ~= '' then
      say('messages during startup:\n' .. messages)
      request('nvim_command', 'messages clear')
    end
    for _, step in ipairs(steps) do
      say(('\n> %s %s'):format(step.name, step.value))
      if STEPS[step.name] == 'action' then
        actions[step.name](step.value)
      else
        local happened = vim.wait(options.timeout, function()
          return conditions[step.name](step.value)
        end, 20)
        if not happened then
          pcall(show)
          error(
            ('%s=%s did not happen within %d ms'):format(step.name, step.value, options.timeout),
            0
          )
        end
      end
    end
  end)
  watchdog:close()
  vim.fn.jobstop(child)
  vim.fn.jobwait({ child }, options.timeout)
  if not ok then
    error(hung and 'Neovim stopped answering, so it was ended' or err, 0)
  end
end

-- Personal settings of these tools change what the child shows.
vim.env.RIPGREP_CONFIG_PATH = nil
-- A Git hook sets GIT_DIR and others, and the fixture would be committed to that repository.
for name in pairs(vim.fn.environ()) do
  if vim.startswith(name, 'GIT_') then
    vim.env[name] = nil
  end
end
vim.env.GIT_CONFIG_GLOBAL = '/dev/null'
vim.env.GIT_CONFIG_NOSYSTEM = '1'

local tmp = assert(vim.uv.fs_realpath(vim.fs.dirname(vim.fn.tempname()))) .. '/verify-kago'
vim.fn.mkdir(tmp, 'p')
local ok, err = pcall(function()
  local options, steps = parse(arg)
  drive(options, steps, tmp)
end)
vim.fn.delete(tmp, 'rf')
if not ok then
  say('FAILED: ' .. tostring(err))
  vim.cmd.cquit()
end
