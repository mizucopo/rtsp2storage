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

# Exercise Alpine sh and GNU date across leap day without changing the host clock.
docker run --rm --network none -i "$image" /bin/sh -eu <<'SH'
cat > /tmp/date <<'EOF'
#!/bin/sh
if [ "$1" = "+%Y/%m/%d" ]; then
  echo 2028/02/28
else
  exec /bin/date "$@"
fi
EOF
printf '%s\n' '#!/bin/sh' 'exit 0' > /tmp/ffprobe
cat > /tmp/ffmpeg <<'EOF'
#!/bin/sh
[ "$1" = "-timeout" ] && [ "$2" = "15000000" ]
EOF
chmod +x /tmp/date /tmp/ffprobe /tmp/ffmpeg
export PATH="/tmp:$PATH"
/bin/sh /docker-entrypoint.sh --timeout 15
test -d /videos/2028/02/28
test -d /videos/2028/02/29
test ! -e /videos/2028/03/01
SH

docker run --rm --network none -i "$image" /bin/sh -eu < tests/recording/collisions.sh

exec docker run --rm --network none "$image" ffmpeg -version
