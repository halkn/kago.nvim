local file_open = require('kago.picker._internal.open')
local icons = require('kago.picker.icons')

---@class kago.picker.FilesSource: kago.picker.Source
local source = {
  name = 'files',
  use_preview = true,
  footer = '<C-i>: toggle ignore | <C-t>: tree',
  keymaps = {
    ['<C-i>'] = function(ctx)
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
  for _, glob in ipairs(config.exclude_globs) do
    vim.list_extend(cmd, { '--glob', glob })
  end
  if opts.no_ignore then
    table.insert(cmd, '--no-ignore')
  end
  return vim.system(cmd, { text = true }, function(result)
    local stdout = result.code == 0 and result.stdout or ''
    vim.schedule(function()
      local items = {}
      for line in stdout:gmatch('[^\n]+') do
        local icon = icons.get_icon(line)
        local display = icon and (icon .. ' ' .. line) or line
        table.insert(items, { text = line, display = display })
      end
      callback(items)
    end)
  end)
end

function source.on_accept(item)
  file_open.open(item.text)
end

function source.on_accept_split(item, split_cmd)
  file_open.open(item.text, split_cmd)
end

return source
