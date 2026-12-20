FROM golang:1.24-alpine AS build
WORKDIR /src
COPY refresh/ ./
RUN CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -o /refresh .

FROM alpine:3.20
RUN apk add --no-cache ca-certificates curl python3 \
 && curl -fsSL -o /tmp/core.gz https://github.com/MetaCubeX/mihomo/releases/download/v1.19.33/mihomo-linux-amd64-v1.19.33.gz \
 && gunzip -c /tmp/core.gz > /usr/local/bin/core \
 && curl -fsSL -o /tmp/edge.tar.gz https://github.com/caddyserver/caddy/releases/download/v2.10.2/caddy_2.10.2_linux_amd64.tar.gz \
 && tar -xzf /tmp/edge.tar.gz -C /tmp caddy && mv /tmp/caddy /usr/local/bin/edge \
 && rm -f /tmp/core.gz /tmp/edge.tar.gz
COPY --from=build /refresh /usr/local/bin/refresh
COPY rootfs/ /
RUN chmod +x /usr/local/bin/start.sh /usr/local/bin/core /usr/local/bin/edge /usr/local/bin/refresh
EXPOSE 8080
CMD ["/bin/sh", "/usr/local/bin/start.sh"]
