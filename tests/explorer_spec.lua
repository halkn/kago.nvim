local eq = require('mini.test').expect.equality

local explorer = require('kago.explorer')
explorer.setup()

---@type string
local root

local function feed(keys)
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, false, true), 'x', false)
end

local function find(name)
  for row, line in ipairs(vim.api.nvim_buf_get_lines(0, 0, -1, false)) do
    if line:find(name, 1, true) then
      return row
    end
  end
end

local function select(name)
  local row = assert(find(name), 'missing entry: ' .. name)
  vim.api.nvim_win_set_cursor(0, { row, 0 })
end

describe('explorer', function()
  before_each(function()
    root = vim.fn.tempname()
    vim.fn.mkdir(root .. '/dir/empty', 'p')
    root = assert(vim.uv.fs_realpath(root))
    vim.fn.writefile({ 'hello' }, root .. '/dir/日本 語.txt')
    vim.fn.writefile({ 'hidden' }, root .. '/.hidden')
    vim.fn.writefile({ 'file' }, root .. '/z.txt')
    assert(vim.uv.fs_symlink(root, root .. '/cycle'))
  end)

  after_each(function()
    explorer.close()
    vim.cmd('stopinsert')
    vim.cmd('silent! only!')
    vim.cmd('silent! %bwipeout!')
    vim.fn.delete(root, 'rf')
  end)

  it('navigates, refreshes and preserves buffers across sidebar lifecycle', function()
    vim.o.columns = 120
    vim.o.hidden = true
    vim.cmd.enew()
    local target = vim.api.nvim_get_current_win()
    local modified = vim.api.nvim_get_current_buf()
    vim.api.nvim_buf_set_lines(modified, 0, -1, false, { 'unsaved' })
    local cwd = vim.fn.getcwd()
    explorer.open({ root = root })
    local sidebar = vim.api.nvim_get_current_win()
    assert(vim.wo.winfixwidth and vim.api.nvim_win_get_width(0) == 32)
    assert(not vim.bo.modifiable and vim.bo.buftype == 'nofile')
    assert(find('dir') == 2, 'directories must sort first')
    assert(not find('.hidden'))
    select('dir')
    feed('l')
    assert(find('empty') and find('日本 語.txt'))
    select('empty')
    feed('l')
    assert(vim.api.nvim_get_current_line():find('▾', 1, true))
    feed('h')
    assert(vim.api.nvim_get_current_line():find('▸', 1, true))
    feed('h')
    assert(vim.api.nvim_get_current_line():find('dir', 1, true))
    select('日本 語.txt')
    explorer.close()
    explorer.open()
    sidebar = vim.api.nvim_get_current_win()
    assert(vim.api.nvim_get_current_line():find('日本 語.txt', 1, true))
    feed('<CR>')
    eq(target, vim.api.nvim_get_current_win())
    assert(
      vim.api.nvim_buf_get_name(0) == root .. '/dir/日本 語.txt',
      vim.api.nvim_buf_get_name(0)
    )
    assert(vim.api.nvim_win_is_valid(sidebar))
    assert(vim.bo[modified].modified)
    eq('unsaved', vim.api.nvim_buf_get_lines(modified, 0, -1, false)[1])
    vim.api.nvim_set_current_win(sidebar)
    feed('H')
    assert(find('.hidden'))
    vim.fn.writefile({}, root .. '/new.txt')
    feed('u')
    assert(find('new.txt') and find('日本 語.txt'))
    assert(vim.api.nvim_get_current_line():find('日本 語.txt', 1, true))
    select('new.txt')
    eq(0, vim.fn.delete(root .. '/new.txt'))
    feed('u')
    assert(not find('new.txt'))
    eq(1, vim.api.nvim_win_get_cursor(0)[1])
    select('dir')
    feed('.')
    eq(root .. '/dir', vim.api.nvim_buf_get_lines(0, 0, 1, false)[1])
    eq(cwd, vim.fn.getcwd())
    feed('<BS>')
    eq(root, vim.api.nvim_buf_get_lines(0, 0, 1, false)[1])
    assert(vim.api.nvim_get_current_line():find('dir', 1, true))
    select('cycle')
    local count = vim.api.nvim_buf_line_count(0)
    local notify = vim.notify
    local notices = {}
    vim.notify = function(message)
      notices[#notices + 1] = message
    end
    feed('l')
    vim.notify = notify
    assert(#notices == 1, 'directory symlink should notify without opening')
    eq(count, vim.api.nvim_buf_line_count(0))

    vim.cmd.tabnew()
    explorer.open({ root = root .. '/dir' })
    eq(root .. '/dir', vim.api.nvim_buf_get_lines(0, 0, 1, false)[1])
    explorer.close()
    vim.cmd.tabclose()
    eq(sidebar, vim.api.nvim_get_current_win())
    eq(root, vim.api.nvim_buf_get_lines(0, 0, 1, false)[1])

    vim.api.nvim_win_close(target, false)
    select('z.txt')
    feed('l')
    eq(root .. '/z.txt', vim.api.nvim_buf_get_name(0))
    assert(vim.api.nvim_get_current_win() ~= sidebar)
    assert(vim.api.nvim_win_get_width(sidebar) == 32, 'recreated target changed sidebar width')
    vim.api.nvim_win_close(vim.api.nvim_get_current_win(), false)
    explorer.close()
    eq(1, #vim.api.nvim_tabpage_list_wins(0))
    eq('', vim.api.nvim_get_option_value('buftype', { buf = 0 }))
    for _, reopen in ipairs({ explorer.open, explorer.toggle }) do
      explorer.open()
      local replaced_win, old_buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
      vim.cmd.enew()
      local replacement = vim.api.nvim_get_current_buf()
      assert(not vim.api.nvim_buf_is_valid(old_buf))
      reopen()
      assert(vim.api.nvim_win_is_valid(replaced_win), 'replacement window was closed')
      eq(replacement, vim.api.nvim_win_get_buf(replaced_win))
      eq('kago-explorer', vim.bo.filetype)
      explorer.close()
    end
    explorer.open()
    explorer.toggle()
    eq('', vim.api.nvim_get_option_value('buftype', { buf = 0 }))
  end)

  it('expands with l without collapsing, while <CR> toggles', function()
    explorer.open({ root = root })
    select('dir')
    feed('l')
    assert(find('empty'))
    feed('l')
    assert(find('empty'), 'l should keep an expanded directory open')
    feed('<CR>')
    assert(not find('empty'), '<CR> should collapse an expanded directory')
  end)

  it('closes with <Esc> and q', function()
    for _, key in ipairs({ '<Esc>', 'q' }) do
      explorer.open({ root = root })
      local sidebar = vim.api.nvim_get_current_win()
      feed(key)
      assert(not vim.api.nvim_win_is_valid(sidebar), key .. ' should close the explorer')
    end
  end)

  describe('split in two', function()
    ---@return integer original, integer other
    local function open_split()
      explorer.open({ root = root })
      local original = vim.api.nvim_get_current_win()
      vim.cmd.split()
      return original, vim.api.nvim_get_current_win()
    end

    before_each(function()
      -- What H shows lasts as long as the tabpage.
      vim.cmd('tabnew | tabonly')
    end)

    for _, closed in ipairs({ 'first', 'second' }) do
      it('keeps working after the ' .. closed .. ' window is closed', function()
        local original, other = open_split()
        vim.api.nvim_win_close(closed == 'first' and original or other, false)
        local left = closed == 'first' and other or original
        vim.api.nvim_set_current_win(left)
        feed('IuH')
        assert(find('.hidden'), 'H should show the hidden files')
        select('dir')
        feed('l')
        assert(find('empty'), 'l should expand the directory')
        feed('/z.txt<Esc>')
        assert(vim.wait(10000, function()
          return assert(vim.api.nvim_buf_get_lines(0, 0, 1, false)[1]):find('1 matches', 1, true)
            ~= nil
        end))
        eq(left, vim.api.nvim_get_current_win())
        feed('q')
        assert(not vim.api.nvim_win_is_valid(left), 'q should close the sidebar')
      end)
    end

    it('closes both windows with q', function()
      local original, other = open_split()
      feed('q')
      assert(not vim.api.nvim_win_is_valid(original) and not vim.api.nvim_win_is_valid(other))
      -- Without another window, the tabpage gets an empty one.
      open_split()
      vim.cmd.only()
      vim.cmd.split()
      feed('q')
      eq(1, #vim.api.nvim_tabpage_list_wins(0))
      eq('', vim.bo.buftype)
    end)
  end)

  it('shows a root with a newline in its path', function()
    local odd = root .. '/a\nb'
    vim.fn.mkdir(odd)
    vim.fn.writefile({}, odd .. '/c.txt')
    explorer.open({ root = odd })
    eq(root .. '/a\\x0ab', vim.api.nvim_buf_get_lines(0, 0, 1, false)[1])
    assert(find('c.txt'))
    feed('<BS>')
    eq(root, vim.api.nvim_buf_get_lines(0, 0, 1, false)[1])
    assert(vim.api.nvim_get_current_line():find('a\\x0ab', 1, true))
    feed('.')
    eq(root .. '/a\\x0ab', vim.api.nvim_get_current_line())
  end)

  it('opens files in splits of the editing window', function()
    vim.o.columns = 120
    for _, key in ipairs({ '<C-v>', '<C-x>' }) do
      vim.cmd.edit(root .. '/z.txt')
      local target = vim.api.nvim_get_current_win()
      explorer.open({ root = root })
      local sidebar = vim.api.nvim_get_current_win()

      select('dir')
      feed(key)
      eq(sidebar, vim.api.nvim_get_current_win())
      eq(2, #vim.api.nvim_tabpage_list_wins(0))

      -- The target already shows this file, and must still be split.
      select('z.txt')
      feed(key)
      eq(root .. '/z.txt', vim.api.nvim_buf_get_name(0))
      eq(32, vim.api.nvim_win_get_width(sidebar))
      local opened = { 'leaf', vim.api.nvim_get_current_win() }
      local editing = key == '<C-v>' and { opened, { 'leaf', target } }
        or { { 'col', { opened, { 'leaf', target } } } }
      eq({ 'row', { { 'leaf', sidebar }, unpack(editing) } }, vim.fn.winlayout())
      explorer.close()
      vim.cmd('silent! only!')
    end
  end)

  it('opens a single window for a split without an editing window', function()
    for _, key in ipairs({ '<C-v>', '<C-x>' }) do
      explorer.open({ root = root })
      local sidebar = vim.api.nvim_get_current_win()
      vim.cmd.only()
      select('z.txt')
      feed(key)
      eq(root .. '/z.txt', vim.api.nvim_buf_get_name(0))
      eq(
        { 'row', { { 'leaf', sidebar }, { 'leaf', vim.api.nvim_get_current_win() } } },
        vim.fn.winlayout()
      )
      explorer.close()
    end
  end)
end)
