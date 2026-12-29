-- Rendered statusline text, its highlight groups and the events that redraw it.
local eq = require('mini.test').expect.equality
local statusline = require('kago.statusline')

local option = "%!v:lua.require'kago.statusline'.render()"

---@return string
local function rendered()
  return vim.api.nvim_eval_statusline(statusline.render(), { maxwidth = 200 }).str
end

---@return string
local function drawn()
  local row = vim.o.lines - vim.o.cmdheight
  local cells = {}
  for col = 1, vim.o.columns do
    cells[col] = vim.fn.screenstring(row, col)
  end
  return table.concat(cells)
end

---@param text string
local function assert_shows(text)
  local line = rendered()
  assert(line:find(text, 1, true), ('want %q in %q'):format(text, line))
end

---@param name string
---@return integer?
local function foreground(name)
  return vim.api.nvim_get_hl(0, { name = name, link = false }).fg
end

describe('statusline', function()
  local original = { statusline = vim.o.statusline, columns = vim.o.columns }

  before_each(function()
    vim.cmd('enew!')
    vim.bo.buftype = 'nofile'
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'alpha' })
    vim.o.columns = 120
    statusline.setup()
  end)

  after_each(function()
    vim.o.statusline = original.statusline
    vim.o.columns = original.columns
    vim.diagnostic.reset()
    vim.cmd('silent! %bwipeout!')
  end)

  -- Runs first: only the first use of vim.ui.progress_status() in a session registers its tracker.
  it('draws a running progress message and clears it when done', function()
    vim.o.laststatus = 2
    vim.o.statusline = option
    vim.cmd('redraw!')
    local function report(status, percent, id)
      return vim.api.nvim_echo({ { 'work' } }, false, {
        id = id,
        kind = 'progress',
        source = 'test',
        status = status,
        percent = percent,
      })
    end
    local id = report('running', 40)
    local running = drawn()
    report('success', 100, id)
    local done = drawn()
    assert(running:find('40%%%(1%)'), 'progress not drawn: ' .. running)
    assert(not done:find('%%%(%d'), 'finished progress still drawn: ' .. done)
  end)

  it('keeps the right side on a bare buffer', function()
    vim.bo.filetype = ''
    vim.bo.fileencoding = ''
    local want = ('noft | %s | %s | 100%% | 1:1 '):format(vim.o.encoding, vim.bo.fileformat)
    local text = rendered()
    assert(vim.endswith(text, want), ('want the right side %q, got %q'):format(want, text))
  end)

  it('shows a percent sign in a file name literally', function()
    vim.bo.buftype = ''
    vim.api.nvim_buf_set_name(0, '100%l.txt')
    assert_shows('100%l.txt')
  end)

  it('names a terminal by its command', function()
    vim.api.nvim_open_term(0, {})
    vim.api.nvim_buf_set_name(0, 'term://~/repo//123:rg foo src/lib')
    assert_shows('[terminal] rg foo src/lib ')
  end)

  it('truncates a wide file name to the display width', function()
    vim.bo.buftype = ''
    vim.api.nvim_buf_set_name(0, ('あ'):rep(15) .. '.md')
    vim.o.columns = 70
    vim.o.laststatus = 3
    local text = rendered()
    vim.o.laststatus = 2
    local name = assert(text:match('…%S+'), text)
    assert(vim.fn.strdisplaywidth(name) <= 20, name)
    assert(vim.endswith(name, 'あ.md'), name)
  end)

  it('counts diagnostics and keeps only the severest when narrow', function()
    vim.diagnostic.set(vim.api.nvim_create_namespace('kago_test'), 0, {
      { lnum = 0, col = 0, message = 'e', severity = vim.diagnostic.severity.ERROR },
      { lnum = 0, col = 0, message = 'w', severity = vim.diagnostic.severity.WARN },
    })
    assert_shows('E 1  W 1')
    vim.o.columns = 70
    vim.o.laststatus = 3
    local text = rendered()
    vim.o.laststatus = 2
    assert(text:find('E 1', 1, true) and not text:find('W 1', 1, true), text)
  end)

  it('follows the colorscheme and keeps a highlight the user sets', function()
    local function colorscheme(fg)
      vim.cmd('highlight clear')
      vim.api.nvim_set_hl(0, 'DiagnosticError', { fg = fg })
      vim.api.nvim_exec_autocmds('ColorScheme', {})
    end
    colorscheme(100)
    eq(100, foreground('KagoStatuslineDiagError'))
    colorscheme(200)
    eq(200, foreground('KagoStatuslineDiagError'))

    vim.api.nvim_set_hl(0, 'KagoStatuslineDiagError', { fg = 1 })
    statusline.setup()
    eq(1, foreground('KagoStatuslineDiagError'))
    vim.cmd('highlight clear')
  end)

  it('survives a modeline that sets the file encoding', function()
    local path = vim.fn.tempname()
    vim.fn.writefile({ 'alpha', '# vim: set fileencoding=utf-8 fileformat=unix :' }, path)
    vim.o.laststatus = 2
    vim.o.statusline = option
    vim.cmd('silent! messages clear')
    vim.cmd.edit(path)
    vim.wait(20)
    vim.cmd('redraw!')
    vim.fn.delete(path)
    eq(option, vim.o.statusline)
    eq('', vim.fn.execute('messages'):match('E%d+:[^\n]*') or '')
  end)

  it('shows each LSP progress until it ends or the client stops', function()
    ---@type vim.lsp.rpc.Dispatchers
    local dispatchers
    local closing = false
    local client_id = assert(vim.lsp.start({
      name = 'fake',
      cmd = function(d)
        dispatchers = d
        ---@type any only the functions that the client calls
        local server = {
          request = function(method, _, callback)
            local result = method == 'initialize' and { capabilities = {} } or nil
            vim.schedule(function()
              callback(nil, result)
            end)
            return true, 1
          end,
          notify = function()
            return true
          end,
          is_closing = function()
            return closing
          end,
          terminate = function()
            closing = true
            d.on_exit(0, 0)
          end,
        }
        return server
      end,
    }))
    assert(vim.wait(1000, function()
      return rendered():find('[fake]', 1, true) ~= nil
    end))
    vim.o.laststatus = 2
    vim.o.statusline = option

    local function report(token, value)
      dispatchers.notification('$/progress', { token = token, value = value })
      -- Neovim hands notifications to their handler on the event loop.
      vim.wait(50)
    end

    -- A listener of the user must still receive the messages.
    local received = ''
    local listener = vim.api.nvim_create_autocmd('LspProgress', {
      callback = function()
        received = vim.lsp.status()
      end,
    })
    report('a', { kind = 'begin', title = 'Indexing', percentage = 10 })
    vim.api.nvim_del_autocmd(listener)
    assert(received:find('Indexing', 1, true), 'setup() consumed vim.lsp.status()')
    assert(drawn():find('10%: Indexing', 1, true), 'not redrawn: ' .. drawn())
    assert_shows('10%: Indexing')

    report('b', { kind = 'begin', title = 'Lint' })
    report('a', { kind = 'report', message = '3/9', percentage = 30 })
    assert_shows('30%: Indexing: 3/9, Lint')
    report('b', { kind = 'end' })
    assert_shows('30%: Indexing: 3/9 ')

    local first = vim.api.nvim_get_current_buf()
    local second = vim.api.nvim_create_buf(false, true)
    vim.lsp.buf_attach_client(second, client_id)
    vim.api.nvim_buf_delete(second, { force = true })
    vim.wait(50)
    vim.api.nvim_set_current_buf(first)
    assert_shows('Indexing')

    assert(vim.lsp.get_client_by_id(client_id)):stop(true)
    vim.wait(50)
    assert(not drawn():find('Indexing', 1, true), 'progress still drawn: ' .. drawn())
    assert(not drawn():find('[fake]', 1, true), 'stopped client still drawn: ' .. drawn())
  end)
end)
