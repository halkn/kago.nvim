local eq = require('mini.test').expect.equality

local picker = require('kago.picker')
local ui = require('kago.picker.ui')
local preview = require('kago.picker.preview')

picker.setup()

---@type string[]
local temporary_paths = {}

local function tempname()
  local path = vim.fn.tempname()
  temporary_paths[#temporary_paths + 1] = path
  return path
end

local function feed(keys)
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, false, true), 'x', false)
end

local function float_win(buf)
  return vim.api.nvim_open_win(buf, false, {
    relative = 'editor',
    row = 0,
    col = 0,
    width = 40,
    height = 10,
  })
end

---@return integer
local function float_count()
  local count = 0
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if vim.api.nvim_win_get_config(win).zindex ~= nil then
      count = count + 1
    end
  end
  return count
end

local function nested_select_keeps_its_session()
  local inner, reopened = 'unset', false
  picker.ui_select({ 'a', 'b' }, {}, function()
    picker.ui_select({ 'c', 'd' }, {}, function(value)
      inner = value
    end)
    reopened = true
  end)
  vim.wait(100)
  picker.open('files')
  assert(
    vim.wait(1000, function()
      return reopened
    end),
    'the cancel callback never ran'
  )
  vim.wait(50)
  picker.close()
  assert(
    vim.wait(1000, function()
      return inner ~= 'unset'
    end),
    'the picker opened from a cancel callback lost its callback'
  )
  eq(nil, inner)
  vim.wait(100)
  assert(float_count() == 0, 'closing must not leave picker windows behind')
end

local function sources_open_paths()
  local dir = tempname()
  vim.fn.mkdir(dir, 'p')
  dir = assert(vim.uv.fs_realpath(dir))
  local path = dir .. '/space % # |.txt'
  vim.fn.writefile({ 'first', 'second', 'third' }, path)

  for name, item in pairs({
    files = { text = path },
    tree = { text = path, _tree_node = { is_dir = false } },
    select = { text = path },
    grep = { text = path .. ':2:second' },
    git = { text = path, path = path },
    buffers = { text = path },
  }) do
    vim.cmd('enew!')
    require('kago.picker.sources.' .. name).on_accept(item)
    assert(vim.api.nvim_buf_get_name(0) == path, name .. ' opened ' .. vim.api.nvim_buf_get_name(0))
    if name == 'grep' then
      eq(2, vim.api.nvim_win_get_cursor(0)[1])
    end
    for _, split_cmd in ipairs({ 'split', 'vsplit' }) do
      vim.cmd('enew!')
      require('kago.picker.sources.' .. name).on_accept_split(item, split_cmd)
      eq(path, vim.api.nvim_buf_get_name(0))
      if name == 'grep' then
        eq(2, vim.api.nvim_win_get_cursor(0)[1])
      end
      vim.cmd.close()
    end
  end
  vim.cmd('enew!')
  vim.fn.delete(dir, 'rf')
end

local function preview_beyond_read_limit()
  local path = tempname()
  local lines = {}
  for i = 1, 500 do
    lines[i] = 'line ' .. i
  end
  vim.fn.writefile(lines, path)

  local buf = vim.api.nvim_create_buf(false, true)
  local state = { preview_buf = buf, preview_win = float_win(buf) }
  preview.show_file(state, path, 450)
  local row = vim.api.nvim_win_get_cursor(state.preview_win)[1]
  assert(
    vim.api.nvim_buf_get_lines(buf, row - 1, row, false)[1] == 'line 450',
    'preview must point at the requested line'
  )
  assert(
    vim.api.nvim_buf_line_count(buf) <= 200,
    'preview must stay bounded instead of loading everything up to the match'
  )
  preview.show_file(state, path, 1)
  eq('line 1', vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1])
  eq(1, vim.api.nvim_win_get_cursor(state.preview_win)[1])

  -- A file shorter than the window, written without a trailing newline.
  local short = tempname()
  vim.fn.writefile({ 'a', 'b', 'c' }, short, 'b')
  preview.show_file(state, short, 3)
  row = vim.api.nvim_win_get_cursor(state.preview_win)[1]
  assert(vim.api.nvim_buf_line_count(buf) == 3, 'short files must keep every line')
  eq('c', vim.api.nvim_buf_get_lines(buf, row - 1, row, false)[1])
  vim.fn.delete(short)
  vim.api.nvim_win_close(state.preview_win, true)
  vim.fn.delete(path)
end

local function git_source_is_async()
  local git = require('kago.picker.sources.git')
  local system = vim.system
  local pending = {}
  local killed = 0
  vim.system = function(cmd, _, callback)
    pending[#pending + 1] = { cmd = cmd, callback = callback }
    return {
      wait = function()
        error('git source must not block the UI thread')
      end,
      kill = function()
        killed = killed + 1
      end,
    }
  end

  local ok, err = pcall(function()
    local delivered = false
    ---@type kago.picker.Job?
    local handle = git.load(picker.config, { scope = 'branch' }, function()
      delivered = true
    end)
    assert(handle, 'branch scope must return a cancellable handle')
    assert(#pending == 1 and vim.list_contains(pending[1].cmd, 'symbolic-ref'))
    pending[1].callback({ code = 1, signal = 0, stdout = '', stderr = '' })
    assert(#pending == 2 and vim.list_contains(pending[2].cmd, 'rev-parse'))
    pending[2].callback({ code = 0, signal = 0, stdout = 'main\n' })
    assert(#pending == 3 and vim.list_contains(pending[3].cmd, 'diff'))

    handle:kill(9)
    assert(killed == 1, 'cancel must kill the running git process')
    pending[3].callback({ code = 0, signal = 0, stdout = '' })
    vim.wait(50)
    assert(#pending == 3, 'cancelled chain must not spawn the untracked-files job')
    assert(not delivered, 'cancelled chain delivered items')

    pending = {}
    handle = assert(git.load(picker.config, { scope = 'branch' }, function()
      delivered = true
    end))
    pending[1].callback({ code = 0, signal = 0, stdout = 'origin/main\n' })
    pending[2].callback({ code = 0, signal = 0, stdout = '' })
    assert(#pending == 3 and vim.list_contains(pending[3].cmd, 'ls-files'))
    pending[3].callback({ code = 0, signal = 0, stdout = '' })
    assert(vim.wait(1000, function()
      return delivered
    end))
    handle:kill(9)
  end)

  vim.system = system
  assert(ok, err)
end

---@return integer
local function picker_list_buf()
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.bo[buf].filetype == 'picker_list' then
      return buf
    end
  end
  error('missing picker list')
end

---@param files table<string, string[]>
---@param query string
---@return string[]
local function grep_results(files, query)
  local dir = tempname()
  for name, lines in pairs(files) do
    local path = dir .. '/' .. name
    vim.fn.mkdir(vim.fs.dirname(path), 'p')
    vim.fn.writefile(lines, path)
  end
  local cwd = assert(vim.uv.cwd())
  vim.fn.chdir(dir)
  local ok, result = pcall(function()
    picker.open('grep')
    local prompt = vim.api.nvim_get_current_buf()
    local list = picker_list_buf()
    vim.wait(20)
    vim.api.nvim_buf_set_lines(prompt, 0, -1, false, { '> ' .. query })
    vim.api.nvim_exec_autocmds('TextChangedI', { buf = prompt })
    local lines = {}
    vim.wait(2000, function()
      lines = vim.api.nvim_buf_get_lines(list, 0, -1, false)
      return lines[1] ~= ''
    end)
    table.sort(lines)
    return lines
  end)
  picker.close()
  vim.fn.chdir(cwd)
  assert(ok, result)
  return result
end

describe('picker', function()
  after_each(function()
    vim.cmd('set autocomplete&')
    picker.close()
    vim.cmd('stopinsert')
    vim.cmd('silent! only!')
    vim.cmd('silent! %bwipeout!')
    for _, path in ipairs(temporary_paths) do
      vim.fn.delete(path, 'rf')
    end
    temporary_paths = {}
  end)

  it('keeps its match highlight across colorschemes and lets the user set it', function()
    local function link()
      return vim.api.nvim_get_hl(0, { name = 'PickerMatch' }).link
    end
    vim.cmd('highlight clear')
    assert(link() == 'Special', 'lost by :highlight clear')

    vim.api.nvim_set_hl(0, 'PickerMatch', { link = 'Search' })
    package.loaded['kago.picker'] = nil
    require('kago.picker')
    package.loaded['kago.picker'] = picker
    local kept = link()
    vim.cmd('highlight clear')
    assert(kept == 'Search', 'the user highlight was replaced')
  end)

  it('disables autocomplete only in the prompt buffer', function()
    local home = vim.api.nvim_get_current_buf()
    vim.go.autocomplete = true
    picker.ui_select({ 'a', 'b' }, {}, function() end)
    local prompt = vim.api.nvim_get_current_buf()
    eq('prompt', vim.bo[prompt].buftype)
    eq(false, vim.bo[prompt].autocomplete)
    -- vim.bo reads only the local value, which is unset (nil) in buffers that follow the global.
    eq(
      true,
      vim.api.nvim_buf_call(home, function()
        return vim.o.autocomplete
      end)
    )
  end)

  for _, source in ipairs({ 'files', 'buffers', 'grep', 'buf_lines', 'tree', 'git' }) do
    it('opens and closes the ' .. source .. ' source', function()
      picker.open(source)
      vim.wait(100)
      assert(float_count() > 0, 'source must open picker windows')
      picker.close()
      assert(float_count() == 0, 'close must remove picker windows')
    end)
  end

  it('tree source reports a directory it cannot read', function()
    local dir = tempname()
    vim.fn.mkdir(dir, 'p')
    local cwd = assert(vim.uv.cwd())
    local original_notify = vim.notify
    ---@type string[]
    local messages = {}
    vim.notify = function(msg)
      messages[#messages + 1] = msg
    end
    vim.fn.chdir(dir)
    -- Root can list any directory, so permissions cannot make this fail. vim.fs.dir calls fs_scandir.
    local original_scandir = vim.uv.fs_scandir
    vim.uv.fs_scandir = function()
      return nil, 'EACCES: permission denied', 'EACCES'
    end
    local ok, err = pcall(function()
      picker.open('tree')
      vim.wait(100)
      picker.close()
    end)
    vim.uv.fs_scandir = original_scandir
    vim.fn.chdir(cwd)
    vim.notify = original_notify
    assert(ok, err)
    local reported = false
    for _, msg in ipairs(messages) do
      reported = reported or msg:find('^tree: ') ~= nil
    end
    assert(reported, 'unreadable directory must be reported, got: ' .. vim.inspect(messages))
  end)

  it('cancels select exactly once', function()
    local cancelled = {}
    picker.ui_select({ 'a', 'b' }, { prompt = 'module test' }, function(value)
      cancelled[#cancelled + 1] = { value = value }
    end)
    vim.wait(100)
    assert(vim.api.nvim_get_current_buf() ~= 0)
    picker.close()
    assert(
      vim.wait(1000, function()
        return #cancelled > 0
      end),
      'cancel must call on_choice'
    )
    vim.wait(100)
    assert(#cancelled == 1, 'cancel must call on_choice exactly once')
    eq(nil, cancelled[1].value)
  end)

  it('select returns the original item and index after filtering', function()
    local items = { { id = 'first' }, { id = 'second' } }
    ---@type table
    local accepted = { calls = 0 }
    picker.ui_select(items, {
      prompt = 'pick',
      format_item = function(item)
        return 'item ' .. item.id
      end,
    }, function(value, idx)
      accepted.calls = accepted.calls + 1
      accepted.value, accepted.idx = value, idx
    end)
    vim.wait(100)
    local prompt = vim.api.nvim_get_current_buf()
    vim.api.nvim_buf_set_lines(prompt, 0, -1, false, { '> second' })
    vim.api.nvim_exec_autocmds('TextChangedI', { buf = prompt })
    vim.wait(50)
    feed('i<CR>')
    vim.wait(100)
    assert(accepted.calls == 1, 'accept must call on_choice exactly once')
    assert(rawequal(accepted.value, items[2]), 'on_choice must receive the original item')
    assert(accepted.idx == 2, 'on_choice must receive the item index')
  end)

  it('select shows an item containing newlines on one row and returns it unchanged', function()
    ---@type string?
    local accepted
    picker.ui_select({ 'other', 'first\nsecond' }, {}, function(value)
      accepted = value
    end)
    vim.wait(100)
    eq({ 'other', 'first second' }, vim.api.nvim_buf_get_lines(picker_list_buf(), 0, -1, false))
    feed('A<C-j><CR>')
    eq('first\nsecond', accepted)
  end)

  for keys, expected in pairs({ ['<C-j>'] = 'b2', ['<C-j><C-j><C-k>'] = 'b2', ['<C-k>'] = 'b3' }) do
    it('moves between filtered items without editing the query on ' .. keys, function()
      ---@type string?
      local accepted
      picker.ui_select({ 'a', 'b1', 'b2', 'b3' }, {}, function(value)
        accepted = value
      end)
      vim.wait(100)
      local prompt = vim.api.nvim_get_current_buf()
      feed('Ab')
      vim.api.nvim_exec_autocmds('TextChangedI', { buf = prompt })
      feed('A' .. keys)
      eq({ '> b' }, vim.api.nvim_buf_get_lines(prompt, 0, -1, false))
      feed('A<CR>')
      eq(expected, accepted)
    end)
  end

  it('filter preserves identity and clears stale highlights', function()
    local alpha, beta = { text = 'alpha' }, { text = 'beta' }
    local filtered = ui.default_filter({ alpha, beta }, 'alp')
    assert(#filtered == 1 and rawequal(filtered[1], alpha), 'filter must preserve item identity')
    assert(alpha._match_pos, 'matched item needs highlight positions')
    ui.default_filter({ alpha, beta }, '')
    assert(alpha._match_pos == nil, 'an empty query must clear stale highlight positions')
  end)

  it('preserves a select session opened by a cancel callback', nested_select_keeps_its_session)
  it('opens literal paths and requested lines normally and in splits', sources_open_paths)
  it('selects existing buffers without reloading their contents', function()
    local buffers = require('kago.picker.sources.buffers')
    local buf = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(buf, tempname())
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'unsaved contents' })
    local item = { text = vim.api.nvim_buf_get_name(buf), buf = buf }
    for _, split_cmd in ipairs({ 'edit', 'split', 'vsplit' }) do
      vim.cmd('enew!')
      if split_cmd == 'edit' then
        buffers.on_accept(item)
      else
        buffers.on_accept_split(item, split_cmd)
      end
      eq(buf, vim.api.nvim_get_current_buf())
      eq({ 'unsaved contents' }, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
    end
  end)
  it('previews requested lines beyond the read limit', preview_beyond_read_limit)
  it('loads Git asynchronously and cancels stale results', git_source_is_async)

  it('grep ignores case for a lowercase query', function()
    eq(
      { 'a.txt:1:1:Needle', 'a.txt:2:1:needle' },
      grep_results({ ['a.txt'] = { 'Needle', 'needle' } }, 'needle')
    )
  end)

  it('grep respects case for a query with an uppercase letter', function()
    eq({ 'a.txt:1:1:Needle' }, grep_results({ ['a.txt'] = { 'Needle', 'needle' } }, 'Needle'))
  end)

  it('grep searches hidden files but not .git or default exclusions', function()
    eq(
      { '.github/ci.yml:1:1:needle', 'a.txt:1:1:needle' },
      grep_results({
        ['.git/entry'] = { 'needle' },
        ['.github/ci.yml'] = { 'needle' },
        ['a.txt'] = { 'needle' },
        ['image.svg'] = { 'needle' },
      }, 'needle')
    )
  end)

  it('grep follows exclude_globs from setup', function()
    local config = picker.config
    local custom = vim.deepcopy(config)
    custom.exclude_globs = { '!*.log' }
    picker.setup(custom)
    local ok, result = pcall(grep_results, {
      ['a.log'] = { 'needle' },
      ['image.svg'] = { 'needle' },
    }, 'needle')
    picker.config = config
    assert(ok, result)
    eq({ 'image.svg:1:1:needle' }, result)
  end)

  -- `.git` is a file rather than a directory in worktrees and submodules.
  for _, git_entry in ipairs({ '.git/config', 'sub/.git' }) do
    it('sources skip ' .. git_entry .. ' with custom exclude_globs', function()
      local config = picker.config
      local custom = vim.deepcopy(config)
      custom.exclude_globs = { '!*.log' }
      local dir = tempname()
      for _, name in ipairs({ git_entry, 'a.txt' }) do
        local path = dir .. '/' .. name
        vim.fn.mkdir(vim.fs.dirname(path), 'p')
        vim.fn.writefile({ 'needle' }, path)
      end
      picker.setup(custom)
      local cwd = assert(vim.uv.cwd())
      vim.fn.chdir(dir)
      local ok, err = pcall(function()
        ---@type string[]?
        local files
        require('kago.picker.sources.files').load(custom, { no_ignore = true }, function(items)
          files = vim.tbl_map(function(item)
            return item.text
          end, items)
        end)
        vim.wait(2000, function()
          return files ~= nil
        end)
        eq({ 'a.txt' }, files)

        picker.open('tree')
        vim.wait(200)
        local prompt = assert(vim.iter(vim.api.nvim_list_bufs()):find(function(buf)
          return vim.bo[buf].filetype == 'picker_prompt'
        end))
        vim.api.nvim_buf_set_lines(prompt, 0, -1, false, { '> t' })
        vim.api.nvim_exec_autocmds('TextChangedI', { buf = prompt })
        vim.wait(200)
        local tree = vim.api.nvim_buf_get_lines(picker_list_buf(), 0, -1, false)
        eq(1, #tree)
        assert(assert(tree[1]):find('a.txt', 1, true), 'tree must list a.txt')
        picker.close()

        eq(
          { 'a.txt:1:1:needle' },
          grep_results({ [git_entry] = { 'needle' }, ['a.txt'] = { 'needle' } }, 'needle')
        )
      end)
      vim.fn.chdir(cwd)
      picker.config = config
      assert(ok, err)
    end)
  end

  for name, case in pairs({
    ['a malformed glob'] = { query = 'needle', globs = { '![' }, expected = 'error parsing glob' },
    ['an invalid regex'] = { query = 'needle(', globs = {}, expected = 'unclosed group' },
  }) do
    it('grep returns ' .. name .. ' as an error', function()
      ---@type kago.picker.Item[]?, string?
      local items, message
      local config = vim.deepcopy(picker.config)
      config.exclude_globs = case.globs
      require('kago.picker.sources.grep').search(config, case.query, function(found, err)
        items, message = found, err
      end)
      vim.wait(2000, function()
        return items ~= nil
      end)
      eq({}, items)
      assert(assert(message):find(case.expected, 1, true), message)
    end)
  end
end)
