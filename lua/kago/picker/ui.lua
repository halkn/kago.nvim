local M = {}

local match_ns = vim.api.nvim_create_namespace('kago_picker_match')
local status_ns = vim.api.nvim_create_namespace('kago_picker_status')
local selected_ns = vim.api.nvim_create_namespace('kago_picker_selected')

local SELECT_HINT = ' <Tab>: select | <C-q>: quickfix '

-- A Lua string containing NUL becomes a Blob in Vim script. A line break takes the same one
-- character and one byte, so positions in the result also hold for text.
---@param text string
---@return string
function M.without_nul(text)
  if text:find('\0', 1, true) then
    return (text:gsub('%z', '\n'))
  end
  return text
end

-- matchfuzzypos copies whatever it is given across the vimscript boundary, so it
-- only ever sees the match text and an index back into the caller's items.
---@param items kago.picker.Item[]
---@param query string
---@return kago.picker.Item[]
function M.default_filter(items, query)
  if query == '' then
    for _, item in ipairs(items) do
      item._match_pos = nil
    end
    return items
  end
  local keys = {}
  for i, item in ipairs(items) do
    keys[i] = { text = M.without_nul(item.text), index = i }
  end
  local result = vim.fn.matchfuzzypos(keys, M.without_nul(query), { key = 'text' })
  local matched, positions = result[1] or {}, result[2] or {}
  local filtered = {}
  for i, key in ipairs(matched) do
    local item = assert(items[math.floor(key.index)])
    item._match_pos = positions[i]
    filtered[i] = item
  end
  return filtered
end

---@param state kago.picker.State
function M.get_query(state)
  if not state.prompt_buf or not vim.api.nvim_buf_is_valid(state.prompt_buf) then
    return ''
  end
  local line = vim.api.nvim_buf_get_lines(state.prompt_buf, 0, 1, false)[1] or ''
  return line:gsub('^> ', '')
end

---@param state kago.picker.State
---@param query string
---@return string?
local function count_text(state, query)
  local source = state.source_def
  if source and source.search then
    return not (state.loading and #state.filtered == 0) and tostring(#state.filtered) or nil
  end
  if state.loading then
    return nil
  end
  local total = #state.all_items
  local matched = query == '' and total or state.match_count or #state.filtered
  return matched .. '/' .. total
end

---@param state kago.picker.State
---@return string[]? lines
---@return string? hl_group
local function status_lines(state)
  if state.load_error then
    local lines = vim.split(state.load_error, '\n', { plain = true })
    lines[1] = 'Error: ' .. lines[1]
    return lines, 'KagoPickerError'
  end
  if state.loading then
    return { 'Loading...' }, 'KagoPickerStatus'
  end
  if #state.filtered == 0 then
    return { 'No matches' }, 'KagoPickerStatus'
  end
end

---@param text string
---@param width integer
---@return string
local function truncate(text, width)
  return vim.fn.printf('%.' .. math.max(0, width) .. 'S', text)
end

-- The start of an error names the command and its end gives the cause.
---@param text string
---@param width integer
---@return string
local function elide_middle(text, width)
  if vim.api.nvim_strwidth(text) <= width then
    return text
  end
  local tail_width = math.floor(width / 2)
  local tail = text
  while vim.api.nvim_strwidth(tail) > tail_width do
    tail = vim.fn.strcharpart(tail, 1)
  end
  return truncate(text, width - tail_width - 1) .. '…' .. tail
end

---@param lines string[]
---@param width integer
---@return string[]
local function wrap(lines, width)
  local wrapped = {}
  for _, line in ipairs(lines) do
    local head = truncate(line, width)
    while head ~= '' and #head < #line do
      wrapped[#wrapped + 1] = head
      line = line:sub(#head + 1)
      head = truncate(line, width)
    end
    wrapped[#wrapped + 1] = line
  end
  return wrapped
end

-- The select hint stays at the right end while a status comes and goes on the left.
---@param state kago.picker.State
---@param status string?
---@param hl_group string?
---@param width integer
---@return [string, string?][]
local function prompt_footer(state, status, hl_group, width)
  local source = state.source_def
  local hint = source and source.to_quickfix and SELECT_HINT or ''
  if not status then
    return { { hint } }
  end
  local text = ' ' .. elide_middle(status, width - 2) .. ' '
  local gap = width - vim.api.nvim_strwidth(text) - vim.api.nvim_strwidth(hint)
  if hint == '' or gap < 1 then
    hint, gap = '', width - vim.api.nvim_strwidth(text)
  end
  return { { text, hl_group }, { ('─'):rep(gap), 'FloatBorder' }, { hint } }
end

---@param state kago.picker.State
---@return string?
local function selected_text(state)
  local count = vim.tbl_count(state.selected)
  return count > 0 and count .. ' selected' or nil
end

-- An empty list has room for the whole status. Next to items it goes below the prompt,
-- because a line in the list would shift the rows that cursor_idx counts.
---@param state kago.picker.State
function M.render_status(state)
  local buf, win = state.list_buf, state.list_win
  if not buf or not win or not vim.api.nvim_win_is_valid(win) then
    return
  end
  local source, query = state.source_def, M.get_query(state)
  -- A search source has nothing to report until there is a query to run.
  local idle = source and source.search and query == ''
  local lines, hl_group
  if not idle then
    lines, hl_group = status_lines(state)
  end
  local empty = #state.filtered == 0
  vim.api.nvim_buf_clear_namespace(buf, status_ns, 0, -1)
  vim.wo[win].cursorline = not empty
  if lines and empty then
    local height = vim.api.nvim_win_get_height(win)
    local textoff = assert(vim.fn.getwininfo(win)[1]).textoff
    local rows = wrap(vim.list_slice(lines, 1, height), vim.api.nvim_win_get_width(win) - textoff)
    local virt_lines = {}
    for i = 2, #rows do
      virt_lines[#virt_lines + 1] = { { rows[i], hl_group } }
    end
    vim.api.nvim_buf_set_extmark(buf, status_ns, 0, 0, {
      virt_text = { { rows[1], hl_group } },
      virt_text_pos = 'overlay',
      virt_lines = virt_lines,
    })
  end

  local count = not idle and count_text(state, query) or nil
  local selected = selected_text(state)
  local title = selected and count and (selected .. ', ' .. count) or selected or count
  vim.api.nvim_win_set_config(win, {
    title = title and (' ' .. title .. ' ') or '',
    title_pos = 'right',
  })
  local prompt_win = state.prompt_win
  if prompt_win and vim.api.nvim_win_is_valid(prompt_win) then
    local width = vim.api.nvim_win_get_width(prompt_win)
    local status = lines and not empty and lines[1] or nil
    local footer = prompt_footer(state, status, hl_group, width)
    vim.api.nvim_win_set_config(prompt_win, { footer = footer, footer_pos = 'right' })
  end
end

---@param state kago.picker.State
function M.render_selected(state)
  local buf = state.list_buf
  if not buf or not vim.api.nvim_buf_is_valid(buf) then
    return
  end
  vim.api.nvim_buf_clear_namespace(buf, selected_ns, 0, -1)
  if next(state.selected) == nil then
    return
  end
  for i, item in ipairs(state.filtered) do
    if state.selected[item] then
      vim.api.nvim_buf_set_extmark(buf, selected_ns, i - 1, 0, {
        sign_text = '+',
        sign_hl_group = 'KagoPickerSelected',
      })
    end
  end
end

---@param state kago.picker.State
function M.render_list(state)
  if not state.list_buf or not vim.api.nvim_buf_is_valid(state.list_buf) then
    return
  end
  local lines = {}
  for _, item in ipairs(state.filtered) do
    local line = item.display or item.text
    -- This runs for every item on every keystroke, and plain finds are much cheaper than a
    -- pattern.
    if line:find('\n', 1, true) or line:find('\r', 1, true) then
      -- One byte for one byte, because the match highlights are placed by byte offset.
      line = line:gsub('[\r\n]', ' ')
    end
    table.insert(lines, line)
  end
  vim.bo[state.list_buf].modifiable = true
  vim.api.nvim_buf_set_lines(state.list_buf, 0, -1, false, lines)
  vim.bo[state.list_buf].modifiable = false
  M.render_selected(state)
  M.render_status(state)
end

---@param positions integer[]
---@return { first: integer, last: integer }[]
local function adjacent_runs(positions)
  local runs = {}
  for _, pos in ipairs(positions) do
    local run = runs[#runs]
    if run and pos == run.last + 1 then
      run.last = pos
    else
      runs[#runs + 1] = { first = pos, last = pos }
    end
  end
  return runs
end

---@param state kago.picker.State
---@param buf integer
---@param row integer
local function highlight_row(state, buf, row)
  local item = state.filtered[row + 1]
  if not item or not item._match_pos then
    return
  end
  local offset = #(item.display or item.text) - #item.text
  local shown_from = item._shown_from or 0
  local text = M.without_nul(item.text)
  for _, run in ipairs(adjacent_runs(item._match_pos)) do
    -- matchfuzzypos counts characters and extmarks count bytes.
    local first = math.max(vim.fn.byteidx(text, run.first), shown_from)
    local last = vim.fn.byteidx(text, run.last + 1)
    if first < last then
      pcall(vim.api.nvim_buf_set_extmark, buf, match_ns, row, offset + first, {
        end_col = offset + last,
        hl_group = 'PickerMatch',
        ephemeral = true,
      })
    end
  end
end

-- Highlights rows as they are drawn, so the cost follows the window height and not the
-- number of matches.
---@param state kago.picker.State
function M.highlight_drawn_matches(state)
  vim.api.nvim_set_decoration_provider(match_ns, {
    on_win = function(_, win, buf)
      return win == state.list_win and buf == state.list_buf
    end,
    on_range = function(_, _, buf, first_row, _, end_row, end_col)
      for row = first_row, end_col > 0 and end_row or end_row - 1 do
        highlight_row(state, buf, row)
      end
    end,
  })
end

---@param state kago.picker.State
function M.update_cursor(state)
  if not state.list_win or not vim.api.nvim_win_is_valid(state.list_win) then
    return
  end
  local count = #state.filtered
  if count == 0 then
    return
  end
  state.cursor_idx = math.max(1, math.min(state.cursor_idx, count))
  vim.api.nvim_win_set_cursor(state.list_win, { state.cursor_idx, 0 })
end

---@param state kago.picker.State
---@param delta integer
---@param update_preview fun()
function M.move_cursor(state, delta, update_preview)
  local count = #state.filtered
  if count == 0 then
    return
  end
  state.cursor_idx = state.cursor_idx + delta
  if state.cursor_idx < 1 then
    state.cursor_idx = count
  elseif state.cursor_idx > count then
    state.cursor_idx = 1
  end
  M.update_cursor(state)
  update_preview()
end

---@param state kago.picker.State
function M.focus_list(state)
  if state.list_win and vim.api.nvim_win_is_valid(state.list_win) then
    vim.api.nvim_set_current_win(state.list_win)
    vim.cmd('stopinsert')
  end
end

---@param state kago.picker.State
function M.focus_prompt(state)
  if state.prompt_win and vim.api.nvim_win_is_valid(state.prompt_win) then
    vim.api.nvim_set_current_win(state.prompt_win)
    vim.cmd('startinsert!')
  end
end

return M
