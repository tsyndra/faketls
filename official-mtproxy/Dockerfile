FROM ubuntu:22.04 AS builder
RUN apt-get update && apt-get install -y git build-essential libssl-dev zlib1g-dev curl
RUN git clone --depth 1 https://github.com/TelegramMessenger/MTProxy.git /build
WORKDIR /build
RUN sed -i '/assert (!(p & 0xffff0000));/d' common/pid.c
RUN make -j$(nproc)

FROM ubuntu:22.04
RUN apt-get update && apt-get install -y curl ca-certificates && rm -rf /var/lib/apt/lists/*
COPY --from=builder /build/objs/bin/mtproto-proxy /usr/local/bin/
COPY entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh
RUN mkdir -p /data
EXPOSE 443
ENTRYPOINT ["/entrypoint.sh"]
