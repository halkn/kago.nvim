# statusline

起動したときから出ている。

## モードと変更の印

```sh
mise x -- nvim --clean -l .claude/skills/verify-kago/drive.lua \
  'lua=vim.cmd.edit("alpha.txt")' 'wait=NORMAL | alpha.txt' show \
  'keys=ix' 'wait=INSERT | alpha.txt [+]' show \
  'keys=<Esc>v' 'wait=VISUAL' show
```

## 狭い画面

```sh
mise x -- nvim --clean -l .claude/skills/verify-kago/drive.lua \
  --size=50x12 'lua=vim.cmd.edit("alpha.txt") vim.diagnostic.set(vim.api.nvim_create_namespace("x"), 0, { { lnum = 0, col = 0, message = "bad" } })' \
  'wait=E 1' show
```

- 幅が足りないとファイル名の側が `<` で切れ、左端のモードと診断の `E 1` は残る
