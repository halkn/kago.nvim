# kago.nvim

Independent Neovim utility modules for browsing, editing and UI. Install the plugin once, then
enable only the modules and integrations you want.

## Quick start

Neovim 0.13 or newer is required. With `vim.pack`, add the plugin before requiring a module:

```lua
vim.pack.add({ { src = 'https://github.com/halkn/kago.nvim' } })

local explorer = require('kago.explorer')
explorer.setup()
vim.keymap.set('n', '<Leader>e', explorer.toggle)
```

This example opens and closes Explorer with `<Leader>e`. Installing the plugin alone does not
register mappings, commands or provider replacements.

## Dependencies

Other executables are needed only for the features that use them:

| Dependency | Feature |
| --- | --- |
| `git` | Explorer git status and `picker.git()` |
| `rg` (ripgrep) | `picker.files()` and `picker.grep()` |
| `fd` | Explorer path filter (`/`) |

Icon providers are optional. Explorer uses [`nvim-web-devicons`](https://github.com/nvim-tree/nvim-web-devicons)
for file icons when available and generic glyphs otherwise. Picker prefers
[`mini.icons`](https://github.com/nvim-mini/mini.icons), falls back to `nvim-web-devicons`, and
omits icons when neither is available.

## Integration model

This section describes the modules. [`kago.distro`](#distribution) is the one exception, and does
nothing until its `setup()` is called.

There is no top-level `require('kago').setup()`. Each module can be required and configured without
loading or setting up unrelated `kago.*` modules.

Modules do not replace `vim.ui.input`, `vim.ui.select` or `vim.notify`, do not set `'statusline'`,
and do not create user commands. Loading a module or calling `setup()` without `mappings` does not
add global mappings. Modules do not define global Lua variables.
Editing modules install only mappings supplied through `setup({ mappings = ... })`. Modules own the
buffer-local mappings and autocmds needed for their own UI.

## Modules

| Module | Purpose |
| --- | --- |
| [`kago.explorer`](#explorer) | Persistent filesystem sidebar with filtering, git status and preview |
| [`kago.picker`](#picker) | Floating fuzzy picker over files, buffers, grep, buffer lines, tree and git |
| [`kago.input`](#input) | `vim.ui.input` compatible floating prompt |
| [`kago.notify`](#notify) | `vim.notify` compatible floating notifications with history |
| [`kago.statusline`](#statusline) | Statusline with mode, file, diagnostics, LSP and progress |
| [`kago.terminal`](#terminal) | Floating terminal toggle |
| [`kago.yankring`](#yankring) | Yank ring with paste cycling |
| [`kago.surround`](#surround) | Add / delete / replace surrounding brackets and quotes |
| [`kago.pairs`](#pairs) | Auto-pairing for brackets and quotes |
| [`kago.replace`](#replace) | Operator that replaces a motion range with a register |

### Explorer

The [quick start](#quick-start) configures Explorer and its entrypoint mapping. Call
`explorer.open()` to open it at the current working directory, or pass a root explicitly:

```lua
require('kago.explorer').open({ root = vim.fn.getcwd() })
```

`explorer.close()` and `explorer.toggle()` control the sidebar. Navigation, filtering and preview
keys work only inside its buffer.

Keys for actions that Picker also has are the same as in its tree and prompt. In the sidebar, `<CR>`,
`<C-v>` and `<C-x>` open a file in the editing window, a vertical split or a horizontal split, `/`
and `i` edit the filter, and `<Esc>` and `q` close Explorer. While typing a filter, `<Esc>` returns
to the results and `<C-c>` closes Explorer. To clear the filter, empty the input and press `<Esc>`.

### Picker

```lua
local picker = require('kago.picker')

picker.setup({
  debounce_ms = 150,
  height_ratio = 0.8,
  width_ratio = 0.9,
  exclude_globs = { '!*.png', '!*.pdf' },
})
vim.keymap.set('n', '<Leader>f', picker.files)
```

Open other built-in sources with `picker.buffers()`, `picker.grep()`, `picker.buf_lines()` or
`picker.git()`. `picker.open('files')` accepts a source name, and `picker.close()` closes the
current picker.

`files` and `grep` include hidden files and skip `exclude_globs`. A custom list replaces the default
one, but `.git` is always skipped. `grep` ignores case unless the query contains an uppercase letter.

The list border shows the number of matches and the total, or only the number of results for `grep`.
`Loading...`, `No matches` and errors from `rg` or `git` appear in the list, or below the prompt when
there are items to show. Override the `KagoPickerStatus` and `KagoPickerError` highlight groups to
change their colors.

To use Picker for `vim.ui.select`, assign its standalone adapter explicitly:

```lua
vim.ui.select = picker.ui_select
```

### Input

No setup. `input` is a standalone `vim.ui.input` compatible function:

```lua
vim.ui.input = require('kago.input').input
```

### Notify

```lua
local notify = require('kago.notify')

notify.setup()
vim.notify = notify.notify

vim.api.nvim_create_user_command('NotifyHistory', notify.show_history, {
  desc = 'Show notification history',
})
```

### Statusline

```lua
require('kago.statusline').setup()
vim.o.statusline = "%!v:lua.require'kago.statusline'.render()"
```

`setup()` takes no options. It defines the highlight groups and redraws the statusline when what it
shows changes. Diagnostic icons come from `signs.text` in `vim.diagnostic.config()`. Override the
`KagoStatusline*` highlight groups to change the colors.

### Terminal

```lua
local terminal = require('kago.terminal')

terminal.setup()
vim.keymap.set({ 'n', 't' }, '<C-t>', terminal.toggle)
```

### Yankring

```lua
require('kago.yankring').setup({
  max_size = 30,
  mappings = {
    paste_after = 'p',
    paste_before = 'P',
    paste_after_end = 'gp',
    paste_before_end = 'gP',
    cycle_prev = '<C-p>',
    cycle_next = '<C-n>',
    show = '<Leader>y',
  },
})
```

Yankring does not highlight the pasted text. To highlight yanked and pasted text, including pastes
from Yankring, use the `TextYankPost` and `TextPutPost` events:

```lua
vim.api.nvim_create_autocmd({ 'TextYankPost', 'TextPutPost' }, {
  callback = function()
    vim.hl.hl_op({ timeout = 200 })
  end,
})
```

### Surround

```lua
require('kago.surround').setup({
  mappings = { add = 'sa', delete = 'sd', replace = 'sr' },
})
```

### Pairs

```lua
require('kago.pairs').setup({
  mappings = {
    pairs = { ['('] = ')', ['['] = ']', ['{'] = '}' },
    quotes = { '"', "'", '`' },
    backspace = { '<BS>', '<C-h>' },
    cr = '<CR>',
  },
})
```

### Replace

```lua
require('kago.replace').setup({ mappings = { replace = 'R' } })
```

## Distribution

`require('kago.distro').setup()` turns Neovim into the author's own setup. Unlike the modules, it
sets options, global mappings, commands and autocmds, replaces `vim.ui.input`, `vim.ui.select` and
`vim.notify`, loads its own filetype plugins, enables LSP servers, and installs other plugins.
Nothing happens until it is called:

```lua
vim.g.mapleader = ' '
vim.g.maplocalleader = ','
require('kago.distro').setup()
```

Set both leaders first: its mappings use them but it does not choose the keys. To override a setting,
set it after `setup()`, or for one filetype in your own `after/ftplugin/`. If a part fails, `setup()`
reports it and goes on with the others. It takes no options, supports only the current stable Neovim,
and changes without notice; use the modules above if you want something stable.

Call it from `init.lua`, not later, so that the explorer can take the place of netrw. The
[other plugins](lua/kago/distro/_internal/pack.lua) are installed with `vim.pack`, which needs `git`
and asks first; the lockfile in your config pins their versions. nvim-treesitter then builds the
[parsers](lua/kago/distro/_internal/plugins/treesitter.lua) that are missing, which needs the
`tree-sitter` CLI, a C compiler, `curl` and `tar`.

It enables the LSP servers in [`distro/lsp/`](distro/lsp) but does not install them. A missing server
is skipped; for Python, Neovim reports it. Buffers are formatted on save where a server supports it,
except Go: formatting is turned off in gopls.

In a project with `uv.lock` or `.venv`, pyright and ruff run through `uv run`, which can execute code
from that project as soon as you open a Python file. Open only projects you trust.

Change or disable a server after `setup()`, or put the changes in your own `after/lsp/<name>.lua`; a
file in `lsp/` loses to the distribution's. The distribution's in turn loses to one from a plugin such
as nvim-lspconfig:

```lua
vim.lsp.config('gopls', { settings = { gopls = { staticcheck = true } } })
vim.lsp.enable('ryl', false)
```

## Contributing

Run `mise run check` before submitting changes. See [Contributing](CONTRIBUTING.md) for local setup,
test conventions and CI behavior.

## License

MIT
