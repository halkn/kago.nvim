-- Installing the plugin must not start the distribution. The distribution itself is tested in distro/tests/.
local eq = require('mini.test').expect.equality

local probe = [[
  local state = { options = {}, maps = {}, autocmds = {} }
  for name, info in pairs(vim.api.nvim_get_all_options_info()) do
    if name ~= 'runtimepath' then
      state.options[name] = tostring(vim.api.nvim_get_option_value(name, {}))
    end
  end
  vim.cmd('help')
  for _, mode in ipairs({ 'n', 'x', 's', 'o', 'i', 'c', 't' }) do
    for _, maps in ipairs({ vim.api.nvim_get_keymap(mode), vim.api.nvim_buf_get_keymap(0, mode) }) do
      for _, map in ipairs(maps) do
        table.insert(state.maps, mode .. ' ' .. map.lhs)
      end
    end
  end
  for _, autocmd in ipairs(vim.api.nvim_get_autocmds({})) do
    table.insert(state.autocmds, autocmd.event .. ' ' .. (autocmd.group_name or ''))
  end
  state.lsp = vim.api.nvim_get_runtime_file('lsp/*.lua', true)
  table.sort(state.maps)
  table.sort(state.autocmds)
  io.write(vim.json.encode(state))
]]

---@param runtimepath string[]
---@param code string Lua that writes JSON to stdout
---@return any
local function run_clean(runtimepath, code)
  ---@type string[]
  local command = { vim.v.progpath, '--clean', '--headless', '-n', '-i', 'NONE' }
  for _, path in ipairs(runtimepath) do
    vim.list_extend(command, { '--cmd', 'set runtimepath+=' .. vim.fn.fnameescape(path) })
  end
  vim.list_extend(command, { '-c', 'lua ' .. code, '-c', 'qa!' })
  local out = vim.system(command, { env = { NVIM_LOG_FILE = '/dev/null' }, text = true }):wait()
  assert(out.code == 0, out.stderr)
  return vim.json.decode(assert(out.stdout))
end

---@param runtimepath string[]
---@param before string? Lua to run before the probe
---@return { maps: string[] }
local function state_with(runtimepath, before)
  return run_clean(runtimepath, (before or '') .. '\n' .. probe)
end

-- The other plugins are not installed here, so the parts that need them fail. The parts that set
-- options do not need them.
local redundant_options = [[
  local function set_options()
    local set = {}
    for name in pairs(vim.api.nvim_get_all_options_info()) do
      local info = vim.api.nvim_get_option_info2(name, {})
      if info.was_set then
        set[name] = info.default
      end
    end
    return set
  end
  local before = set_options()
  vim.pack.add = function() end
  vim.notify = function() end
  require('kago.distro').setup()
  local result = { set = 0, redundant = {}, failures = {} }
  for name, default in pairs(set_options()) do
    if before[name] == nil then
      result.set = result.set + 1
      if vim.api.nvim_get_option_value(name, {}) == default then
        table.insert(result.redundant, name)
      end
    end
  end
  for _, failure in ipairs(require('kago.distro').status.failures) do
    if not vim.startswith(failure, 'plugins.') then
      table.insert(result.failures, failure)
    end
  end
  table.sort(result.redundant)
  io.write(vim.json.encode(result))
]]

describe('distribution boundary', function()
  local root = vim.fn.getcwd()

  it('has no runtime directory at the root of the plugin', function()
    local names = '{after,autoload,colors,compiler,ftdetect,ftplugin,indent,keymap,lsp,parser,'
      .. 'plugin,queries,syntax}'
    eq({}, vim.fn.glob(root .. '/' .. names, false, true), {
      fail_reason = 'Neovim would load these as soon as the plugin is installed. Move them to distro/.',
    })
  end)

  it('does nothing when kago.distro is only required', function()
    eq(state_with({}), state_with({ root }, "require('kago.distro')"))
  end)

  it('sets no option to its default', function()
    -- The TUI asks the terminal for 'background', so its value depends on where Neovim starts.
    local explicit = { 'background' }
    local got = run_clean({ root }, redundant_options)
    eq({}, got.failures)
    assert(got.set > #explicit, 'setup() set no options')
    eq(explicit, got.redundant, {
      fail_reason = 'Remove the options that setup() sets to their default: '
        .. table.concat(got.redundant, ', ')
        .. '. Only if the value changes with the environment Neovim starts in, add the option to '
        .. '`explicit` instead.',
    })
  end)

  -- Shows that the probe would notice the runtime files if they were loaded.
  it('would load its ftplugins from the runtimepath', function()
    local maps = state_with({ root, root .. '/distro/after' }).maps
    assert(vim.list_contains(maps, 'n q'), 'the help ftplugin was not detected')
    assert(not vim.list_contains(state_with({ root }).maps, 'n q'))
  end)
end)
