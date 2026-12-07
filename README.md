# hostless-node

Hostless Cloud（hostless.cloud）免费池上的 **哪吒探针 + 代理节点** 一体栈。

## 组成
- **nezha-agent v2.4.0**：出站长连接注册到哪吒面板（`NZ_SERVER` / `NZ_CLIENT_SECRET`）
- **sing-box v1.14.8**：vless + WebSocket，监听 `127.0.0.1:8001`（`NODE_PORT` 可调）
- **cloudflared**：CF 命名隧道（`CF_TUNNEL_TOKEN`，ingress 指到 `localhost:8001`）；没给 token 时退回 quick tunnel（`*.trycloudflare.com`，每次重启换域）
- **busybox httpd**：`$PORT` 健康检查 + `/sub`（节点链接）

## 环境变量（在 Hostless 面板 App → Settings 设置，密钥标 secret）
| 变量 | 默认 | 说明 |
| --- | --- | --- |
| `NZ_SERVER` | — | 哪吒面板地址，如 `nezhav2.btppone.hidns.vip`（缺端口自动补 :443） |
| `NZ_CLIENT_SECRET` | — | 面板密钥（**secret**） |
| `NZ_UUID` | 由 secret 派生 | 机器行 UUID，固定后重建容器不换行 |
| `VLESS_UUID` | `b1920360-…` | 客户端 vless UUID |
| `VLESS_HOST` | `hostless-nicebtpp.btppone.hidns.vip` | 隧道对外域名 |
| `VLESS_PATH` | `/vless-hostless` | WS 路径 |
| `NODE_PORT` | `8001` | 容器内 WS 监听端口（与隧道 ingress 一致） |
| `CF_TUNNEL_TOKEN` | — | CF 命名隧道 token（**secret**）；缺省走 quick tunnel |

节点链接：部署后 `https://<app-url>/sub` 直接可复制。
