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

  ---@return string
  local function screen()
    -- A new float is drawn at the origin until the first redraw has settled its position.
    vim.cmd.redraw({ bang = true })
    vim.cmd.redraw({ bang = true })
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
end)
