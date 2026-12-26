local file_open = require('kago.picker._internal.open')
---@class kago.picker.GrepSource: kago.picker.Source
local source = {
  name = 'grep',
  use_preview = true,
  debounce_query = true,
}

function source.load(_, _, callback)
  vim.schedule(function()
    callback({})
  end)
  return nil
end

function source.on_query_change(query, ctx)
  ctx.cancel_job()

  if query == '' then
    ctx.show({})
    return
  end

  local cmd = { 'rg', '--vimgrep', '--smart-case', '--hidden' }
  for _, glob in ipairs(ctx.config.exclude_globs) do
    vim.list_extend(cmd, { '--glob', glob })
  end
  vim.list_extend(cmd, { '--', query })

  local job
  job = vim.system(cmd, { text = true }, function(result)
    local items = {}
    if result.stdout then
      for line in result.stdout:gmatch('[^\n]+') do
        table.insert(items, { text = line })
      end
    end
    vim.schedule(function()
      if ctx.is_current_job(job) then
        ctx.show(items)
      end
    end)
  end)
  ctx.set_job(job)
end

---@param item kago.picker.Item
---@return string?, integer?
local function location(item)
  local path, lnum = item.text:match('^([^:]+):(%d+):')
  local line = tonumber(lnum)
  return path, line and math.floor(line)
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
