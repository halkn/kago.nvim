local helpers = require('tests.helpers')
local scratch = helpers.scratch
local feed = helpers.feed

-- Not from 'runtimepath', where the user's config or another plugin may have a file of the same name.
local dir = vim.fs.joinpath(
  vim.fs.dirname(vim.fs.dirname(vim.fs.abspath(assert(debug.getinfo(1, 'S')).source:sub(2)))),
  'lsp'
)

---@param name string
---@return kago.distro.lsp.Config
local function load_lsp(name)
  return dofile(vim.fs.joinpath(dir, name .. '.lua'))
end

local T = helpers.new_set()

-- vim.lsp.enable() loads lsp/<name>.lua only once a matching filetype appears,
-- so an error inside one stays hidden until that language is opened. Loading
-- them here surfaces it. The servers are not started; that needs their binaries.
T['every server has a config that loads'] = function()
  local names = {}
  for path in vim.fs.dir(dir) do
    table.insert(names, (path:gsub('%.lua$', '')))
  end
  local servers = vim.deepcopy(require('kago.distro._internal.lsp').servers)
  table.sort(names)
  table.sort(servers)
  assert(vim.deep_equal(names, servers), vim.inspect({ files = names, servers = servers }))
  for _, name in ipairs(names) do
    assert(load_lsp(name).cmd, name .. ' has no cmd')
  end
end

T['gopls leaves formatting to others'] = function()
  ---@type { server_capabilities: lsp.ServerCapabilities }
  local client = {
    server_capabilities = {
      documentFormattingProvider = true,
      documentRangeFormattingProvider = true,
    },
  }
  local on_init = load_lsp('gopls').on_init --[[@as fun(client: table)]]
  on_init(client)
  assert(not client.server_capabilities.documentFormattingProvider, 'gopls formats')
  assert(not client.server_capabilities.documentRangeFormattingProvider, 'gopls range-formats')
end

T['ruff leaves hover to the type checker'] = function()
  ---@type { server_capabilities: lsp.ServerCapabilities }
  local client = { server_capabilities = { hoverProvider = true } }
  local on_init = load_lsp('ruff').on_init --[[@as fun(client: table)]]
  on_init(client)
  assert(not client.server_capabilities.hoverProvider, 'ruff answers hover')
end

T['the Python servers run through uv in a uv project'] = function()
  local rpc = require('vim.lsp.rpc') --[[@as table<string, any>]]
  local original = rpc.start
  ---@type string[]
  local got = {}
  rpc.start = function(cmd)
    table.insert(got, cmd[1])
  end
  local plain, project = vim.fn.tempname(), vim.fn.tempname()
  vim.fn.mkdir(plain)
  vim.fn.mkdir(project .. '/.venv', 'p')
  local ok, err = pcall(function()
    for _, name in ipairs({ 'pyright', 'ruff' }) do
      local cmd = load_lsp(name).cmd --[[@as fun(dispatchers: table, config: table)]]
      for _, root in ipairs({ plain, project }) do
        cmd({}, { root_dir = root })
      end
    end
  end)
  rpc.start = original
  vim.fn.delete(plain, 'rf')
  vim.fn.delete(project, 'rf')
  assert(ok, err)
  assert(vim.deep_equal(got, { 'pyright-langserver', 'uv', 'ruff', 'uv' }), vim.inspect(got))
end

---@param path string
local function write_executable(path)
  vim.fn.mkdir(vim.fs.dirname(path), 'p')
  vim.fn.writefile({ '#!/bin/sh' }, path)
  assert(vim.uv.fs_chmod(path, 493))
end

-- Runs with a fake `uv` and the given commands as the whole of PATH, and records what each of the
-- servers for prose and shell would start.
---@param on_path string[]
---@param run fun(base: string, started: fun(name: string, root: string?): string[]?)
local function with_tools(on_path, run)
  local rpc = require('vim.lsp.rpc') --[[@as table<string, any>]]
  local original_start, original_path = rpc.start, vim.env.PATH
  local base = vim.fn.tempname()
  for _, name in ipairs(on_path) do
    write_executable(vim.fs.joinpath(base, 'bin', name))
  end
  ---@type string[]?
  local got
  rpc.start = function(cmd)
    got = cmd
  end
  vim.env.PATH = base .. '/bin'
  local ok, err = pcall(run, base, function(name, root)
    got = nil
    local cmd = load_lsp(name).cmd --[[@as fun(dispatchers: table, config: table)]]
    cmd({}, { root_dir = root })
    return got
  end)
  rpc.start, vim.env.PATH = original_start, original_path
  vim.fn.delete(base, 'rf')
  assert(ok, err)
end

local tools = { 'rumdl', 'ryl', 'shuck' }

---@param got string[]?
---@param want string[]?
local function assert_cmd(got, want)
  assert(vim.deep_equal(got, want), vim.inspect({ got = got, want = want }))
end

T['rumdl, ryl and shuck run from the .venv that has them'] = function()
  with_tools({ 'uv', 'rumdl', 'ryl', 'shuck' }, function(base, started)
    local project = base .. '/project'
    vim.fn.mkdir(project .. '/.git', 'p')
    vim.fn.mkdir(project .. '/docs', 'p')
    for _, name in ipairs(tools) do
      write_executable(vim.fs.joinpath(project, '.venv/bin', name))
      local venv = project .. '/.venv'
      local want = { 'uv', 'run', '--no-config', '--no-project', '--python', venv, name, 'server' }
      assert_cmd(started(name, project), want)
      -- A config file further down makes that directory the root.
      assert_cmd(started(name, project .. '/docs'), want)
    end
  end)
end

T['rumdl, ryl and shuck run from the node_modules that has them'] = function()
  with_tools({ 'uv', 'pnpm', 'rumdl', 'ryl', 'shuck' }, function(base, started)
    local project = base .. '/project'
    local package = project .. '/packages/a'
    vim.fn.mkdir(project .. '/.git', 'p')
    vim.fn.mkdir(package, 'p')
    for _, name in ipairs(tools) do
      local shared = vim.fs.joinpath(project, 'node_modules/.bin', name)
      write_executable(shared)
      assert_cmd(started(name, project), { shared, 'server' })
      assert_cmd(started(name, package), { shared, 'server' })
      -- A package of the workspace can have its own version.
      local own = vim.fs.joinpath(package, 'node_modules/.bin', name)
      write_executable(own)
      assert_cmd(started(name, package), { own, 'server' })
    end
  end)
end

T['rumdl, ryl and shuck prefer .venv to node_modules, if uv is there to run it'] = function()
  for _, has_uv in ipairs({ true, false }) do
    with_tools(has_uv and { 'uv' } or {}, function(base, started)
      local project = base .. '/project'
      for _, name in ipairs(tools) do
        local in_node_modules = vim.fs.joinpath(project, 'node_modules/.bin', name)
        write_executable(in_node_modules)
        write_executable(vim.fs.joinpath(project, '.venv/bin', name))
        local got = started(name, project) or {}
        assert(got[1] == (has_uv and 'uv' or in_node_modules), vim.inspect(got))
      end
    end)
  end
end

T['rumdl, ryl and shuck run from PATH when the project does not have them'] = function()
  with_tools({ 'uv', 'rumdl', 'ryl', 'shuck' }, function(base, started)
    local plain, project = base .. '/plain', base .. '/outer/project'
    vim.fn.mkdir(plain, 'p')
    vim.fn.mkdir(project .. '/.git', 'p')
    vim.fn.mkdir(project .. '/.venv/bin', 'p')
    vim.fn.writefile({}, project .. '/uv.lock')
    for _, name in ipairs(tools) do
      -- Outside the repository, so they do not belong to the project.
      write_executable(vim.fs.joinpath(base, 'outer/.venv/bin', name))
      write_executable(vim.fs.joinpath(base, 'outer/node_modules/.bin', name))
      for _, root in ipairs({ plain, project }) do
        assert_cmd(started(name, root), { name, 'server' })
      end
      assert_cmd(started(name, nil), { name, 'server' })
    end
  end)
end

T['rumdl, ryl and shuck run from PATH without uv'] = function()
  with_tools(tools, function(base, started)
    for _, name in ipairs(tools) do
      write_executable(vim.fs.joinpath(base, 'project/.venv/bin', name))
      assert_cmd(started(name, base .. '/project'), { name, 'server' })
    end
  end)
end

T['rumdl, ryl and shuck are skipped when they are not installed'] = function()
  with_tools({ 'uv' }, function(base, started)
    for _, name in ipairs(tools) do
      assert_cmd(started(name, base), nil)
    end
  end)
end

T['mise attaches only when it has the lsp command'] = function()
  scratch({ '' })
  local lib = vim --[[@as table]]
  local original = lib.system
  ---@param stdout string
  ---@return boolean
  local function attaches(stdout)
    lib.system = function(_, _, on_exit)
      on_exit({ code = 0, stdout = stdout })
    end
    local attached = false
    local root_dir = load_lsp('mise').root_dir --[[@as fun(bufnr: integer, on_dir: fun())]]
    local ok, err = pcall(root_dir, vim.api.nvim_get_current_buf(), function()
      attached = true
    end)
    lib.system = original
    assert(ok, err)
    vim.wait(20)
    return attached
  end
  assert(attaches('Usage: mise lsp'))
  assert(not attaches('Usage: mise run [TASK]'))
end

---@class test_lsp.Server
---@field capabilities table
---@field results? table<string, any> result by method
---@field errors? table<string, lsp.ResponseError> error by method
---@field config? table more fields for vim.lsp.start()

-- Starts a fake server for the current buffer and records the requests it gets.
---@param name string
---@param server test_lsp.Server
---@return integer client_id
---@return { method: string, params: table }[] requests
local function start_server(name, server)
  local requests = {}
  local config = vim.tbl_extend('force', {
    name = name,
    cmd = function(dispatchers)
      local closing = false
      return {
        request = function(method, params, callback)
          table.insert(requests, { method = method, params = params })
          -- A real server answers later; a synchronous answer reaches complete()
          -- while the completion function still holds the textlock (E565).
          vim.schedule(function()
            if method == 'initialize' then
              callback(nil, { capabilities = server.capabilities })
            else
              callback((server.errors or {})[method], (server.results or {})[method])
            end
          end)
          return true, #requests
        end,
        notify = function()
          return true
        end,
        is_closing = function()
          return closing
        end,
        terminate = function()
          closing = true
          dispatchers.on_exit(0, 15)
        end,
      } --[[@as vim.lsp.rpc.Client]]
    end,
  }, server.config or {}) --[[@as vim.lsp.ClientConfig]]
  local client_id = assert(vim.lsp.start(config), name .. ' did not start')
  assert(
    vim.wait(1000, function()
      return #vim.lsp.get_clients({ id = client_id, bufnr = 0 }) > 0
    end),
    name .. ' did not attach'
  )
  return client_id, requests
end

---@param client_id integer
local function stop_server(client_id)
  assert(vim.lsp.get_client_by_id(client_id)):stop(true)
  assert(
    vim.wait(1000, function()
      return vim.lsp.get_client_by_id(client_id) == nil
    end),
    'server did not stop'
  )
end

---@param requests { method: string }[]
---@param method string
---@return integer
local function count(requests, method)
  return #vim.tbl_filter(function(request)
    return request.method == method
  end, requests)
end

---@param run fun()
---@return string[] messages passed to vim.notify
local function notifications(run)
  local original, got = vim.notify, {}
  vim.notify = function(msg)
    table.insert(got, msg)
  end
  local ok, err = pcall(run)
  vim.notify = original
  assert(ok, err)
  return got
end

local function edit_file()
  local path = vim.fn.tempname()
  vim.cmd.edit(path)
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'alpha' })
  return path
end

-- Closes the buffer first: Neovim watches the files of open buffers and reports a deleted one (E211).
---@param path string
local function delete_file(path)
  vim.cmd('bwipeout!')
  vim.fn.delete(path)
end

T['lsp format applies the server-declared code actions'] = function()
  scratch({ 'alpha' })
  vim.api.nvim_buf_set_name(0, vim.fn.tempname())
  local client_id, requests = start_server('format', {
    capabilities = { codeActionProvider = true, documentFormattingProvider = true },
    results = { ['textDocument/codeAction'] = {} },
    config = { format_code_actions = { 'source.smoke.a', 'source.smoke.b' } },
  })
  feed(vim.g.maplocalleader .. 'f')
  stop_server(client_id)
  local kinds = {}
  for _, request in ipairs(requests) do
    if request.method == 'textDocument/codeAction' then
      table.insert(kinds, request.params.context.only[1])
    end
  end
  assert(vim.deep_equal(kinds, { 'source.smoke.a', 'source.smoke.b' }), vim.inspect(kinds))
  assert(count(requests, 'textDocument/formatting') == 1, 'not formatted')
end

T['a code action that the server rejects is reported'] = function()
  local path = edit_file()
  local client_id = start_server('reject', {
    capabilities = { codeActionProvider = true, documentFormattingProvider = true },
    errors = { ['textDocument/codeAction'] = { code = -32603, message = 'cannot fix' } },
    config = { format_code_actions = { 'source.smoke' } },
  })
  local got = notifications(function()
    vim.cmd('silent write')
  end)
  stop_server(client_id)
  delete_file(path)
  assert(#got == 1 and got[1]:find('cannot fix', 1, true), vim.inspect(got))
end

T['a buffer is formatted on save, also after setup() runs again'] = function()
  local path = edit_file()
  local client_id, requests = start_server('format', {
    capabilities = { documentFormattingProvider = true },
  })
  vim.cmd('silent write')
  local first = count(requests, 'textDocument/formatting')
  require('kago.distro._internal.lsp').setup()
  vim.cmd('silent write')
  local second = count(requests, 'textDocument/formatting')
  stop_server(client_id)
  delete_file(path)
  assert(first == 1 and second == 2, vim.inspect({ first, second }))
end

T['a stopped server takes its formatting and highlights with it'] = function()
  local path = edit_file()
  local stopped, requests = start_server('both', {
    capabilities = { documentFormattingProvider = true, documentHighlightProvider = true },
  })
  local kept = start_server('other', { capabilities = { hoverProvider = true } })
  vim.api.nvim_exec_autocmds('CursorHold', { buf = 0 })
  assert(count(requests, 'textDocument/documentHighlight') == 1, 'references not requested')
  stop_server(stopped)
  local got = notifications(function()
    vim.cmd('silent write')
    vim.api.nvim_exec_autocmds('CursorHold', { buf = 0 })
  end)
  stop_server(kept)
  delete_file(path)
  assert(#got == 0, vim.inspect(got))
end

---@param filetype string
---@return integer client_id
local function start_completion_server(filetype)
  scratch({ '' })
  vim.api.nvim_buf_set_name(0, vim.fn.tempname())
  vim.cmd('noautocmd setlocal filetype=' .. filetype)
  return (
    start_server('completion', {
      capabilities = { completionProvider = {} },
      results = {
        ['textDocument/completion'] = {
          { label = 'smoke_fn', insertTextFormat = 2, insertText = 'smoke_fn(${1:arg})' },
        },
      },
    })
  )
end

T["lsp completion replaces 'autocomplete' outside markdown"] = function()
  for filetype, want in pairs({ lua = false, markdown = true }) do
    local client_id = start_completion_server(filetype)
    local attached = vim.api.nvim_get_option_value('autocomplete', {})
    stop_server(client_id)
    local detached = vim.api.nvim_get_option_value('autocomplete', {})
    assert(attached == want, ("%s: 'autocomplete' while attached: %s"):format(filetype, attached))
    assert(detached, ("%s: 'autocomplete' after detach: %s"):format(filetype, detached))
  end
end

-- Accepting through <Tab> has to reach vim.lsp.completion's CompleteDone
-- handler, which is what expands the snippet a plain insert would leave raw.
T['lsp completion accepted with <Tab> expands the snippet'] = function()
  local client_id = start_completion_server('lua')
  -- The wait sits inside the key sequence: the menu only opens once the
  -- scheduled response is processed, still in Insert mode.
  -- The asynchronous answer starts its own complete() call, which must not
  -- insert an item before <Tab> accepts one.
  local shown
  vim.keymap.set('i', '<Plug>(smoke-wait-pum)', function()
    vim.wait(1000, function()
      return vim.fn.pumvisible() == 1
    end)
    shown = vim.api.nvim_get_current_line()
  end)
  feed('Asmo<Plug>(smoke-wait-pum)<Tab><Esc>')
  vim.keymap.del('i', '<Plug>(smoke-wait-pum)')
  stop_server(client_id)
  assert(shown == 'smo', 'item inserted before accepting: ' .. tostring(shown))
  local line = vim.api.nvim_get_current_line()
  assert(line == 'smoke_fn(arg)', 'wrong line: ' .. line)
end

return T
