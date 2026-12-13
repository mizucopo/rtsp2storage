FROM alpine:3.25

RUN apk add --no-cache coreutils ffmpeg tzdata \
    && cp /usr/share/zoneinfo/Asia/Tokyo /etc/localtime \
    && echo "Asia/Tokyo" > /etc/timezone \
    && apk del tzdata

COPY --chmod=755 src/entrypoint.sh /docker-entrypoint.sh

WORKDIR /videos

ENV RTSP_URL=rtsp://example.com/live \
    SEGMENT_TIME=3600

CMD ["/bin/sh", "/docker-entrypoint.sh"]
