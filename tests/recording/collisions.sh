# Run inside a disposable recorder container with an empty /videos.
# Replace just the RTSP input. Use the image's FFmpeg, muxer and recording flags.
mkdir /tmp/bin
ffmpeg -v error -f lavfi -i testsrc2=size=64x48:rate=10 \
    -f lavfi -i anullsrc=r=48000:cl=stereo -t 3 -g 10 -c:v mpeg4 -c:a aac /tmp/input.mp4
printf '%s\n' '#!/bin/sh' 'exit 0' > /tmp/bin/ffprobe
cat > /tmp/bin/ffmpeg <<'EOF'
#!/bin/sh
set -eu
test "$1" = -timeout && test "$3" = -rtsp_transport && test "$5" = -i || exit 2
shift 6
if [ "${LIVE:-}" = 1 ]; then
    echo $$ > /tmp/encoder
    exec /usr/bin/ffmpeg -re -stream_loop -1 -i /tmp/input.mp4 "$@"
fi
exec /usr/bin/ffmpeg -t "${DURATION:-3}" -i /tmp/input.mp4 "$@"
EOF
# Freeze the output clock independently of CI load and wall-clock boundaries.
cat > /tmp/bin/date <<'EOF'
#!/bin/sh
case "$*" in
    +%Y/%m/%d) echo 2028/02/29 ;;
    *+%Y/%m/%d/%H%M%S) echo "2028/02/29/$SECOND" ;;
    *) exec /bin/date "$@" ;;
esac
EOF
chmod +x /tmp/bin/*
export PATH="/tmp/bin:$PATH" SECOND=120000 SEGMENT_TIME=60
day=/videos/2028/02/29
trap 'cat /tmp/*.log >&2' EXIT

playable() {
    for file do
        streams=$(/usr/bin/ffprobe -v error -show_entries stream=codec_name -of csv=p=0 "$file")
        test "$streams" = "$(printf 'mpeg4\naac')"
        /usr/bin/ffmpeg -v error -xerror -i "$file" -map 0 -f null -
    done
}

wait_for_output() {
    for _ in $(seq 1 100); do
        if [ -s "$day/$1.mp4" ]; then return; fi
        sleep 0.05
    done
    echo "No live output for $1" >&2
    exit 1
}

# Normal recording, then a restart with both complete and partial files present.
DURATION=2 /bin/sh /docker-entrypoint.sh > /tmp/first.log 2>&1
playable "$day/120000.mp4"
printf partial > "$day/120000_001.mp4"
sha256sum "$day"/*.mp4 > /tmp/originals
/bin/sh /docker-entrypoint.sh > /tmp/restart.log 2>&1
playable "$day/120000_002.mp4"
if cmp -s "$day/120000.mp4" "$day/120000_002.mp4"; then exit 1; fi
sha256sum -c /tmp/originals

# Two writers, each rotating three times within one second.
SECOND=120001
SEGMENT_TIME=0.9 /bin/sh /docker-entrypoint.sh > /tmp/a.log 2>&1 &
a=$!
SEGMENT_TIME=0.9 /bin/sh /docker-entrypoint.sh > /tmp/b.log 2>&1 &
b=$!
wait "$a"
wait "$b"
set -- "$day"/120001*.mp4
test "$#" = 6
playable "$day/120001.mp4" "$day/120001_001.mp4" "$day/120001_002.mp4" \
    "$day/120001_003.mp4" "$day/120001_004.mp4" "$day/120001_005.mp4"

# Kill the encoder mid-recording. Restart and stop normally in the same second.
SECOND=120002
LIVE=1 /bin/sh /docker-entrypoint.sh > /tmp/interrupt.log 2>&1 &
recorder=$!
wait_for_output 120002
kill -KILL "$(cat /tmp/encoder)"
if wait "$recorder"; then exit 1; fi
sha256sum "$day/120002.mp4" >> /tmp/originals
LIVE=1 /bin/sh /docker-entrypoint.sh > /tmp/stop.log 2>&1 &
recorder=$!
wait_for_output 120002_001
kill -TERM "$recorder"
wait "$recorder"
playable "$day/120002_001.mp4"
sha256sum -c /tmp/originals
test -z "$(find /videos -name '.rtsp2storage.*')"

# Reject creation of the next name while FFmpeg still has the segment open.
cat > /tmp/bin/link <<'EOF'
#!/bin/sh
echo 'simulated link failure' >&2
exit 1
EOF
chmod +x /tmp/bin/link
sha256sum "$day/120002_001.mp4" >> /tmp/originals
status=0
LIVE=1 timeout 10 /bin/sh /docker-entrypoint.sh > /tmp/failure.log 2>&1 || status=$?
test "$status" = 1
grep -q 'simulated link failure' /tmp/failure.log
test ! -e "$day/120002_002.mp4"
sha256sum /videos/.rtsp2storage.*/0.mp4 >> /tmp/originals
sha256sum -c /tmp/originals
rm /tmp/bin/link
/bin/sh /docker-entrypoint.sh > /tmp/retry.log 2>&1
playable "$day/120002_002.mp4"
sha256sum -c /tmp/originals
trap - EXIT
