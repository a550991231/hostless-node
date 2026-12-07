# Hostless node stack: Nezha v2 agent + sing-box vless-WS + cloudflared + httpd.
# Binaries are fetched at container start (GitHub egress at build time is not
# guaranteed on this PaaS); the image itself is just alpine + curl + busybox httpd.
FROM alpine:3.20

RUN apk add --no-cache curl ca-certificates unzip busybox-extras

COPY entrypoint.sh /opt/node/entrypoint.sh
RUN chmod 0755 /opt/node/entrypoint.sh

ENV PORT=80
EXPOSE 80
ENTRYPOINT ["/bin/sh", "/opt/node/entrypoint.sh"]
