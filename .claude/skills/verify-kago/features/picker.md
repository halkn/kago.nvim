# picker

`<Space>f` files、`<Space>b` buffers、`<Space>G` grep、`<Space>g` git、`<Space>l` buf_lines。
`vim.ui.select` も picker で開く。

## 絞り込み、移動、確定

```sh
mise x -- nvim --clean -l .claude/skills/verify-kago/drive.lua \
  'keys=<Space>f' 'wait=alpha.txt' show \
  'keys=lua' 'gone=alpha.txt' 'wait=2/7' show \
  'keys=<C-n>' 'wait=return "gamma"' show \
  'keys=<CR>' 'gone=╭' 'mode=n' show \
  'until=vim.fn.expand("%:t") == "gamma.lua"'
```

- 絞り込むと、一覧が `src/beta.lua` と `src/gamma.lua` だけになり、枠の件数が `2/7` になる
- `<C-n>` で `picker_list` の行が `cursor=2,0` へ動き、プレビューが `return "gamma"` に変わる
- 確定すると picker の枠が消え、`gamma.lua` が normal モードで開く

## 閉じたときのカーソル

```sh
mise x -- nvim --clean -l .claude/skills/verify-kago/drive.lua \
  'lua=vim.cmd.edit("alpha.txt") vim.api.nvim_win_set_cursor(0, { 1, 5 })' show \
  'keys=<Space>b' 'wait=buffers' 'keys=<Esc>' 'gone=╭' 'mode=n' show \
  'until=vim.api.nvim_win_get_cursor(0)[2] == 5'
```

- 元のウィンドウのカーソルが、開く前と同じ `cursor=1,5` にある

## grep

```sh
mise x -- nvim --clean -l .claude/skills/verify-kago/drive.lua \
  'keys=<Space>G' 'wait=grep' 'keys=gamma' 'wait=gamma.lua' show
```

- 一致した行がファイル名と一緒に出る。検索は入力の少し後に走るので、`show` の前に結果を `wait=` で待つ

## 注意

- 選ばれている行は色でしか示されない。`screen` でなく `windows` の `picker_list` の `cursor` と `line` で見る
- files の並びは `rg` が返した順で、実行ごとに変わる。何番目かではなく、絞り込んでから選ぶ
