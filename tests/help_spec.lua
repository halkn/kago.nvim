-- Keeps doc/ in step with the code. The defaults of kago.distro are compared in a Neovim where the
-- other plugins are stubs, so that this needs no network.
local eq = require('mini.test').expect.equality

local root = vim.fn.getcwd()
local manuals = vim.fn.glob('doc/*.txt', false, true)

---@param path string
---@return string[]
local function read(path)
  return vim.fn.readfile(path)
end

---@param tag string
---@return string[] # the lines from a tag to the next separator
local function section(tag)
  local lines = {}
  local inside = false
  for _, line in ipairs(read('doc/kago-distro.txt')) do
    if inside and line:find('^[=-]+$') then
      break
    end
    inside = inside or line:find('*' .. tag .. '*', 1, true) ~= nil
    if inside then
      lines[#lines + 1] = line
    end
  end
  assert(#lines > 0, 'no section ' .. tag)
  return lines
end

---@param tag string
---@param pattern string
---@return string[] # sorted captures of the lines that match
local function listed(tag, pattern)
  local found = {}
  for _, line in ipairs(section(tag)) do
    found[#found + 1] = line:match(pattern)
  end
  assert(#found > 0, 'nothing is listed under ' .. tag)
  table.sort(found)
  return found
end

---@param lines string[]
---@return string[] # the Lua code blocks
local function examples(lines)
  local blocks = {}
  ---@type string[]?
  local block
  for _, line in ipairs(lines) do
    if block and line:find('^%S') then
      blocks[#blocks + 1] = table.concat(block, '\n')
      block = nil
    end
    if block then
      block[#block + 1] = line
    elseif line:find('>lua$') then
      block = {}
    end
  end
  assert(#blocks > 0, 'no examples found')
  return blocks
end

---@param code string Lua that writes JSON to stdout
---@return any
local function run_clean(code)
  local script = vim.fn.tempname() .. '.lua'
  vim.fn.writefile(vim.split(code, '\n'), script)
  local out = vim
    .system({
      vim.v.progpath,
      '--clean',
      '--headless',
      '-n',
      '-i',
      'NONE',
      '--cmd',
      'set runtimepath+=' .. vim.fn.fnameescape(root),
      '-l',
      script,
    }, { env = { NVIM_LOG_FILE = '/dev/null' }, text = true })
    :wait()
  vim.fn.delete(script)
  assert(out.code == 0, out.stderr)
  return vim.json.decode(assert(out.stdout))
end

-- A stub answers every index and call with itself.
local start_distro = [[
  vim.g.mapleader, vim.g.maplocalleader = ';', '\\'
  local stub = setmetatable({}, {
    __index = function(self) return self end,
    __call = function(self) return self end,
  })
  for _, name in ipairs({ 'atlas', 'dial.augend', 'dial.config', 'nvim-treesitter' }) do
    package.preload[name] = function() return stub end
  end
  -- Its functions are used as mappings.
  package.preload['gitsigns'] = function()
    return setmetatable({}, { __index = function() return function() end end })
  end
  local plugins = {}
  vim.pack.add = function(specs) vim.list_extend(plugins, specs) end
  local colorscheme = vim.cmd.colorscheme
  vim.cmd.colorscheme = function() end
  local function mappings()
    local found = {}
    for _, mode in ipairs({ 'n', 'x', 's', 'o', 'i', 'c', 't' }) do
      for _, map in ipairs(vim.api.nvim_get_keymap(mode)) do
        found[mode .. ' ' .. map.lhsraw] = map.callback and tostring(map.callback) or map.rhs
      end
    end
    return found
  end
  local function options()
    local found = {}
    for name in pairs(vim.api.nvim_get_all_options_info()) do
      found[name] = vim.api.nvim_get_option_info2(name, {}).was_set
        and tostring(vim.api.nvim_get_option_value(name, {}))
    end
    return found
  end
  local before = { mappings = mappings(), options = options() }
  require('kago.distro').setup()
  vim.cmd.colorscheme = colorscheme
]]

describe('help', function()
  it('has tags that are unique and links that lead somewhere', function()
    ---@type table<string, boolean>
    local tags = {}
    for _, path in ipairs(vim.api.nvim_get_runtime_file('doc/tags', true)) do
      if vim.startswith(path, assert(vim.env.VIMRUNTIME)) then
        for _, line in ipairs(read(path)) do
          tags[assert(line:match('^[^\t]+'))] = true
        end
      end
    end
    assert(tags['help'], 'the tags of Neovim were not found')
    local problems = {}
    for _, path in ipairs(manuals) do
      for number, line in ipairs(read(path)) do
        for tag in line:gmatch('%*([^%s*|]+)%*') do
          if tags[tag] then
            problems[#problems + 1] = ('%s:%d: *%s* is taken'):format(path, number, tag)
          end
          tags[tag] = true
        end
      end
    end
    for _, path in ipairs(manuals) do
      for number, line in ipairs(read(path)) do
        for tag in line:gmatch('|([^%s|]+)|') do
          if not tags[tag] then
            problems[#problems + 1] = ('%s:%d: |%s| leads nowhere'):format(path, number, tag)
          end
        end
        if vim.fn.strdisplaywidth(line) > 78 then
          problems[#problems + 1] = ('%s:%d: wider than 78 columns'):format(path, number)
        end
      end
    end
    eq({}, problems, { fail_reason = table.concat(problems, '\n') })
  end)

  it('names every option of the modules', function()
    local text = table.concat(read('doc/kago.txt'), '\n')
    for _, module in ipairs({ 'picker', 'notify', 'terminal', 'yankring' }) do
      for option in pairs(require('kago.' .. module).config) do
        assert(
          text:find('`' .. option .. '`', 1, true),
          module .. ' option not in help: ' .. option
        )
      end
    end
  end)

  it('has module examples that run', function()
    for _, code in ipairs(examples(read('doc/kago.txt'))) do
      run_clean('vim.pack.add = function() end\n' .. code .. "\nio.write('true')")
    end
  end)

  it('has distribution examples that work after setup()', function()
    local code = start_distro
      .. table.concat(
        vim.tbl_map(function(block)
          return 'do\n' .. block .. '\nend'
        end, examples(section('kago-distro-customize'))),
        '\n'
      )
    local got = run_clean(code .. [[

      io.write(vim.json.encode({
        updatetime = vim.o.updatetime,
        added = vim.fn.maparg('<Leader>/', 'n') ~= '',
        deleted = vim.fn.maparg('<Leader>G', 'n') == '',
        height = require('kago.picker').config.height_ratio,
        colorscheme = vim.g.colors_name,
        highlight = vim.api.nvim_get_hl(0, { name = 'PickerMatch' }).link,
        format = #vim.api.nvim_get_autocmds({ group = 'kago_distro_lsp', event = 'BufWritePre' }),
        staticcheck = vim.lsp.config.gopls.settings.gopls.staticcheck,
        servers = { vim.lsp.is_enabled('ryl'), vim.lsp.is_enabled('rust_analyzer') },
        code_actions = vim.lsp.config.ruff.format_code_actions,
        netrw = vim.g.loaded_netrwPlugin == nil,
      }))
    ]])
    eq({
      updatetime = 1000,
      added = true,
      deleted = true,
      height = 0.5,
      colorscheme = 'habamax',
      highlight = 'Search',
      format = 0,
      staticcheck = true,
      servers = { false, true },
      code_actions = { 'source.organizeImports.ruff' },
      netrw = true,
    }, got)
  end)

  it('lists the defaults of kago.distro', function()
    local got = run_clean(start_distro .. [[
      local result = {
        failures = require('kago.distro').status.failures,
        mappings = {},
        options = {},
        plugins = vim.tbl_map(function(url) return (url:gsub('^https://github%.com/', '')) end, plugins),
        servers = require('kago.distro._internal.lsp').servers,
        parsers = require('kago.distro._internal.plugins.treesitter').parsers,
      }
      for key, rhs in pairs(mappings()) do
        if before.mappings[key] ~= rhs then
          table.insert(result.mappings, vim.fn.keytrans(key:sub(1, 2)) .. vim.fn.keytrans(key:sub(3)))
        end
      end
      for name, value in pairs(options()) do
        if value and value ~= before.options[name] and name ~= 'runtimepath' then
          table.insert(result.options, name)
        end
      end
      for _, name in ipairs({ 'mappings', 'options', 'plugins', 'servers', 'parsers' }) do
        table.sort(result[name])
      end
      io.write(vim.json.encode(result))
    ]])
    eq({}, got.failures)

    local mappings = {}
    for _, line in ipairs(section('kago-distro-mappings')) do
      local modes, lhs = line:match('^    ([nxsoict]+) +(%S+) +%S')
      if modes and lhs then
        lhs = lhs:gsub('<Leader>', ';'):gsub('<LocalLeader>', '\\')
        for mode in modes:gmatch('.') do
          table.insert(mappings, mode .. '<Space>' .. vim.fn.keytrans(vim.keycode(lhs)))
        end
      end
    end
    table.sort(mappings)
    eq(mappings, got.mappings)

    -- Atlas is a stub here.
    local options = vim.tbl_filter(function(name)
      return name ~= 'laststatus'
    end, listed('kago-distro-options', "^    '(%l+)'"))
    table.insert(options, 'complete')
    table.sort(options)
    eq(options, got.options)

    eq(listed('kago-distro-plugins', '^    (%S+/%S+)'), got.plugins)
    eq(listed('kago-distro-lsp', '^    ([%l_]+)  '), got.servers)
    local parsers = listed('kago-distro-parsers', '^    (%l.*)')
    eq(vim.split(assert(parsers[1]), ' '), got.parsers)
  end)
end)
