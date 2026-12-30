local helpers = require('tests.helpers')
local scratch = helpers.scratch
local feed = helpers.feed

local T = helpers.new_set()

T['Atlas can review GitHub pull requests'] = function()
  assert(require('atlas.config').provider_options('github'), 'GitHub provider is disabled')
end

T['Atlas keeps window and change navigation consistent'] = function()
  local resolve = require('atlas.core.keymaps').resolve
  local want = {
    ['pulls.review.atlas.next_hunk'] = ']c',
    ['pulls.review.atlas.prev_hunk'] = '[c',
    ['pulls.review.atlas.next_file'] = ']f',
    ['pulls.review.atlas.prev_file'] = '[f',
    ['pulls.review.next_comment'] = ']h',
    ['pulls.review.prev_comment'] = '[h',
  }
  for action, key in pairs(want) do
    assert(vim.deep_equal(assert(resolve(action), action).key, { key }), 'wrong key for ' .. action)
  end
  for lhs, rhs in pairs({ ['<Tab>'] = '<C-W>w', ['<S-Tab>'] = '<C-W>W' }) do
    assert(vim.fn.maparg(lhs, 'n') == rhs, 'wrong mapping: ' .. lhs)
  end
end

T['RR enters Replace mode'] = function()
  scratch({ 'abcdef' })
  feed('RRxyz<Esc>')
  assert(vim.api.nvim_get_current_line() == 'xyzdef')
end

T['gitsigns ]c [c keep the diff jump in diff mode'] = function()
  vim.cmd('tabnew')
  local ok, err = pcall(function()
    scratch({ 'a', 'b', 'c', 'd', 'e', 'f', 'g' })
    vim.cmd('diffthis')
    vim.cmd('vnew')
    scratch({ 'a', 'X', 'c', 'Y', 'e', 'Z', 'g' })
    vim.cmd('diffthis')
    local function jump(keys, from)
      vim.api.nvim_win_set_cursor(0, { from, 0 })
      feed(keys)
      return vim.api.nvim_win_get_cursor(0)[1]
    end
    local row = jump(']c', 1)
    assert(row == 2, ']c: cursor at line ' .. row)
    row = jump('2]c', 1)
    assert(row == 4, '2]c: cursor at line ' .. row)
    row = jump('2[c', 7)
    assert(row == 4, '2[c: cursor at line ' .. row)
  end)
  vim.cmd('diffoff!')
  vim.cmd('tabclose!')
  assert(ok, err)
end

T['treesitter parsers declared are installable'] = function()
  local parsers = require('kago.distro._internal.plugins.treesitter').parsers
  local available = require('nvim-treesitter').get_available()
  for _, lang in ipairs(parsers) do
    assert(vim.tbl_contains(available, lang), lang .. ' has no nvim-treesitter parser')
  end
end

T['parsers are updated together with nvim-treesitter'] = function()
  local treesitter = require('nvim-treesitter') --[[@as table<string, any>]]
  local original, updated = treesitter.update, 0
  treesitter.update = function()
    updated = updated + 1
  end
  local ok, err = pcall(function()
    for _, change in ipairs({
      { kind = 'update', name = 'dial.nvim' },
      { kind = 'delete', name = 'nvim-treesitter' },
      { kind = 'update', name = 'nvim-treesitter' },
      { kind = 'install', name = 'nvim-treesitter' },
    }) do
      vim.api.nvim_exec_autocmds('PackChanged', {
        group = 'kago_distro_pack',
        pattern = change.name,
        data = {
          kind = change.kind,
          spec = { name = change.name },
          active = change.kind ~= 'install',
        },
      })
    end
  end)
  treesitter.update = original
  assert(ok, err)
  assert(updated == 2, 'updated ' .. updated .. ' times')
end

T['dial toggles words that the default <C-a> does not know'] = function()
  scratch({ 'true 2026-12-31' })
  feed('<C-a>')
  feed('$<C-a>')
  local line = vim.api.nvim_get_current_line()
  assert(line == 'false 2027-01-01', line)
end

T['g<C-a> and g<C-x> make a sequence from a selection'] = function()
  scratch({ '2026-12-31', '2026-12-31', '2026-12-31' })
  feed('VGg<C-a>')
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  assert(vim.deep_equal(lines, { '2027-01-01', '2027-01-02', '2027-01-03' }), vim.inspect(lines))
  feed('<Esc>ggVGg<C-x>')
  lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  assert(vim.deep_equal(lines, { '2026-12-31', '2026-12-31', '2026-12-31' }), vim.inspect(lines))
end

T['g<C-a> and g<C-x> add up when repeated with dot'] = function()
  scratch({ '10' })
  feed('g<C-a>')
  feed('.')
  assert(vim.api.nvim_get_current_line() == '13', vim.api.nvim_get_current_line())
  scratch({ '10' })
  feed('g<C-x>')
  feed('.')
  assert(vim.api.nvim_get_current_line() == '7', vim.api.nvim_get_current_line())
end

return T
