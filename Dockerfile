# Hostless node stack: Nezha v2 agent (probe) + sing-box vless-WS (node) +
# cloudflared named tunnel (inbound) + busybox httpd on $PORT (platform health).
FROM alpine:3.20

ARG TARGETARCH
RUN apk add --no-cache curl unzip ca-certificates busybox-extras \
 && case "${TARGETARCH:-amd64}" in \
      arm64|arm) A=arm64 ;; \
      *)         A=amd64 ;; \
    esac \
 && mkdir -p /opt/node/www \
 # --- Nezha v2 agent (pinned) ---
 && curl -fsSL --max-time 180 "https://github.com/nezhahq/agent/releases/download/v2.4.0/nezha-agent_linux_${A}.zip" -o /tmp/agent.zip \
 && unzip -qo /tmp/agent.zip -d /opt/node \
 && chmod 0755 /opt/node/nezha-agent \
 && rm -f /tmp/agent.zip \
 # --- sing-box (pinned; alpine is musl) ---
 && curl -fsSL --max-time 180 "https://github.com/SagerNet/sing-box/releases/download/v1.14.8/sing-box-1.14.8-linux-${A}-musl.tar.gz" -o /tmp/sb.tar.gz \
 && tar -xzf /tmp/sb.tar.gz -C /tmp && mv /tmp/sing-box-*/sing-box /opt/node/sing-box \
 && chmod 0755 /opt/node/sing-box && rm -f /tmp/sb.tar.gz \
 # --- cloudflared (latest) ---
 && curl -fsSL --max-time 180 "https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-${A}" -o /opt/node/cloudflared \
 && chmod 0755 /opt/node/cloudflared \
 && apk del curl unzip

COPY entrypoint.sh /opt/node/entrypoint.sh
RUN chmod 0755 /opt/node/entrypoint.sh

ENV PORT=80
EXPOSE 80
ENTRYPOINT ["/bin/sh", "/opt/node/entrypoint.sh"]
