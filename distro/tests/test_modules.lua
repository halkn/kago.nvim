-- The modules have their own specs. These cases cover what the distribution connects them to.
local helpers = require('tests.helpers')
local scratch = helpers.scratch
local feed = helpers.feed

local T = helpers.new_set()

---@param filetype string
---@return integer? window
local function window_of(filetype)
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.bo[vim.api.nvim_win_get_buf(win)].filetype == filetype then
      return win
    end
  end
end

---@param text string
---@return boolean
local function picker_shows(text)
  local shown = vim.wait(2000, function()
    local win = window_of('picker_list')
    if not win then
      return false
    end
    local lines = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 0, -1, false)
    return table.concat(lines, '\n'):find(text, 1, true) ~= nil
  end)
  return shown
end

T['vim.ui and vim.notify are provided by the modules'] = function()
  -- Checked first: Neovim's own vim.ui.select() would wait for an answer.
  assert(vim.ui.select == require('kago.picker').ui_select)
  local chosen
  vim.ui.select({ 'first', 'second' }, {}, function(item)
    chosen = item
  end)
  local shown = picker_shows('second')
  require('kago.picker').close()
  assert(shown, 'vim.ui.select did not open the picker')
  assert(chosen == nil)

  assert(vim.ui.input == require('kago.input').input)

  vim.notify('from the test', vim.log.levels.INFO)
  vim.wait(20)
  vim.cmd('NotifyHistory')
  local history = vim.api.nvim_get_current_line()
  vim.cmd('close')
  assert(history:find('from the test', 1, true), history)
end

T['<Leader> keys open the picker'] = function()
  scratch({ 'only in this buffer' })
  feed('yy')
  for _, case in ipairs({
    { key = 'l', want = 'only in this buffer' },
    { key = 'y', want = 'only in this buffer' },
  }) do
    feed(vim.g.mapleader .. case.key)
    local shown = picker_shows(case.want)
    require('kago.picker').close()
    vim.cmd.stopinsert()
    assert(shown, '<Leader>' .. case.key .. ' does not show ' .. case.want)
  end
  for _, key in ipairs({ 'f', 'b', 'g', 'G' }) do
    feed(vim.g.mapleader .. key)
    local opened = window_of('picker_list')
    require('kago.picker').close()
    vim.cmd.stopinsert()
    assert(opened, '<Leader>' .. key .. ' does not open the picker')
  end
end

T['<Leader>e toggles the explorer'] = function()
  feed(vim.g.mapleader .. 'e')
  local opened = window_of('kago-explorer')
  feed(vim.g.mapleader .. 'e')
  assert(opened, 'not opened')
  assert(not window_of('kago-explorer'), 'not closed')
end

T['the editing mappings work'] = function()
  scratch({ 'word' })
  feed('saiw)')
  assert(vim.api.nvim_get_current_line() == '(word)', vim.api.nvim_get_current_line())
  feed('sd)')
  assert(vim.api.nvim_get_current_line() == 'word', vim.api.nvim_get_current_line())
  scratch({ '' })
  feed('i(x<Esc>')
  assert(vim.api.nvim_get_current_line() == '(x)', vim.api.nvim_get_current_line())
  scratch({ 'new old' })
  feed('yiwwRiw')
  assert(vim.api.nvim_get_current_line() == 'new new', vim.api.nvim_get_current_line())
end

T['what the modules replace is turned off'] = function()
  assert(vim.o.statusline:find('kago.statusline', 1, true), vim.o.statusline)
  assert(not vim.o.showmode)
  assert(vim.fn.exists(':Explore') == 0, 'netrw is loaded')
end

return T
