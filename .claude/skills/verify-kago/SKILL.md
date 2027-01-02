---
name: verify-kago
description: kago.nvim のキー操作と画面を、別に起動した Neovim へ実際のキーを送って確かめる。picker・explorer・input・statusline や kago.distro の見た目・キー・モード・カーソルを変えたとき、その不具合を再現するとき、利用者に手で試すコマンドを渡すときに使う。
---

# verify-kago

`drive.lua` が Neovim を `--embed` で起動し、`nvim_input` でキーを送り、画面の文字を出す。利用者の設定は
読まない。終わると、起動した Neovim と一時ディレクトリだけを片付ける。

回帰を防ぐ確認は `tests/` に書く。ここでは、変えた機能を実際に操作して見る。

## 操作する

リポジトリのルートで動かす。手順は左から順に実行される。

```sh
mise x -- nvim --clean -l .claude/skills/verify-kago/drive.lua \
  'keys=<Space>f' 'wait=alpha.txt' show \
  'keys=lua' 'gone=alpha.txt' show \
  'keys=<CR>' 'gone=╭' show
```

| 手順 | すること |
| --- | --- |
| `keys=<C-n>` | キーを送る。`<` そのものは `<lt>` |
| `wait=文字列` / `gone=文字列` | 画面に文字列が出る / 消えるまで待つ |
| `mode=n` | `nvim_get_mode()` の `mode` が一致するまで待つ |
| `until=Lua の式` | 式が真になるまで待つ |
| `lua=Lua の文` | 準備のために実行する。確かめたい操作には使わず、`keys=` で行う |
| `show` | 画面が動かなくなってから、モード・カーソル・画面・ウィンドウ・バッファ・`:messages` を出す |

| オプション | 既定値 |
| --- | --- |
| `--distro` | 付けなければ、モジュールだけを `init.lua` の割り当てで使う |
| `--source=DIR` | 読み込むコード。このリポジトリ |
| `--cwd=DIR` | 作業ディレクトリ。毎回作る小さな Git リポジトリ（中身は `drive.lua` の `create_fixture`） |
| `--size=100x24` | 画面の桁数と行数 |
| `--timeout=5000` | 1 つの手順を待つ上限（ms） |

待った結果にならなければ、そのときの画面と `FAILED:` を出して終了コード 1 で終わる。

`f` や `Z` の後のように Neovim が次のキーを待つ間は、画面を読めないことがある。そのときは画面を出さず、
`FAILED: Neovim waits for a key` だけで終わる。続きのキーまで `keys=` で送ってから `show` する。

- キーの後は、固定の時間でなく `wait=`・`gone=`・`mode=`・`until=` で結果を待つ。`show` が待つのは画面が
  0.2 秒変わらなくなるまでなので、遅れて届く検索結果は `wait=` で待つ
- 操作の前と後の両方で `show` を取り、報告にはその出力を貼る
- 選択中の行のように色だけで示されるものは、`windows` の `cursor` と `line` で見る

## 機能ごとの操作と期待する結果

- [picker](features/picker.md)
- [explorer](features/explorer.md)
- [input](features/input.md)
- [statusline](features/statusline.md)

変えた機能のファイルを読み、書いてある操作と、変えた箇所を通る操作の両方を行う。操作や結果が変わったら
ファイルも直す。中のコマンドは `tests/verify_kago_spec.lua` が実行する。

## 直す前の版と比べる

不具合を直したときは、直す前の版で不具合が見えることも確かめる。

`git` は他のコマンドとつながず、1 行ずつ別に実行する。hook がパイプや複数行の `git` を拒否する環境がある。
`<dir>` は `mktemp -d` で作り、終わったら消す。

```sh
git archive -o <dir>/old.tar <直す前の commit>
```

```sh
tar -xf <dir>/old.tar -C <dir>
```

```sh
mise x -- nvim --clean -l .claude/skills/verify-kago/drive.lua --source=<dir> ...
```

## kago.distro

`--distro` は `.test-distro/` にある plugin を使い、ダウンロードはしない。無ければ、通信できる環境で先に
`mise run test-distro` を実行する。

plugin が無くても起動し、読めなかった部分が `messages during startup` に出る。options・割り当て・LSP の設定・
kago のモジュールは確かめられる。配色・アイコン・treesitter・dial・gitsigns・Atlas は確かめられない。

## 確かめられないもの

次は「未確認」と書き、下のコマンドを添えて人に頼む。

- 配色、アイコン、カーソルの形など、端末での見た目
- `kago.terminal`。PTY が要り、sandbox によっては起動できない。`nvim --headless -l tests/pty_probe.lua` が
  `KAGO_PTY_OK` を出す環境なら、`'keys=<C-t>' 'mode=t'` で開いて確かめられる
- WSL と macOS のクリップボードなど、OS や端末に依る動作

## 人が試すコマンド

作業ツリーのコードを、普段の設定に触れずに起動する。`<Leader>` は `<Space>`。割り当ては [init.lua](init.lua) を見る。

```sh
mise x -- nvim --clean -n -u .claude/skills/verify-kago/init.lua
```

`kago.distro` は次で起動する。plugin が無ければ、入れるかを聞く。

```sh
mise x -- env NVIM_APPNAME=nvim XDG_CONFIG_HOME="$PWD/.test-distro/config" XDG_DATA_HOME="$PWD/.test-distro/data" XDG_STATE_HOME="$PWD/.test-distro/state" XDG_CACHE_HOME="$PWD/.test-distro/cache" nvim -n -i NONE --cmd 'let g:kago_verify_distro = v:true' -u .claude/skills/verify-kago/init.lua
```
