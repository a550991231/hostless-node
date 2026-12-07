#!/bin/sh
# Hostless node stack:
#   1. Nezha v2 agent      (probe, outbound gRPC to panel)
#   2. sing-box vless-WS   (node, listens 127.0.0.1:8001)
#   3. cloudflared         (named tunnel token, or quick tunnel fallback)
#   4. busybox httpd       (platform health + /sub link on $PORT, PID 1)
set -u

NODE_DIR=/opt/node
WWW=$NODE_DIR/www
NODE_PORT="${NODE_PORT:-8001}"

# ---------- 1. Nezha agent ----------
SERVER="${NZ_SERVER:-}"
SECRET="${NZ_CLIENT_SECRET:-}"
if [ -n "$SERVER" ] && [ -n "$SECRET" ]; then
    case "$SERVER" in
        *:*) S="$SERVER" ;;
        *)   S="${SERVER}:443" ;;
    esac
    # Stable instance id: same secret => same machine row across rebuilds
    U="${NZ_UUID:-$(printf '%s' "$SECRET" | sha256sum | awk '{h=$1; printf "%s-%s-4%s-a%s-%s", substr(h,1,8), substr(h,9,4), substr(h,13,3), substr(h,16,3), substr(h,19,12)}')}"
    cat > $NODE_DIR/nezha.yml <<EOF
client_secret: ${SECRET}
debug: true
disable_auto_update: true
disable_command_execute: true
disable_force_update: true
insecure_tls: false
report_delay: 3
server: ${S}
tls: true
uuid: ${U}
EOF
    chmod 0600 $NODE_DIR/nezha.yml
    (
        unset NZ_SERVER NZ_CLIENT_SECRET NZ_TLS NZ_UUID
        while true; do
            echo "[nezha] agent start ($S / $U)"
            $NODE_DIR/nezha-agent -c $NODE_DIR/nezha.yml >> $NODE_DIR/nezha.log 2>&1
            echo "[nezha] agent exited, retry in 30s"
            sleep 30
        done
    ) &
else
    echo "[nezha] NZ_SERVER / NZ_CLIENT_SECRET missing, probe disabled"
fi

# ---------- 2. sing-box vless-WS ----------
VUUID="${VLESS_UUID:-b1920360-8063-4876-bc5b-e290eca67105}"
VHOST="${VLESS_HOST:-hostless-nicebtpp.btppone.hidns.vip}"
VPATH="${VLESS_PATH:-/vless-hostless}"
cat > $NODE_DIR/sing-box.json <<EOF
{
  "log": { "level": "warn" },
  "inbounds": [
    {
      "type": "vless",
      "tag": "in-vless-ws",
      "listen": "127.0.0.1:${NODE_PORT}",
      "settings": { "clients": [ { "id": "${VUUID}" } ], "decryption": "none" },
      "streamSettings": {
        "network": "ws",
        "ws": { "path": "${VPATH}", "headers": { "Host": "${VHOST}" } }
      }
    }
  ],
  "outbounds": [ { "type": "direct", "tag": "direct" } ]
}
EOF
(
    while true; do
        echo "[sing-box] start (vless-WS 127.0.0.1:${NODE_PORT} ${VPATH})"
        $NODE_DIR/sing-box run -c $NODE_DIR/sing-box.json >> $NODE_DIR/sing-box.log 2>&1
        echo "[sing-box] exited, retry in 10s"
        sleep 10
    done
) &

# ---------- 3. cloudflared ----------
if [ -n "${CF_TUNNEL_TOKEN:-}" ]; then
    (
        while true; do
            echo "[cf] named tunnel start"
            $NODE_DIR/cloudflared tunnel --no-autoupdate --edge-ip-version auto --token "$CF_TUNNEL_TOKEN" >> $NODE_DIR/cloudflared.log 2>&1
            echo "[cf] tunnel exited, retry in 10s"
            sleep 10
        done
    ) &
    TUNNEL_URL="https://${VHOST}"
else
    (
        while true; do
            echo "[cf] quick tunnel start"
            $NODE_DIR/cloudflared tunnel --no-autoupdate --url "http://127.0.0.1:${NODE_PORT}" >> $NODE_DIR/cloudflared.log 2>&1 &
            CF_PID=$!
            # wait for the ephemeral URL to appear in the log
            for i in $(seq 1 30); do
                URL=$(grep -oE 'https://[a-z0-9-]+\.trycloudflare\.com' $NODE_DIR/cloudflared.log | tail -1)
                [ -n "$URL" ] && break
                sleep 2
            done
            [ -z "$URL" ] && { echo "[cf] no quick tunnel URL, restarting"; kill $CF_PID 2>/dev/null; sleep 5; }
            echo "[cf] quick tunnel: $URL"
            wait $CF_PID
            sleep 10
        done
    ) &
    TUNNEL_URL="(quick tunnel; see /sub)"
fi

# ---------- 4. static www (health + link) ----------
mkdir -p $WWW
echo "ok" > $WWW/health
VP_ENC=$(printf '%s' "$VPATH" | sed 's|/|%2F|g')
LINK="vless://${VUUID}@${VHOST}:443/?type=ws&security=tls&sni=${VHOST}&path=${VP_ENC}"
printf '%s\n' "$LINK" > $WWW/sub
cat > $WWW/index.html <<EOF
ok: probe+node stack
node: ${LINK}
EOF

# ---------- 5. PID 1: health responder on $PORT ----------
P="${PORT:-80}"
echo "[main] health responder on 0.0.0.0:${P}"
exec httpd -f -p "0.0.0.0:${P}" -h $WWW
