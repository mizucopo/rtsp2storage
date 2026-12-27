# rtsp2storage

RTSP ストリームを一定時間ごとの MP4 ファイルとして保存する Docker イメージです。
映像と音声は再エンコードせずに保存します。

## 必要なもの

- Docker
- 接続可能な RTSP ストリームの URL
- `/videos` 直下に作業フォルダを作成でき、日付フォルダとの間でハードリンクを作成できる保存先

## 使い方

保存先のディレクトリを作成します。

```sh
mkdir -p videos
```

`RTSP_URL` を使用するストリームの URL に置き換えて起動します。
初回は終了後もログを確認できるように、`--rm` を付けません。
通信が途絶えていても[停止時](#停止削除と再試行)に最後の MP4 を確定できるよう、
`--stop-timeout` でコンテナの停止猶予を 75 秒に設定します。

```sh
docker run -d \
  --name rtsp2storage \
  --stop-timeout 75 \
  -v "$(pwd)/videos:/videos" \
  -e RTSP_URL="rtsp://example.com/live" \
  -e SEGMENT_TIME="3600" \
  mizucopo/rtsp2storage:latest
```

### 録画開始を確認する

```sh
docker logs -f rtsp2storage
```

ログに `Recording to /videos/…mp4` が表示されたら、`frame=` の値が増え、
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
通信が途絶えていると、FFmpeg は入力のタイムアウトまで待ってから最後の MP4 を確定することがあります。
強制終了を避けるため、Docker の停止猶予には[録画のタイムアウト](#録画のタイムアウト)より
長い時間を指定します。起動時に停止猶予を設定しなかった場合も、次のように停止時に指定できます。

```sh
docker stop --timeout 75 rtsp2storage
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

### 録画のタイムアウト

録画中の RTSP/TCP 通信のタイムアウトは既定で 60 秒です。変更するときは、イメージ名の後に
起動スクリプトと `--timeout 秒数` を指定します。次の例では録画のタイムアウトを 15 秒、
Docker の停止猶予を 30 秒に設定します。

```sh
docker run -d \
  --name rtsp2storage \
  --stop-timeout 30 \
  -v "$(pwd)/videos:/videos" \
  -e RTSP_URL="rtsp://example.com/live" \
  -e SEGMENT_TIME="3600" \
  mizucopo/rtsp2storage:latest /bin/sh /docker-entrypoint.sh --timeout 15
```

秒数は 1〜2147 の整数で、先頭に 0 は付けません。範囲外の値や引数の不足は接続前にエラーになります。
`--timeout 60` は FFmpeg の `-timeout 60000000`（マイクロ秒）に相当します。
録画前の ffprobe による接続確認は従来どおり通信タイムアウトが 5 秒、コマンド全体の上限が 30 秒です。
録画中に通信が途絶えると、FFmpeg が MP4 を確定して終了コード 0 を返す場合があります。
予期せず録画が止まったときはログの `Operation timed out` も確認してください。

## 出力

録画ファイルは、コンテナのタイムゾーン（Asia/Tokyo）を基準に次の形式で保存されます。

```text
videos/YYYY/MM/DD/HHMMSS.mp4
```

たとえば、2026 年 7 月 18 日 10 時 30 分に開始したファイルは
`videos/2026/07/18/103000.mp4` に保存されます。同じ秒に録画が重なってこの名前が
使われているときは、`103000_001.mp4`、`103000_002.mp4` の順で空いている名前を使います。
録画を再開したときも、中断したファイルを含めて既存の動画は変更しません。

FFmpeg は録画ごとに専用の `videos/.rtsp2storage.XXXXXXXX/` に書き込みます。
各 MP4 の作成時刻（取得できない場合は検出時刻）を使い、録画中から日付フォルダに
ハードリンクを作ります。動画の容量は二重に消費しません。
保存先がハードリンクに対応していない場合など、名前を確保できないときはエラーを記録して
録画を停止します。保存失敗や強制終了で作業フォルダが残った場合は、未確定の動画が
含まれることがあります。再起動してもそのフォルダは変更しません。

起動時と録画中の 1 時間ごとに、当日と翌日のフォルダを作成し、一時ファイルを作って
削除できることを確認します。日付の計算や保存先の準備に失敗すると、エラーを記録し、
録画中なら FFmpeg の終了を待ってから非ゼロで終了します。過去の録画やフォルダは削除しません。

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
