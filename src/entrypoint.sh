#!/bin/sh

# 設定
OUTPUT_DIR="/videos"
timeout_seconds=60

usage_error() {
    echo "ERROR: Expected --timeout SECONDS (integer from 1 to 2147, no leading zeros)." >&2
    exit 2
}

if [ "$#" -ne 0 ]; then
    [ "$#" -eq 2 ] || usage_error
    [ "$1" = "--timeout" ] || usage_error
    # TCP's timeout is a signed int in microseconds. Bound the string before arithmetic.
    case "$2" in
        ''|0*|*[!0-9]*|?????*) usage_error ;;
    esac
    [ "$2" -le 2147 ] || usage_error
    timeout_seconds=$2
fi
timeout_us=$((timeout_seconds * 1000000))

# 環境変数チェック
if [ -z "${RTSP_URL}" ]; then
    echo "ERROR: RTSP_URL is not set!"
    exit 1
fi

# Literal line breaks are invalid in a URL and would split log redaction records.
case "$RTSP_URL" in
    *"$(printf '\r')"*|*'
'*)
        echo "ERROR: RTSP_URL must not contain line breaks!" >&2
        exit 1
        ;;
esac

if [ -z "${SEGMENT_TIME}" ]; then
    echo "ERROR: SEGMENT_TIME is not set!"
    exit 1
fi

echo "=== Debug Information ==="
echo "RTSP_URL: [REDACTED]"
echo "SEGMENT_TIME: '${SEGMENT_TIME}'"
echo "OUTPUT_DIR: '${OUTPUT_DIR}'"
echo "Recording timeout: ${timeout_seconds}s"
echo "=========================="

recording_date() {
    value=$(date "$@" +%Y/%m/%d) || return 1
    case "$value" in
        [0-9][0-9][0-9][0-9]/[0-9][0-9]/[0-9][0-9]) echo "$value" ;;
        *) return 1 ;;
    esac
}

prepare_directories() {
    # Derive both paths from one snapshot, even if midnight falls between calls.
    if ! today=$(recording_date) || ! tomorrow=$(recording_date -d "$today +1 day"); then
        echo "ERROR: Cannot calculate recording dates." >&2
        return 1
    fi
    for day in "$today" "$tomorrow"; do
        directory="$OUTPUT_DIR/$day"
        if ! mkdir -p "$directory"; then
            echo "ERROR: Cannot create recording directory $directory." >&2
            return 1
        fi
        # mkdir -p also succeeds for existing directories on a read-only mount.
        if ! probe=$(mktemp "$directory/.rtsp2storage.XXXXXX") || ! rm "$probe"; then
            echo "ERROR: Cannot write to recording directory $directory." >&2
            return 1
        fi
    done
}

watch_directories() {
    # Keep the hourly sleep interruptible and reap it on shutdown.
    stopping=false
    timer=
    trap 'stopping=true; [ -z "$timer" ] || kill "$timer" 2>/dev/null || :' TERM INT
    while [ "$stopping" = false ]; do
        sleep 3600 &
        timer=$!
        [ "$stopping" = false ] || kill "$timer" 2>/dev/null || :
        wait "$timer"
        timer_status=$?
        timer=
        if [ "$stopping" = true ]; then
            wait
            return 0
        fi
        if [ "$timer_status" -ne 0 ] || ! prepare_directories; then
            trap '' TERM INT
            echo "ERROR: Recording directory refresh failed. Stopping FFmpeg." >&2
            # Only the parent ($$) signals FFmpeg, even if docker stop races us.
            kill -TERM "$$"
            return 1
        fi
    done
}

publish_segment() {
    # Use the file's creation time even if several segments arrive in a burst.
    # Some filesystems do not expose birth time. Use first observation there.
    created=$(stat -c %W "$1") || return 1
    if [ "$created" = 0 ]; then
        stamp=$(date +%Y/%m/%d/%H%M%S) || return 1
    else
        stamp=$(date -d "@$created" +%Y/%m/%d/%H%M%S) || return 1
    fi
    base="$OUTPUT_DIR/$stamp"
    target="$base.mp4"
    suffix=0
    # link(2) creates exactly this name or fails, even for a dangling symlink
    # or directory. Only retry a collision, never replace the existing entry.
    while ! error=$(link "$1" "$target" 2>&1); do
        if [ ! -e "$target" ] && [ ! -L "$target" ]; then
            echo "ERROR: Cannot save recording as $target: $error" >&2
            return 1
        fi
        suffix=$((suffix + 1))
        target=$(printf '%s_%03d.mp4' "$base" "$suffix")
    done
    echo "Recording to $target"
}

publish_segments() {
    trap '' TERM INT
    index=0
    while :; do
        # Check liveness first so even a fast exit drains every last segment.
        finished=false
        kill -0 "$ffmpeg_pid" 2>/dev/null || finished=true
        segment="$segment_dir/$index.mp4"
        if [ -f "$segment" ]; then
            publish_segment "$segment" || return 1
            # Wait for the muxer's completion record (or EOF on interruption)
            # without polling throughout the recording. Never trust a path
            # from the pipe. Only unlink our own private name.
            IFS= read -r _ || :
            rm "$segment" || return 1
            index=$((index + 1))
        elif [ "$finished" = true ]; then
            rmdir "$segment_dir"
            return
        else
            sleep 0.2 || return 1
        fi
    done
}

prepare_directories || exit 1

# ネットワーク接続確認
echo "Testing RTSP connection..."
if timeout 30 ffprobe -v error -timeout 5000000 -rtsp_transport tcp -show_entries format=duration "${RTSP_URL}" > /dev/null 2>&1; then
    echo "✅ RTSP connection successful"
else
    echo "❌ RTSP connection failed. Continuing anyway..."
fi

# FIFO keeps FFmpeg as the directly supervised child, without raw log files.
log_dir=$(mktemp -d) || exit 1
trap 'rm -rf "$log_dir"' 0
mkfifo "$log_dir/ffmpeg.log" || exit 1
# Pre-open both ends so a startup signal cannot strand a child in FIFO open().
exec 3<> "$log_dir/ffmpeg.log" || exit 1
exec 4< "$log_dir/ffmpeg.log" || exit 1
exec 5> "$log_dir/ffmpeg.log" || exit 1
exec 3>&-

mkfifo "$log_dir/segments" || exit 1
exec 3<> "$log_dir/segments" || exit 1
exec 6> "$log_dir/segments" || exit 1
exec 7< "$log_dir/segments" || exit 1
exec 3>&-

# Never let the muxer open a public recording path with O_TRUNC. Its numeric
# filenames are unique even if two rotations occur within the same second.
segment_dir=$(mktemp -d "$OUTPUT_DIR/.rtsp2storage.XXXXXXXX") || exit 1

filter_logs() {
    # Keep draining finalization diagnostics if the process group is signalled.
    trap '' TERM INT
    exec awk '
        BEGIN { url = ENVIRON["RTSP_URL"]; RS = "[\r\n]" }
        {
            line = $0
            redacted = ""
            while (url != "" && (at = index(line, url)) != 0) {
                redacted = redacted substr(line, 1, at - 1) "[REDACTED]"
                line = substr(line, at + length(url))
            }
            line = redacted line
            # Also hide rewritten/redirected URLs, including quotes in userinfo.
            gsub(/[[:alpha:]][[:alnum:]+.-]*:\/\/[^[:space:]]+/, "[REDACTED]", line)
            print line
            fflush()
        }
    '
}

finish_recording() {
    trap '' TERM INT
    recording_status=$1
    kill -TERM "$watch_pid" 2>/dev/null || :
    wait "$watch_pid"
    # An immediate FFmpeg exit can stop the watcher before it installs its trap.
    case "$?" in
        0|143) ;;
        *) [ "$recording_status" -ne 0 ] || recording_status=1 ;;
    esac
    if ! wait "$publisher_pid"; then
        echo "ERROR: Recording publication failed. Check $segment_dir for unsaved segments." >&2
        [ "$recording_status" -ne 0 ] || recording_status=1
    fi
    if ! wait "$log_pid"; then
        echo "ERROR: FFmpeg log filtering failed." >&2
        [ "$recording_status" -ne 0 ] || recording_status=1
    fi
    exit "$recording_status"
}

cleanup() {
    trap '' TERM INT
    echo "Received signal, gracefully shutting down FFmpeg..."
    kill -TERM "$ffmpeg_pid" 2>/dev/null || :
    wait "$ffmpeg_pid" || :
    finish_recording 0
}

echo "Starting FFmpeg recording..."
echo "Command: ffmpeg -timeout $timeout_us -rtsp_transport tcp -i [REDACTED] ..."

# RTSP AAC の key flag がない旧 FFmpeg でも音声を stream copy する。
# 非同期実行にして親シェルの trap から終了・MP4 確定を待つ。
# Defer shutdown until all children exist and the logger can drain FFmpeg.
shutdown_requested=false
trap 'shutdown_requested=true' TERM INT
ffmpeg \
    -timeout "$timeout_us" \
    -rtsp_transport tcp \
    -i "${RTSP_URL}" \
    -avoid_negative_ts make_zero \
    -fflags +genpts+igndts \
    -c copy \
    -copyinkf:a \
    -f segment \
    -segment_time "${SEGMENT_TIME}" \
    -segment_format mp4 \
    -segment_list_type flat -segment_list pipe:6 \
    -reset_timestamps 1 \
    -movflags +faststart \
    "$segment_dir/%d.mp4" >&5 2>&1 4<&- 5>&- 7<&- &

ffmpeg_pid=$!
exec 6>&-
filter_logs <&4 >&2 4<&- 5>&- 7<&- &
log_pid=$!
exec 4<&- 5>&-
(
    publish_segments || { kill -TERM "$$" 2>/dev/null || :; exit 1; }
) <&7 7<&- &
publisher_pid=$!
exec 7<&-
watch_directories &
watch_pid=$!
trap cleanup TERM INT
if [ "$shutdown_requested" = true ]; then
    cleanup
fi
wait "$ffmpeg_pid"
finish_recording "$?"
