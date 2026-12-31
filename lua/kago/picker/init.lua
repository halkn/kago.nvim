local M = {}
local picker_state = require('kago.picker.state')
local ui = require('kago.picker.ui')
local preview = require('kago.picker.preview')
local select = require('kago.picker.select')
local win = require('kago.picker.window')

vim.api.nvim_set_hl(0, 'PickerMatch', { link = 'Special', default = true })
vim.api.nvim_set_hl(0, 'KagoPickerStatus', { link = 'Comment', default = true })
vim.api.nvim_set_hl(0, 'KagoPickerError', { link = 'DiagnosticError', default = true })
vim.api.nvim_set_hl(0, 'KagoPickerSelected', { link = 'Special', default = true })

---@class kago.picker.Config
---@field debounce_ms integer
---@field height_ratio number
---@field width_ratio number
---@field exclude_globs string[]

---@type kago.picker.Config
M.config = {
  debounce_ms = 150,
  height_ratio = 0.8,
  width_ratio = 0.9,
  exclude_globs = {
    '!*.png',
    '!*.jpg',
    '!*.jpeg',
    '!*.gif',
    '!*.bmp',
    '!*.svg',
    '!*.ico',
    '!*.webp',
    '!*.tiff',
    '!*.psd',
    '!*.icns',
    '!*.pdf',
    '!*.doc',
    '!*.docx',
    '!*.xls',
    '!*.xlsx',
    '!*.zip',
    '!*.tar',
    '!*.gz',
    '!*.bz2',
    '!*.xz',
    '!*.7z',
    '!*.mp3',
    '!*.mp4',
    '!*.avi',
    '!*.mkv',
    '!*.mov',
    '!*.flac',
    '!*.bin',
    '!*.exe',
    '!*.dll',
    '!*.so',
    '!*.dylib',
    '!*.o',
  },
}

local state = picker_state.new()
ui.highlight_drawn_matches(state)
---@type table<string, kago.picker.Source>
local sources = {
  files = require('kago.picker.sources.files'),
  buffers = require('kago.picker.sources.buffers'),
  grep = require('kago.picker.sources.grep'),
  buf_lines = require('kago.picker.sources.buf_lines'),
  tree = require('kago.picker.sources.tree'),
  git = require('kago.picker.sources.git'),
  select = require('kago.picker.sources.select'),
}

local function update_preview()
  preview.update_current(state)
end

---@param delta integer
local function move_cursor(delta)
  ui.move_cursor(state, delta, update_preview)
end

local function refresh()
  ui.render_list(state)
  ui.update_cursor(state)
  update_preview()
end

-- Insert mode outlives a prompt that is left or closed in it, and then ends in the window that comes
-- next. That moves the cursor there one column left, so put it back.
local function keep_cursor_after_prompt()
  if vim.api.nvim_get_current_win() ~= state.prompt_win or not vim.fn.mode():find('^[iR]') then
    return
  end
  vim.api.nvim_create_autocmd('InsertLeavePre', {
    once = true,
    callback = function()
      local cursor = vim.fn.getcurpos()
      vim.api.nvim_create_autocmd('InsertLeave', {
        once = true,
        callback = function()
          vim.fn.setpos('.', cursor)
        end,
      })
    end,
  })
end

function M.close()
  local origin = state.origin_win
  local on_cancel = state.on_cancel
  keep_cursor_after_prompt()
  picker_state.cleanup(state)
  win.restore_cursor()
  if origin and vim.api.nvim_win_is_valid(origin) then
    vim.api.nvim_set_current_win(origin)
  end
  if on_cancel then
    -- Deliver the cancel outside this call: a callback that opens another picker
    -- would otherwise have its session overwritten by the open that closed this one.
    vim.schedule(on_cancel)
  end
end

---@param split_cmd kago.picker.Split?
local function accept(split_cmd)
  local item = state.filtered[state.cursor_idx]
  local source = state.source_def
  local on_select = state.on_select
  local origin_buf = state.origin_buf
  if item then
    state.on_cancel = nil
  end
  M.close()
  if not item then
    return
  end
  if on_select then
    on_select(item)
  elseif source and split_cmd then
    source.on_accept_split(item, split_cmd, origin_buf)
  elseif source then
    source.on_accept(item)
  end
end

---@return string
local function source_title()
  local source = assert(state.source_def)
  return source.title and source.title(state.source_opts) or source.name
end

---@param item kago.picker.Item
---@return vim.quickfix.entry?
local function quickfix_entry(item)
  local to_quickfix = assert(assert(state.source_def).to_quickfix)
  local entry = to_quickfix(item, state.origin_buf)
  if entry and entry.text then
    entry.text = ui.without_nul(entry.text)
  end
  return entry
end

-- The selected items, also those that the query hides, or else every item in the list.
---@return kago.picker.Item[]
local function items_to_send()
  if next(state.selected) == nil then
    return state.filtered
  end
  local source = assert(state.source_def)
  return vim.tbl_filter(function(item)
    return state.selected[item] ~= nil
  end, source.search and state.filtered or state.all_items)
end

---@param entries vim.quickfix.entry[]
local function send_to_quickfix(entries)
  local query = ui.get_query(state)
  local title = source_title() .. (query ~= '' and ': ' .. query or '')
  M.close()
  vim.fn.setqflist({}, ' ', { title = ui.without_nul(title), items = entries })
  vim.cmd('botright copen')
end

local function toggle_selected()
  local item = state.filtered[state.cursor_idx]
  if not item or not assert(state.source_def).to_quickfix then
    return
  end
  state.selected[item] = not state.selected[item] or nil
  ui.render_selected(state)
  ui.render_status(state)
  move_cursor(1)
end

---@param source kago.picker.Source
---@param title string?
local function apply_window_decorations(source, title)
  title = title or source_title()
  local prompt_win = state.prompt_win
  if prompt_win then
    pcall(vim.api.nvim_win_set_config, prompt_win, {
      title = ' ' .. title .. ' ',
      title_pos = 'center',
    })
  end
  local footer = source.footer
  local list_win = state.list_win
  if list_win then
    -- A column that is always there keeps the items in place when the first one is selected.
    vim.wo[list_win].signcolumn = source.to_quickfix and 'yes:1' or 'no'
    pcall(vim.api.nvim_win_set_config, list_win, {
      footer = footer and (' ' .. footer .. ' ') or nil,
      footer_pos = footer and 'right' or nil,
    })
  end
end

---@return kago.picker.SourceOptions
local function load_opts()
  return vim.tbl_extend('force', { origin_buf = state.origin_buf }, state.source_opts)
end

local function show_matches()
  local query = ui.get_query(state)
  state.filtered = ui.default_filter(state.all_items, query)
  state.cursor_idx = 1
  refresh()
end

local function clear_query()
  -- The change must not be reported to the source as an edit.
  state.query = ''
  if state.prompt_buf and vim.api.nvim_buf_is_valid(state.prompt_buf) then
    vim.api.nvim_buf_set_lines(state.prompt_buf, 0, -1, false, { '> ' })
  end
end

---@type fun(): kago.picker.SourceContext
local build_source_context

---@generic T
---@param start fun(config: kago.picker.Config, arg: T, callback: kago.picker.Deliver): kago.picker.Job?
---@param arg T
---@param on_items fun(items: kago.picker.Item[])
local function run_load(start, arg, on_items)
  local generation = state.generation
  local job = start(M.config, arg, function(items, err)
    if state.generation == generation then
      state.loading = false
      state.load_error = err
      on_items(items)
    end
  end)
  picker_state.set_job(state, job)
end

---@param source kago.picker.Source
local function load_items(source)
  local load = source.load
  if not load then
    refresh()
    return
  end
  picker_state.begin_load(state)
  refresh()
  run_load(load, load_opts(), function(items)
    state.all_items = items
    local query = ui.get_query(state)
    if not source.on_query_change then
      show_matches()
    elseif query ~= '' then
      source.on_query_change(query, build_source_context())
    else
      -- The source already shows its own rows; redrawing them would move the cursor.
      ui.render_status(state)
    end
  end)
end

local function reload()
  local source = state.source_def
  if not source then
    return
  end
  picker_state.discard_items_and_loads(state)
  apply_window_decorations(source)
  load_items(source)
end

---@return kago.picker.SourceContext
function build_source_context()
  return {
    list_buf = assert(state.list_buf),
    show = function(items, match_count, cursor_idx)
      state.filtered = items
      state.match_count = match_count
      state.cursor_idx = cursor_idx or state.cursor_idx
      refresh()
    end,
    set_cursor_idx = function(idx)
      state.cursor_idx = idx
    end,
    get_current_item = function()
      return state.filtered[state.cursor_idx]
    end,
    get_query = function()
      return ui.get_query(state)
    end,
    clear_query = clear_query,
    update_preview = update_preview,
    move_cursor = move_cursor,
    accept = accept,
    close = M.close,
    jump_to_text = function(text)
      for i, item in ipairs(state.filtered) do
        if item.text == text then
          state.cursor_idx = i
          ui.update_cursor(state)
          update_preview()
          break
        end
      end
    end,
    focus_list = function()
      ui.focus_list(state)
    end,
    focus_prompt = function()
      ui.focus_prompt(state)
    end,
    switch_source = function(name)
      M._switch_source(name)
    end,
    get_opt = function(key)
      return state.source_opts[key]
    end,
    set_opt = function(key, value)
      state.source_opts[key] = value
    end,
    reload = reload,
    set_on_esc = function(callback)
      state.on_esc = callback
    end,
    set_on_cursor_moved = function(callback)
      state.on_cursor_moved = callback
    end,
  }
end

---@param callback fun()
local function debounce(callback)
  local timer = vim.uv.new_timer()
  if not timer then
    callback()
    return
  end
  picker_state.set_timer(state, timer)
  timer:start(
    M.config.debounce_ms,
    0,
    vim.schedule_wrap(function()
      if state.debounce_timer == timer then
        picker_state.cancel_timer(state)
        callback()
      end
    end)
  )
end

---@param search fun(config: kago.picker.Config, query: string, callback: kago.picker.Deliver): kago.picker.Job?
---@param query string
local function run_search(search, query)
  picker_state.cancel_timer(state)
  if query == '' then
    picker_state.cancel_job(state)
    picker_state.discard_items_and_loads(state)
    refresh()
    return
  end
  -- Supersede the previous search now, or it could still deliver during the debounce.
  picker_state.begin_load(state)
  ui.render_status(state)
  debounce(function()
    run_load(search, query, function(items)
      state.filtered = items
      state.selected = {}
      refresh()
    end)
  end)
end

local function on_query_change()
  local source = state.source_def
  local query = ui.get_query(state)
  -- Leaving Insert mode reports the last edit again as TextChanged. Handling it twice would reset the
  -- selection.
  if query == state.query then
    return
  end
  state.query = query
  if source and source.search then
    run_search(source.search, query)
  elseif source and source.on_query_change then
    source.on_query_change(query, build_source_context())
  else
    show_matches()
  end
end

---@param source kago.picker.Source
local function set_source_keymaps(source)
  -- A plugin may have global mappings that start with <C-g>, and those would delay this one.
  local opts = { silent = true, buf = state.prompt_buf, nowait = true }
  for lhs, callback in pairs(source.keymaps or {}) do
    vim.keymap.set('i', lhs, function()
      callback(build_source_context())
    end, opts)
  end
end

---@param source kago.picker.Source
---@param opts kago.picker.OpenOptions
local function start_source(source, opts)
  picker_state.discard_items_and_loads(state)
  state.source_def = source
  state.query = ''
  state.source_opts = {}
  state.on_esc = nil
  state.on_cursor_moved = nil

  apply_window_decorations(source, opts.title)
  set_source_keymaps(source)

  if source.on_open then
    source.on_open(build_source_context())
  end
  if opts.items then
    state.all_items = opts.items
    state.filtered = opts.items
    ui.render_list(state)
    ui.update_cursor(state)
    return
  end
  load_items(source)
end

function M._switch_source(target_name)
  local target = sources[target_name]
  if not target then
    return
  end
  picker_state.stop_source(state)

  if state.prompt_buf and vim.api.nvim_buf_is_valid(state.prompt_buf) then
    for lhs in pairs(state.source_def and state.source_def.keymaps or {}) do
      pcall(vim.keymap.del, 'i', lhs, { buf = state.prompt_buf })
    end
  end
  clear_query()
  start_source(target, {})

  if not target.on_open then
    win.restore_cursor()
    ui.focus_prompt(state)
  end
end

local function setup_autocmds()
  state.augroup = vim.api.nvim_create_augroup('kago_picker', { clear = true })
  vim.api.nvim_create_autocmd({ 'TextChangedI', 'TextChanged' }, {
    group = state.augroup,
    buf = state.prompt_buf,
    callback = on_query_change,
  })
  vim.api.nvim_create_autocmd('WinLeave', {
    group = state.augroup,
    callback = function()
      keep_cursor_after_prompt()
      vim.schedule(function()
        local current = vim.api.nvim_get_current_win()
        if
          current ~= state.prompt_win
          and current ~= state.list_win
          and current ~= (state.preview_win or -1)
        then
          M.close()
        end
      end)
    end,
  })
  vim.api.nvim_create_autocmd('CursorMoved', {
    group = state.augroup,
    buf = state.list_buf,
    callback = function()
      if state.on_cursor_moved and state.list_win and vim.api.nvim_win_is_valid(state.list_win) then
        state.on_cursor_moved(vim.api.nvim_win_get_cursor(state.list_win)[1])
      end
    end,
  })
end

local function set_prompt_keymaps()
  local opts = { silent = true, buf = state.prompt_buf }
  -- TextChangedI waits until no typeahead is left, so the list may still be the one for an older query.
  ---@param delta integer
  local function move(delta)
    on_query_change()
    move_cursor(delta)
  end
  vim.keymap.set('i', { '<C-n>', '<C-j>', '<Down>' }, function()
    move(1)
  end, opts)
  vim.keymap.set('i', { '<C-p>', '<C-k>', '<Up>' }, function()
    move(-1)
  end, opts)

  -- End Insert mode before the action: a callback that runs while it is still ending can neither start
  -- it again nor open another prompt in it.
  ---@param name string
  ---@param action fun()
  ---@return fun()
  local function leave_for(name, action)
    local plug = '<Plug>(kago-picker-' .. name .. ')'
    vim.keymap.set('n', plug, action, opts)
    return function()
      -- Each call inserts before pending typeahead, so <C-\><C-n> runs first. It must not be remapped.
      vim.api.nvim_feedkeys(vim.keycode(plug), 'im', false)
      vim.api.nvim_feedkeys(vim.keycode('<C-\\><C-n>'), 'in', false)
    end
  end
  ---@param lhs string
  ---@param name string
  ---@param action fun()
  local function map_leave(lhs, name, action)
    vim.keymap.set('i', lhs, leave_for(name, action), opts)
  end
  map_leave('<CR>', 'accept', accept)
  map_leave('<C-v>', 'vsplit', function()
    accept('vsplit')
  end)
  map_leave('<C-x>', 'split', function()
    accept('split')
  end)
  map_leave('<Esc>', 'escape', function()
    if state.on_esc then
      state.on_esc()
    else
      M.close()
    end
  end)
  map_leave('<C-c>', 'close', M.close)
  vim.keymap.set('n', { '<Esc>', '<C-c>' }, M.close, opts)

  vim.keymap.set('i', '<Tab>', function()
    on_query_change()
    toggle_selected()
  end, opts)
  ---@type vim.quickfix.entry[]
  local entries = {}
  local send = leave_for('quickfix', function()
    send_to_quickfix(entries)
  end)
  vim.keymap.set('i', '<C-q>', function()
    on_query_change()
    -- While a search runs, the list still has the results of the previous query.
    if state.loading or not assert(state.source_def).to_quickfix then
      return
    end
    local items = items_to_send()
    entries = vim.iter(items):map(quickfix_entry):totable()
    if #entries > 0 then
      send()
    elseif #items > 0 then
      vim.notify('quickfix list に送れる項目がありません', vim.log.levels.WARN)
    end
  end, opts)

  vim.keymap.set('i', '<C-b>', '<Left>', opts)
  vim.keymap.set('i', '<C-f>', '<Right>', opts)
  vim.keymap.set('i', '<C-a>', '<Home>', opts)
  vim.keymap.set('i', '<C-e>', '<End>', opts)
  vim.keymap.set('i', '<C-h>', '<BS>', opts)
end

---@param source_name string
---@param opts kago.picker.OpenOptions?
function M.open(source_name, opts)
  opts = opts or {}
  local source = sources[source_name]
  if not source then
    return
  end
  if state.prompt_win and vim.api.nvim_win_is_valid(state.prompt_win) then
    M.close()
  end

  state.origin_win = vim.api.nvim_get_current_win()
  state.origin_buf = vim.api.nvim_get_current_buf()
  state.on_select = opts.on_select
  state.on_cancel = opts.on_cancel
  state.use_preview = source.use_preview or false

  local prompt_buf, prompt_win, list_buf, list_win, preview_buf, preview_win =
    win.create_windows(win.calc_layout(M.config), state.use_preview)
  state.prompt_buf, state.prompt_win = prompt_buf, prompt_win
  state.list_buf, state.list_win = list_buf, list_win
  state.preview_buf, state.preview_win = preview_buf, preview_win

  vim.fn.prompt_setprompt(prompt_buf, '> ')
  vim.api.nvim_set_current_win(prompt_win)
  vim.cmd('startinsert!')
  set_prompt_keymaps()
  setup_autocmds()
  start_source(source, opts)
end

---@param opts kago.picker.Config?
function M.setup(opts)
  M.config = vim.tbl_deep_extend('force', M.config, opts or {})
end

function M.files()
  M.open('files')
end

function M.buffers()
  M.open('buffers')
end

function M.grep()
  M.open('grep')
end

function M.buf_lines()
  M.open('buf_lines')
end

function M.git()
  M.open('git')
end

function M.ui_select(items, opts, on_choice)
  return select.open(M.open, items, opts, on_choice)
end

return M
