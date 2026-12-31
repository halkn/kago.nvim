local M = {}

---@alias kago.explorer.Split 'split'|'vsplit'

---@class kago.explorer.Actions
---@field accept fun(split_cmd?: kago.explorer.Split)
---@field expand fun()
---@field collapse fun()
---@field parent_root fun()
---@field set_root fun()
---@field toggle_hidden fun()
---@field toggle_ignored fun()
---@field refresh fun()
---@field toggle_preview fun()
---@field scroll fun(delta: integer, key: string)
---@field filter fun()
---@field close fun()

---@param buf integer
---@param actions kago.explorer.Actions
function M.bind(buf, actions)
  local function map(key, callback, desc)
    vim.keymap.set('n', key, callback, { buf = buf, silent = true, desc = desc })
  end
  map('j', 'j', 'Next entry')
  map('k', 'k', 'Previous entry')
  map('<CR>', function()
    actions.accept()
  end, 'Open file or toggle directory')
  map('<C-v>', function()
    actions.accept('vsplit')
  end, 'Open file in a vertical split')
  map('<C-x>', function()
    actions.accept('split')
  end, 'Open file in a horizontal split')
  map('l', actions.expand, 'Open file or expand directory')
  map('h', actions.collapse, 'Collapse directory or select parent')
  map('<BS>', actions.parent_root, 'Go to parent root')
  map('.', actions.set_root, 'Set explorer root')
  map('H', actions.toggle_hidden, 'Toggle hidden files')
  map('I', actions.toggle_ignored, 'Toggle ignored files')
  map('u', actions.refresh, 'Refresh explorer')
  map('P', actions.toggle_preview, 'Toggle file preview')
  for key, delta in pairs({ ['<C-d>'] = 1, ['<C-u>'] = -1 }) do
    map(key, function()
      actions.scroll(delta, key)
    end, 'Scroll preview or explorer')
  end
  map({ '/', 'i' }, actions.filter, 'Filter explorer paths')
  map({ '<Esc>', 'q' }, actions.close, 'Close explorer')
end

return M
