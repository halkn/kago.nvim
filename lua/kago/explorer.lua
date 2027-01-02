local M = {}
local entries = require('kago.explorer._internal.entries')
local view = require('kago.explorer._internal.view')
local bindings = require('kago.explorer._internal.bindings')
local git = require('kago.explorer.git')
local filter = require('kago.explorer.filter')
local preview = require('kago.explorer.preview')

---@class kago.explorer.Node
---@field path string
---@field name string
---@field dir boolean
---@field link boolean

---@class kago.explorer.Entry: kago.explorer.Node
---@field depth integer
---@field name_col integer?
---@field name_end integer?

---@class kago.explorer.State
---@field root string
---@field expanded table<string, boolean>
---@field entries kago.explorer.Entry[]
---@field hidden boolean Whether dotfiles are shown
---@field ignored boolean Whether files ignored by git are shown
---@field selected string
---@field win integer?
---@field buf integer?
---@field target integer?
---@field git_status table<string, string>?
---@field git_cancel fun()?
---@field filter kago.explorer.Filter?
---@field filter_selected string?
---@field preview kago.explorer.Preview?

---@type table<integer, kago.explorer.State?>
local states = {}

local function notify(err)
  vim.notify('explorer: ' .. tostring(err), vim.log.levels.WARN)
end

---@param state kago.explorer.State
local function visible(state)
  return state.win ~= nil
    and vim.api.nvim_win_is_valid(state.win)
    and state.buf ~= nil
    and vim.api.nvim_buf_is_valid(state.buf)
    and vim.api.nvim_win_get_buf(state.win) == state.buf
end

-- The windows that show the sidebar in a tabpage. There are several after a :split in it.
---@param buf integer
---@param tab integer
---@return integer[]
local function sidebar_windows(buf, tab)
  return vim.tbl_filter(function(win)
    return vim.api.nvim_win_get_tabpage(win) == tab
  end, vim.fn.win_findbuf(buf))
end

---@param state kago.explorer.State
local function current(state)
  if visible(state) then
    return state.entries[vim.api.nvim_win_get_cursor(assert(state.win))[1]]
  end
end

---@param state kago.explorer.State
local function remember(state)
  local entry = current(state)
  if entry then
    state.selected = entry.path
  end
end

---@param state kago.explorer.State
local function update_preview(state)
  if not state.preview then
    return
  end
  local win = vim.api.nvim_get_current_win()
  if visible(state) and (win == state.win or (state.filter and win == state.filter.input_win)) then
    state.preview:update(assert(state.win), current(state))
  else
    state.preview:hide()
  end
end

---@param state kago.explorer.State
local function render(state)
  state.entries = entries.collect(state, notify)
  view.render(state)
  remember(state)
  update_preview(state)
end

---@param state kago.explorer.State
local function render_ignored(state)
  remember(state)
  local search = state.filter
  if search and search.query ~= '' then
    local empty = search.count == 0
    search:match()
    -- The query is the same, so also keep a selected parent directory of the results.
    local kept = search.matches[state.selected] or (not empty and search.children[state.selected])
    if not kept then
      state.selected = search.first or state.root
    end
  end
  render(state)
end

---@param statuses table<string, string>?
---@return table<string, boolean>
local function ignored_paths(statuses)
  local paths = {}
  for path, status in pairs(statuses or {}) do
    if status == '!!' then
      paths[path] = true
    end
  end
  return paths
end

---@param state kago.explorer.State
local function refresh_git(state)
  if state.git_cancel then
    state.git_cancel()
  end
  state.git_cancel = git.fetch(state.root, function(statuses, err)
    state.git_cancel = nil
    local previous = state.git_status
    -- A failure says nothing about the files, so it must not bring the ignored ones back.
    if not err or state.ignored then
      state.git_status = statuses
    end
    if visible(state) then
      -- This also runs on every save, so read the directories only when the entries can differ.
      if
        state.ignored
        or vim.deep_equal(ignored_paths(previous), ignored_paths(state.git_status))
      then
        view.render_git(state)
      else
        render_ignored(state)
      end
    end
    if err then
      notify(err)
    end
  end)
end

---@param state kago.explorer.State
local function reset_filter(state)
  if state.filter then
    state.filter:dispose()
  end
  if state.filter_selected then
    state.selected = state.filter_selected
    state.filter_selected = nil
  end
end

---@param state kago.explorer.State
local function stop(state)
  reset_filter(state)
  if state.preview then
    state.preview:hide()
  end
  if state.git_cancel then
    state.git_cancel()
    state.git_cancel = nil
  end
end

---@param state kago.explorer.State
local function release(state)
  state.win, state.buf = nil, nil
  stop(state)
end

---@param state kago.explorer.State
---@param confirm fun(split_cmd?: kago.explorer.Split)
local function open_filter(state, confirm)
  if not state.filter then
    state.filter = filter.new(function(search)
      if not visible(state) then
        return
      end
      if search.query ~= '' then
        if not state.filter_selected then
          remember(state)
          state.filter_selected = state.selected
        end
        if not search.matches[state.selected] then
          state.selected = search.first or state.root
        end
      elseif state.filter_selected then
        state.selected = state.filter_selected
        state.filter_selected = nil
      end
      render(state)
    end, function(path)
      return entries.excluded(state, path)
    end)
  end
  local search = state.filter
  if search.root ~= state.root or search.hidden ~= state.hidden then
    search:reload(state.root, state.hidden)
  end
  search:open_input(assert(state.win), {
    confirm = confirm,
    close = M.close,
    move = function(delta)
      local win = assert(state.win)
      local row = vim.api.nvim_win_get_cursor(win)[1]
      local first = #state.entries > 1 and 2 or 1
      row = math.max(first, math.min(#state.entries, row + delta))
      vim.api.nvim_win_set_cursor(win, { row, 0 })
      remember(state)
      update_preview(state)
    end,
  })
  update_preview(state)
end

---@param state kago.explorer.State
---@param path string
local function change_root(state, path)
  local stat, err = vim.uv.fs_stat(path)
  if not stat or stat.type ~= 'directory' then
    notify(err or ('Not a directory: ' .. path))
    return false
  end
  if state.root ~= path then
    reset_filter(state)
    state.git_status = nil
  end
  state.root = path
  if visible(state) then
    refresh_git(state)
  end
  return true
end

---@param state kago.explorer.State
---@param path string
---@return boolean under_root
local function expand_if_under_root(state, path)
  local dirs = {}
  while path ~= state.root do
    dirs[#dirs + 1] = path
    local parent = vim.fs.dirname(path)
    if parent == path then
      return false
    end
    path = parent
  end
  for _, dir in ipairs(dirs) do
    state.expanded[dir] = true
  end
  return true
end

---@param state kago.explorer.State
---@param split_cmd kago.explorer.Split?
local function accept(state, split_cmd)
  local entry = current(state)
  if not entry then
    return
  end
  if entry.dir then
    if split_cmd then
      return
    end
    if state.filter and state.filter.query ~= '' then
      reset_filter(state)
      expand_if_under_root(state, entry.path)
      state.selected = entry.path
      render(state)
      return
    end
    if entry.path ~= state.root then
      state.expanded[entry.path] = not state.expanded[entry.path]
      remember(state)
      render(state)
    end
    return
  end
  local stat, err = vim.uv.fs_stat(entry.path)
  if not stat or stat.type ~= 'file' then
    notify(err or ('Not a regular file: ' .. entry.path))
    return
  end
  local target = state.target
  if
    not target
    or not vim.api.nvim_win_is_valid(target)
    or vim.api.nvim_win_get_tabpage(target) ~= vim.api.nvim_get_current_tabpage()
    or vim.bo[vim.api.nvim_win_get_buf(target)].buftype ~= ''
  then
    vim.cmd('rightbelow vnew')
    target = vim.api.nvim_get_current_win()
    vim.api.nvim_win_resize(assert(state.win), 32, -1)
    split_cmd = nil
  end
  state.target = target
  vim.api.nvim_set_current_win(target)
  if not split_cmd and vim.api.nvim_buf_get_name(0) == entry.path then
    return
  end
  local ok, open_err =
    pcall(vim.cmd[split_cmd or 'edit'], { args = { entry.path }, magic = { file = false } })
  if not ok then
    notify(open_err)
    vim.api.nvim_set_current_win(assert(state.win))
  end
end

---@param state kago.explorer.State
---@param entry kago.explorer.Entry
local function is_expanded(state, entry)
  return entry.dir
    and state.expanded[entry.path]
    and not (state.filter and state.filter.query ~= '')
end

---@param state kago.explorer.State
---@return kago.explorer.Actions
local function build_actions(state)
  return {
    accept = function(split_cmd)
      accept(state, split_cmd)
    end,
    expand = function()
      local entry = current(state)
      if entry and not is_expanded(state, entry) then
        accept(state)
      end
    end,
    collapse = function()
      local entry = current(state)
      if not entry then
        return
      end
      if is_expanded(state, entry) then
        state.expanded[entry.path] = nil
        state.selected = entry.path
      else
        state.selected = vim.fs.dirname(entry.path) or state.root
      end
      render(state)
    end,
    parent_root = function()
      local old = state.root
      if change_root(state, vim.fs.dirname(old) or old) then
        state.selected = old
        render(state)
      end
    end,
    set_root = function()
      local entry = current(state)
      if entry and entry.dir and change_root(state, entry.path) then
        state.selected = entry.path
        render(state)
      end
    end,
    toggle_hidden = function()
      remember(state)
      state.hidden = not state.hidden
      if state.filter then
        state.filter:reload(state.root, state.hidden)
      end
      render(state)
    end,
    toggle_ignored = function()
      state.ignored = not state.ignored
      render_ignored(state)
    end,
    refresh = function()
      remember(state)
      if state.preview then
        state.preview:hide()
      end
      if state.filter then
        state.filter:reload(state.root, state.hidden)
      end
      render(state)
      refresh_git(state)
    end,
    toggle_preview = function()
      state.preview = state.preview or preview.new()
      state.preview.enabled = not state.preview.enabled
      update_preview(state)
    end,
    scroll = function(delta, key)
      if state.preview and state.preview.enabled then
        state.preview:scroll(delta)
      else
        vim.cmd.normal({
          args = { vim.api.nvim_replace_termcodes(key, true, false, true) },
          bang = true,
        })
      end
    end,
    filter = function()
      open_filter(state, function(split_cmd)
        accept(state, split_cmd)
      end)
    end,
    close = M.close,
  }
end

---@param opts? { root?: string }
function M.open(opts)
  local tab = vim.api.nvim_get_current_tabpage()
  local state = states[tab]
  local root = vim.fs.normalize(vim.fn.fnamemodify(opts and opts.root or vim.fn.getcwd(), ':p'))
  if not state then
    state = {
      root = root,
      expanded = {},
      entries = {},
      hidden = false,
      ignored = true,
      selected = root,
    }
    if not change_root(state, root) then
      return
    end
    local file = vim.api.nvim_buf_get_name(0)
    if expand_if_under_root(state, vim.fs.dirname(file)) then
      state.selected = file
    end
    states[tab] = state
  elseif opts and opts.root then
    if not change_root(state, root) then
      return
    end
    state.selected = root
  end
  if visible(state) then
    vim.api.nvim_set_current_win(assert(state.win))
    render(state)
    refresh_git(state)
    return
  end
  release(state)
  local target = vim.api.nvim_get_current_win()
  if vim.bo.buftype == '' then
    state.target = target
  end
  local edit_target = state.target
  local buf = vim.api.nvim_create_buf(false, true)
  state.buf = buf
  vim.bo[buf].buftype = 'nofile'
  vim.bo[buf].bufhidden = 'wipe'
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = 'kago-explorer'
  vim.cmd('topleft 32vsplit')
  state.win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(state.win, buf)
  -- WinEnter sees the copied editing buffer before the split receives its scratch buffer.
  state.target = edit_target
  local wo = vim.wo[state.win]
  wo.number = false
  wo.relativenumber = false
  wo.wrap = false
  wo.cursorline = true
  wo.signcolumn = 'no'
  wo.foldcolumn = '0'
  wo.winfixwidth = true
  wo.spell = false
  wo.list = false
  bindings.bind(buf, build_actions(state))
  render(state)
  refresh_git(state)
end

function M.close()
  local tab = vim.api.nvim_get_current_tabpage()
  local state = states[tab]
  if not state then
    return
  end
  if not visible(state) then
    release(state)
    return
  end
  remember(state)
  stop(state)
  local wins = sidebar_windows(assert(state.buf), tab)
  -- Before closing, so that WinClosed does not move the sidebar to the next of these windows.
  state.win, state.buf = nil, nil
  if #vim.api.nvim_tabpage_list_wins(0) == #wins then
    vim.cmd('rightbelow vnew')
  end
  for _, win in ipairs(wins) do
    vim.api.nvim_win_close(win, false)
  end
end

function M.toggle()
  local state = states[vim.api.nvim_get_current_tabpage()]
  if state and visible(state) then
    M.close()
  else
    M.open()
  end
end

function M.setup()
  local group = vim.api.nvim_create_augroup('kago-explorer', { clear = true })
  vim.api.nvim_create_autocmd('BufWritePost', {
    group = group,
    callback = function()
      for _, state in pairs(states) do
        if state and visible(state) then
          refresh_git(state)
        end
      end
    end,
  })
  vim.api.nvim_create_autocmd('WinClosed', {
    group = group,
    callback = function(ev)
      local closed = tonumber(ev.match)
      for tab, state in pairs(states) do
        if state and state.win == closed then
          -- The closed window is still listed here.
          local other = vim.iter(sidebar_windows(assert(state.buf), tab)):find(function(win)
            return win ~= closed
          end)
          if other then
            if state.filter then
              state.filter:close_input()
            end
            state.win = other
          else
            release(state)
          end
        end
      end
    end,
  })
  vim.api.nvim_create_autocmd('BufWinLeave', {
    group = group,
    callback = function(ev)
      for _, state in pairs(states) do
        if state.buf == ev.buf then
          vim.schedule(function()
            if state.buf == ev.buf and not visible(state) then
              release(state)
            end
          end)
        end
      end
    end,
  })
  vim.api.nvim_create_autocmd('WinResized', {
    group = group,
    callback = function()
      for _, state in pairs(states) do
        local input_win = state and state.filter and state.filter.input_win
        if state and visible(state) and input_win and vim.api.nvim_win_is_valid(input_win) then
          vim.api.nvim_win_resize(input_win, vim.api.nvim_win_get_width(assert(state.win)), -1)
        end
        update_preview(state)
      end
    end,
  })
  vim.api.nvim_create_autocmd('CursorMoved', {
    group = group,
    callback = function()
      local state = states[vim.api.nvim_get_current_tabpage()]
      if state and state.win == vim.api.nvim_get_current_win() then
        remember(state)
        update_preview(state)
      end
    end,
  })
  vim.api.nvim_create_autocmd('WinEnter', {
    group = group,
    callback = function()
      local state = states[vim.api.nvim_get_current_tabpage()]
      if state and vim.bo.buftype == '' then
        state.target = vim.api.nvim_get_current_win()
      end
      vim.schedule(function()
        for _, entry in pairs(states) do
          update_preview(entry)
        end
      end)
    end,
  })
  vim.api.nvim_create_autocmd('TabClosed', {
    group = group,
    callback = function()
      for tab, state in pairs(states) do
        if not vim.api.nvim_tabpage_is_valid(tab) then
          stop(state)
          states[tab] = nil
        end
      end
    end,
  })
end

return M
