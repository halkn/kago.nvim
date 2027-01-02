---@param dir string
---@return string[]
local function lua_files(dir)
  return vim.fn.glob(dir .. '/**/*.lua', false, true)
end

---@param path string
---@return string
local function read(path)
  return table.concat(vim.fn.readfile(path), '\n')
end

---@param path string
---@return string
local function module_of(path)
  local module = assert(path:match('^lua/kago/([%w_]+)'), path)
  return module
end

---@param problems string[]
---@param fix string
local function expect_none(problems, fix)
  assert(#problems == 0, '\n' .. table.concat(problems, '\n') .. '\n' .. fix)
end

local sources = lua_files('lua')
local all_lua = vim
  .iter({ sources, lua_files('distro'), lua_files('tests'), lua_files('.claude/skills') })
  :flatten()
  :totable()

describe('source conventions', function()
  it('finds the files to check', function()
    assert(#sources > 0 and #all_lua > #sources)
  end)

  it('modules do not require each other', function()
    local problems = {}
    for _, path in ipairs(sources) do
      local module = module_of(path)
      for target in read(path):gmatch('require%(?%s*[\'"]kago%.([%w_.]+)') do
        local owner = assert(target:match('^[%w_]+'))
        local private = target:find('%._internal') ~= nil
        local allowed = owner == module
          or owner == '_internal'
          or (module == 'distro' and not private)
        if not allowed then
          table.insert(problems, ('%s requires kago.%s'):format(path, target))
        end
      end
    end
    expect_none(
      problems,
      'A module uses only its own files and kago._internal. Only kago.distro uses other modules, and '
        .. 'not their _internal.'
    )
  end)

  it('locals have no underscore prefix', function()
    local problems = {}
    for _, path in ipairs(all_lua) do
      for number, line in ipairs(vim.fn.readfile(path)) do
        if line:find('^%s*local%s+_%w') or line:find('^%s*local%s+function%s+_') then
          table.insert(problems, ('%s:%d: %s'):format(path, number, vim.trim(line)))
        end
      end
    end
    expect_none(problems, 'A local is private already. Drop the underscore.')
  end)

  local identifiers = {
    {
      kind = 'augroup',
      pattern = "nvim_create_augroup%(%s*'([^']+)'",
      prefix = 'kago_',
      kept = { 'kago-explorer' },
    },
    {
      kind = 'namespace',
      pattern = "nvim_create_namespace%(%s*'([^']+)'",
      prefix = 'kago_',
      kept = {},
    },
    {
      kind = 'filetype',
      pattern = "%.filetype%s*=%s*'([^']+)'",
      prefix = 'kago-',
      kept = { 'picker_list', 'picker_prompt' },
    },
    {
      kind = 'highlight',
      pattern = "nvim_set_hl%(%s*0,%s*'([^']+)'",
      prefix = 'Kago',
      kept = { 'PickerHiddenCursor', 'PickerMatch' },
    },
  }

  it('runtime identifiers carry the name of their module', function()
    local problems = {}
    for _, path in ipairs(sources) do
      local module = module_of(path)
      local text = read(path)
      for _, identifier in ipairs(identifiers) do
        local prefix = identifier.prefix
          .. (identifier.kind == 'highlight' and module:gsub('^%l', string.upper) or module)
        for name in text:gmatch(identifier.pattern) do
          if not vim.list_contains(identifier.kept, name) and not vim.startswith(name, prefix) then
            table.insert(problems, ('%s: %s should start with %s'):format(path, name, prefix))
          end
        end
      end
    end
    expect_none(
      problems,
      'Use Kago<Module><Role> for highlights, kago-<module>-<role> for filetypes and '
        .. 'kago_<module>_<role> for augroups and namespaces. Do not rename an existing identifier.'
    )
  end)

  it('identifiers that predate the naming rule keep their names', function()
    local text = table.concat(vim.tbl_map(read, sources), '\n')
    local problems = {}
    for _, identifier in ipairs(identifiers) do
      local names = vim.iter(text:gmatch(identifier.pattern)):totable()
      for _, name in ipairs(identifier.kept) do
        if not vim.list_contains(names, name) then
          table.insert(problems, ('%s %s is gone'):format(identifier.kind, name))
        end
      end
    end
    expect_none(
      problems,
      'User configs refer to these names, so do not rename them. If the feature itself is removed, '
        .. 'remove the name from this list.'
    )
  end)

  it('diagnostics are not suppressed', function()
    local problems = {}
    for _, path in ipairs(all_lua) do
      if read(path):find('@diagnostic' .. ' disable', 1, true) then
        table.insert(problems, path)
      end
    end
    expect_none(problems, 'Fix the warning. A warning about a type needs an annotation or a cast.')
  end)

  it('comments and user documents are in English', function()
    -- UTF-8 lead bytes of U+3000 to U+9FFF: kana, kanji and their punctuation.
    local japanese = '[\227-\233]'
    local problems = {}
    for _, path in ipairs(all_lua) do
      for number, line in ipairs(vim.fn.readfile(path)) do
        if line:find('%-%-.*' .. japanese) then
          table.insert(problems, ('%s:%d: %s'):format(path, number, vim.trim(line)))
        end
      end
    end
    for _, path in ipairs({ 'README.md', 'CONTRIBUTING.md', 'doc/kago.txt', 'doc/kago-distro.txt' }) do
      if read(path):find(japanese) then
        table.insert(problems, path)
      end
    end
    expect_none(problems, 'Write these in English. AGENTS.md and docs/ are in Japanese.')
  end)

  it('kago.distro has no JavaScript servers or parsers', function()
    local names = vim.list_extend(
      vim.deepcopy(require('kago.distro._internal.lsp').servers),
      require('kago.distro._internal.plugins.treesitter').parsers
    )
    local banned = {
      'javascript',
      'typescript',
      'tsx',
      'jsx',
      'jsdoc',
      'ts_ls',
      'tsgo',
      'vtsls',
      'denols',
      'eslint',
      'biome',
      'oxlint',
    }
    local problems = vim.tbl_filter(function(name)
      return vim.list_contains(banned, name)
    end, names)
    expect_none(problems, 'Remove these. The author hardly writes JavaScript.')
  end)

  it('kago.distro has no parsers that Neovim bundles', function()
    local bundled = {}
    for _, path in ipairs(vim.api.nvim_get_runtime_file('parser/*', true)) do
      bundled[vim.fn.fnamemodify(path, ':t:r')] = true
    end
    assert(bundled.lua, 'the bundled parsers were not found')
    local problems = vim.tbl_filter(function(name)
      return bundled[name] ~= nil
    end, require('kago.distro._internal.plugins.treesitter').parsers)
    expect_none(
      problems,
      'Remove these from M.parsers. The parsers bundled with Neovim are enough.'
    )
  end)

  it('kago.distro.setup() takes no arguments', function()
    local info = assert(debug.getinfo(require('kago.distro').setup, 'u'))
    assert(
      info.nparams == 0 and not info.isvararg,
      'Remove the parameters of setup(). It promises to take no options, see '
        .. ':help kago-distro-contract. Change the value itself, or override it after setup().'
    )
  end)
end)
