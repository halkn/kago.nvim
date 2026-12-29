# kago.distro の設計

対象は `lua/kago/distro/` と `distro/`。使い方は [README](../README.md#distribution)、テストの実行は
[Contributing](../CONTRIBUTING.md#tests) を参照する。

## 置き場所

利用者は作者 1 人で、作者の dotfiles から呼ぶ。設定は次のどれかに置き、同じものを 2 か所に書かない。

| 置き場所 | 置くもの |
| --- | --- |
| 利用者の設定（dotfiles） | 下の 2 つの条件を両方満たす設定、環境の設定、`kago.distro` の起動 |
| `kago.<module>` | 他の設定を前提にせず、それだけを呼んで使えるもの |
| `kago.distro` | 残り全て。LSP、補完、他の plugin、kago のモジュールの割り当てなど、組み合わせて働くもの |

利用者の設定に置く条件は次の 2 つ。どちらかを欠くものと、迷うものは `kago.distro` に置く。

1. テストが要らない。条件分岐も関数も無い代入で、他の設定や plugin と組み合わなくても働く
2. 好みである。値を変えても distro の機能は壊れず、見た目や手触りが変わるだけ

好みに見えても、distro の機能が前提にする値は distro に置く。たとえば `showmode` を切るのは
statusline がモードを表示するからで、これだけが利用者の設定に残ると、モードの表示が無くなる。
filetype ごとの設定も、利用者の設定を `init.lua` 1 ファイルで済ませるために distro に置く。

依存は、利用者の設定 → `kago.distro` → `kago.<module>` の一方向だけにする。

## 原則

- 標準機能を軸にし、足りない部分だけを小さく補う
- 書く設定は Neovim と plugin の既定値から変えたものだけにする。既定値と同じでも、起動する環境で値が
  変わるもの（TUI が端末に問い合わせる `background` など）は明示する
- 初期化の順序が `setup()` を読んで分かることを、起動の速さより優先する。遅延読込はしない
- 他の plugin や実験的な API に頼る処理は `setup_part()` で囲み、1 つの失敗で残りを止めない
- leader の文字は決めない。`<Leader>` にはエディタ全体の操作を、`<LocalLeader>` には今のバッファの言語に
  関わる操作（LSP・diagnostic）を置く
- リポジトリは公開されている。勤務先やマシンに固有の値は書かず、環境変数か利用者の設定から受け取る

## plugin

- plugin manager は標準の `vim.pack` を使う。版は書かず、利用者の lockfile に任せる
- treesitter の parser は、同梱の parser にも標準の syntax にも任せられない言語と、markdown のコードフェンスに
  書く言語だけを足す。フェンスの中のコードは、parser が無いと標準の syntax に戻らず素のテキストになる

## LSP

- 1 つの server の設定は `distro/lsp/<name>.lua` で完結させ、`_internal/lsp.lua` の `M.servers` に名前を足す。server どうしの数行の重複は共通化しない
- `_internal/lsp.lua` で server 名による分岐をしない。その server だけの動作は `distro/lsp/<name>.lua` に置く
- capability は `on_init` で変える。attach で変えると、どの client が先に attach するかで結果が変わる。
  例外は補完の trigger character で、理由は `_internal/lsp.lua` のコメントに書いてある
- lint と format の基準が CLI（プロジェクトの設定を読み、CI でも走るもの）にある言語では、LSP の診断と整形を
  その代わりにしない。Go の基準は golangci-lint なので、gopls は補完と定義ジャンプのために使い、gopls の
  staticcheck と整形を切る
- JavaScript の server と parser は置かない。ほとんど書かないため

## テスト

- 確かめるのは、設定のつなぎ込みと、組み合わせた状態での代表的な操作だけにする。モジュール単体の回帰テストは
  `tests/` に置く
- 設定を読んだ Neovim の中で動かす。case ごとに起動し直すのは、`setup()` の前後や失敗を確かめる
  `test_setup.lua` だけにする
- 割り当ての写しになるテストを書かず、キーを押した結果を見る。割り当てだけを確かめてよいのは、押すのに
  外部のサービスや特別な画面が要るものに限る（Atlas など）
- 版は固定しない。CI が週 1 回、最新の Neovim と plugin で走らせ、上流の破壊的変更に先に気づく。利用者は同じ
  テストを、自分の設定と lockfile の版で走らせる

## 決定と理由

- distro はこのリポジトリに置き、独立したリポジトリや dotfiles には置かない。版を dotfiles の lockfile で固定でき、
  distro が壊れても dotfiles の設定だけで起動できるため。lockfile を更新する往復が負担になったら見直す
- `setup()` は引数を取らない。option、plugin の一覧の上書き、言語ごとの追加セット、互換性の保証は、利用者が複数
  いるときに要る仕組みなので作らない。上書きは `setup()` の後に普通の Lua で書く。filetype ごとの値と server の
  設定は、利用者の `after/ftplugin/` と `after/lsp/` でも上書きできる
- 対象は現行の stable の Neovim だけにする。`vim._core.ui2` のような非公開の API を使うため
