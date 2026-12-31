local M = {}
local input_ns = vim.api.nvim_create_namespace('kago_explorer_filter_input')

---@class kago.explorer.Filter
---@field query string
---@field root string
---@field hidden boolean
---@field candidates kago.explorer.Node[]?
---@field children table<string, kago.explorer.Node[]>
---@field matches table<string, boolean>
---@field count integer
---@field first string?
---@field loading boolean
---@field error string?
---@field generation integer
---@field input_tick integer
---@field job vim.SystemObj?
---@field input_win integer?
---@field input_buf integer?
---@field on_change fun(search: kago.explorer.Filter)
---@field excluded? fun(path: string): boolean
local Filter = {}
Filter.__index = Filter

---@param on_change fun(search: kago.explorer.Filter)
---@param excluded? fun(path: string): boolean Leaves a path out of the matches
---@return kago.explorer.Filter
function M.new(on_change, excluded)
  return setmetatable({
    query = '',
    root = '',
    hidden = false,
    children = {},
    matches = {},
    count = 0,
    loading = false,
    generation = 0,
    input_tick = 0,
    on_change = on_change,
    excluded = excluded,
  }, Filter)
end

function Filter:match()
  self.children, self.matches, self.count, self.first = {}, {}, 0, nil
  if self.query == '' then
    return
  end
  local insensitive = self.query == vim.fn.tolower(self.query)
  local query = insensitive and vim.fn.tolower(self.query) or self.query
  ---@type table<string, boolean?>
  local attached = { [self.root] = true }
  ---@param node kago.explorer.Node
  local function attach(node)
    if attached[node.path] then
      return
    end
    attached[node.path] = true
    local parent = vim.fs.dirname(node.path)
    self.children[parent] = self.children[parent] or {}
    table.insert(self.children[parent], node)
    if not attached[parent] then
      attach({ path = parent, name = vim.fs.basename(parent), dir = true, link = false })
    end
  end
  for _, candidate in ipairs(self.candidates or {}) do
    local relative = candidate.path:sub(#self.root + (self.root == '/' and 1 or 2))
    local text = insensitive and vim.fn.tolower(relative) or relative
    if text:find(query, 1, true) and not (self.excluded and self.excluded(candidate.path)) then
      self.matches[candidate.path] = true
      self.count = self.count + 1
      self.first = self.first or candidate.path
      attach(candidate)
    end
  end
end

function Filter:cancel()
  self.generation = self.generation + 1
  if self.job then
    self.job:kill(15)
    self.job = nil
  end
  self.loading = false
end

function Filter:scan()
  self:cancel()
  self.loading, self.error = true, nil
  local generation = self.generation
  local args = {
    'fd',
    '--print0',
    '--no-ignore',
    '--color=never',
    '--type',
    'f',
    '--type',
    'd',
    '--type',
    'l',
  }
  if self.hidden then
    args[#args + 1] = '--hidden'
  end
  local function fail(message)
    self.loading, self.error, self.candidates = false, message, nil
    self:match()
    self.on_change(self)
  end
  local ok, job = pcall(vim.system, args, { cwd = self.root }, function(result)
    vim.schedule(function()
      if self.generation ~= generation then
        return
      end
      self.job = nil
      if result.code ~= 0 then
        fail((result.stderr or ''):match('[^\r\n]+') or 'fd failed')
        return
      end
      local paths = vim.split(result.stdout or '', '\0', { plain = true, trimempty = true })
      local candidates = {}
      local index = 1
      local function collect()
        if self.generation ~= generation then
          return
        end
        -- Yield while resolving entry types so a large tree remains interruptible.
        for _ = 1, 128 do
          local relative = paths[index]
          if not relative then
            self.loading, self.candidates = false, candidates
            table.sort(candidates, function(a, b)
              return a.path < b.path
            end)
            self:match()
            self.on_change(self)
            return
          end
          index = index + 1
          local path = vim.fs.joinpath(self.root, (relative:gsub('^%./', ''):gsub('/$', '')))
          local stat = vim.uv.fs_lstat(path)
          if stat then
            candidates[#candidates + 1] = {
              path = path,
              name = vim.fs.basename(path),
              dir = stat.type == 'directory',
              link = stat.type == 'link',
            }
          end
        end
        vim.schedule(collect)
      end
      collect()
    end)
  end)
  if ok then
    self.job = job
  else
    fail(tostring(job))
  end
end

-- Applies a changed `excluded` to the paths that were already scanned.
function Filter:rematch()
  self:match()
  self.on_change(self)
end

---@param root string
---@param hidden boolean
function Filter:reload(root, hidden)
  self:cancel()
  self.root, self.hidden, self.candidates, self.error = root, hidden, nil, nil
  self:match()
  if self.query ~= '' then
    self:scan()
  end
end

---@param query string
function Filter:set_query(query)
  if self.query == query then
    return
  end
  self.query = query
  if query == '' then
    self:cancel()
    self.error = nil
  elseif not self.candidates and not self.loading then
    self:scan()
  end
  self:match()
  self.on_change(self)
end

function Filter:read_input()
  local buf = self.input_buf
  if buf and vim.api.nvim_buf_is_valid(buf) then
    self:set_query(vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] or '')
  end
end

-- stopinsert takes effect only after the caller has returned. Insert mode then ends in the window that
-- is current by that time and moves the cursor there one column left, so put it back.
local function leave_insert()
  if vim.fn.mode():find('^[iR]') then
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

function Filter:close_input()
  self.input_tick = self.input_tick + 1
  if self.query == '' then
    -- Leaving an empty input ends the search, so the next one must see the current files.
    self.candidates = nil
  end
  local win = self.input_win
  self.input_win, self.input_buf = nil, nil
  if win and vim.api.nvim_win_is_valid(win) then
    if vim.api.nvim_get_current_win() == win then
      leave_insert()
    end
    vim.api.nvim_win_close(win, true)
  end
end

function Filter:dispose()
  self:close_input()
  self:cancel()
  self.query, self.candidates, self.error = '', nil, nil
  self:match()
end

---@param parent integer
---@param actions { confirm: fun(split_cmd?: kago.explorer.Split), close: fun(), move: fun(delta: integer) }
function Filter:open_input(parent, actions)
  if self.input_win and vim.api.nvim_win_is_valid(self.input_win) then
    vim.api.nvim_set_current_win(self.input_win)
    vim.cmd.startinsert()
    return
  end
  local windows = vim.api.nvim_list_wins()
  local buf = vim.api.nvim_create_buf(false, true)
  self.input_buf = buf
  vim.b[buf].completion = false
  vim.bo[buf].bufhidden = 'wipe'
  vim.bo[buf].filetype = 'kago-explorer-filter'
  -- After filetype, so FileType autocmds that enable autocomplete cannot override it.
  vim.bo[buf].autocomplete = false
  vim.bo[buf].swapfile = false
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { self.query })
  vim.api.nvim_buf_set_extmark(buf, input_ns, 0, 0, {
    virt_text = { { '/ ', 'Special' } },
    virt_text_pos = 'inline',
    right_gravity = false,
  })
  self.input_win = vim.api.nvim_open_win(buf, true, {
    relative = 'win',
    win = parent,
    row = 0,
    col = 0,
    width = vim.api.nvim_win_get_width(parent),
    height = 1,
    style = 'minimal',
    border = 'none',
  })
  local function finish()
    self:read_input()
    self:close_input()
    if vim.api.nvim_win_is_valid(parent) then
      vim.api.nvim_set_current_win(parent)
    end
  end
  ---@param split_cmd kago.explorer.Split?
  local function confirm(split_cmd)
    return function()
      self:read_input()
      if self.loading or self.error or (self.query ~= '' and self.count == 0) then
        return
      end
      finish()
      actions.confirm(split_cmd)
    end
  end
  local function move(delta)
    return function()
      self:read_input()
      if not self.loading then
        actions.move(delta)
      end
    end
  end
  local function map(mode, lhs, rhs, desc)
    vim.keymap.set(mode, lhs, rhs, { buf = buf, desc = desc })
  end
  map('i', '<Esc>', finish, 'Return to explorer results')
  map('i', '<C-c>', actions.close, 'Close explorer')
  map('n', { '<Esc>', '<C-c>' }, actions.close, 'Close explorer')
  map({ 'n', 'i' }, '<CR>', confirm(), 'Open selected explorer result')
  map('i', '<C-v>', confirm('vsplit'), 'Open selected explorer result in a vertical split')
  map('i', '<C-x>', confirm('split'), 'Open selected explorer result in a horizontal split')
  map({ 'n', 'i' }, { '<C-n>', '<C-j>', '<Down>' }, move(1), 'Next explorer result')
  map({ 'n', 'i' }, { '<C-p>', '<C-k>', '<Up>' }, move(-1), 'Previous explorer result')
  map('i', '<C-b>', '<Left>')
  map('i', '<C-f>', '<Right>')
  map('i', '<C-a>', '<Home>')
  map('i', '<C-e>', '<End>')
  map('i', '<C-h>', '<BS>')
  vim.api.nvim_create_autocmd({ 'TextChangedI', 'TextChanged' }, {
    buf = buf,
    callback = function()
      self.input_tick = self.input_tick + 1
      local tick = self.input_tick
      vim.defer_fn(function()
        if self.input_tick == tick then
          self:read_input()
        end
      end, 80)
    end,
  })
  vim.api.nvim_create_autocmd('WinLeave', {
    buf = buf,
    once = true,
    callback = function()
      vim.schedule(function()
        if self.input_buf == buf then
          self:read_input()
          self:close_input()
          if carried_insert(windows) then
            leave_insert()
          end
        end
      end)
    end,
  })
  vim.api.nvim_win_set_cursor(self.input_win, { 1, #self.query })
  vim.cmd('startinsert!')
end

return M
