local M = {}

local match_ns = vim.api.nvim_create_namespace('kago_picker_match')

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
    keys[i] = { text = item.text, index = i }
  end
  local result = vim.fn.matchfuzzypos(keys, query, { key = 'text' })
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
function M.render_list(state)
  if not state.list_buf or not vim.api.nvim_buf_is_valid(state.list_buf) then
    return
  end
  local lines = {}
  for _, item in ipairs(state.filtered) do
    table.insert(lines, item.display or item.text)
  end
  vim.bo[state.list_buf].modifiable = true
  vim.api.nvim_buf_set_lines(state.list_buf, 0, -1, false, lines)
  vim.bo[state.list_buf].modifiable = false
  M.apply_match_highlights(state)
end

---@param state kago.picker.State
function M.apply_match_highlights(state)
  if not state.list_buf or not vim.api.nvim_buf_is_valid(state.list_buf) then
    return
  end
  vim.api.nvim_buf_clear_namespace(state.list_buf, match_ns, 0, -1)
  local source = state.source_def
  for i, item in ipairs(state.filtered) do
    if item._match_pos then
      local display = item.display or item.text
      local offset = source and source.match_highlight_offset and source.match_highlight_offset()
        or (#display - #item.text)
      local positions = item._match_pos
      ---@type integer?
      local first
      for j, pos in ipairs(positions) do
        first = first or pos
        -- One mark per run of adjacent matches: a long list has far fewer runs than characters.
        if positions[j + 1] ~= pos + 1 then
          pcall(vim.api.nvim_buf_set_extmark, state.list_buf, match_ns, i - 1, offset + first, {
            end_col = offset + pos + 1,
            hl_group = 'PickerMatch',
          })
          first = nil
        end
      end
    end
  end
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
