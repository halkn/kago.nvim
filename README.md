# kago.nvim

Independent Neovim utility modules for browsing, editing and UI, and a complete setup built on them.
Install the plugin once, then enable only the modules you want, or [the whole setup](#distribution).

The reference is in the help: [`:help kago.txt`](doc/kago.txt) for the modules and
[`:help kago-distro.txt`](doc/kago-distro.txt) for the setup.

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

## Modules

| Module | Purpose | Help |
| --- | --- | --- |
| `kago.explorer` | Persistent filesystem sidebar with filtering, git status and preview | `:help kago-explorer` |
| `kago.picker` | Floating fuzzy picker over files, buffers, grep, buffer lines, tree and git | `:help kago-picker` |
| `kago.input` | `vim.ui.input` compatible floating prompt | `:help kago-input` |
| `kago.notify` | `vim.notify` compatible floating notifications with history | `:help kago-notify` |
| `kago.statusline` | Statusline with mode, file, diagnostics, LSP and progress | `:help kago-statusline` |
| `kago.terminal` | Floating terminal toggle | `:help kago-terminal` |
| `kago.yankring` | Yank ring with paste cycling | `:help kago-yankring` |
| `kago.surround` | Add / delete / replace surrounding brackets and quotes | `:help kago-surround` |
| `kago.pairs` | Auto-pairing for brackets and quotes | `:help kago-pairs` |
| `kago.replace` | Operator that replaces a motion range with a register | `:help kago-replace` |

Some features need `git`, `rg` or `fd`; see `:help kago-requirements`. Icons from
[`mini.icons`](https://github.com/nvim-mini/mini.icons) or
[`nvim-web-devicons`](https://github.com/nvim-tree/nvim-web-devicons) are optional.

## Integration model

There is no top-level `require('kago').setup()`. Each module can be required and configured without
loading or setting up the others. A module does not replace `vim.ui.input`, `vim.ui.select` or
`vim.notify`, does not set `'statusline'`, creates no user commands or global variables, and adds
global mappings only for the keys you pass in `mappings`.

`:help kago-contract` says what you can rely on when you update. [`kago.distro`](#distribution) is the
one exception to this section, and does nothing until its `setup()` is called.

## Distribution

`kago.distro` turns Neovim into the author's own setup: options, mappings, completion, LSP, other
plugins and every module above, wired together. Call it from `init.lua` and put your changes after it:

```lua
vim.g.mapleader = ' '
vim.g.maplocalleader = ','
vim.pack.add({ { src = 'https://github.com/halkn/kago.nvim' } })
require('kago.distro').setup()
-- Your changes go here.
```

It supports only the current stable Neovim, and installs other plugins with `vim.pack`, which asks
first. The LSP servers and the tools to build parsers are up to you; see `:help kago-distro-setup`.

In a project with `uv.lock` or `.venv`, pyright and ruff run through `uv run`, which can execute code
from that project as soon as you open a Python file. If rumdl, ryl or shuck is in the `.venv` or
`node_modules` of a project, that version runs too, when you open a Markdown, YAML or shell file. Open
only projects you trust.

The defaults follow the author's taste and may change in any commit. The ways to override them are
kept stable:

| To | Read |
| --- | --- |
| Know what is promised and what may change | `:help kago-distro-contract` |
| Change options, mappings, LSP servers, colors and plugins | `:help kago-distro-customize` |
| Look up the current mappings, servers and plugins | `:help kago-distro-defaults` |
| Let an AI agent change your config | `:help kago-distro-agents` |

## Contributing

Run `mise run check` before submitting changes. See [Contributing](CONTRIBUTING.md) for local setup,
test conventions and CI behavior.

## License

MIT
