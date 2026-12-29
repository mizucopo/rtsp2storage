# 開発・品質確認

## ソースからビルドする

`prod` と `dev` は既定で Docker ホストのプラットフォーム向けにビルドします。
まず本番用イメージをビルドします。

```sh
docker compose build prod
```

ビルド後は、[README の起動例](../README.md)と同じコマンドでローカルイメージを実行できます。

開発用イメージは本番用の `latest` をベースにするため、`prod` の後にビルドします。
起動すると FFmpeg のバージョンを表示します。

```sh
docker compose build dev
docker compose run --rm dev
```

対象を明示する場合は、ビルドと実行で同じ `DOCKER_DEFAULT_PLATFORM` を指定します。
たとえば AMD64 向けなら次のように実行します。ARM64 向けには `linux/arm64` を使います。

```sh
DOCKER_DEFAULT_PLATFORM=linux/amd64 docker compose build prod
DOCKER_DEFAULT_PLATFORM=linux/amd64 docker compose build dev
DOCKER_DEFAULT_PLATFORM=linux/amd64 docker compose run --rm dev
```

本番用も対象を指定して起動する場合は、`docker run` に `--platform linux/amd64` などを追加します。
ホストと異なるアーキテクチャでの実行にはエミュレーションが必要です。


## ビルドと検証

- [Docker のビルド入力と品質検証](docker-build-context.md)
- [actionlint の導入と検証](actionlint.md)
- [Alpine FFmpeg の録画比較と残る確認事項](ffmpeg-comparison.md)

## 変更管理

- [エージェントの作業指針](../AGENTS.md)
  - [プロジェクト固有のルール](../.codex/project.md)
  - [Codex スキルの選び方](agents/skills.md)
  - [README と詳細文書の書き方](agents/readme.md)
  - [用語・設計の参照先](agents/domain.md)
- [変更・PR の進め方](../CONTRIBUTING.md)
  - [Issue の管理](agents/issue-tracker.md)
    - [Issue と PR のラベル](agents/triage-labels.md)
  - [コミットの作成](agents/commits.md)
  - [既存コミットからの PR 作成](agents/create-pr.md)
  - [必須 CI と Codex レビュー](agents/codex-review.md)
