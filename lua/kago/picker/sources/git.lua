local command = require('kago.picker._internal.command')
local file_open = require('kago.picker._internal.open')
local icons = require('kago.picker.icons')

---@class kago.picker.GitSource: kago.picker.Source
local source = {
  name = 'git',
  use_preview = true,
  footer = '<C-g>: toggle scope',
  keymaps = {
    ['<C-g>'] = function(ctx)
      ctx.set_opt('scope', ctx.get_opt('scope') == 'branch' and 'worktree' or 'branch')
      ctx.reload()
    end,
  },
}

function source.title(opts)
  return opts.scope == 'branch' and 'git [branch]' or 'git'
end

-- Keep git's own root-relative path as the match target so the list looks the
-- same from any cwd, and open through the absolute path.
---@return kago.picker.GitItem
local function make_item(status, path, root)
  local icon = icons.get_icon(path)
  return {
    text = path,
    display = status .. ' ' .. (icon and (icon .. ' ') or '') .. path,
    path = root .. '/' .. path,
  }
end

-- Entries are NUL separated; rename and copy entries carry the original path in
-- the following field.
local function parse_status(stdout, root)
  local items = {}
  local fields = vim.split(stdout, '\0', { plain = true })
  local i = 1
  while i <= #fields do
    local entry = fields[i] or ''
    i = i + 1
    if #entry > 3 then
      local status = entry:sub(1, 2)
      if status:find('[RC]') then
        i = i + 1
      end
      table.insert(items, make_item(status, entry:sub(4), root))
    end
  end
  return items
end

-- `--name-status -z` emits status and path as separate fields; rename and copy
-- statuses are followed by the old path and then the new one.
---@return kago.picker.GitItem[]
local function parse_name_status(stdout, root)
  local items = {}
  local fields = vim.split(stdout, '\0', { plain = true })
  local i = 1
  while i + 1 <= #fields do
    local status = fields[i] or ''
    if status == '' then
      break
    end
    local path = fields[i + 1]
    i = i + 2
    if status:find('^[RC]') then
      path = fields[i] or path
      i = i + 1
    end
    table.insert(items, make_item(string.format('%-2s', status:sub(1, 1)), path, root))
  end
  return items
end

local function parse_untracked(stdout, root)
  local items = {}
  for _, path in ipairs(vim.split(stdout, '\0', { plain = true })) do
    if path ~= '' then
      table.insert(items, make_item('??', path, root))
    end
  end
  return items
end

-- The picker owns a single job slot, so a multi-step git lookup runs behind one
-- handle that forwards the picker's cancellation to whichever step is in flight.
---@class kago.picker.git.Chain
---@field cancelled boolean
---@field job vim.SystemObj?
local Chain = {}
Chain.__index = Chain

---@return kago.picker.git.Chain
local function chain()
  return setmetatable({ cancelled = false, job = nil }, Chain)
end

---@param signal integer
function Chain:kill(signal)
  self.cancelled = true
  local job = self.job
  self.job = nil
  if job then
    pcall(function()
      job:kill(signal)
    end)
  end
end

function Chain:active()
  return not self.cancelled
end

function Chain:run(root, args, on_done)
  if not self:active() then
    return
  end
  local cmd = { 'git', '-C', root }
  vim.list_extend(cmd, args)
  self.job = command.run(cmd, function(result)
    if not self:active() then
      return
    end
    self.job = nil
    on_done(result)
  end)
end

---@param result vim.SystemCompleted
---@return string?
local function failure(result)
  return result.code ~= 0 and command.error_text('git', result) or nil
end

---@param handle kago.picker.git.Chain
---@param root string
---@param callback fun(base: string?, err: string?)
local function resolve_base(handle, root, callback)
  handle:run(root, { 'symbolic-ref', '--short', 'refs/remotes/origin/HEAD' }, function(result)
    if result.code == 0 then
      return callback(vim.trim(result.stdout or ''))
    end
    local refs = { 'main', 'master', 'origin/main', 'origin/master' }
    local function try(index)
      local ref = refs[index]
      if not ref then
        return callback(nil, '比較対象のブランチ (main/master) が見つかりません')
      end
      handle:run(root, { 'rev-parse', '--verify', '--quiet', ref }, function(verified)
        if verified.code == 0 then
          callback(ref)
        elseif verified.code == 1 then
          try(index + 1)
        else
          -- A missing ref exits with 1; anything else is git itself failing.
          callback(nil, failure(verified))
        end
      end)
    end
    try(1)
  end)
end

local function load_worktree(root, callback)
  local cmd = { 'git', '-C', root, 'status', '--porcelain=v1', '-z', '--untracked-files=all' }
  return command.run(cmd, function(result)
    local stdout = result.code == 0 and result.stdout or nil
    vim.schedule(function()
      callback(stdout and parse_status(stdout, root) or {}, failure(result))
    end)
  end)
end

-- Compare the merge base with the working tree, so the list covers both what is
-- committed on the branch and what is still uncommitted.
local function load_branch(root, callback)
  local handle = chain()
  resolve_base(handle, root, function(base, err)
    if not base then
      vim.schedule(function()
        callback({}, err)
      end)
      return
    end
    handle:run(root, { 'diff', '--name-status', '-z', '--merge-base', base }, function(diff)
      handle:run(root, { 'ls-files', '--others', '--exclude-standard', '-z' }, function(untracked)
        local changed = diff.code == 0 and diff.stdout or nil
        local others = untracked.code == 0 and untracked.stdout or nil
        vim.schedule(function()
          local items = changed and parse_name_status(changed, root) or {}
          if others then
            vim.list_extend(items, parse_untracked(others, root))
          end
          table.sort(items, function(a, b)
            return a.text < b.text
          end)
          callback(items, failure(diff) or failure(untracked))
        end)
      end)
    end)
  end)
  return handle
end

function source.load(_, opts, callback)
  local root = vim.fs.root(vim.uv.cwd() or vim.fn.getcwd(), '.git')
  if not root then
    vim.schedule(function()
      callback({}, 'git リポジトリではありません')
    end)
    return nil
  end
  if opts.scope == 'branch' then
    return load_branch(root, callback)
  end
  return load_worktree(root, callback)
end

---@param item kago.picker.GitItem
function source.to_quickfix(item)
  return vim.uv.fs_stat(item.path) and { filename = item.path, valid = 1 } or nil
end

---@param item kago.picker.GitItem
local function exists(item)
  if vim.uv.fs_stat(item.path) then
    return true
  end
  vim.notify(item.text .. ' は存在しません', vim.log.levels.WARN)
  return false
end

---@param item kago.picker.GitItem
function source.on_accept(item)
  if exists(item) then
    file_open.open(item.path)
  end
end

---@param item kago.picker.GitItem
function source.on_accept_split(item, split_cmd)
  if exists(item) then
    file_open.open(item.path, split_cmd)
  end
end

---@param item kago.picker.GitItem
function source.update_preview(item, preview_file)
  if not vim.uv.fs_stat(item.path) then
    return 'clear'
  end
  preview_file(item.path, nil)
end

return source
