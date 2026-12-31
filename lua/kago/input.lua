-- vim.ui.input in a floating window.
local M = {}

-- Ends Insert mode and then calls done. stopinsert takes effect only after the caller has returned and
-- moves the cursor one column left, so put it back.
---@param done fun()
local function leave_insert(done)
  if not vim.fn.mode():find('^[iR]') then
    vim.cmd.stopinsert()
    done()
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
          vim.schedule(done)
        end,
      })
    end,
  })
  vim.cmd.stopinsert()
end

-- Whether Insert mode in the current window was carried over from the prompt that was just left. A window
-- opened since then may be another prompt, and terminal and prompt buffers control the mode themselves.
---@param windows integer[] The windows that existed when the prompt opened
---@return boolean
local function carried_insert(windows)
  return vim.list_contains(windows, vim.api.nvim_get_current_win())
    and not vim.list_contains({ 'prompt', 'terminal' }, vim.bo.buftype)
end

function M.input(opts, on_confirm)
  opts = opts or {}
  on_confirm = on_confirm or function() end
  local prompt = (opts.prompt or 'Input'):gsub('%s*:%s*$', '')
  -- The buffer has one line, and vim.ui.input puts a space for each line break too.
  local default = (opts.default or ''):gsub('[\r\n]', ' ')
  -- Opened from Insert mode, <C-o> (ni*) or Terminal mode, the input must not end that mode.
  local mode = vim.api.nvim_get_mode().mode
  local keep_insert = mode:find('^[iRt]') ~= nil or mode:find('^ni') ~= nil

  local width = math.max(40, #prompt + 10)
  local row = math.floor((vim.o.lines - 3) / 2)
  local col = math.floor((vim.o.columns - width) / 2)

  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = 'nofile'
  vim.bo[buf].autocomplete = false
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { default })

  local win = vim.api.nvim_open_win(buf, true, {
    relative = 'editor',
    row = row,
    col = col,
    width = width,
    height = 1,
    style = 'minimal',
    border = 'rounded',
    title = ' ' .. prompt .. ' ',
    title_pos = 'center',
  })
  vim.wo[win].wrap = false
  local windows = vim.api.nvim_list_wins()

  vim.api.nvim_win_set_cursor(win, { 1, #default })

  local function close_win()
    if vim.api.nvim_win_is_valid(win) then
      vim.api.nvim_win_close(win, true)
    end
    if vim.api.nvim_buf_is_valid(buf) then
      vim.api.nvim_buf_delete(buf, { force = true })
    end
  end

  -- vim.ui.input callers may resume a coroutine from on_confirm, so it has to run
  -- exactly once no matter which way the prompt is left.
  local finished = false
  local function finish(value)
    if finished then
      return
    end
    finished = true
    close_win()
    on_confirm(value)
  end

  local function confirm()
    finish(vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] or '')
  end
  local function cancel()
    finish(nil)
  end

  vim.api.nvim_create_autocmd({ 'WinLeave', 'BufLeave' }, {
    buf = buf,
    once = true,
    callback = function()
      vim.schedule(function()
        if finished then
          return
        end
        if not keep_insert and carried_insert(windows) then
          leave_insert(cancel)
        else
          cancel()
        end
      end)
    end,
  })

  local map_opts = { silent = true, buf = buf }

  -- Leave Insert mode while the input is still current: ending it later would move the cursor of the
  -- caller's window, and on_confirm could not start Insert mode for itself.
  ---@param modes string|string[]
  ---@param lhs string|string[]
  ---@param plug string
  ---@param action fun()
  local function map_close(modes, lhs, plug, action)
    if keep_insert then
      vim.keymap.set(modes, lhs, action, map_opts)
      return
    end
    vim.keymap.set('n', plug, action, map_opts)
    vim.keymap.set(modes, lhs, function()
      -- Each call inserts before pending typeahead, so <C-\><C-n> runs first. It must not be remapped.
      vim.api.nvim_feedkeys(vim.keycode(plug), 'im', false)
      vim.api.nvim_feedkeys(vim.keycode('<C-\\><C-n>'), 'in', false)
    end, map_opts)
  end
  map_close('i', '<CR>', '<Plug>(kago-input-confirm)', confirm)
  map_close({ 'i', 'n' }, { '<Esc>', '<C-c>' }, '<Plug>(kago-input-cancel)', cancel)

  -- Emacs-style motions, kept identical to the picker prompt.
  vim.keymap.set('i', '<C-b>', '<Left>', map_opts)
  vim.keymap.set('i', '<C-f>', '<Right>', map_opts)
  vim.keymap.set('i', '<C-a>', '<Home>', map_opts)
  vim.keymap.set('i', '<C-e>', '<End>', map_opts)
  vim.keymap.set('i', '<C-h>', '<BS>', map_opts)

  -- Only the first line is confirmed, so an unmapped <C-j> must not start another one.
  if vim.fn.maparg('<C-j>', 'i') == '' then
    vim.keymap.set('i', '<C-j>', '<Nop>', map_opts)
  end

  vim.cmd('startinsert!')
end

return M
