# explorer

`<Space>e` で開閉する。

## 絞り込んで開く

```sh
mise x -- nvim --clean -l .claude/skills/verify-kago/drive.lua \
  'keys=<Space>e' 'wait=alpha.txt' 'until=vim.bo.filetype == "kago-explorer"' show \
  'keys=/' 'mode=i' 'keys=gamma' 'gone=alpha.txt' 'wait=gamma.lua' show \
  'keys=<CR>' 'wait=return "gamma"' 'mode=n' show \
  'until=vim.fn.expand("%:t") == "gamma.lua"'
```

- 絞り込むと、一致しないファイルが消える
- 確定すると、サイドバーを残したまま編集ウィンドウに `gamma.lua` が開き、カーソルもそこへ移る

## 隠しファイルの切り替え

```sh
mise x -- nvim --clean -l .claude/skills/verify-kago/drive.lua \
  'keys=<Space>e' 'wait=alpha.txt' show \
  'keys=H' 'wait=.hidden' show \
  'keys=H' 'gone=.hidden' 'keys=q' 'gone=alpha.txt' show
```

- `H` を押すたびに `.hidden` が出たり消えたりし、`q` でサイドバーが閉じる
