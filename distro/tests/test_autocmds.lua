local helpers = require('tests.helpers')
local scratch = helpers.scratch
local feed = helpers.feed

local T = helpers.new_set()

---@return [integer, integer][]
local function highlighted()
  return vim.tbl_map(function(mark)
    return { mark[2], mark[3] }
  end, vim.api.nvim_buf_get_extmarks(0, -1, 0, -1, { type = 'highlight' }))
end

T['yank highlight'] = function()
  scratch({ 'alpha', 'beta', 'gamma' })
  vim.cmd('normal! yy')
  assert(vim.deep_equal(highlighted(), { { 0, 0 } }), vim.inspect(highlighted()))
end

-- kago.yankring maps p but leaves the highlight to the distribution.
T['put highlight'] = function()
  scratch({ 'alpha', 'beta' })
  vim.cmd('normal! yy')
  vim.api.nvim_buf_clear_namespace(0, -1, 0, -1)
  feed('p')
  assert(vim.deep_equal(highlighted(), { { 1, 0 } }), vim.inspect(highlighted()))
end

-- The window options come from nvim's own TermOpen autocmd (nvim.terminal); only
-- the distribution's part is checked. A real terminal is not opened because it needs a
-- pty, which the Claude Code sandbox refuses.
---@param open fun()
---@return boolean
local function starts_insert(open)
  local called = false
  -- Not through vim.cmd: the linter would take the stub as the type of every Ex command.
  local cmd = vim.cmd --[[@as table]]
  cmd.startinsert = function()
    called = true
  end
  local ok, err = pcall(open)
  cmd.startinsert = nil
  assert(ok, err)
  return called
end

T['a terminal starts in insert mode'] = function()
  scratch({ '' })
  assert(starts_insert(function()
    vim.api.nvim_exec_autocmds('TermOpen', { buf = 0 })
  end))
end

T['a terminal in a hidden buffer leaves the mode alone'] = function()
  scratch({ '' })
  local buf = vim.api.nvim_create_buf(false, true)
  local called = starts_insert(function()
    vim.api.nvim_open_term(buf, {})
  end)
  vim.api.nvim_buf_delete(buf, { force = true })
  assert(not called, 'insert mode started for a hidden terminal')
end

return T
