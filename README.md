# rtsp2storage

RTSP ストリームを一定時間ごとの MP4 ファイルとして保存する Docker イメージです。
映像と音声は再エンコードせずに保存します。

## 必要なもの

- Docker（Linux AMD64 / ARM64 イメージ）
- 接続可能な RTSP ストリームの URL
- `/videos` 直下に作業フォルダを作成でき、日付フォルダとの間でハードリンクを作成できる保存先

## 使い方

保存先のディレクトリを作成します。

```sh
mkdir -p videos
```

`RTSP_URL` を使用するストリームの URL に置き換えて起動します。
初回は終了後もログを確認できるように、`--rm` を付けません。
通信が途絶えていても停止時に最後の MP4 を確定できるよう、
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

## 設定

| 環境変数 | 用途 | 既定値 |
| --- | --- | --- |
| `RTSP_URL` | 録画対象の URL（実際の URL を必ず指定） | `rtsp://example.com/live` |
| `SEGMENT_TIME` | 1 ファイルあたりの録画時間（秒） | `3600` |

保存先は `videos/YYYY/MM/DD/HHMMSS.mp4`（Asia/Tokyo）です。既存の録画を上書きしません。
設定の詳細、停止・再試行と保存の仕組みは「録画の設定・停止と保存仕様」を参照してください。

## 文書索引

- [録画の設定・停止と保存仕様](docs/recording.md)
- [開発・品質確認](docs/development.md)
- [採番・公開と復旧手順](docs/release.md)
- [MIT ライセンス](LICENSE)
