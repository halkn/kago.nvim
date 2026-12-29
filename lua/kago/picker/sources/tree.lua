local file_open = require('kago.picker._internal.open')
local icons = require('kago.picker.icons')
local picker_win = require('kago.picker.window')
local rg = require('kago.picker._internal.rg')

---@class kago.picker.TreeSource: kago.picker.Source
local source = {
  name = 'tree',
  use_preview = true,
  footer = '<C-t>: files',
}

---@class kago.picker.TreeSession
---@field root kago.picker.TreeNode
---@field open_dirs table<string, boolean?>
---@field all_files kago.picker.Item[]?
---@field nav_mode boolean

---@return kago.picker.TreeSession
local function new_session()
  return {
    root = { name = '.', path = '.', is_dir = true },
    open_dirs = {},
    nav_mode = false,
  }
end

local current_session = new_session()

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
      local expanded = child.is_dir and current_session.open_dirs[child.path]
      table.insert(items, make_item(child, depth, expanded))
      if expanded then
        walk(child, depth + 1)
      end
    end
  end
  walk(current_session.root, 0)
  return items
end

---@param item kago.picker.Item
---@param node kago.picker.TreeNode
---@param path_positions integer[]
---@return integer[]
local function name_positions_in_display(item, node, path_positions)
  local name_start = #node.path - #node.name
  local shift = #item.display - #node.path
  local positions = {}
  for _, pos in ipairs(path_positions) do
    if pos >= name_start then
      table.insert(positions, pos + shift)
    end
  end
  return positions
end

---@param files kago.picker.Item[]
---@param query string
---@return kago.picker.Item[] items
---@return integer match_count
local function build_filtered(files, query)
  local result = vim.fn.matchfuzzypos(files, query, { key = 'text' })
  local matched, positions = result[1] or {}, result[2] or {}
  local root = { name = '.', path = '.', is_dir = true, children = {} }
  ---@type table<string, kago.picker.TreeNode?>
  local nodes = {}
  ---@type table<string, integer[]?>
  local path_positions = {}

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
  for i, item in ipairs(matched) do
    add(item.text, false)
    path_positions[item.text] = positions[i]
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
        item._match_pos = name_positions_in_display(item, child, path_positions[child.path] or {})
      end
    end
  end
  walk(root, 0)
  return items, #matched
end

function source.load(config, _, callback)
  local session = current_session
  local cmd = { 'rg', '--files', '--hidden' }
  rg.add_globs(cmd, config.exclude_globs)
  return rg.run(cmd, function(items, err)
    session.all_files = items
    callback(items, err)
  end)
end

---@param ctx kago.picker.SourceContext
---@param cursor_idx integer?
local function show_tree(ctx, cursor_idx)
  ctx.show(flatten(), #(current_session.all_files or {}), cursor_idx)
end

function source.on_open(ctx)
  current_session = new_session()
  show_tree(ctx)

  -- Filtered rows all look open whatever open_dirs says.
  ---@param dir kago.picker.TreeNode
  local function is_open(dir)
    return ctx.get_query() == '' and current_session.open_dirs[dir.path]
  end

  -- Leaves the filter, because the filtered rows cannot show what is open.
  ---@param dir kago.picker.TreeNode
  local function open(dir)
    ctx.clear_query()
    local path = dir.path
    while path ~= '.' do
      current_session.open_dirs[path] = true
      path = vim.fs.dirname(path)
    end
    local items = flatten()
    local selected
    for i, item in ipairs(items) do
      if item.text == dir.path then
        selected = i
        break
      end
    end
    ctx.show(items, #(current_session.all_files or {}), selected)
  end

  ---@param dir kago.picker.TreeNode
  local function close(dir)
    current_session.open_dirs[dir.path] = nil
    show_tree(ctx)
  end

  local function expand()
    local item = ctx.get_current_item()
    local dir = dir_of(item)
    if dir then
      open(dir)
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
    if dir and is_open(dir) then
      close(dir)
      return
    end
    local parent_path = vim.fn.fnamemodify(item.text, ':h')
    if parent_path ~= '.' and parent_path ~= '' then
      ctx.jump_to_text(parent_path)
    end
  end

  local function enter_nav_mode()
    current_session.nav_mode = true
    ctx.focus_list()
    picker_win.hide_cursor()
  end

  local function enter_search_mode()
    current_session.nav_mode = false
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
    if dir and is_open(dir) then
      close(dir)
    elseif dir then
      open(dir)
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
    if current_session.nav_mode then
      ctx.set_cursor_idx(idx)
      ctx.update_preview()
    end
  end)

  enter_nav_mode()
end

function source.on_close()
  current_session = new_session()
end

function source.on_query_change(query, ctx)
  if query == '' then
    show_tree(ctx, 1)
  elseif current_session.all_files then
    local items, match_count = build_filtered(current_session.all_files, query)
    local first_file = 1
    for i, item in ipairs(items) do
      if not dir_of(item) then
        first_file = i
        break
      end
    end
    ctx.show(items, match_count, first_file)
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
