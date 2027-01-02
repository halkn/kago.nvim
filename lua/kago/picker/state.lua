local M = {}

---@class kago.picker.State
---@field prompt_buf integer?
---@field prompt_win integer?
---@field list_buf integer?
---@field list_win integer?
---@field preview_buf integer?
---@field preview_win integer?
---@field source_def kago.picker.Source?
---@field all_items kago.picker.Item[]
---@field filtered kago.picker.Item[]
---@field selected table<kago.picker.Item, true?>
---@field cursor_idx integer
---@field query string The query that the last change was handled for
---@field use_preview boolean
---@field async_job kago.picker.Job?
---@field debounce_timer uv.uv_timer_t?
---@field origin_win integer?
---@field origin_buf integer?
---@field on_select fun(item: kago.picker.Item)?
---@field on_cancel fun()?
---@field augroup integer?
---@field source_opts kago.picker.SourceOptions
---@field on_esc fun()?
---@field on_cursor_moved fun(idx: integer)?
---@field generation integer
---@field loading boolean
---@field load_error string?
---@field match_count integer? Set when filtered also holds rows that are not matches

---@return kago.picker.State
function M.new()
  return {
    all_items = {},
    filtered = {},
    selected = {},
    cursor_idx = 1,
    query = '',
    use_preview = false,
    source_opts = {},
    generation = 0,
    loading = false,
  }
end

---@param state kago.picker.State
function M.discard_items_and_loads(state)
  state.generation = state.generation + 1
  state.all_items = {}
  state.filtered = {}
  state.selected = {}
  state.match_count = nil
  state.cursor_idx = 1
  state.loading = false
  state.load_error = nil
end

---@param state kago.picker.State
function M.cancel_timer(state)
  local timer = state.debounce_timer
  if timer then
    timer:stop()
    timer:close()
    state.debounce_timer = nil
  end
end

---@param state kago.picker.State
---@param timer uv.uv_timer_t
function M.set_timer(state, timer)
  M.cancel_timer(state)
  state.debounce_timer = timer
end

---@param state kago.picker.State
function M.cancel_job(state)
  local job = state.async_job
  if job then
    pcall(function()
      job:kill(9)
    end)
    state.async_job = nil
  end
end

-- Keeps the current items on screen until the new ones arrive.
---@param state kago.picker.State
function M.begin_load(state)
  M.cancel_job(state)
  state.generation = state.generation + 1
  state.loading = true
  state.load_error = nil
end

---@param state kago.picker.State
---@param job kago.picker.Job?
function M.set_job(state, job)
  if state.async_job ~= job then
    M.cancel_job(state)
  end
  state.async_job = job
end

---@param state kago.picker.State
function M.stop_source(state)
  M.cancel_timer(state)
  M.cancel_job(state)
  local source = state.source_def
  if source and source.on_close then
    source.on_close()
  end
end

---@param state kago.picker.State
function M.cleanup(state)
  if state.augroup then
    pcall(vim.api.nvim_del_augroup_by_id, state.augroup)
    state.augroup = nil
  end
  M.stop_source(state)

  for _, win in ipairs({ state.prompt_win, state.list_win, state.preview_win }) do
    if vim.api.nvim_win_is_valid(win) then
      vim.api.nvim_win_close(win, true)
    end
  end
  for _, buf in ipairs({ state.prompt_buf, state.list_buf, state.preview_buf }) do
    if vim.api.nvim_buf_is_valid(buf) then
      vim.api.nvim_buf_delete(buf, { force = true })
    end
  end
  state.prompt_win, state.list_win, state.preview_win = nil, nil, nil
  state.prompt_buf, state.list_buf, state.preview_buf = nil, nil, nil

  M.discard_items_and_loads(state)
  state.source_def = nil
  state.source_opts = {}
  state.use_preview = false
  state.origin_win = nil
  state.origin_buf = nil
  state.on_select = nil
  state.on_cancel = nil
  state.on_esc = nil
  state.on_cursor_moved = nil
end

return M
