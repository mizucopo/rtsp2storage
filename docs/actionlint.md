# actionlint の導入と検証

このリポジトリの release workflow では `concurrency.queue: max` と workflow の cache-mode に対応する actionlint が必要です。配布済みインストーラーは、上流の [PR #654](https://github.com/rhysd/actionlint/pull/654) の固定 commit `644076a59742c2d1540ebd4686eab3c308f0e562` を基に、[PR #745](https://github.com/rhysd/actionlint/pull/745) の固定 commit `5dc52e8daa4ef51bfd76a648128474bd41d65df0` から必要な差分を適用してビルドします。正式版の同等対応が確認されるまでは、Homebrew や `go install ...@latest` の版で代替しません。

## 導入と検査

Git、Go 1.25.0 以上、ShellCheck、GitHub と Go module 配布先へのネットワーク接続が必要です。リポジトリのルートで実行します。

```sh
bash .github/scripts/install-actionlint.sh
export PATH="$PWD/.tools/bin:$PATH"
hash -r
command -v actionlint
actionlint -version
go version -m .tools/bin/actionlint
actionlint
```

- `command -v` が `.tools/bin/actionlint` を指している。
- version が `pr654-644076a59742c2d1540ebd4686eab3c308f0e562-pr745-5dc52e8daa4ef51bfd76a648128474bd41d65df0` である。
- `go version -m` の `vcs.revision` が基点の SHA、`vcs.modified=true` が固定 cache-mode 差分の適用と整合する。
- 引数なしの `actionlint` が全 workflow を検査し、終了コード 0 である。加工、対象の除外、`-ignore`、`|| true` は使用しない。

インストーラーは固定 SHA を取得・照合し、一時領域でビルドした成果物を Git 管理外の `.tools/bin` へ置きます。取得・ビルドに失敗した場合は以前の binary を置き換えません。グローバルの actionlint は変更せず、新しいシェルでは上の PATH 設定と `hash -r` を再実行してください。

正式版が必要な両機能に対応したらインストーラーと手順を更新し、全 workflow の検査に加えて不正な queue 値、`queue: max` と静的な `cancel-in-progress: true` の併用、cache-mode の扱いを確認します。[GitHub の concurrency 仕様](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax#concurrency) に従い、既存の待機キューと品質チェックを維持します。
