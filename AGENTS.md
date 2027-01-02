# AGENTS.md

このリポジトリで作業するときの判断基準。

## 内部設計

- shared abstraction は先回りして作らない。複数 module に似たコードがあっても、実際に同じ理由で
  同時に変更される実績が出るまで重複のままにする。

## kago.distro

- `lua/kago/distro/` か `distro/` を変える前に [docs/distro.md](docs/distro.md) を読む。

## 検証

- 終了前に `mise run check` を通す。テスト環境と実行方法は [Contributing](CONTRIBUTING.md) を参照する。
- キー操作か画面の表示を変えたら、[verify-kago](.claude/skills/verify-kago/SKILL.md) の手順で実際に操作して確かめる。

## 利用者との約束

- 約束の範囲は `doc/kago.txt` の `kago-contract` と `doc/kago-distro.txt` の `kago-distro-contract` に書く。
  これを破る commit は、type の後に `!` を付ける（例: `feat!: ...`）。利用者は更新の前にこの印だけを見る。

## 言語

- commit メッセージと PR のタイトルは、英語の Conventional Commits の形にする。PR の本文は日本語で書く。
