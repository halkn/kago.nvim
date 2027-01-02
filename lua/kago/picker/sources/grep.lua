local file_open = require('kago.picker._internal.open')
local rg = require('kago.picker._internal.rg')
---@class kago.picker.GrepSource: kago.picker.Source
local source = {
  name = 'grep',
  use_preview = true,
}

function source.search(config, query, callback)
  local cmd = { 'rg', '--vimgrep', '--smart-case', '--hidden' }
  rg.add_globs(cmd, config.exclude_globs)
  vim.list_extend(cmd, { '--', query })
  return rg.run(cmd, callback)
end

---@param item kago.picker.Item
---@return string?, integer?
local function location(item)
  local path, lnum = item.text:match('^([^:]+):(%d+):')
  local line = tonumber(lnum)
  return path, line and math.floor(line)
end

function source.to_quickfix(item)
  local path, lnum, col, text = item.text:match('^(.-):(%d+):(%d+):(.*)$')
  local line, column = tonumber(lnum), tonumber(col)
  if line and column then
    return { filename = path, lnum = math.floor(line), col = math.floor(column), text = text }
  end
end

function source.on_accept(item)
  local path, lnum = location(item)
  if path then
    file_open.open(path, nil, lnum)
  end
end

function source.on_accept_split(item, split_cmd)
  local path, lnum = location(item)
  if path then
    file_open.open(path, split_cmd, lnum)
  end
end

source.preview_file = location

return source
