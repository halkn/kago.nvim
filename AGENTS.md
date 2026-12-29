# AGENTS.md

このリポジトリで作業するときの判断基準。

## 公開する振る舞い

- [README の Integration model](README.md#integration-model) を利用者向けの動作契約として維持する。
  この契約を変更する場合は、README と対応する境界テストを同じ変更で更新する。
- public API を不用意に拡張する前に、既存 API で要求を満たせないことを示す。

## 内部設計

- shared abstraction は先回りして作らない。複数 module に似たコードがあっても、実際に同じ理由で
  同時に変更される実績が出るまで重複のままにする。必要になった場合も最初は `kago._internal.*`
  のような private namespace に置く。単一 module 内で使う処理は `kago.<module>._internal.*`
  に置く。
- private であることは `local` または `_internal` namespace で示す。

## kago.distro

- `lua/kago/distro/` か `distro/` を変える前に [docs/distro.md](docs/distro.md) を読む。
- 変えたら `mise run test-distro` も通す。`mise run check` には入っておらず、CI でも必須ではない。

## 検証

- 終了前に `mise run check` を通す。テスト環境と実行方法は [Contributing](CONTRIBUTING.md) を参照する。

## 言語

- commit メッセージと PR のタイトルは、英語の Conventional Commits の形にする。PR の本文は日本語で書く。
