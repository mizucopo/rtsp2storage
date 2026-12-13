#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 1 || -z $1 || $1 == -* ]]; then
  echo "Usage: $0 IMAGE" >&2
  exit 2
fi

image=$1

# Exercise the image's default command without contacting a camera.
status=0
output=$(docker run --rm --network none -e RTSP_URL= "$image") || status=$?
if [[ $status != 1 || $output != 'ERROR: RTSP_URL is not set!' ]]; then
  echo "Unexpected startup result for an empty RTSP_URL (exit $status)." >&2
  exit 1
fi

exec docker run --rm --network none "$image" ffmpeg -version
