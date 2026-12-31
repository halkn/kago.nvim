local file_open = require('kago.picker._internal.open')
local icons = require('kago.picker.icons')
local rg = require('kago.picker._internal.rg')

---@class kago.picker.FilesSource: kago.picker.Source
local source = {
  name = 'files',
  use_preview = true,
  footer = '<C-g>: toggle ignore | <C-t>: tree',
  keymaps = {
    ['<C-g>'] = function(ctx)
      ctx.set_opt('no_ignore', not ctx.get_opt('no_ignore'))
      ctx.reload()
    end,
    ['<C-t>'] = function(ctx)
      ctx.switch_source('tree')
    end,
  },
}

function source.title(opts)
  return opts.no_ignore and 'files [no-ignore]' or 'files'
end

function source.load(config, opts, callback)
  local cmd = { 'rg', '--files', '--hidden' }
  rg.add_globs(cmd, config.exclude_globs)
  if opts.no_ignore then
    table.insert(cmd, '--no-ignore')
  end
  return rg.run(cmd, function(items, err)
    for _, item in ipairs(items) do
      local icon = icons.get_icon(item.text)
      item.display = icon and (icon .. ' ' .. item.text) or item.text
    end
    callback(items, err)
  end)
end

function source.to_quickfix(item)
  return { filename = item.text, valid = 1 }
end

function source.on_accept(item)
  file_open.open(item.text)
end

function source.on_accept_split(item, split_cmd)
  file_open.open(item.text, split_cmd)
end

return source
