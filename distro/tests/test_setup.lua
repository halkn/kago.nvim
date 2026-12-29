-- setup() is over when these cases run, so each one starts another Neovim with its own config.
local helpers = require('tests.helpers')

local T = helpers.new_set()

local root = vim.fs.dirname(
  vim.fs.dirname(vim.fs.dirname(vim.fs.abspath(assert(debug.getinfo(1, 'S')).source:sub(2))))
)

---@param files table<string, string> config files by path relative to the config directory
---@param probe string Lua expression to evaluate after startup
---@return any
local function start(files, probe)
  local home = vim.fn.tempname()
  for name, content in pairs(files) do
    local path = vim.fs.joinpath(home, 'nvim', name)
    vim.fn.mkdir(vim.fs.dirname(path), 'p')
    vim.fn.writefile(vim.split(content, '\n'), path)
  end
  local out = vim
    .system({
      vim.v.progpath,
      '--headless',
      '-n',
      '-i',
      'NONE',
      '--cmd',
      'set runtimepath+=' .. vim.fn.fnameescape(root),
      '-c',
      ('lua io.stdout:write(vim.json.encode(%s))'):format(probe),
      '-c',
      'qa!',
    }, {
      env = {
        NVIM_APPNAME = 'nvim',
        NVIM_LOG_FILE = '/dev/null',
        XDG_CONFIG_HOME = home,
        XDG_DATA_HOME = home .. '/data',
        XDG_STATE_HOME = home .. '/state',
        XDG_CACHE_HOME = home .. '/cache',
      },
      text = true,
    })
    :wait(10000)
  vim.fn.delete(home, 'rf')
  assert(out.code == 0, out.stderr)
  return vim.json.decode(assert(out.stdout))
end

T['runtime files of the user win over those of the distribution'] = function()
  local got = start(
    {
      -- Twice, because sourcing the config again must not change the order.
      ['init.lua'] = "require('kago.distro').setup()\nrequire('kago.distro').setup()",
      ['after/ftplugin/gitcommit.lua'] = "vim.bo.spelllang = 'en'",
    },
    [[(function()
    vim.bo.filetype = 'gitcommit'
    local order = {}
    for _, path in ipairs(vim.opt.runtimepath:get()) do
      local name = path:match('/(nvim)$') or path:match('/(nvim/after)$') or path:match('/(distro.*)$')
      if name and (name:find('distro') or vim.startswith(path, vim.fn.stdpath('config'))) then
        table.insert(order, name)
      end
    end
    return { spell = vim.wo.spell, spelllang = vim.bo.spelllang, order = order }
  end)()]]
  )
  assert(got.spell, 'the ftplugin of the distribution did not run')
  assert(got.spelllang == 'en', 'the user setting was replaced by ' .. got.spelllang)
  local want = { 'nvim', 'distro', 'distro/after', 'nvim/after' }
  assert(vim.deep_equal(got.order, want), vim.inspect(got.order))
end

T['a part that fails is reported and leaves the others working'] = function()
  local got = start(
    {
      ['init.lua'] = [[
package.preload['vim._core.ui2'] = function() error('ui2 is gone') end
vim.notify = function(msg) _G.reported = msg end
require('kago.distro').setup()]],
    },
    [[{
    status = require('kago.distro').status,
    reported = _G.reported,
    cmdheight = vim.o.cmdheight,
    autocomplete = vim.o.autocomplete,
    mapped = vim.fn.maparg('<C-b>', 'i') ~= '',
    autocmds = #vim.api.nvim_get_autocmds({ group = 'kago_distro' }),
  }]]
  )
  assert(got.status.done, 'setup() did not finish')
  assert(#got.status.failures == 1, vim.inspect(got.status.failures))
  assert(got.status.failures[1]:find('messages: .*ui2 is gone'), got.status.failures[1])
  assert(got.reported:find('ui2 is gone', 1, true), got.reported)
  assert(got.cmdheight == 1, "'cmdheight' is 0 without ui2")
  assert(got.autocomplete and got.mapped and got.autocmds > 0, vim.inspect(got))
end

T['every LSP server is enabled and the user can override it'] = function()
  local got = start(
    {
      ['init.lua'] = [[
require('kago.distro').setup()
_G.disabled = vim.tbl_filter(function(name)
  return not vim.lsp.is_enabled(name)
end, require('kago.distro._internal.lsp').servers)
vim.lsp.config('gopls', { settings = { gopls = { staticcheck = true } } })
vim.lsp.enable('ryl', false)]],
      ['after/lsp/ruff.lua'] = "return { root_markers = { 'mine' } }",
    },
    [[{
    disabled = _G.disabled,
    gopls = vim.lsp.config.gopls.settings.gopls,
    ruff = vim.lsp.config.ruff.root_markers,
    ryl = vim.lsp.is_enabled('ryl'),
  }]]
  )
  assert(#got.disabled == 0, vim.inspect(got.disabled))
  assert(got.gopls.staticcheck and got.gopls.usePlaceholders, vim.inspect(got.gopls))
  assert(vim.deep_equal(got.ruff, { 'mine' }), vim.inspect(got.ruff))
  assert(not got.ryl, 'ryl is still enabled')
end

return T
