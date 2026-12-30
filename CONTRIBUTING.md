# Contributing

[`doc/kago.txt`](doc/kago.txt) and [`doc/kago-distro.txt`](doc/kago-distro.txt) describe the
behavior users can rely on. [Repository guidance](AGENTS.md) contains the design and verification rules for changes.

## Local checks

Put Neovim on `PATH`. [mise](https://mise.jdx.dev) installs the other tools and mini.test at the
versions in `mise.toml`, and runs the checks. Review `mise.toml` before trusting it.

```sh
mise trust
mise install
mise run check                        # formatting, static analysis and all tests
mise run test tests/editing_spec.lua  # one spec
mise run test-distro                  # tests of kago.distro
mise run fmt                          # apply Lua formatting
```

`fmt-check`, `lint` and `test` are separate tasks too.

`mise.lock` records the download URL and checksum of each tool for Linux x64 and Apple silicon. CI
installs with `--locked`, so after changing a version in `mise.toml`, update the lockfile and commit
both:

```sh
mise lock --platform linux-x64,macos-arm64
```

## Tests

Tests use [mini.test](https://github.com/nvim-mini/mini.test) with its Busted-style emulation inside
headless Neovim. `tests/run.lua` runs each spec in a separate process with `tests/minimal_init.lua`,
without the user's configuration or installed plugins, ShaDa or swap files. New
`tests/**/*_spec.lua` files are discovered automatically.

Use `describe` and `it` to name behaviors, and `before_each` / `after_each` for fixtures and cleanup.
Keep cases independent, create temporary files in fixtures, and release windows, buffers and
process stubs after use. A lifecycle scenario can stay in one case when its steps share state.

Give every case and nested `describe` in a block a unique name, and use at most one `before_each`
and one `after_each` per block. mini.test would silently keep only the last of any duplicates, so
`tests/run_file.lua` rejects them when it loads a spec.

For value comparisons, use `local eq = require('mini.test').expect.equality` and
`eq(expected, actual)`. A custom failure message goes in a table:
`eq(expected, actual, { fail_reason = 'message' })`. `tests/types/` declares the APIs of mini.test and
of the plugins of `kago.distro` for static analysis, so the lint task does not read them.

`tests/boundaries_spec.lua` covers global integration ownership, and
`tests/independence_spec.lua` checks that requiring a module does not load unrelated modules.

`tests/help_spec.lua` runs the examples in `doc/` and compares the options, mappings, servers, plugins
and parsers listed in `doc/kago-distro.txt` with those that `setup()` sets. Update the help together
with the code.

`tests/distro_spec.lua` checks that installing the plugin does not start `kago.distro`. The
distribution itself is tested in `distro/tests/`, in one Neovim that has called its `setup()`, and
not by `mise run check`. The first run downloads the latest version of its plugins into
`.test-distro/`; delete that directory to update them. Build keys from `vim.g.mapleader` there instead of spelling out a leader,
because users run the same tests against their own config. `:runtime` ignores a missing file, so
check for it first:

```sh
nvim --headless -i NONE \
  -c 'lua if #vim.api.nvim_get_runtime_file("distro/tests/run.lua", false) == 0 then vim.cmd("1cquit") end' \
  -c 'runtime distro/tests/run.lua'
```

## CI and terminal tests

CI runs `mise run check` with stable Neovim and `mise run test` with the minimum supported version,
Neovim 0.13.0. `mise run test-distro` runs with stable Neovim only, in its own
workflow. That one is not a required check, and also runs every week to notice upstream changes.

The terminal spec requires a PTY. `tests/pty_probe.lua` detects whether the local environment can
spawn one; when it cannot, its cases are skipped. CI sets `KAGO_TEST_REQUIRE_PTY=1` so a
refused spawn fails the run. Other terminal errors also fail locally.
