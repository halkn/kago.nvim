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
---@param before string? Lua to run before the probe
---@return { maps: string[] }
local function state_with(runtimepath, before)
  ---@type string[]
  local command = { vim.v.progpath, '--clean', '--headless', '-n', '-i', 'NONE' }
  for _, path in ipairs(runtimepath) do
    vim.list_extend(command, { '--cmd', 'set runtimepath+=' .. vim.fn.fnameescape(path) })
  end
  vim.list_extend(command, { '-c', 'lua ' .. (before or ''), '-c', 'lua ' .. probe, '-c', 'qa!' })
  local out = vim.system(command, { env = { NVIM_LOG_FILE = '/dev/null' }, text = true }):wait()
  assert(out.code == 0, out.stderr)
  return vim.json.decode(assert(out.stdout))
end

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

  -- Shows that the probe would notice the runtime files if they were loaded.
  it('would load its ftplugins from the runtimepath', function()
    local maps = state_with({ root, root .. '/distro/after' }).maps
    assert(vim.list_contains(maps, 'n q'), 'the help ftplugin was not detected')
    assert(not vim.list_contains(state_with({ root }).maps, 'n q'))
  end)
end)
