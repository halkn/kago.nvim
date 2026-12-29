local M = {}

local narrow_width = 80
local narrow_filename_width = 20
local section_separator = ' | '
local diagnostic_separator = '  '

local mode_style_names = {
  n = 'KagoStatuslineModeNormal',
  i = 'KagoStatuslineModeInsert',
  v = 'KagoStatuslineModeVisual',
  V = 'KagoStatuslineModeVisual',
  ['\22'] = 'KagoStatuslineModeVisual',
  c = 'KagoStatuslineModeCommand',
  r = 'KagoStatuslineModeReplace',
  R = 'KagoStatuslineModeReplace',
  t = 'KagoStatuslineModeTerminal',
}

local mode_names = {
  n = 'NORMAL',
  no = 'N-PENDING',
  nov = 'N-PENDING',
  noV = 'N-PENDING',
  ['no\22'] = 'N-PENDING',
  v = 'VISUAL',
  V = 'V-LINE',
  ['\22'] = 'V-BLOCK',
  s = 'SELECT',
  S = 'S-LINE',
  ['\19'] = 'S-BLOCK',
  i = 'INSERT',
  R = 'REPLACE',
  Rv = 'V-REPLACE',
  Rvc = 'V-REPLACE',
  Rvx = 'V-REPLACE',
  c = 'COMMAND',
  cv = 'EX',
  ce = 'EX',
  r = 'PROMPT',
  rm = 'MOAR',
  ['r?'] = 'CONFIRM',
  ['!'] = 'SHELL',
  t = 'TERMINAL',
}

local severity = vim.diagnostic.severity
local diagnostic_levels_severest_first = {
  { severity = severity.ERROR, hl = 'KagoStatuslineDiagError', fallback = 'E' },
  { severity = severity.WARN, hl = 'KagoStatuslineDiagWarn', fallback = 'W' },
  { severity = severity.INFO, hl = 'KagoStatuslineDiagInfo', fallback = 'I' },
  { severity = severity.HINT, hl = 'KagoStatuslineDiagHint', fallback = 'H' },
}

---@class kago.statusline.LspProgress
---@field client_id integer
---@field token integer|string
---@field title string
---@field message string
---@field percentage integer?

-- Work that is still running, in the order it began.
---@type kago.statusline.LspProgress[]
local lsp_progress = {}

-- The result of a `%!` statusline is parsed again, so literal `%` coming from a
-- buffer name has to be escaped.
local function escape(text)
  return (text:gsub('%%', '%%%%'))
end

local function hl_unescaped(group, item)
  return ('%%#%s#%s%%*'):format(group, item)
end

local function hl(group, text)
  if text == '' then
    return ''
  end
  return hl_unescaped(group, escape(text))
end

local function join(parts, separator)
  return table.concat(
    vim.tbl_filter(function(x)
      return x ~= ''
    end, parts),
    separator
  )
end

local function section(parts)
  return join(parts, hl('KagoStatuslineMuted', section_separator))
end

-- `default` keeps a group that the user has already set.
---@param group string
---@param source string
local function set_bold_from(group, source)
  -- An undefined group comes back as an empty table.
  local base = vim.api.nvim_get_hl(0, { name = source, link = false })
  local spec = vim.tbl_extend('force', base, { bold = true, default = true })
  vim.api.nvim_set_hl(0, group, spec)
end

local function setup_highlights()
  vim.api.nvim_set_hl(0, 'KagoStatuslineSection', { link = 'StatusLine', default = true })
  vim.api.nvim_set_hl(0, 'KagoStatuslineMuted', { link = 'StatusLineNC', default = true })
  vim.api.nvim_set_hl(0, 'KagoStatuslineModeOther', { link = 'Title', default = true })
  set_bold_from('KagoStatuslineModeNormal', 'DiagnosticOk')
  set_bold_from('KagoStatuslineModeInsert', 'DiagnosticInfo')
  set_bold_from('KagoStatuslineModeVisual', 'DiagnosticHint')
  set_bold_from('KagoStatuslineModeCommand', 'DiagnosticWarn')
  set_bold_from('KagoStatuslineModeReplace', 'DiagnosticError')
  set_bold_from('KagoStatuslineModeTerminal', 'Special')
  set_bold_from('KagoStatuslineDiagError', 'DiagnosticError')
  set_bold_from('KagoStatuslineDiagWarn', 'DiagnosticWarn')
  set_bold_from('KagoStatuslineDiagInfo', 'DiagnosticInfo')
  set_bold_from('KagoStatuslineDiagHint', 'DiagnosticHint')
end

local function width(text)
  return vim.fn.strdisplaywidth(text)
end

local function truncate_tail(text, max_width)
  if width(text) <= max_width then
    return text
  end

  -- Every character is at least one cell wide, so longer text never fits.
  local rest = vim.fn.strcharpart(text, math.max(0, vim.fn.strchars(text) - max_width))
  while rest ~= '' and width('…' .. rest) > max_width do
    rest = vim.fn.strcharpart(rest, 1)
  end
  return '…' .. rest
end

---@return table<integer, string> icons
---@return integer width of the widest icon
local function diagnostic_icons()
  local config = vim.diagnostic.config()
  local signs = type(config) == 'table' and config.signs or nil
  local text = type(signs) == 'table' and signs.text or nil

  local icons, max_width = {}, 1
  for _, level in ipairs(diagnostic_levels_severest_first) do
    local icon = type(text) == 'table' and text[level.severity] or nil
    icon = type(icon) == 'string' and vim.trim(icon) or ''
    if icon == '' then
      icon = level.fallback
    end
    icons[level.severity] = icon
    max_width = math.max(max_width, width(icon))
  end
  return icons, max_width
end

local function diagnostics_summary(bufnr, compact)
  -- Keyed by severity; a severity with no diagnostics has no entry.
  local counts = vim.diagnostic.count(bufnr)
  local icons, icon_width = diagnostic_icons()
  local entries = {}
  for _, level in ipairs(diagnostic_levels_severest_first) do
    local count = counts[level.severity] or 0
    if count > 0 then
      local icon = icons[level.severity]
      local pad = string.rep(' ', icon_width - width(icon) + 1)
      table.insert(entries, hl(level.hl, ('%s%s%d'):format(icon, pad, count)))
      if compact then
        break
      end
    end
  end
  return join(entries, diagnostic_separator)
end

local function buffer_name(bufnr)
  local bt = vim.bo[bufnr].buftype
  local raw_name = vim.api.nvim_buf_get_name(bufnr)

  if bt == '' then
    local filename = vim.fn.fnamemodify(raw_name, ':t')
    return filename ~= '' and filename or '[No Name]'
  end

  if raw_name == '' then
    return ('[%s]'):format(bt)
  end

  local short = vim.fn.fnamemodify(raw_name, ':t')
  if bt == 'terminal' then
    short = raw_name:match('^term://.-//%d+:(.+)$') or short
  end
  if short == '' then
    short = raw_name
  end

  return ('[%s] %s'):format(bt, truncate_tail(short, 28))
end

local function buffer_flags(bufnr)
  local flags = {}
  if vim.bo[bufnr].modified then
    table.insert(flags, '[+]')
  end
  if vim.bo[bufnr].readonly then
    table.insert(flags, '[RO]')
  end
  return table.concat(flags, '')
end

local function file_label(filename, flags, compact)
  if compact then
    filename = truncate_tail(filename, narrow_filename_width)
  end
  if flags == '' then
    return filename
  end
  return ('%s %s'):format(filename, flags)
end

local function redraw_statusline()
  vim.cmd.redrawstatus({ bang = true })
end

-- vim.lsp.status() consumes the messages it returns, which would hide them from other callers and
-- from the next redraw, so the events are tracked here.
---@param ev vim.api.keyset.create_autocmd.callback_args
local function update_lsp_progress(ev)
  local client_id, params = ev.data.client_id, ev.data.params
  local value = params.value
  if type(value) ~= 'table' or not value.kind then
    return
  end

  local index = #lsp_progress + 1
  for i, item in ipairs(lsp_progress) do
    if item.client_id == client_id and item.token == params.token then
      index = i
      break
    end
  end
  if value.kind == 'end' then
    table.remove(lsp_progress, index)
  else
    -- A report leaves out what has not changed.
    local previous = lsp_progress[index] or {}
    lsp_progress[index] = {
      client_id = client_id,
      token = params.token,
      title = value.title or previous.title or '',
      message = value.message or previous.message or '',
      percentage = value.percentage or previous.percentage,
    }
  end
  redraw_statusline()
end

---@param client_id integer
local function forget_detached_client(client_id)
  local client = vim.lsp.get_client_by_id(client_id)
  if not client or next(client.attached_buffers) == nil then
    lsp_progress = vim.tbl_filter(function(item)
      return item.client_id ~= client_id
    end, lsp_progress)
  end
end

---@return string
local function lsp_progress_text()
  local messages = {}
  ---@type integer?
  local percentage
  for _, item in ipairs(lsp_progress) do
    messages[#messages + 1] = join({ item.title, item.message }, ': ')
    if item.percentage then
      percentage = math.max(percentage or 0, item.percentage)
    end
  end
  local text = join(messages, ', ')
  return percentage and ('%d%%: %s'):format(percentage, text) or text
end

local function progress_summary()
  local parts = { vim.trim(vim.ui.progress_status()), lsp_progress_text() }
  return hl('KagoStatuslineSection', join(parts, ' '))
end

local function lsp_clients_summary(bufnr)
  local names = vim.tbl_map(function(client)
    return client.name
  end, vim.lsp.get_clients({ bufnr = bufnr }))
  table.sort(names)
  return table.concat(vim.list.unique(names), ',')
end

local function filetype_summary(bufnr, lsp_clients)
  ---@type string
  local filetype = vim.bo[bufnr].filetype
  if filetype == '' then
    filetype = 'noft'
  end
  if lsp_clients == '' then
    return filetype
  end
  return ('%s[%s]'):format(filetype, lsp_clients)
end

local function file_encoding(bufnr)
  local encoding = vim.bo[bufnr].fileencoding
  if encoding ~= '' then
    return encoding
  end
  return vim.o.encoding
end

-- laststatus=3 draws a single statusline spanning the whole editor, so the
-- window width would under-report the space available in a split.
local function statusline_width(winid)
  if vim.o.laststatus == 3 then
    return vim.o.columns
  end

  return vim.api.nvim_win_get_width(winid)
end

local function mode_label(raw_mode, mode_initial)
  local label = mode_names[raw_mode] or mode_names[mode_initial] or raw_mode
  return hl(mode_style_names[mode_initial] or 'KagoStatuslineModeOther', label)
end

function M.render()
  local winid = vim.g.statusline_winid or vim.api.nvim_get_current_win()
  local bufnr = vim.api.nvim_win_get_buf(winid)
  local raw_mode = vim.fn.mode(1)
  local mode_initial = raw_mode:sub(1, 1)
  local compact = statusline_width(winid) < narrow_width
  local lsp_clients = lsp_clients_summary(bufnr)

  local left = {
    mode_label(raw_mode, mode_initial),
    -- `%<` keeps the mode indicator when the line overflows: without it Vim
    -- truncates from the very start of the statusline.
    '%<'
      .. hl('KagoStatuslineSection', file_label(buffer_name(bufnr), buffer_flags(bufnr), compact)),
    diagnostics_summary(bufnr, compact),
  }

  local right = {
    progress_summary(),
    hl('KagoStatuslineSection', filetype_summary(bufnr, lsp_clients)),
    hl('KagoStatuslineMuted', file_encoding(bufnr)),
    hl('KagoStatuslineMuted', vim.bo[bufnr].fileformat),
    hl_unescaped('KagoStatuslineMuted', '%p%%'),
    hl_unescaped('KagoStatuslineSection', '%l:%c'),
  }

  return (' %s %%= %s '):format(section(left), section(right))
end

function M.setup()
  setup_highlights()
  -- The first call registers Neovim's progress tracker, which has to run before the redraw below.
  vim.ui.progress_status()

  local group = vim.api.nvim_create_augroup('kago_statusline', { clear = true })
  -- Neovim itself redraws the statusline for options, diagnostics, and window and buffer changes.
  vim.api.nvim_create_autocmd({ 'ModeChanged', 'LspAttach', 'Progress' }, {
    group = group,
    callback = redraw_statusline,
  })
  vim.api.nvim_create_autocmd('LspProgress', { group = group, callback = update_lsp_progress })
  vim.api.nvim_create_autocmd('LspDetach', {
    group = group,
    callback = function(ev)
      -- The client is still attached while LspDetach runs.
      vim.schedule(function()
        -- A client that stops may never send the end of its progress.
        forget_detached_client(ev.data.client_id)
        redraw_statusline()
      end)
    end,
  })

  vim.api.nvim_create_autocmd('ColorScheme', {
    group = group,
    callback = function()
      setup_highlights()
      redraw_statusline()
    end,
  })
end

return M
