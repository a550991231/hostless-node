#!/bin/sh
# Hostless node stack (runtime-download flavour):
#   1. Nezha v2 agent   (probe, outbound gRPC)
#   2. sing-box vless-WS (node on :8001)
#   3. cloudflared      (named tunnel token; quick tunnel fallback)
#   4. busybox httpd    on $PORT: /health /sub /diag
set -u

NODE_DIR=/tmp/node
WWW=$NODE_DIR/www
NODE_PORT="${NODE_PORT:-8001}"
DIAG=$WWW/diag

mkdir -p $WWW

# --- pick arch ---
case "$(uname -m)" in
    aarch64|arm64) A=arm64 ;;
    *)             A=amd64 ;;
esac

dl() {  # dl <output> <url>
    [ -s "$1" ] && return 0
    echo "[dl] $2" >> $DIAG
    if curl -fsSL --max-time 240 -o "$1.part" "$2"; then
        mv "$1.part" "$1"; chmod 0755 "$1"; echo "[dl] ok $(basename "$1")" >> $DIAG
    else
        echo "[dl] FAIL $(basename "$1") rc=$?" >> $DIAG
        rm -f "$1.part"
    fi
}

: > $DIAG
# --- binaries (runtime download; build stays tiny) ---
if [ ! -x $NODE_DIR/nezha-agent ]; then
    dl /tmp/agent.zip "https://github.com/nezhahq/agent/releases/download/v2.4.0/nezha-agent_linux_${A}.zip"
    if [ -s /tmp/agent.zip ]; then unzip -qo /tmp/agent.zip -d $NODE_DIR && chmod 0755 $NODE_DIR/nezha-agent; fi
fi
if [ ! -x $NODE_DIR/sing-box ]; then
    dl /tmp/sb.tar.gz "https://github.com/SagerNet/sing-box/releases/download/v1.14.8/sing-box-1.14.8-linux-${A}-musl.tar.gz"
    if [ -s /tmp/sb.tar.gz ]; then tar -xzf /tmp/sb.tar.gz -C /tmp && mv /tmp/sing-box-*/sing-box $NODE_DIR/sing-box && chmod 0755 $NODE_DIR/sing-box; fi
fi
dl $NODE_DIR/cloudflared "https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-${A}"

# ---------- 1. Nezha agent ----------
SERVER="${NZ_SERVER:-}"
SECRET="${NZ_CLIENT_SECRET:-}"
if [ -n "$SERVER" ] && [ -n "$SECRET" ] && [ -x $NODE_DIR/nezha-agent ]; then
    case "$SERVER" in *:*) S="$SERVER" ;; *) S="${SERVER}:443" ;; esac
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
    ( while true; do
        echo "[nezha] start ($S / $U)" >> $DIAG
        $NODE_DIR/nezha-agent -c $NODE_DIR/nezha.yml >> $NODE_DIR/nezha.log 2>&1
        sleep 30
      done ) &
else
    echo "[nezha] disabled (binary or env missing)" >> $DIAG
fi

# ---------- 2. sing-box ----------
VUUID="${VLESS_UUID:-b1920360-8063-4876-bc5b-e290eca67105}"
VHOST="${VLESS_HOST:-hostless-nicebtpp.btppone.hidns.vip}"
VPATH="${VLESS_PATH:-/vless-hostless}"
LINK="vless://${VUUID}@${VHOST}:443/?type=ws&security=tls&sni=${VHOST}&path=$(printf '%s' "$VPATH" | sed 's|/|%2F|g')"
printf '%s\n' "$LINK" > $WWW/sub
printf 'ok\n' > $WWW/health
printf 'probe+node stack\nnode: %s\n' "$LINK" > $WWW/index.html

if [ -x $NODE_DIR/sing-box ]; then
    cat > $NODE_DIR/sing-box.json <<EOF
{
  "log": { "level": "info" },
  "inbounds": [ { "type": "vless", "tag": "in-vless-ws", "listen": "0.0.0.0", "listen_port": ${NODE_PORT},
      "transport": { "type": "ws", "path": "${VPATH}" },
      "users": [ { "uuid": "${VUUID}" } ] } ],
  "outbounds": [ { "type": "direct", "tag": "direct" } ]
}
EOF
    ( while true; do
        echo "[sing-box] start :${NODE_PORT} ${VPATH}" >> $DIAG
        $NODE_DIR/sing-box run -c $NODE_DIR/sing-box.json >> $NODE_DIR/sing-box.log 2>&1
        echo "[sing-box] exited, retry 10s" >> $DIAG
        sleep 10
      done ) &
else
    echo "[sing-box] binary missing" >> $DIAG
fi

# ---------- 3. cloudflared ----------
if [ -x $NODE_DIR/cloudflared ]; then
    if [ -n "${CF_TUNNEL_TOKEN:-}" ]; then
        ( while true; do
            echo "[cf] named tunnel start" >> $DIAG
            $NODE_DIR/cloudflared tunnel --no-autoupdate --edge-ip-version auto run --token "$CF_TUNNEL_TOKEN" >> $NODE_DIR/cloudflared.log 2>&1
            echo "[cf] exit, retry 10s" >> $DIAG
            sleep 10
          done ) &
    else
        echo "[cf] no CF_TUNNEL_TOKEN" >> $DIAG
    fi
else
    echo "[cf] binary missing" >> $DIAG
fi

# ---------- 4. PID1: httpd ----------
P="${PORT:-80}"
echo "[main] httpd on 0.0.0.0:${P}" >> $DIAG
exec httpd -f -p "0.0.0.0:${P}" -h $WWW
