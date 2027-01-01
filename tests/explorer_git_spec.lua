local eq = require('mini.test').expect.equality

local git = require('kago.explorer.git')
local explorer = require('kago.explorer')
explorer.setup()

---@type string
local root

local function command(args)
  local cmd = { 'git', '-c', 'core.hooksPath=/dev/null', '-c', 'commit.gpgsign=false' }
  vim.list_extend(cmd, args)
  local result = vim.system(cmd, { cwd = root }):wait()
  assert(result.code == 0, result.stderr)
  return result.stdout
end

local function fetch(path)
  ---@type table<string, string>?
  local result
  ---@type string?
  local failure
  git.fetch(path, function(status, err)
    result, failure = status, err
  end)
  assert(
    vim.wait(10000, function()
      return result ~= nil
    end),
    'git fetch timed out'
  )
  assert(not failure, failure)
  return assert(result)
end

local function feed(keys)
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, false, true), 'x', false)
end

describe('explorer git', function()
  before_each(function()
    root = vim.fn.tempname()
    vim.fn.mkdir(root, 'p')
    root = assert(vim.uv.fs_realpath(root))
  end)

  after_each(function()
    explorer.close()
    vim.cmd('stopinsert')
    vim.cmd('silent! only!')
    vim.cmd('silent! %bwipeout!')
    vim.fn.delete(root, 'rf')
  end)

  it('parses porcelain statuses, renames, ignored paths and conflicts', function()
    local parsed = git.parse(
      root,
      table.concat({
        'MM dir/日本 語.txt',
        ' D deleted/a.txt',
        'R  renamed/new.txt',
        'old/ M tricky\nname.txt',
        '?? unknown/line\nbreak.txt',
        '!! ignored.txt',
        'A  added.txt',
        '',
      }, '\0')
    )
    eq('MM', parsed[root .. '/dir/日本 語.txt'])
    eq('MM', parsed[root .. '/dir'])
    eq(' D', parsed[root .. '/deleted'])
    eq('R ', parsed[root .. '/renamed/new.txt'])
    eq('R ', parsed[root .. '/old'])
    eq(' ?', parsed[root .. '/unknown/line\nbreak.txt'])
    eq('!!', parsed[root .. '/ignored.txt'])
    local ignored = git.parse(root, '!! cache/\0!! logs/debug.log\0')
    assert(ignored[root] == nil and ignored[root .. '/logs'] == nil)
    eq('!!', git.status(ignored, root .. '/cache/nested/日本 語.txt'))
    eq(nil, (git.status(ignored, root .. '/cache-other/file.txt')))
    eq('A ', parsed[root .. '/added.txt'])
    eq('RD', parsed[root])
    for _, xy in ipairs({ 'DD', 'AU', 'UD', 'UA', 'DU', 'AA', 'UU' }) do
      eq('UU', git.parse(root, xy .. ' conflict.txt\0')[root .. '/conflict.txt'])
    end
  end)

  it('refreshes Git decorations and ignored descendants in a real repository', function()
    assert(next(fetch(root)) == nil, 'non-repository should have no status')
    command({ 'init', '-q' })
    vim.fn.mkdir(root .. '/dir', 'p')
    vim.fn.writefile({ 'base' }, root .. '/dir/file.txt')
    vim.fn.writefile({ 'remove' }, root .. '/dir/deleted.txt')
    vim.fn.writefile({ 'rename' }, root .. '/old.txt')
    command({ 'add', '.' })
    command({
      '-c',
      'user.name=Explorer Test',
      '-c',
      'user.email=test@example.invalid',
      'commit',
      '-qm',
      'fixture',
    })
    assert(next(fetch(root)) == nil, 'clean repository should have no status')
    vim.fn.writefile({ 'staged' }, root .. '/dir/file.txt')
    command({ 'add', 'dir/file.txt' })
    vim.fn.writefile({ 'unstaged' }, root .. '/dir/file.txt')
    vim.fn.delete(root .. '/dir/deleted.txt')
    command({ 'mv', 'old.txt', '日本 語\nnew.txt' })
    vim.fn.writefile({}, root .. '/untracked.txt')
    local statuses = fetch(root .. '/dir')
    eq('MM', statuses[root .. '/dir/file.txt'])
    eq('MD', statuses[root .. '/dir'])
    eq('R ', statuses[root .. '/日本 語\nnew.txt'])
    eq(' ?', statuses[root .. '/untracked.txt'])

    explorer.open({ root = root })
    local buf = vim.api.nvim_get_current_buf()
    local ns = vim.api.nvim_get_namespaces().kago_explorer_git
    local function marks()
      return vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })
    end
    assert(vim.wait(10000, function()
      return #marks() > 0
    end))
    local first = assert(marks()[1])
    eq('right_align', assert(first[4]).virt_text_pos)
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    feed('l')
    local found = false
    for _, mark in ipairs(marks()) do
      local line = assert(vim.api.nvim_buf_get_lines(buf, mark[2], mark[2] + 1, false)[1])
      if line:find('file.txt', 1, true) then
        local chunks = assert(assert(mark[4]).virt_text)
        assert(assert(chunks[1])[1] == '●' and assert(chunks[3])[1] == '●')
        found = true
      end
    end
    assert(found, 'expanded file should receive both status icons')
    local selected = vim.api.nvim_get_current_line()
    command({ 'add', '.' })
    command({
      '-c',
      'user.name=Explorer Test',
      '-c',
      'user.email=test@example.invalid',
      'commit',
      '-qm',
      'changes',
    })
    feed('u')
    assert(
      vim.wait(10000, function()
        return #marks() == 0
      end),
      'refresh should clear old decorations'
    )
    assert(vim.api.nvim_get_current_line() == selected, 'git refresh moved cursor')
    local target = vim.api.nvim_get_current_win()
    vim.cmd('wincmd p')
    vim.cmd.edit(root .. '/dir/file.txt')
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'saved change' })
    vim.cmd.write()
    assert(
      vim.wait(10000, function()
        return #marks() > 0
      end),
      'saving should refresh status'
    )
    assert(vim.api.nvim_get_current_win() ~= target, 'refresh stole focus')
    explorer.close()

    vim.fn.mkdir(root .. '/cache/nested', 'p')
    vim.fn.writefile({}, root .. '/cache/nested/日本 語.txt')
    vim.fn.writefile({}, root .. '/debug.log')
    vim.fn.writefile({}, root .. '/keep.log')
    vim.fn.writefile({}, root .. '/excluded.txt')
    vim.fn.writefile({ 'excluded.txt' }, root .. '/.git/info/exclude')
    vim.fn.writefile({ 'cache/', '*.log', '!keep.log', 'dir/file.txt' }, root .. '/.gitignore')
    local ignored_status = fetch(root)
    eq('!!', ignored_status[root .. '/cache'])
    eq('!!', ignored_status[root .. '/debug.log'])
    eq('!!', ignored_status[root .. '/excluded.txt'])
    eq(' ?', ignored_status[root .. '/keep.log'])
    assert(ignored_status[root .. '/dir/file.txt'] == ' M', 'tracked file must retain Git status')
    explorer.open({ root = root .. '/cache' })
    buf = vim.api.nvim_get_current_buf()
    assert(vim.wait(10000, function()
      return #marks() > 0
    end))
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    feed('l')
    local dimmed, marked = false, false
    for _, mark in ipairs(marks()) do
      local line = assert(vim.api.nvim_buf_get_lines(buf, mark[2], mark[2] + 1, false)[1])
      local details = assert(mark[4])
      if line:find('日本 語.txt', 1, true) then
        if details.hl_group then
          eq('NonText', details.hl_group)
          eq('日本 語.txt', line:sub(mark[3] + 1, details.end_col))
          dimmed = true
        elseif details.virt_text then
          eq('◌', assert(details.virt_text[2])[1])
          marked = true
        end
      end
    end
    assert(dimmed and marked, 'ignored descendants need dimmed names and markers')
    feed('/日本<Esc>')
    assert(vim.wait(10000, function()
      return assert(vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1]):find('1 matches', 1, true)
        ~= nil
    end))
    local below_root = false
    for _, mark in ipairs(marks()) do
      below_root = below_root or mark[2] > 0
    end
    assert(below_root, 'filtering an ignored root must keep decorating the entries below it')
    feed('/<C-u><Esc>')
    vim.fn.writefile({}, root .. '/.gitignore')
    feed('u')
    assert(
      vim.wait(10000, function()
        for _, mark in ipairs(marks()) do
          if assert(mark[4]).hl_group then
            return false
          end
        end
        return #marks() > 0
      end),
      'refresh must remove ignored name highlights'
    )
    explorer.close()
  end)

  describe('ignored files', function()
    local function lines()
      return vim.api.nvim_buf_get_lines(0, 0, -1, false)
    end

    -- The names below the root, in order, without markers and icons.
    local function names()
      local result = {}
      for _, line in ipairs(vim.list_slice(lines(), 2)) do
        result[#result + 1] = line:match('(%S+)$')
      end
      return result
    end

    local function wait_names(expected)
      vim.wait(10000, function()
        return vim.deep_equal(names(), expected)
      end)
      eq(expected, names())
    end

    before_each(function()
      -- What H and I show lasts as long as the tabpage.
      vim.cmd('tabnew | tabonly')
      for _, dir in ipairs({ 'cache', 'src' }) do
        vim.fn.mkdir(root .. '/' .. dir, 'p')
      end
      for _, name in ipairs({
        'cache/a.txt',
        'src/a.txt',
        'src/b.log',
        'a.log',
        'z.txt',
        '.a.log',
        '.a.txt',
      }) do
        vim.fn.writefile({}, root .. '/' .. name)
      end
      vim.fn.writefile({ 'cache/', '*.log' }, root .. '/.gitignore')
    end)

    it('are shown until I hides them, together with the hidden files of H', function()
      command({ 'init', '-q' })
      explorer.open({ root = root })
      wait_names({ 'cache', 'src', 'a.log', 'z.txt' })
      -- The git status has not arrived yet, so this also covers applying it afterwards.
      feed('I')
      wait_names({ 'src', 'z.txt' })
      vim.api.nvim_win_set_cursor(0, { 2, 0 })
      feed('l')
      wait_names({ 'src', 'a.txt', 'z.txt' })
      feed('H')
      wait_names({ '.git', 'src', 'a.txt', '.a.txt', '.gitignore', 'z.txt' })
      feed('I')
      wait_names({
        '.git',
        'cache',
        'src',
        'a.txt',
        'b.log',
        '.a.log',
        '.a.txt',
        '.gitignore',
        'a.log',
        'z.txt',
      })
      feed('H')
      wait_names({ 'cache', 'src', 'a.txt', 'b.log', 'a.log', 'z.txt' })
    end)

    it('are left out of the filter results and their count', function()
      command({ 'init', '-q' })
      explorer.open({ root = root })
      feed('I')
      feed('/a.<Esc>')
      wait_names({ 'src', 'a.txt' })
      assert(assert(lines()[1]):find('1 matches', 1, true), lines()[1])
      assert(vim.api.nvim_get_current_line():find('a.txt', 1, true))
      feed('I')
      wait_names({ 'cache', 'a.txt', 'src', 'a.txt', 'a.log' })
      assert(assert(lines()[1]):find('3 matches', 1, true), lines()[1])
      feed('IH')
      wait_names({ 'src', 'a.txt', '.a.txt' })
    end)

    it('follow a changed gitignore on refresh and keep the selection', function()
      command({ 'init', '-q' })
      explorer.open({ root = root })
      feed('I')
      wait_names({ 'src', 'z.txt' })
      vim.api.nvim_win_set_cursor(0, { 3, 0 })
      vim.fn.writefile({ 'src/' }, root .. '/.gitignore')
      feed('u')
      wait_names({ 'cache', 'a.log', 'z.txt' })
      assert(vim.api.nvim_get_current_line():find('z.txt', 1, true))
    end)

    it('keep tracked files visible in a directory that matches an ignore pattern', function()
      command({ 'init', '-q' })
      vim.fn.writefile({}, root .. '/cache/tracked.txt')
      command({ 'add', '-f', 'cache/tracked.txt' })
      explorer.open({ root = root })
      feed('I')
      wait_names({ 'cache', 'src', 'z.txt' })
      vim.api.nvim_win_set_cursor(0, { 2, 0 })
      feed('l')
      wait_names({ 'cache', 'tracked.txt', 'src', 'z.txt' })
    end)

    it('leave the cursor on a parent directory of the results when they change', function()
      command({ 'init', '-q' })
      explorer.open({ root = root })
      feed('I')
      feed('/a.<Esc>')
      wait_names({ 'src', 'a.txt' })
      vim.api.nvim_win_set_cursor(0, { 2, 0 })
      vim.fn.writefile({ 'cache/' }, root .. '/.gitignore')
      feed('I')
      wait_names({ 'cache', 'a.txt', 'src', 'a.txt', 'a.log' })
      assert(vim.api.nvim_get_current_line():find('src', 1, true))
      feed('I')
      wait_names({ 'src', 'a.txt' })
      assert(vim.api.nvim_get_current_line():find('src', 1, true))
      local sidebar = vim.api.nvim_get_current_win()
      vim.cmd('wincmd l')
      vim.cmd.edit(root .. '/z.txt')
      vim.cmd('silent write')
      vim.api.nvim_set_current_win(sidebar)
      wait_names({ 'src', 'a.txt', 'a.log' })
      assert(vim.api.nvim_get_current_line():find('src', 1, true))
      feed('/<C-u><Esc>')
    end)

    it('move the cursor to the first result when showing them gives the first ones', function()
      command({ 'init', '-q' })
      explorer.open({ root = root })
      feed('I')
      feed('/a.log<Esc>')
      wait_names({})
      vim.wait(10000, function()
        return assert(lines()[1]):find('0 matches', 1, true) ~= nil
      end)
      feed('I')
      wait_names({ 'a.log' })
      assert(vim.api.nvim_get_current_line():find('a.log', 1, true))
      feed('/<C-u><Esc>')
    end)

    it('are hidden alike in the tree and the filter after git rm --cached', function()
      command({ 'init', '-q' })
      command({ 'add', '-f', 'cache/a.txt' })
      command({
        '-c',
        'user.name=Explorer Test',
        '-c',
        'user.email=test@example.invalid',
        'commit',
        '-qm',
        'fixture',
      })
      command({ 'rm', '-rq', '--cached', 'cache' })
      explorer.open({ root = root })
      feed('I')
      wait_names({ 'src', 'z.txt' })
      feed('/a.<Esc>')
      wait_names({ 'src', 'a.txt' })
      feed('/<C-u><Esc>')
    end)

    it('stay visible below a root that is ignored itself', function()
      command({ 'init', '-q' })
      vim.fn.mkdir(root .. '/cache/sub')
      explorer.open({ root = root .. '/cache' })
      feed('I')
      vim.wait(10000, function()
        return #vim.api.nvim_buf_get_extmarks(
          0,
          vim.api.nvim_get_namespaces().kago_explorer_git,
          0,
          -1,
          {}
        ) > 0
      end)
      eq({ 'sub', 'a.txt' }, names())
      feed('/a.<Esc>')
      wait_names({ 'a.txt' })
      feed('/<C-u><Esc>')
    end)

    it('are marked and hidden below a root that is a path through a symbolic link', function()
      command({ 'init', '-q' })
      vim.fn.mkdir(root .. '/cache/sub')
      local link = root .. '-link'
      assert(vim.uv.fs_symlink(root, link))
      local ok, err = pcall(function()
        local statuses = fetch(link)
        eq('!!', statuses[link .. '/cache'])
        eq(' ?', statuses[link .. '/src/a.txt'])
        eq(' ?', statuses[link .. '/src'])
        eq(' ?', statuses[link])
        eq(' ?', fetch(link .. '/src')[link .. '/src/a.txt'])
        -- An ignored directory above the root applies to it as well.
        eq({ [link .. '/cache/sub'] = '!!' }, fetch(link .. '/cache/sub'))

        explorer.open({ root = link })
        feed('I')
        wait_names({ 'src', 'z.txt' })
        local marks = vim.api.nvim_buf_get_extmarks(
          0,
          vim.api.nvim_get_namespaces().kago_explorer_git,
          0,
          -1,
          {}
        )
        eq(3, #marks)
        feed('/a.<Esc>')
        wait_names({ 'src', 'a.txt' })
        feed('/<C-u><Esc>')
      end)
      vim.fn.delete(link)
      assert(ok, err)
    end)

    it('stay hidden when a later git status fails', function()
      command({ 'init', '-q' })
      explorer.open({ root = root })
      feed('I')
      wait_names({ 'src', 'z.txt' })
      vim.fn.writefile({ 'broken' }, root .. '/.git/index')
      local notify, failed = vim.notify, false
      vim.notify = function()
        failed = true
      end
      feed('u')
      vim.wait(10000, function()
        return failed
      end)
      vim.notify = notify
      assert(failed, 'git status should have failed')
      eq({ 'src', 'z.txt' }, names())
    end)

    it('do not make a save read the directories again', function()
      command({ 'init', '-q' })
      explorer.open({ root = root })
      local sidebar = vim.api.nvim_get_current_win()
      feed('I')
      wait_names({ 'src', 'z.txt' })
      local fetch_status, fetched = git.fetch, false
      git.fetch = function(cwd, callback)
        return fetch_status(cwd, function(...)
          callback(...)
          fetched = true
        end)
      end
      local dir, reads = vim.fs.dir, 0
      vim.fs.dir = function(...)
        reads = reads + 1
        return dir(...)
      end
      local ok, err = pcall(function()
        vim.cmd('wincmd p')
        vim.cmd.edit(root .. '/z.txt')
        local function save()
          fetched = false
          vim.cmd('silent write')
          assert(vim.wait(10000, function()
            return fetched
          end))
        end
        save()
        eq(0, reads)
        vim.fn.writefile({}, root .. '/new.log')
        save()
        assert(reads > 0, 'a new ignored file should update the list')
        vim.api.nvim_set_current_win(sidebar)
        eq({ 'src', 'z.txt' }, names())
      end)
      git.fetch, vim.fs.dir = fetch_status, dir
      assert(ok, err)
    end)

    it('are unknown outside a repository, where I changes nothing', function()
      local notify, messages = vim.notify, {}
      vim.notify = function(message)
        messages[#messages + 1] = message
      end
      local ok, err = pcall(function()
        explorer.open({ root = root })
        feed('I')
        vim.wait(300)
        eq({ 'cache', 'src', 'a.log', 'z.txt' }, names())
        feed('/a.<Esc>')
        wait_names({ 'cache', 'a.txt', 'src', 'a.txt', 'a.log' })
      end)
      vim.notify = notify
      assert(ok, err)
      eq({}, messages)
    end)
  end)

  it('cancels a repository lookup', function()
    local called = false
    local cancel = git.fetch(root, function()
      called = true
    end)
    cancel()
    vim.wait(200)
    assert(not called, 'cancelled fetch delivered stale result')
  end)

  it('cancels an in-flight status process without delivering stale data', function()
    local original_system = vim.system
    local pending = {}
    local killed = 0
    vim.system = function(_, _, callback)
      pending[#pending + 1] = callback
      return {
        kill = function()
          killed = killed + 1
        end,
      }
    end
    local ok, err = pcall(function()
      local delivered = false
      local stop = git.fetch(root, function()
        delivered = true
      end)
      pending[1]({ code = 0, stdout = root .. '\n' })
      vim.wait(100, function()
        return #pending == 2
      end)
      stop()
      pending[2]({ code = 0, stdout = ' M stale.txt\0' })
      vim.wait(50)
      assert(killed == 1 and not delivered, 'cancelled status process delivered stale data')
    end)
    vim.system = original_system
    assert(ok, err)
  end)
end)
