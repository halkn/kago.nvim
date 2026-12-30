local eq = require('mini.test').expect.equality
local picker = require('kago.picker')

local system = vim.system
local columns = vim.o.columns
---@type { cmd: string[], callback: fun(result: vim.SystemCompleted), killed: boolean }[]
local pending = {}

local function buffer_with_filetype(filetype)
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.bo[buf].filetype == filetype then
      return buf
    end
  end
  error('missing buffer: ' .. filetype)
end

local function query(text)
  local prompt = buffer_with_filetype('picker_prompt')
  vim.api.nvim_buf_set_lines(prompt, 0, -1, false, { '> ' .. text })
  vim.api.nvim_exec_autocmds('TextChangedI', { buf = prompt })
end

local function lines()
  return vim.api.nvim_buf_get_lines(buffer_with_filetype('picker_list'), 0, -1, false)
end

describe('picker source lifecycle', function()
  before_each(function()
    vim.o.columns = 160
    pending = {}
    vim.system = function(cmd, _, callback)
      local request = { cmd = cmd, callback = assert(callback), killed = false }
      pending[#pending + 1] = request
      return {
        kill = function()
          request.killed = true
        end,
      }
    end
  end)

  after_each(function()
    picker.close()
    vim.cmd.stopinsert()
    vim.wait(20)
    vim.system = system
    vim.o.columns = columns
    vim.cmd('silent! only!')
    vim.cmd('silent! %bwipeout!')
  end)

  for _, transition in ipairs({ 'close and reopen', 'switch sources' }) do
    it('discards old tree results after ' .. transition, function()
      picker.open('tree')
      local old = assert(pending[1])
      if transition == 'close and reopen' then
        picker.close()
        picker.open('tree')
      else
        picker._switch_source('files')
        picker._switch_source('tree')
      end
      assert(old.killed, 'transition must cancel the old loader')
      local current = pending[#pending]
      current.callback({ code = 0, signal = 0, stderr = '', stdout = 'fresh-only-entry.txt\n' })
      vim.wait(20)
      old.callback({ code = 0, signal = 0, stderr = '', stdout = 'stale-only-entry.txt\n' })
      vim.wait(20)
      query('fresh-only-entry')
      assert(table.concat(lines(), '\n'):find('fresh-only-entry.txt', 1, true))
      query('stale-only-entry')
      eq({ '' }, lines())
    end)
  end

  it('discards a tree result already queued before close', function()
    picker.open('tree')
    assert(pending[1]).callback({
      code = 0,
      signal = 0,
      stderr = '',
      stdout = 'stale-only-entry.txt\n',
    })
    picker.close()
    picker.open('tree')
    vim.wait(20)
    query('stale-only-entry')
    assert(not table.concat(lines(), '\n'):find('stale-only-entry.txt', 1, true))
    assert(pending[2]).callback({
      code = 0,
      signal = 0,
      stderr = '',
      stdout = 'fresh-only-entry.txt\n',
    })
    vim.wait(20)
    query('fresh-only-entry')
    assert(table.concat(lines(), '\n'):find('fresh-only-entry.txt', 1, true))
  end)

  it('cancels a debounced grep query when switching sources', function()
    picker.setup()
    picker.open('grep')
    vim.wait(20)
    query('stale-query')
    picker._switch_source('files')
    vim.wait(250)
    eq(1, #pending, { fail_reason = 'only the files loader should run' })
    assert(vim.list_contains(assert(pending[1]).cmd, '--files'))
  end)

  local function draw()
    -- A new float is drawn at the origin until the first redraw has settled its position.
    vim.cmd.redraw({ bang = true })
    vim.cmd.redraw({ bang = true })
  end

  ---@return string
  local function screen()
    draw()
    local rows = {}
    for row = 1, vim.o.lines do
      local cells = {}
      for col = 1, vim.o.columns do
        cells[col] = vim.fn.screenstring(row, col)
      end
      rows[row] = table.concat(cells)
    end
    return table.concat(rows, '\n')
  end

  ---@param text string
  local function shows(text)
    local rendered = screen()
    assert(rendered:find(text, 1, true), 'missing "' .. text .. '" on screen:\n' .. rendered)
  end

  ---@param text string
  local function hides(text)
    local rendered = screen()
    assert(not rendered:find(text, 1, true), 'unexpected "' .. text .. '" on screen:\n' .. rendered)
  end

  ---@param request { callback: fun(result: vim.SystemCompleted) }?
  ---@param code integer
  ---@param stdout string
  ---@param stderr string?
  local function finish(request, code, stdout, stderr)
    assert(request).callback({ code = code, signal = 0, stdout = stdout, stderr = stderr or '' })
    vim.wait(20)
  end

  ---@param count integer
  local function wait_for_requests(count)
    assert(
      vim.wait(1000, function()
        return #pending >= count
      end),
      'the search never started'
    )
  end

  it('tells loading, no matches and errors apart in files', function()
    picker.open('files')
    shows('Loading')
    hides('No matches')

    finish(pending[1], 0, 'alpha.txt\nbeta.txt\n')
    hides('Loading')
    query('zzz')
    shows('No matches')
    hides('Error')

    picker._switch_source('files')
    finish(pending[2], 2, '', 'rg: broken ignore file')
    shows('Error')
    shows('rg: broken ignore file')
    hides('No matches')
    hides('Loading')
  end)

  it('reports no files as no matches', function()
    picker.open('files')
    finish(pending[1], 1, '')
    shows('No matches')
    hides('Error')
  end)

  for _, name in ipairs({ 'files', 'grep' }) do
    it('keeps the results of a partly failed ' .. name .. ' next to its error', function()
      picker.open(name)
      if name == 'grep' then
        query('a')
        wait_for_requests(1)
      end
      finish(pending[1], 2, 'a.txt:1:1:a\n', 'rg: ./no: Permission denied')
      shows('a.txt:1:1:a')
      shows('rg: ./no: Permission denied')
      picker._switch_source('buffers')
      hides('Permission denied')
    end)
  end

  it('shows a failure to start the command as an error', function()
    vim.system = function()
      error("ENOENT: no such file or directory (cmd): 'rg'")
    end
    picker.open('files')
    vim.wait(20)
    shows('Error')
    shows('Error: ENOENT')
    hides('Loading')
  end)

  it('wraps an error that is wider than the list', function()
    picker.open('files')
    finish(pending[1], 2, '', 'rg: ' .. ('長い'):rep(60) .. 'the-cause')
    shows('the-cause')
  end)

  it('shows why a search partly failed on a narrow screen', function()
    vim.o.columns = 80
    picker.open('files')
    local dir = ('nested/'):rep(20)
    finish(pending[1], 2, 'a.txt\n', 'rg: ./' .. dir .. ': Permission denied (os error 13)')
    shows('a.txt')
    shows(' 1/1 ')
    shows('Error: rg: ./nested/')
    shows('Permission denied')
    query('zzz')
    shows('Permission denied')
  end)

  for _, name in ipairs({ 'files', 'git' }) do
    it('reports a killed ' .. name .. ' command as an error', function()
      picker.open(name)
      assert(pending[1]).callback({ code = 0, signal = 9, stdout = '', stderr = '' })
      vim.wait(20)
      shows('Error')
      hides('No matches')
    end)
  end

  it('clears the preview when the list becomes empty', function()
    local path = vim.fn.tempname()
    vim.fn.writefile({ 'previewed-content' }, path)
    picker.open('files')
    finish(pending[1], 0, path .. '\n')
    shows('previewed-content')
    query('zzz')
    hides('previewed-content')
    query('')
    shows('previewed-content')
    picker._switch_source('files')
    hides('previewed-content')
    vim.fn.delete(path)
  end)

  it('shows a grep error until the query is corrected', function()
    picker.open('grep')
    vim.wait(20)
    hides('No matches')
    hides('Loading')

    query('foo(')
    shows('Loading')
    wait_for_requests(1)
    finish(
      pending[1],
      2,
      '',
      'rg: regex parse error:\n    (?:foo()\n    ^\nerror: unclosed group\n'
    )
    shows('Error')
    shows('error: unclosed group')

    query('foo')
    hides('unclosed group')
    shows('Loading')
    wait_for_requests(2)
    finish(pending[2], 0, 'a.txt:1:1:foo\n')
    shows('a.txt:1:1:foo')
    hides('Error')
    hides('Loading')

    query('bar')
    wait_for_requests(3)
    finish(pending[3], 1, '')
    shows('No matches')
    query('')
    hides('No matches')
    hides('Loading')
  end)

  it('ignores a superseded grep even while the next one is debounced', function()
    picker.open('grep')
    query('old(')
    wait_for_requests(1)
    query('new')
    finish(pending[1], 2, 'stale.txt:1:1:old\n', 'rg: stale error')
    hides('stale')
    shows('Loading')
    wait_for_requests(2)
    finish(pending[2], 0, 'fresh.txt:1:1:new\n')
    finish(pending[1], 2, 'stale.txt:1:1:old\n', 'rg: stale error')
    shows('fresh.txt')
    hides('stale')
  end)

  it('drops a pending grep when the query is cleared', function()
    picker.open('grep')
    query('old')
    query('')
    vim.wait(250)
    eq(0, #pending)
    hides('Loading')
  end)

  it('counts matches while filtering and switching sources', function()
    picker.open('files')
    finish(pending[1], 0, 'alpha.txt\nbeta.txt\ngamma.md\n')
    shows(' 3/3 ')
    shows('toggle ignore')
    query('txt')
    shows(' 2/3 ')
    shows('toggle ignore')
    query('zzz')
    shows(' 0/3 ')

    picker._switch_source('grep')
    vim.wait(20)
    hides('/3 ')
    query('a')
    wait_for_requests(2)
    finish(pending[2], 0, 'a.txt:1:1:a\na.txt:2:1:a\n')
    shows(' 2 ')

    picker._switch_source('tree')
    finish(pending[3], 0, 'dir/alpha.txt\ndir/beta.txt\ngamma.md\n')
    shows(' 3/3 ')
    query('txt')
    shows(' 2/3 ')
  end)

  it('counts the items of vim.ui.select', function()
    picker.ui_select({ 'a1', 'a2', 'b' }, {}, function() end)
    shows(' 3/3 ')
    query('a')
    shows(' 2/3 ')
  end)

  it('filters the tree by a query typed before its files are loaded', function()
    picker.open('tree')
    shows('Loading')
    query('deep-entry')
    finish(pending[1], 0, 'dir/deep-entry.txt\nother.txt\n')
    shows('deep-entry.txt')
    hides('other.txt')
    shows(' 1/2 ')
    hides('Loading')
  end)

  it('keeps the tree cursor when its files finish loading', function()
    picker.open('tree')
    vim.api.nvim_feedkeys('jj', 'x', false)
    local win = vim.fn.bufwinid(buffer_with_filetype('picker_list'))
    eq(3, vim.api.nvim_win_get_cursor(win)[1])
    finish(pending[1], 0, 'a.txt\n')
    eq(3, vim.api.nvim_win_get_cursor(win)[1])
    hides('Loading')
  end)

  describe('on a directory in the tree', function()
    local cwd = assert(vim.uv.cwd())
    ---@type string
    local dir

    before_each(function()
      dir = vim.fn.tempname()
      local files = { 'bar/x1', 'bar/y1', 'foo/sub/x1', 'foo/y1' }
      for _, file in ipairs(files) do
        vim.fn.mkdir(vim.fs.dirname(dir .. '/' .. file), 'p')
        vim.fn.writefile({}, dir .. '/' .. file)
      end
      vim.cmd.cd(dir)
      picker.open('tree')
      finish(pending[1], 0, table.concat(files, '\n') .. '\n')
    end)

    after_each(function()
      picker.close()
      vim.cmd.cd(cwd)
      vim.fn.delete(dir, 'rf')
    end)

    ---@param keys string
    local function press(keys)
      vim.api.nvim_feedkeys(vim.keycode(keys), 'x', false)
    end

    ---@param name string
    local function select(name)
      for row, line in ipairs(lines()) do
        if line:match('%S+$') == name then
          press(row .. 'G')
          vim.api.nvim_exec_autocmds('CursorMoved', { buf = buffer_with_filetype('picker_list') })
          return
        end
      end
      error('missing row: ' .. name)
    end

    ---@param prompt string
    ---@param names string[]
    ---@param selected string
    local function expect_state(prompt, names, selected)
      local list = buffer_with_filetype('picker_list')
      local shown = vim.tbl_map(function(line)
        return line:match('%S+$')
      end, lines())
      local prompt_buf = buffer_with_filetype('picker_prompt')
      eq({ prompt = { '> ' .. prompt }, names = names, selected = selected }, {
        prompt = vim.api.nvim_buf_get_lines(prompt_buf, 0, -1, false),
        names = shown,
        selected = shown[vim.api.nvim_win_get_cursor(vim.fn.bufwinid(list))[1]],
      })
    end

    for _, key in ipairs({ 'l', '<CR>' }) do
      it('clears the query and opens the directory with ' .. key, function()
        query('foo')
        select('foo')
        press(key)
        expect_state('', { 'bar', 'foo', 'sub', 'y1' }, 'foo')
        shows(' 4/4 ')
        query('foo')
        expect_state('foo', { 'foo', 'sub', 'x1', 'y1' }, 'x1')
      end)

      it('opens the parents of a filtered directory with ' .. key, function()
        query('foo')
        select('sub')
        press(key)
        expect_state('', { 'bar', 'foo', 'sub', 'x1', 'y1' }, 'sub')
      end)
    end

    it('keeps the query and moves to the parent with h', function()
      select('foo')
      press('l')
      query('foo')
      select('sub')
      press('h')
      expect_state('foo', { 'foo', 'sub', 'x1', 'y1' }, 'foo')
      press('h')
      expect_state('foo', { 'foo', 'sub', 'x1', 'y1' }, 'foo')
    end)

    it('opens and closes the directory in place without a query', function()
      for open, close in pairs({ l = 'h', ['<CR>'] = '<CR>' }) do
        select('foo')
        press(open)
        expect_state('', { 'bar', 'foo', 'sub', 'y1' }, 'foo')
        press(close)
        expect_state('', { 'bar', 'foo' }, 'foo')
      end
    end)
  end)

  it('shows a tree error next to the directories and for a query', function()
    picker.open('tree')
    finish(pending[1], 2, '', 'rg: tree failure')
    shows('rg: tree failure')
    query('anything')
    shows('rg: tree failure')
    hides('No matches')
  end)

  it('clears the rows of the previous source while the next one loads', function()
    picker.open('files')
    finish(pending[1], 0, 'previous-entry.txt\n')
    shows('previous-entry.txt')
    picker._switch_source('git')
    eq({ '' }, lines())
    shows('Loading')
  end)

  for _, case in ipairs({
    { name = 'a git failure', code = 128, stderr = 'fatal: unsafe repository', requests = 2 },
    { name = 'a missing base branch', code = 1, stderr = '', requests = 5 },
  }) do
    it('tells ' .. case.name .. ' apart in the branch scope', function()
      ---@type string?
      local message
      local delivered = false
      require('kago.picker.sources.git').load(picker.config, { scope = 'branch' }, function(_, err)
        delivered, message = true, err
      end)
      finish(pending[1], 128, '', 'fatal: not a symbolic ref')
      for i = 2, case.requests do
        finish(pending[i], case.code, '', case.stderr)
      end
      assert(delivered)
      eq(case.requests, #pending)
      eq(case.code == 128, message == case.stderr)
      assert(message and message ~= '')
    end)
  end

  it('shows git loading, failures and an empty result', function()
    picker.open('git')
    shows('Loading')
    finish(pending[1], 128, '', 'fatal: bad index')
    shows('fatal: bad index')
    picker._switch_source('git')
    hides('fatal')
    finish(pending[2], 0, '')
    shows('No matches')
  end)

  -- The matched characters of each visible row, read back from the drawn screen.
  ---@param win integer?
  ---@return table<string, string> matched
  ---@return string[] rows
  local function drawn_matches(win)
    draw()
    win = win or vim.fn.bufwinid(buffer_with_filetype('picker_list'))
    local border = vim.fn.win_screenpos(win)
    local top, left = border[1] + 1, border[2] + 1
    local right = left + vim.api.nvim_win_get_width(win) - 1
    local matched, rows = {}, {}
    for row = top, top + vim.api.nvim_win_get_height(win) - 1 do
      local text, marked = {}, {}
      local plain = vim.fn.screenattr(row, right)
      for col = left, right do
        local char = vim.fn.screenstring(row, col)
        text[#text + 1] = char
        if vim.fn.screenattr(row, col) ~= plain then
          marked[#marked + 1] = char
        end
      end
      local line = vim.trim(table.concat(text))
      rows[#rows + 1] = line
      matched[line] = table.concat(marked)
    end
    return matched, rows
  end

  ---@param text string
  ---@return string[] rows
  local function expect_every_row_matches(text)
    local matched, rows = drawn_matches()
    for _, row in ipairs(rows) do
      eq(text, matched[row], { fail_reason = 'wrong highlight in "' .. row .. '"' })
    end
    return rows
  end

  ---@param count integer
  local function open_numbered(count)
    local items = {}
    for i = 1, count do
      items[i] = ('entry-%04d'):format(i)
    end
    picker.ui_select(items, {}, function() end)
  end

  it('sets match highlights only for the rows on screen', function()
    open_numbered(3000)
    local set_extmark = vim.api.nvim_buf_set_extmark
    local count = 0
    vim.api.nvim_buf_set_extmark = function(...)
      count = count + 1
      return set_extmark(...)
    end
    local ok, err = pcall(function()
      query('entry')
      -- One redraw, unlike draw(), so that each row is drawn once.
      vim.cmd.redraw({ bang = true })
    end)
    vim.api.nvim_buf_set_extmark = set_extmark
    assert(ok, err)
    eq(3000, #lines())
    local height = vim.api.nvim_win_get_height(vim.fn.bufwinid(buffer_with_filetype('picker_list')))
    assert(count > 0, 'the visible rows need highlights')
    assert(count <= 2 * height, count .. ' extmarks for ' .. height .. ' rows')
  end)

  it('highlights the rows reached by scrolling and wrapping around', function()
    open_numbered(200)
    query('entry')
    local prompt = buffer_with_filetype('picker_prompt')
    local function press(keys)
      vim.api.nvim_set_current_win(vim.fn.bufwinid(prompt))
      vim.api.nvim_feedkeys(vim.keycode('A' .. keys), 'x', false)
    end
    ---@param selected string
    local function expect_row(selected)
      assert(vim.list_contains(expect_every_row_matches('entry'), selected))
    end
    expect_row('entry-0001')
    press('<C-k>')
    expect_row('entry-0200')
    press(('<C-k>'):rep(100))
    expect_row('entry-0100')
    press(('<C-j>'):rep(101))
    expect_row('entry-0001')
  end)

  it('follows the query and drops highlights when it is cleared', function()
    open_numbered(200)
    query('0007')
    eq('0007', drawn_matches()['entry-0007'])
    query('entry-0007')
    eq('entry-0007', drawn_matches()['entry-0007'])
    query('')
    eq('', drawn_matches()['entry-0007'])
  end)

  it('highlights the matched characters after line breaks in the item', function()
    picker.ui_select({ 1 }, {
      format_item = function()
        return 'first\r\nsecond\nthird'
      end,
    }, function() end)
    query('third')
    eq('third', drawn_matches()['first  second third'])
  end)

  it('highlights only the matched characters among multibyte text', function()
    local items = { '日本語abc', 'か\u{3099}き abc', '👨‍👩‍👧 abc' }
    picker.ui_select(items, {}, function() end)
    query('abc')
    for _, row in ipairs(items) do
      eq('abc', drawn_matches()[row], { fail_reason = 'wrong highlight in "' .. row .. '"' })
    end
    query('本語')
    eq('本語', drawn_matches()['日本語abc'])
  end)

  it('filters, highlights and accepts an item containing NUL', function()
    ---@type string?
    local accepted
    picker.ui_select({ 'alpha', 'be\0ta日本' }, {}, function(value)
      accepted = value
    end)
    query('alp')
    eq({ 'alpha' }, lines())
    query('ta本')
    -- Neovim draws the NUL as ^@ in a color of its own.
    eq('^@ta本', drawn_matches()['be^@ta日本'])
    query('\0')
    eq({ 'be\0ta日本' }, lines())
    vim.api.nvim_set_current_win(vim.fn.bufwinid(buffer_with_filetype('picker_prompt')))
    vim.api.nvim_feedkeys(vim.keycode('A<CR>'), 'x', false)
    eq('be\0ta日本', accepted)
  end)

  it('leaves another buffer shown in the list window alone', function()
    open_numbered(200)
    query('entry')
    local win = vim.fn.bufwinid(buffer_with_filetype('picker_list'))
    eq('entry', drawn_matches(win)['entry-0002'])
    local other = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(other, 0, -1, false, { 'unrelated 1', 'unrelated 2' })
    vim.api.nvim_win_set_buf(win, other)
    eq('', drawn_matches(win)['unrelated 2'])
  end)

  it('highlights file names in the tree while moving through it', function()
    picker.open('tree')
    local files = {}
    for i = 1, 200 do
      files[i] = ('dir/entry-%04d.txt'):format(i)
    end
    finish(pending[1], 0, table.concat(files, '\n') .. '\n')
    query('entry')
    local list = buffer_with_filetype('picker_list')
    vim.api.nvim_feedkeys('G', 'x', false)
    vim.api.nvim_exec_autocmds('CursorMoved', { buf = list })
    vim.api.nvim_feedkeys('k', 'x', false)
    eq(200, vim.api.nvim_win_get_cursor(vim.fn.bufwinid(list))[1])
    local rows = expect_every_row_matches('entry')
    assert(rows[#rows]:find('entry-0200.txt', 1, true))
  end)

  it('highlights only the matched characters of multibyte file names in the tree', function()
    picker.open('tree')
    finish(pending[1], 0, '資料/日本語abc.txt\n資料/会議/議事録.txt\n')
    ---@param text string
    ---@param name string
    local function expect_match(text, name)
      query(text)
      for row, matched in pairs(drawn_matches()) do
        if row:find(name, 1, true) then
          eq(text:match('[^/]*$'), matched)
          return
        end
      end
      error('missing row: ' .. name)
    end
    expect_match('abc', '日本語abc.txt')
    expect_match('本語', '日本語abc.txt')
    -- Only the part of the match that is in the name has a place on the row.
    expect_match('会議/議事', '議事録.txt')
    query('\0')
    shows('No matches')
  end)
end)
