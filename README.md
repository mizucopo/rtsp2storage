# rtsp2storage

RTSP ストリームを一定時間ごとの MP4 ファイルとして保存する Docker イメージです。
映像と音声は再エンコードせずに保存します。

## 必要なもの

- Docker
- 接続可能な RTSP ストリームの URL

## 使い方

保存先のディレクトリを作成します。

```sh
mkdir -p videos
```

`RTSP_URL` を使用するストリームの URL に置き換えて起動します。
初回は終了後もログを確認できるように、`--rm` を付けません。

```sh
docker run -d \
  --name rtsp2storage \
  -v "$(pwd)/videos:/videos" \
  -e RTSP_URL="rtsp://example.com/live" \
  -e SEGMENT_TIME="3600" \
  mizucopo/rtsp2storage:latest
```

### 録画開始を確認する

```sh
docker logs -f rtsp2storage
```

ログに `Opening '/videos/…mp4' for writing` が表示されたら、`frame=` の値が増え、
ホストの `videos/` に新しい MP4 ができていることを確認します。
`Ctrl+C` でログの追跡を終了しても録画は続きます。

### 起動に失敗したとき

録画が始まらないときは、状態とログを確認します。接続先 URL は FFmpeg の診断を含めて
ログでは `[REDACTED]` に置き換わります。停止後も環境変数には URL が残るので、
`inspect` の出力は状態と終了コードに絞ります。

```sh
docker container inspect --format '{{.State.Status}} {{.State.ExitCode}}' rtsp2storage
docker logs rtsp2storage
```

`running` は実行中、`exited` は終了済みです。`exited` の後の数字は終了コードです。
たとえば `RTSP_URL` が空なら `exited 1` となり、ログに `ERROR: RTSP_URL is not set!` が残ります。
事前の接続確認に失敗しても録画を試みるため、続く FFmpeg の診断も確認してください。

### 停止・削除と再試行

録画を止めるときは次のコマンドを実行します。すでに `exited` ならこの手順は不要です。

```sh
docker stop rtsp2storage
```

必要なログを確認・保存してから、停止したコンテナを削除します。
削除後は `docker logs` を使えなくなりますが、ホストの `videos/` に保存した動画は残ります。

```sh
docker rm rtsp2storage
```

再試行するときは、同じディレクトリで設定を修正して[起動コマンド](#使い方)を再実行します。

## 設定

| 環境変数 | 説明 | 既定値 |
| --- | --- | --- |
| `RTSP_URL` | 録画する RTSP ストリームの URL | `rtsp://example.com/live` |
| `SEGMENT_TIME` | 1 ファイルあたりの録画時間（秒） | `3600` |

イメージ内の `RTSP_URL` はサンプル値のため、実際の URL を必ず指定してください。

## 出力

録画ファイルは、コンテナのタイムゾーン（Asia/Tokyo）を基準に次の形式で保存されます。

```text
videos/YYYY/MM/DD/HHMMSS.mp4
```

たとえば、2026 年 7 月 18 日 10 時 30 分に開始したファイルは
`videos/2026/07/18/103000.mp4` に保存されます。

## ソースからビルドする

`prod` と `dev` は既定で Docker ホストのプラットフォーム向けにビルドします。
まず本番用イメージをビルドします。

```sh
docker compose build prod
```

ビルド後は、[使い方](#使い方)と同じコマンドでローカルイメージを実行できます。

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

## 運用ドキュメント

- [コントリビューションとリリース分類](CONTRIBUTING.md)
- [採番・公開と復旧手順](docs/release.md)
- [Docker build context](docs/docker-build-context.md)
- [Alpine FFmpeg の録画比較と残る確認事項](docs/ffmpeg-comparison.md)
- [ドメイン用語](docs/agents/domain.md)
- [Issue運用](docs/agents/issue-tracker.md)
- [トリアージラベル](docs/agents/triage-labels.md)

## ライセンス

このプロジェクトは [MIT License](LICENSE) のもとで公開されています。
