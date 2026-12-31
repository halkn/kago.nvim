# input

`<Space>i` で `default = 'foo'` の入力欄を開く。`on_confirm` に渡った値は `messages` に出る。

## 確定

```sh
mise x -- nvim --clean -l .claude/skills/verify-kago/drive.lua \
  'keys=<Space>i' 'wait=Name' 'mode=i' show \
  'keys=bar<CR>' 'gone=╭' 'mode=n' show \
  'until=vim.fn.execute("messages"):find("on_confirm: \"foobar\"", 1, true)'
```

- 閉じた後は normal モードで、`messages` に `on_confirm: "foobar"` が 1 回だけ出る

## 取り消した後のモード

```sh
mise x -- nvim --clean -l .claude/skills/verify-kago/drive.lua \
  'lua=vim.cmd.edit("alpha.txt") vim.api.nvim_win_set_cursor(0, { 1, 5 })' \
  'keys=<Space>i' 'wait=Name' 'keys=<Esc>' 'gone=╭' show \
  'keys=x' show 'until=vim.api.nvim_get_current_line() == "abcdeghij"'
```

- 続けて打った `x` が normal モードのコマンドとして働き、カーソルの下の `f` が消える。`x` が本文に入れば、
  insert モードのまま残っている
