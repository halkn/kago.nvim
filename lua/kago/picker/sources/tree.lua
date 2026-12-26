local file_open = require('kago.picker._internal.open')
local icons = require('kago.picker.icons')
local picker_win = require('kago.picker.window')

---@class kago.picker.TreeSource: kago.picker.Source
local source = {
  name = 'tree',
  use_preview = true,
  footer = '<C-t>: files',
}

---@class kago.picker.TreeState
---@field root kago.picker.TreeNode
---@field open_dirs table<string, boolean?>
---@field all_files kago.picker.Item[]?
---@field nav_mode boolean

---@return kago.picker.TreeState
local function new_state()
  return {
    root = { name = '.', path = '.', is_dir = true },
    open_dirs = {},
    nav_mode = false,
  }
end

-- Replaced for every session, so a file list that arrives late lands in a table nobody reads.
local tree_state = new_state()

---@param a kago.picker.TreeNode
---@param b kago.picker.TreeNode
local function dirs_first(a, b)
  if a.is_dir ~= b.is_dir then
    return a.is_dir
  end
  return a.name < b.name
end

---@param item kago.picker.Item?
---@return kago.picker.TreeNode?
local function dir_of(item)
  local node = item and item._tree_node
  return node and node.is_dir and node or nil
end

---@param node kago.picker.TreeNode
local function ensure_children(node)
  if node.children ~= nil then
    return
  end
  node.children = {}
  local cwd = vim.uv.cwd()
  local abs = node.path == '.' and cwd or (cwd .. '/' .. node.path)
  for name, typ, err in vim.fs.dir(abs, { err = true, plain = true }) do
    ---@cast err string?
    if err then
      vim.notify('tree: ' .. err, vim.log.levels.WARN)
      break
    end
    local rel = node.path == '.' and name or (node.path .. '/' .. name)
    local is_dir = typ == 'directory'
    if typ == 'link' then
      local st = vim.uv.fs_stat(abs .. '/' .. name)
      is_dir = st and st.type == 'directory' or false
    end
    table.insert(node.children, {
      name = name,
      path = rel,
      is_dir = is_dir,
      children = nil,
    })
  end
  table.sort(node.children, dirs_first)
end

---@param node kago.picker.TreeNode
---@param depth integer
---@param expanded boolean?
---@return kago.picker.Item
local function make_item(node, depth, expanded)
  local marker
  if node.is_dir then
    marker = expanded and '\xef\x81\xbc ' or '\xef\x81\xbb '
  else
    local icon = icons.get_icon(node.name) or ''
    marker = icon ~= '' and (icon .. ' ') or '  '
  end
  return {
    text = node.path,
    display = string.rep('  ', depth) .. marker .. node.name,
    _tree_node = node,
  }
end

---@return kago.picker.Item[]
local function flatten()
  local items = {}
  local function walk(node, depth)
    ensure_children(node)
    for _, child in ipairs(node.children) do
      local expanded = child.is_dir and tree_state.open_dirs[child.path]
      table.insert(items, make_item(child, depth, expanded))
      if expanded then
        walk(child, depth + 1)
      end
    end
  end
  walk(tree_state.root, 0)
  return items
end

---@param matched_items kago.picker.Item[]
---@param positions integer[][] matched positions in the text of each item
---@return kago.picker.Item[]
local function build_filtered(matched_items, positions)
  local root = { name = '.', path = '.', is_dir = true, children = {} }
  ---@type table<string, kago.picker.TreeNode?>
  local nodes = {}
  ---@type table<string, integer[]?>
  local match_positions = {}

  ---@param path string
  ---@param is_dir boolean
  ---@return kago.picker.TreeNode
  local function add(path, is_dir)
    local node = nodes[path]
    if not node then
      local dir, name = path:match('^(.+)/([^/]*)$')
      node = { name = name or path, path = path, is_dir = is_dir, children = {} }
      nodes[path] = node
      local parent = dir and add(dir, true) or root
      table.insert(assert(parent.children), node)
    end
    return node
  end
  for i, item in ipairs(matched_items) do
    add(item.text, false)
    match_positions[item.text] = positions[i]
  end

  local items = {}
  local function walk(node, depth)
    table.sort(node.children, dirs_first)
    for _, child in ipairs(node.children) do
      local item = make_item(child, depth, true)
      table.insert(items, item)
      if child.is_dir then
        walk(child, depth + 1)
      else
        -- Matches are positions in the path; only those in the file name are on this row.
        local name_start = #child.path - #child.name
        local shift = #item.display - #child.path
        local mapped = {}
        for _, pos in ipairs(match_positions[child.path] or {}) do
          if pos >= name_start then
            table.insert(mapped, pos + shift)
          end
        end
        item._match_pos = #mapped > 0 and mapped or nil
      end
    end
  end
  walk(root, 0)
  return items
end

-- The tree renders itself through ctx.show() in on_open, so the loader only fills
-- all_files and never reports back.
function source.load(config, _, _callback)
  local session = tree_state
  local cmd = { 'rg', '--files', '--hidden' }
  for _, glob in ipairs(config.exclude_globs) do
    vim.list_extend(cmd, { '--glob', glob })
  end
  return vim.system(cmd, { text = true }, function(result)
    local items = {}
    if result.code == 0 and result.stdout then
      for line in result.stdout:gmatch('[^\n]+') do
        table.insert(items, { text = line })
      end
    end
    vim.schedule(function()
      session.all_files = items
    end)
  end)
end

function source.on_open(ctx)
  tree_state = new_state()
  ctx.show(flatten())

  ---@param dir kago.picker.TreeNode
  ---@param open boolean?
  local function set_open(dir, open)
    tree_state.open_dirs[dir.path] = open
    ctx.show(flatten())
  end

  local function expand()
    local item = ctx.get_current_item()
    local dir = dir_of(item)
    if dir then
      set_open(dir, true)
    elseif item then
      ctx.accept()
    end
  end

  local function collapse()
    local item = ctx.get_current_item()
    if not item then
      return
    end
    local dir = dir_of(item)
    if dir and tree_state.open_dirs[dir.path] then
      set_open(dir, nil)
      return
    end
    local parent_path = vim.fn.fnamemodify(item.text, ':h')
    if parent_path ~= '.' and parent_path ~= '' then
      ctx.jump_to_text(parent_path)
    end
  end

  local function enter_nav_mode()
    tree_state.nav_mode = true
    ctx.focus_list()
    picker_win.hide_cursor()
  end

  local function enter_search_mode()
    tree_state.nav_mode = false
    picker_win.restore_cursor()
    ctx.focus_prompt()
  end

  local buf = ctx.list_buf
  local opts = { silent = true, buf = buf }

  vim.keymap.set('n', 'j', function()
    ctx.move_cursor(1)
  end, opts)
  vim.keymap.set('n', 'k', function()
    ctx.move_cursor(-1)
  end, opts)
  vim.keymap.set('n', 'l', expand, opts)
  vim.keymap.set('n', 'h', collapse, opts)
  vim.keymap.set('n', '<CR>', function()
    local dir = dir_of(ctx.get_current_item())
    if dir then
      set_open(dir, not tree_state.open_dirs[dir.path] or nil)
    else
      ctx.accept()
    end
  end, opts)
  vim.keymap.set('n', { '/', 'i' }, enter_search_mode, opts)
  vim.keymap.set('n', { '<Esc>', 'q' }, ctx.close, opts)
  vim.keymap.set('n', '<C-v>', function()
    ctx.accept('vsplit')
  end, opts)
  vim.keymap.set('n', '<C-x>', function()
    ctx.accept('split')
  end, opts)
  vim.keymap.set('n', '<C-t>', function()
    ctx.switch_source('files')
  end, opts)

  ctx.set_on_esc(enter_nav_mode)

  ctx.set_on_cursor_moved(function(idx)
    if tree_state.nav_mode then
      ctx.set_cursor_idx(idx)
      ctx.update_preview()
    end
  end)

  enter_nav_mode()
end

function source.on_close()
  tree_state = new_state()
end

function source.on_query_change(query, ctx)
  if query == '' then
    ctx.show(flatten(), 1)
  elseif tree_state.all_files then
    local result = vim.fn.matchfuzzypos(tree_state.all_files, query, { key = 'text' })
    local items = build_filtered(result[1] or {}, result[2] or {})
    local first_file = 1
    for i, item in ipairs(items) do
      if not dir_of(item) then
        first_file = i
        break
      end
    end
    ctx.show(items, first_file)
  end
end

function source.on_accept(item)
  if not dir_of(item) then
    file_open.open(item.text)
  end
end

function source.on_accept_split(item, split_cmd)
  if not dir_of(item) then
    file_open.open(item.text, split_cmd)
  end
end

function source.update_preview(item, preview_file)
  if dir_of(item) then
    return 'clear'
  end
  preview_file(item.text, nil)
end

function source.match_highlight_offset()
  return 0
end

return source
