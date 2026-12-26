local M = {}

local ring = {}
local ring_idx = 0

---@class kago.yankring.Config
---@field highlight_ms integer
---@field max_size integer

---@class kago.yankring.Mappings
---@field paste_after string?
---@field paste_before string?
---@field paste_after_end string?
---@field paste_before_end string?
---@field cycle_prev string?
---@field cycle_next string?
---@field show string?

---@class kago.yankring.Setup
---@field highlight_ms integer?
---@field max_size integer?
---@field mappings kago.yankring.Mappings?

---@type kago.yankring.Config
M.config = {
  highlight_ms = 200,
  max_size = 30,
}

---@class kago.yankring.LastPaste
---@field cursor_before [integer, integer]
---@field undo_seq_before integer
---@field changedtick_after integer
---@field key 'p'|'P'
---@field cursor_to_end boolean
---@field count integer

---@type kago.yankring.LastPaste?
local last_paste

local ns = vim.api.nvim_create_namespace('kago_yankring_highlight')
---@type uv.uv_timer_t?
local hl_timer = nil

local function highlight_paste()
  local s = vim.api.nvim_buf_get_mark(0, '[')
  local e = vim.api.nvim_buf_get_mark(0, ']')
  local buf = vim.api.nvim_get_current_buf()
  vim.api.nvim_buf_set_extmark(buf, ns, s[1] - 1, s[2], {
    end_row = e[1] - 1,
    end_col = e[2],
    hl_group = 'IncSearch',
  })
  if hl_timer then
    hl_timer:stop()
    hl_timer:close()
    hl_timer = nil
  end
  local timer = vim.uv.new_timer()
  if not timer then
    return
  end
  hl_timer = timer
  -- The callback is scheduled, so a paste can replace hl_timer before it runs.
  -- Touching only this timer keeps it from closing its successor.
  timer:start(
    M.config.highlight_ms,
    0,
    vim.schedule_wrap(function()
      vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
      if not timer:is_closing() then
        timer:stop()
        timer:close()
      end
      if hl_timer == timer then
        hl_timer = nil
      end
    end)
  )
end

local function add(entry)
  if ring[1] and ring[1].regcontents == entry.regcontents and ring[1].regtype == entry.regtype then
    return
  end
  table.insert(ring, 1, entry)
  if #ring > M.config.max_size then
    ring[#ring] = nil
  end
end

local function put(entry, key, cursor_to_end, count)
  local cursor = vim.api.nvim_win_get_cursor(0)
  -- Closes the pending undo block so the paste becomes a state of its own.
  -- Without it a paste issued in the same block as the preceding edit cannot be
  -- rewound separately, and the cycle would undo that edit too.
  vim.cmd('let &undolevels = &undolevels')
  -- Restoring by sequence number rather than plain `:undo` keeps a paste that is
  -- the first change in a buffer from rewinding everything before it.
  local seq = vim.fn.undotree().seq_cur

  vim.fn.setreg('"', entry.regcontents, entry.regtype)
  vim.cmd('normal! ' .. count .. key)

  last_paste = {
    cursor_before = cursor,
    undo_seq_before = seq,
    changedtick_after = vim.b.changedtick,
    key = key,
    cursor_to_end = cursor_to_end,
    count = count,
  }

  highlight_paste()

  if cursor_to_end then
    local e = vim.api.nvim_buf_get_mark(0, ']')
    vim.api.nvim_win_set_cursor(0, { e[1], e[2] })
  end
end

local function paste(key, cursor_to_end)
  local register = vim.v.register
  local count = vim.v.count1
  local entry = ring[1]

  -- An explicit register asks for that register, not for the ring.
  if register ~= '"' or not entry then
    vim.cmd('normal! ' .. count .. '"' .. register .. key)
    return
  end

  ring_idx = 1
  put(entry, key, cursor_to_end, count)
end

local function cycle(delta)
  local last = last_paste
  if not last or last.changedtick_after ~= vim.b.changedtick or #ring == 0 then
    return
  end
  ring_idx = (ring_idx + delta - 1) % #ring + 1

  vim.cmd('silent! undo ' .. last.undo_seq_before)
  vim.api.nvim_win_set_cursor(0, last.cursor_before)
  put(ring[ring_idx], last.key, last.cursor_to_end, last.count)
end

function M.show()
  if #ring == 0 then
    vim.notify('yank ring is empty', vim.log.levels.INFO)
    return
  end
  vim.ui.select(ring, {
    prompt = 'yank ring',
    format_item = function(entry)
      return (entry.regcontents:gsub('\n', '\\n'))
    end,
  }, function(entry)
    if not entry then
      return
    end
    vim.api.nvim_put(
      vim.split(entry.regcontents, '\n', { plain = true }),
      entry.regtype,
      true,
      true
    )
  end)
end

---@param opts kago.yankring.Setup?
function M.setup(opts)
  local config_opts = vim.tbl_extend('force', {}, opts or {})
  config_opts.mappings = nil
  M.config = vim.tbl_deep_extend('force', M.config, config_opts)

  vim.api.nvim_create_autocmd('TextYankPost', {
    group = vim.api.nvim_create_augroup('kago_yankring', { clear = true }),
    callback = function()
      local ev = vim.v.event
      local regcontents = ev.regcontents
      if type(regcontents) == 'table' then
        regcontents = table.concat(regcontents, '\n')
      end
      add({
        regcontents = regcontents,
        regtype = ev.regtype,
      })
    end,
  })

  local mappings = opts and opts.mappings or {}
  local function map(modes, lhs, rhs)
    if lhs and lhs ~= '' then
      vim.keymap.set(modes, lhs, rhs, { silent = true })
    end
  end
  local function map_paste(lhs, key, cursor_to_end)
    -- x rather than v: in select mode p replaces the selection with a literal "p".
    map({ 'n', 'x' }, lhs, function()
      paste(key, cursor_to_end)
    end)
  end
  local function map_cycle(lhs, delta)
    map('n', lhs, function()
      cycle(delta)
    end)
  end

  map_paste(mappings.paste_after, 'p', false)
  map_paste(mappings.paste_before, 'P', false)
  map_paste(mappings.paste_after_end, 'p', true)
  map_paste(mappings.paste_before_end, 'P', true)
  map_cycle(mappings.cycle_prev, -1)
  map_cycle(mappings.cycle_next, 1)
  map('n', mappings.show, M.show)
end

return M
