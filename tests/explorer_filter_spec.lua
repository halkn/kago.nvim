local eq = require('mini.test').expect.equality

local filter = require('kago.explorer.filter')
local explorer = require('kago.explorer')
explorer.setup()

---@type string
local root

local function feed(keys)
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, false, true), 'x', false)
end

local function lines(buf)
  return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
end

local function row_for(buf, name)
  for row, line in ipairs(lines(buf)) do
    if row > 1 and line:find(name, 1, true) then
      return row
    end
  end
end

local function equal(actual, expected, message)
  assert(actual == expected, message or (vim.inspect(actual) .. ' ~= ' .. vim.inspect(expected)))
end

describe('explorer filter', function()
  before_each(function()
    root = vim.fn.tempname()
    vim.fn.mkdir(root .. '/closed/deep', 'p')
    vim.fn.mkdir(root .. '/.hidden', 'p')
    root = assert(vim.uv.fs_realpath(root))
    for _, name in ipairs({
      'closed/deep/Target.lua',
      'target.lua',
      '[literal].txt',
      '日本 語.txt',
      'ignored.txt',
      '.hidden/target.txt',
    }) do
      vim.fn.writefile({ name }, root .. '/' .. name)
    end
    vim.fn.writefile({ 'ignored.txt' }, root .. '/.ignore')
    assert(vim.uv.fs_symlink(root, root .. '/cycle'))
  end)

  after_each(function()
    vim.cmd('set autocomplete&')
    vim.api.nvim_create_augroup('kago_test_autocomplete', { clear = true })
    explorer.close()
    vim.cmd('stopinsert')
    vim.cmd('silent! only!')
    vim.cmd('silent! %bwipeout!')
    vim.fn.delete(root, 'rf')
  end)

  it('disables autocomplete only in the input buffer', function()
    vim.go.autocomplete = true
    explorer.open({ root = root })
    local sidebar = vim.api.nvim_get_current_buf()
    feed('/')
    local input = vim.api.nvim_get_current_buf()
    eq('kago-explorer-filter', vim.bo[input].filetype)
    eq(false, vim.bo[input].autocomplete)
    -- vim.bo reads only the local value, which is unset (nil) in buffers that follow the global.
    eq(
      true,
      vim.api.nvim_buf_call(sidebar, function()
        return vim.o.autocomplete
      end)
    )
  end)

  it('keeps autocomplete disabled when a FileType autocmd enables it', function()
    vim.api.nvim_create_autocmd('FileType', {
      group = vim.api.nvim_create_augroup('kago_test_autocomplete', { clear = true }),
      command = 'setlocal autocomplete',
    })
    explorer.open({ root = root })
    feed('/')
    local input = vim.api.nvim_get_current_buf()
    eq('kago-explorer-filter', vim.bo[input].filetype)
    eq(false, vim.bo[input].autocomplete)
  end)

  it('scans paths with smart case, literals, hidden files and symlink cycles', function()
    local search = filter.new(function() end)
    search:reload(root, false)
    search:set_query('target')
    assert(
      vim.wait(5000, function()
        return not search.loading
      end),
      'candidate scan timed out'
    )
    assert(not search.error, search.error)
    equal(search.count, 2)
    assert(#search.children[root] > 0 and #search.children[root .. '/closed'] > 0)
    local candidates = search.candidates
    search:set_query('Target')
    equal(search.count, 1)
    assert(search.matches[root .. '/closed/deep/Target.lua'])
    assert(search.candidates == candidates, 'query edit should reuse candidate cache')
    search:set_query('[literal]')
    equal(search.count, 1, 'query should be literal, not a pattern')
    search:set_query('日本 語')
    equal(search.count, 1)
    search:set_query('ignored')
    equal(search.count, 1, 'search should include ignored files like the normal tree')
    search:set_query('cycle/')
    equal(search.count, 0, 'search must not follow directory symlinks')
    search:set_query('target')
    search:reload(root, true)
    assert(vim.wait(5000, function()
      return not search.loading
    end))
    equal(search.count, 3)
    search:dispose()
  end)

  it('filters interactively and restores tree state when cleared', function()
    explorer.open({ root = root })
    local sidebar, buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
    local original_lines = lines(buf)
    local original_cursor = vim.api.nvim_win_get_cursor(sidebar)
    assert(not row_for(buf, 'Target.lua'))
    feed('/')
    local input = vim.api.nvim_get_current_buf()
    local input_win = vim.api.nvim_get_current_win()
    eq('kago-explorer-filter', vim.bo[input].filetype)
    vim.api.nvim_buf_set_lines(input, 0, -1, false, { 'target' })
    vim.api.nvim_exec_autocmds('TextChangedI', { buf = input })
    assert(
      vim.wait(5000, function()
        return row_for(buf, 'Target.lua') ~= nil
      end),
      'live input should show results from collapsed directories'
    )
    assert(vim.api.nvim_get_current_win() == input_win, 'render stole focus from input')
    assert(row_for(buf, 'closed') and row_for(buf, 'deep'))
    assert(not row_for(buf, 'ignored.txt'))
    local selected_row = vim.api.nvim_win_get_cursor(sidebar)[1]
    feed('<C-n>')
    equal(vim.api.nvim_win_get_cursor(sidebar)[1], selected_row + 1)
    equal(vim.api.nvim_get_current_win(), input_win)
    feed('<C-p>')
    equal(vim.api.nvim_win_get_cursor(sidebar)[1], selected_row)
    feed('<Down><Up>')
    equal(vim.api.nvim_win_get_cursor(sidebar)[1], selected_row)
    feed('A<C-j>')
    equal(vim.api.nvim_win_get_cursor(sidebar)[1], selected_row + 1)
    feed('A<C-k>')
    equal(vim.api.nvim_win_get_cursor(sidebar)[1], selected_row)
    eq({ 'target' }, lines(input))
    equal(vim.api.nvim_get_current_win(), input_win)
    feed('<CR>')
    equal(vim.api.nvim_buf_get_name(0), root .. '/closed/deep/Target.lua')
    assert(not vim.api.nvim_buf_is_valid(input), 'confirm should wipe the input buffer')
    vim.api.nvim_set_current_win(sidebar)
    feed('/')
    input = vim.api.nvim_get_current_buf()
    feed('A<Esc>')
    eq(sidebar, vim.api.nvim_get_current_win())
    assert(not vim.api.nvim_buf_is_valid(input), 'input scratch buffer should be wiped')
    assert(assert(lines(buf)[1]):find('2 matches', 1, true))
    feed('/<C-u><Esc>')
    assert(vim.deep_equal(lines(buf), original_lines), 'clear should restore expansion state')
    assert(vim.deep_equal(vim.api.nvim_win_get_cursor(sidebar), original_cursor))

    feed('/no-such-path<Esc>')
    assert(
      vim.wait(5000, function()
        return assert(lines(buf)[1]):find('0 matches', 1, true) ~= nil
      end),
      'zero results should be explicit'
    )
    eq(1, #lines(buf))
    feed('/<CR>')
    equal(vim.bo.filetype, 'kago-explorer-filter')
    feed('A<C-u><Esc>')
    feed('/Target<Esc>')
    assert(vim.wait(5000, function()
      return row_for(buf, 'Target.lua') ~= nil
    end))
    vim.api.nvim_win_set_cursor(sidebar, { assert(row_for(buf, 'deep')), 0 })
    feed('/<CR>')
    assert(lines(buf)[1] == root, 'opening a search directory should leave filtering')
    assert(row_for(buf, 'Target.lua'), 'selected directory should remain expanded')
    assert(vim.api.nvim_get_current_line():find('deep', 1, true))

    feed('/target<Esc>')
    assert(vim.wait(5000, function()
      return assert(lines(buf)[1]):find('2 matches', 1, true) ~= nil
    end))
    feed('H')
    assert(vim.wait(5000, function()
      return assert(lines(buf)[1]):find('3 matches', 1, true) ~= nil
    end))
    vim.fn.writefile({}, root .. '/new-target.txt')
    feed('u')
    assert(vim.wait(5000, function()
      return row_for(buf, 'new-target.txt') ~= nil
    end))
    vim.api.nvim_win_set_cursor(sidebar, { assert(row_for(buf, 'Target.lua')), 0 })
    feed('<CR>')
    eq(root .. '/closed/deep/Target.lua', vim.api.nvim_buf_get_name(0))
    explorer.close()
    explorer.open({ root = root })
    sidebar, buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
    feed('/')
    local prompt = vim.api.nvim_get_current_buf()
    explorer.close()
    assert(not vim.api.nvim_buf_is_valid(prompt), 'closing explorer should clean up its prompt')
    explorer.open({ root = root })
    assert(not vim.api.nvim_get_current_line():find('matches', 1, true))
    explorer.close()
  end)

  it('rescans files after the filter is cleared', function()
    explorer.open({ root = root })
    local buf = vim.api.nvim_get_current_buf()
    feed('/target<Esc>')
    assert(vim.wait(5000, function()
      return row_for(buf, 'Target.lua') ~= nil
    end))
    feed('/<C-u><Esc>')
    vim.fn.writefile({}, root .. '/closed/new-target.txt')
    feed('/target<Esc>')
    assert(
      vim.wait(5000, function()
        return row_for(buf, 'new-target.txt') ~= nil
      end),
      'a new search should find files created after the previous one was cleared'
    )
  end)

  it('edits the query with the picker prompt keys', function()
    explorer.open({ root = root })
    feed('i')
    local input = vim.api.nvim_get_current_buf()
    eq('kago-explorer-filter', vim.bo[input].filetype)
    feed('Abc<C-a>a<C-e>dx<C-h><C-b><C-b>-<C-f>+')
    eq({ 'ab-c+d' }, lines(input))
  end)

  it('opens the selected result in a split from the input', function()
    for _, key in ipairs({ '<C-v>', '<C-x>' }) do
      vim.cmd.enew()
      local target = vim.api.nvim_get_current_win()
      explorer.open({ root = root })
      local sidebar, buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
      feed('/Target<Esc>')
      assert(vim.wait(5000, function()
        return row_for(buf, 'Target.lua') ~= nil
      end))
      feed('/' .. key)
      eq(root .. '/closed/deep/Target.lua', vim.api.nvim_buf_get_name(0))
      local opened = { 'leaf', vim.api.nvim_get_current_win() }
      local editing = key == '<C-v>' and { opened, { 'leaf', target } }
        or { { 'col', { opened, { 'leaf', target } } } }
      eq({ 'row', { { 'leaf', sidebar }, unpack(editing) } }, vim.fn.winlayout())
      explorer.close()
      vim.cmd('silent! only!')
    end
  end)

  it('closes the explorer from the input with the picker close keys', function()
    for _, keys in ipairs({ 'A<C-c>', '<C-c>', '<Esc>' }) do
      vim.cmd.enew()
      local target = vim.api.nvim_get_current_win()
      explorer.open({ root = root })
      local sidebar = vim.api.nvim_get_current_win()
      feed('/')
      local input = vim.api.nvim_get_current_buf()
      feed(keys)
      assert(not vim.api.nvim_win_is_valid(sidebar), keys .. ' should close the explorer')
      assert(not vim.api.nvim_buf_is_valid(input))
      eq(target, vim.api.nvim_get_current_win())
    end
  end)

  it('finds directories, links and files without any executable', function()
    vim.fn.mkdir(root .. '/find-empty')
    vim.fn.mkdir(root .. '/closed/.find-dir')
    vim.fn.writefile({}, root .. '/closed/.find-dir/find-inside')
    vim.fn.writefile({}, root .. '/closed/find-file')
    assert(vim.uv.fs_symlink('find-file', root .. '/closed/find-link'))
    assert(vim.uv.fs_symlink('missing', root .. '/find-broken'))
    local function found(search)
      assert(vim.wait(5000, function()
        return not search.loading
      end))
      eq(nil, search.error)
      local kinds = {}
      for _, node in ipairs(search.candidates) do
        if search.matches[node.path] then
          kinds[node.path:sub(#root + 2)] = node.dir and 'dir' or node.link and 'link' or 'file'
        end
      end
      return kinds
    end
    local path = vim.env.PATH
    vim.env.PATH = ''
    local ok, err = pcall(function()
      local search = filter.new(function() end)
      search:reload(root, false)
      search:set_query('find-')
      local visible = {
        ['find-empty'] = 'dir',
        ['find-broken'] = 'link',
        ['closed/find-file'] = 'file',
        ['closed/find-link'] = 'link',
      }
      eq(visible, found(search))
      search:reload(root, true)
      eq(
        vim.tbl_extend('error', visible, {
          ['closed/.find-dir'] = 'dir',
          ['closed/.find-dir/find-inside'] = 'file',
        }),
        found(search)
      )
      search:dispose()
    end)
    vim.env.PATH = path
    assert(ok, err)
  end)

  it('renders scan errors in the sidebar', function()
    local gone = root .. '/gone'
    vim.fn.mkdir(gone)
    explorer.open({ root = gone })
    local buf = vim.api.nvim_get_current_buf()
    vim.fn.delete(gone, 'd')
    feed('/target<Esc>')
    assert(
      vim.wait(5000, function()
        return assert(lines(buf)[1]):find('ENOENT', 1, true) ~= nil
      end),
      'a root that cannot be read should be reported'
    )
  end)

  it('renders a scan error of several lines on one line', function()
    explorer.open({ root = root })
    local buf = vim.api.nvim_get_current_buf()
    local scandir = vim.uv.fs_scandir
    vim.uv.fs_scandir = function(path, callback)
      return scandir(path, function()
        assert(callback)('scan failed\nsecond line\r')
      end)
    end
    local ok, err = pcall(function()
      feed('/target<Esc>')
      assert(vim.wait(5000, function()
        return assert(lines(buf)[1]):find('scan failed second line ', 1, true) ~= nil
      end))
    end)
    vim.uv.fs_scandir = scandir
    assert(ok, err)
  end)

  it('discards stale scans after reload and disposal', function()
    local scandir = vim.uv.fs_scandir
    local pending = {}
    local f = filter.new(function() end)
    vim.uv.fs_scandir = function(path, callback)
      pending[#pending + 1] = function()
        scandir(path, callback)
      end
      return { cancel = function() end }
    end
    local ok, err = pcall(function()
      f:reload(root, false)
      f:set_query('target')
      f:reload(root .. '/closed', false)
    end)
    vim.uv.fs_scandir = scandir
    assert(ok, err)
    eq(2, #pending)
    pending[2]()
    assert(vim.wait(1000, function()
      return not f.loading
    end))
    pending[1]()
    vim.wait(50)
    eq({ [root .. '/closed/deep/Target.lua'] = true }, f.matches)
    f:reload(root, false)
    f:dispose()
    vim.wait(50)
    assert(f.candidates == nil and f.query == '', 'closed filter accepted a stale scan')
  end)
end)
