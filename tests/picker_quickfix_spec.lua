local eq = require('mini.test').expect.equality
local picker = require('kago.picker')

local config = picker.config
local cwd = assert(vim.uv.cwd())
---@type string
local dir

---@param filetype string
---@return integer
local function buffer_with_filetype(filetype)
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.bo[buf].filetype == filetype then
      return buf
    end
  end
  error('missing buffer: ' .. filetype)
end

---@return boolean
local function is_open()
  return vim.iter(vim.api.nvim_list_bufs()):any(function(buf)
    return vim.bo[buf].filetype == 'picker_list'
  end)
end

local function lines()
  return vim.api.nvim_buf_get_lines(buffer_with_filetype('picker_list'), 0, -1, false)
end

---@param done fun(): boolean
local function wait(done)
  assert(vim.wait(5000, done, 5), 'timed out')
end

---@param expected string[]
local function wait_for_lines(expected)
  vim.wait(5000, function()
    local shown = lines()
    table.sort(shown)
    return vim.deep_equal(expected, shown)
  end, 5)
  local shown = lines()
  table.sort(shown)
  eq(expected, shown)
end

---@param text string
local function query(text)
  local prompt = buffer_with_filetype('picker_prompt')
  vim.api.nvim_buf_set_lines(prompt, 0, -1, false, { '> ' .. text })
  vim.api.nvim_exec_autocmds('TextChangedI', { buf = prompt })
end

---@param keys string
local function press(keys)
  vim.api.nvim_feedkeys(vim.keycode('A' .. keys), 'x', false)
end

---@param text string
local function go_to(text)
  for _ = 1, #lines() do
    local win = vim.fn.bufwinid(buffer_with_filetype('picker_list'))
    if lines()[vim.api.nvim_win_get_cursor(win)[1]] == text then
      return
    end
    press('<C-n>')
  end
  error('missing row: ' .. text)
end

---@param text string
local function select(text)
  go_to(text)
  press('<Tab>')
end

-- The rows that have the mark.
---@return string[]
local function marked()
  local list = buffer_with_filetype('picker_list')
  local rows = {}
  for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(list, -1, 0, -1, { details = true })) do
    if assert(mark[4]).sign_text then
      rows[#rows + 1] = lines()[mark[2] + 1]
    end
  end
  return rows
end

---@param name string
---@param contents string[]?
local function write(name, contents)
  vim.fn.mkdir(vim.fs.dirname(dir .. '/' .. name), 'p')
  vim.fn.writefile(contents or {}, dir .. '/' .. name)
end

-- The names of the files in the quickfix list, relative to dir.
---@return string[]
local function sent_files()
  local names = {}
  for i, entry in ipairs(vim.fn.getqflist()) do
    eq(1, entry.valid, { fail_reason = ':cnext would skip entry ' .. i })
    names[i] = vim.fs.relpath(dir, vim.api.nvim_buf_get_name(entry.bufnr))
  end
  return names
end

---@return string
local function quickfix_title()
  return vim.api.nvim_eval("getqflist({'title': 1}).title")
end

---@param ... string
local function git(...)
  local result = vim
    .system({ 'git', '-c', 'user.name=t', '-c', 'user.email=t@example.com', ... }, { cwd = dir })
    :wait()
  eq(0, result.code, { fail_reason = result.stderr })
end

describe('picker selection and quickfix', function()
  before_each(function()
    picker.config = vim.tbl_extend('force', config, { debounce_ms = 5 })
    vim.fn.setqflist({}, 'f')
    dir = vim.fn.tempname()
    vim.fn.mkdir(dir, 'p')
    dir = assert(vim.uv.fs_realpath(dir))
    vim.cmd.cd(dir)
  end)

  after_each(function()
    picker.close()
    picker.config = config
    vim.cmd.stopinsert()
    vim.cmd.cclose()
    vim.cmd('silent! only!')
    vim.cmd('silent! %bwipeout!')
    vim.cmd.cd(cwd)
    vim.fn.delete(dir, 'rf')
  end)

  local function open_files()
    for _, name in ipairs({ 'a.txt', 'b.txt', 'c.md', 'space % # |.txt' }) do
      write(name)
    end
    picker.files()
    wait_for_lines({ 'a.txt', 'b.txt', 'c.md', 'space % # |.txt' })
  end

  it('sends only the selected files, closes the picker and opens the list', function()
    open_files()
    select('a.txt')
    select('space % # |.txt')
    press('<C-q>')
    local sent = sent_files()
    table.sort(sent)
    eq({ 'a.txt', 'space % # |.txt' }, sent)
    assert(not is_open(), 'the picker is still open')
    eq('quickfix', vim.bo.buftype)
    eq('files', quickfix_title())
  end)

  it('sends every item that matches the query when none is selected', function()
    open_files()
    query('.txt')
    local shown = lines()
    eq(3, #shown)
    press('<C-q>')
    eq(shown, sent_files())
    eq('files: .txt', quickfix_title())
  end)

  it('sends the items of a query typed in the same input', function()
    open_files()
    press('c.md<C-q>')
    eq({ 'c.md' }, sent_files())
  end)

  it('marks the selected items, moves on, and undoes a selection', function()
    vim.fn.setline(1, { 'one', 'two', 'three' })
    picker.buf_lines()
    wait(function()
      return #lines() == 3
    end)
    press('<Tab><Tab>')
    eq({ 'one', 'two' }, marked())
    press('<C-p><Tab>')
    eq({ 'one' }, marked())
    press('<C-q>')
    eq(1, #vim.fn.getqflist())
  end)

  it('keeps the selection while the query changes', function()
    open_files()
    select('c.md')
    query('.txt')
    eq({}, marked())
    select('a.txt')
    eq({ 'a.txt' }, marked())
    query('')
    local shown = marked()
    table.sort(shown)
    eq({ 'a.txt', 'c.md' }, shown)
    query('b')
    press('<C-q>')
    local sent = sent_files()
    table.sort(sent)
    eq({ 'a.txt', 'c.md' }, sent)
  end)

  it('shows the number of selected items', function()
    open_files()
    select('a.txt')
    query('zzz')
    local win = vim.fn.bufwinid(buffer_with_filetype('picker_list'))
    eq({ { ' 1 selected, 0/4 ' } }, vim.api.nvim_win_get_config(win).title)
  end)

  it('sends the line and column of grep results', function()
    write('sub/a:b.txt', { 'x', '日本 needle: 1:2:3' })
    picker.grep()
    query('needle')
    wait_for_lines({ 'sub/a:b.txt:2:8:日本 needle: 1:2:3' })
    press('<C-q>')
    eq({ 'sub/a:b.txt' }, sent_files())
    local entry = assert(vim.fn.getqflist()[1])
    eq({ 2, 8, '日本 needle: 1:2:3' }, { entry.lnum, entry.col, entry.text })
    eq('grep: needle', quickfix_title())
  end)

  it('drops the selection when grep searches again', function()
    write('a.txt', { 'needle one', 'needle two' })
    picker.grep()
    query('needle')
    wait_for_lines({ 'a.txt:1:1:needle one', 'a.txt:2:1:needle two' })
    select('a.txt:2:1:needle two')
    query('needle o')
    -- The old results are still in the list.
    press('<C-q>')
    assert(is_open(), 'sent the results of the previous query')
    wait_for_lines({ 'a.txt:1:1:needle one' })
    query('needle')
    wait_for_lines({ 'a.txt:1:1:needle one', 'a.txt:2:1:needle two' })
    eq({}, marked())
    press('<C-q>')
    eq(2, #vim.fn.getqflist())
  end)

  it('points at the buffers themselves', function()
    local buf = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(buf, dir .. '/unsaved')
    local other = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(other, dir .. '/other')
    picker.buffers()
    wait_for_lines({ dir .. '/other', dir .. '/unsaved' })
    select(dir .. '/unsaved')
    press('<C-q>')
    eq({ 'unsaved' }, sent_files())
    eq(buf, assert(vim.fn.getqflist()[1]).bufnr)
  end)

  it('points at the lines of the buffer without a name', function()
    local buf = vim.api.nvim_get_current_buf()
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'one', 'two', 'nul\0' })
    picker.buf_lines()
    wait(function()
      return #lines() == 3
    end)
    press('<C-n><Tab><Tab><C-q>')
    local sent = vim.tbl_map(function(entry)
      return { entry.bufnr, entry.lnum, entry.valid }
    end, vim.fn.getqflist())
    eq({ { buf, 2, 1 }, { buf, 3, 1 } }, sent)
    vim.bo[buf].modified = false
  end)

  it('sends changed git files from a subdirectory, without the deleted ones', function()
    git('init', '-q')
    write('gone.txt')
    write('sub/kept.txt')
    git('add', '.')
    git('commit', '-qm', 'init')
    vim.fn.delete(dir .. '/gone.txt')
    write('top.txt')
    write('sub/kept.txt', { 'changed' })
    vim.cmd.cd(dir .. '/sub')
    picker.git()
    wait_for_lines({ ' D gone.txt', ' M sub/kept.txt', '?? top.txt' })
    press('<C-q>')
    eq({ 'sub/kept.txt', 'top.txt' }, sent_files())
  end)

  it('stays open when only deleted files are selected', function()
    git('init', '-q')
    write('gone.txt')
    git('add', '.')
    git('commit', '-qm', 'init')
    vim.fn.delete(dir .. '/gone.txt')
    picker.git()
    wait_for_lines({ ' D gone.txt' })
    local notify = vim.notify
    local messages = {}
    vim.notify = function(message)
      messages[#messages + 1] = message
    end
    press('<Tab><C-q>')
    vim.notify = notify
    eq(1, #messages)
    assert(is_open(), 'the picker was closed')
    eq({}, vim.fn.getqflist())
  end)

  it('drops the selection when <C-g> shows ignored files', function()
    write('.ignore', { 'ignored.txt' })
    write('a.txt')
    write('ignored.txt')
    picker.files()
    wait_for_lines({ '.ignore', 'a.txt' })
    select('a.txt')
    press('<C-g>')
    wait_for_lines({ '.ignore', 'a.txt', 'ignored.txt' })
    eq({}, marked())
    press('<C-q>')
    eq(3, #sent_files())
  end)

  it('drops the selection when <C-g> changes the scope of git', function()
    git('init', '-q', '-b', 'main')
    write('a.txt')
    git('add', '.')
    git('commit', '-qm', 'init')
    git('switch', '-qc', 'topic')
    write('b.txt')
    git('add', '.')
    git('commit', '-qm', 'topic')
    write('c.txt')
    picker.git()
    wait_for_lines({ '?? c.txt' })
    press('<Tab><C-g>')
    wait_for_lines({ '?? c.txt', 'A  b.txt' })
    eq({}, marked())
    press('<C-q>')
    eq({ 'b.txt', 'c.txt' }, sent_files())
  end)

  -- Fed keys never wait for the rest of a mapping, so this cannot be seen by pressing them.
  it('does not let <C-g> wait for longer global mappings', function()
    for _, open in ipairs({ picker.files, picker.git }) do
      open()
      eq(1, vim.fn.maparg('<C-g>', 'i', false, true).nowait)
    end
  end)

  it('does nothing on the keys in vim.ui.select', function()
    ---@type string?
    local choice
    picker.ui_select({ 'a', 'b' }, {}, function(item)
      choice = item
    end)
    press('<Tab><C-q>')
    eq({ '> ' }, vim.api.nvim_buf_get_lines(buffer_with_filetype('picker_prompt'), 0, -1, false))
    eq({}, marked())
    eq({}, vim.fn.getqflist())
    press('<CR>')
    eq('a', choice)
  end)

  it('does nothing on the keys in the tree', function()
    write('a.txt')
    write('b.txt')
    picker.open('tree')
    wait(function()
      return #lines() == 2
    end)
    local list = buffer_with_filetype('picker_list')
    vim.api.nvim_feedkeys(vim.keycode('<Tab><C-q>'), 'x', false)
    eq({ list, 'n' }, { vim.api.nvim_get_current_buf(), vim.fn.mode() })
    vim.api.nvim_set_current_win(vim.fn.bufwinid(buffer_with_filetype('picker_prompt')))
    press('<Tab><C-q>')
    eq({ '> ' }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
    eq({}, marked())
    eq({}, vim.fn.getqflist())
  end)
end)
