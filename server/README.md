# Float Sync Server

一个单用户、零第三方依赖的同步服务器，用于 Float 的跨设备数据同步。它只保存**一份整机快照**（7 张表的数据）和版本号，配合 Windows 端（以及今后改造后的 Android 端）使用。

- 运行时：Node.js 20+
- 无需安装依赖：`server/` 里只有 `sync-server.mjs` 和 Docker 文件
- 数据目录默认：`server/data/`（可用 `DATA_DIR` 修改）
- 提供 Dockerfile 和 docker-compose.yml

## 协议

所有 `/api/state` 请求都需要：

```
Authorization: Bearer <FLOAT_SYNC_TOKEN>
```

### `GET /health`

不需要令牌，返回 `{"ok":true,"service":"float-sync"}`。

### `GET /api/state`

返回当前快照：

```json
{
  "ok": true,
  "revision": 7,
  "updatedAt": 1798306581465,
  "deviceName": "SZNB-ZNT-14800A",
  "snapshot": { "format": 1, "app": "float", "captures": {}, "cycle": {} }
}
```

可选 `?rev=N`：如果当前版本正是 `N`，服务器返回轻量响应（不再发送快照）：

```json
{ "ok": true, "revision": 7, "updatedAt": 1798306581465, "deviceName": "...", "unchanged": true }
```

Windows 客户端用这个参数避免每 20 秒重复下载大快照。

### `PUT /api/state`

请求体：

```json
{
  "baseRevision": 7,
  "deviceName": "My PC",
  "snapshot": { "format": 1, "app": "float", "captures": {}, "cycle": {} }
}
```

- `baseRevision` 必须等于服务器当前 `revision`，否则返回 `409 Conflict`：

  ```json
  { "ok": false, "error": "conflict", "revision": 7, "updatedAt": 0, "deviceName": "..." }
  ```

- 成功返回 `{ "ok": true, "revision": 8, "updatedAt": ... }`
- 快照必须包含 `captures` 和 `cycle` 下全部 7 张表的数组（与 `desktop/db.js` 的 `SYNC_TABLES` 对应）
- 覆盖前会把上一版写入 `DATA_DIR/history/<revision>.json`（默认保留最近 5 个）
- 请求体上限由 `MAX_BODY_MB` 控制（默认 64 MB）；超限返回 413

运行数据文件：

- `DATA_DIR/state.json`：当前快照（权限尽量设为 0600）
- `DATA_DIR/history/`：历史版本（每个被覆盖的版本一个 JSON）
- 若 `state.json` 损坏，服务器会报错退出，而不会当空数据启动，以免误触发其他设备的“云端为空”逻辑

## 快速开始（Node 直接运行）

Windows 本机最简单的方式是运行仓库自带脚本：

```powershell
powershell -ExecutionPolicy Bypass -File server\run-local.ps1
```

脚本会在 `server\data\token.txt` 生成并复用随机令牌，自动设置 `FLOAT_SYNC_TOKEN` / `PORT` / `DATA_DIR`，打印本机地址、局域网地址和令牌后启动服务器。下面是手动启动与部署方式。

生成令牌：

```bash
node -e "console.log(require('crypto').randomBytes(24).toString('base64url'))"
```

启动：

```bash
# Linux/macOS
FLOAT_SYNC_TOKEN='你的长随机令牌' PORT=8787 DATA_DIR=/var/lib/float-sync node server/sync-server.mjs

# Windows PowerShell
$env:FLOAT_SYNC_TOKEN='你的长随机令牌'
$env:PORT='8787'
node server\sync-server.mjs
```

默认监听 `0.0.0.0:8787`。本机测试：

```bash
curl http://127.0.0.1:8787/health
curl -H "Authorization: Bearer 你的令牌" http://127.0.0.1:8787/api/state
```

在 Float 设置页填 `http://127.0.0.1:8787` 和令牌即可。

Windows 上首次运行如被防火墙拦截，需要允许 Node/端口入站；要让局域网其他设备访问，地址用 `http://<这台电脑的局域网IP>:8787`。

## Docker

```bash
cd server
cp .env.example .env
# 编辑 .env，设置 FLOAT_SYNC_TOKEN
docker compose up -d --build
docker compose logs -f
```

数据保存在命名卷 `float-sync-data`（容器内 `/data`）。备份卷：

```bash
docker run --rm -v float-sync-data:/data -v "$PWD":/backup alpine \
  tar czf /backup/float-sync-data.tgz -C /data .
```

或者直接运行镜像：

```bash
docker build -t float-sync .
docker run -d --name float-sync -p 8787:8787 \
  -e FLOAT_SYNC_TOKEN='你的长随机令牌' \
  -v float-sync-data:/data float-sync
```

> 上面 `docker-compose.yml` 里用 `${FLOAT_SYNC_TOKEN:?set FLOAT_SYNC_TOKEN in .env}`，所以 `.env` 没设置令牌时 compose 会报错而不是启动一个空令牌服务。

## 让不同网络的设备都能访问（HTTPS）

**重要：手机/电脑在另一个 WiFi、蜂窝网络时，`http://192.168.x.x` 或 `http://127.0.0.1` 是访问不到的。** 必须有一个两端都能访问的地址，并且建议/通常要求 HTTPS。

### 方案 A：VPS + Docker + Caddy（推荐）

有公网 IP 的 VPS：

1. 在服务器上安装 Docker、Caddy
2. `git clone` 本仓库（或只复制 `server/`），配置 `.env`（`FLOAT_SYNC_TOKEN`），`docker compose up -d --build`
3. 域名 A/AAAA 记录指向 VPS，`/etc/caddyfile`：

   ```caddy
   sync.example.com {
       reverse_proxy 127.0.0.1:8787
   }
   ```

4. Caddy 自动申请 Let's Encrypt 证书；开放 80/443，**不要直接把 8787 暴露到公网**
5. 在 Float 设置页填 `https://sync.example.com`

### 方案 B：自带 TLS（不用反向代理）

服务器直接监听 HTTPS：

```bash
FLOAT_SYNC_TOKEN='...' \
TLS_CERT=/etc/ssl/float/fullchain.pem \
TLS_KEY=/etc/ssl/float/privkey.pem \
PORT=8787 node server/sync-server.mjs
```

设置页填 `https://你的域名:8787`（服务器证书必须被 Windows 信任）。此方式需要自行处理证书续期。

### 方案 C：Cloudflare Tunnel（家里没公网 IP）

在运行同步服务器的机器上安装 `cloudflared`：

```bash
cloudflared tunnel --url http://127.0.0.1:8787
```

它会给出一个临时 `https://xxxx.trycloudflare.com` 地址，把它填进 Float。临时隧道重启后地址会变化；长期使用请创建命名隧道并绑定自己的域名：

```bash
cloudflared tunnel login
cloudflared tunnel create float-sync
cloudflared tunnel route dns float-sync sync.example.com
cloudflared tunnel run --url http://127.0.0.1:8787 float-sync
```

无需路由器端口映射，适合电脑位于 NAT/动态 IP 后。

### 方案 D：Tailscale（只给自己的设备用）

在手机、电脑和服务器上安装 Tailscale 并登录同一 tailnet，然后：

- 直接用 Tailscale 分配的私有 IP 访问 `http://100.x.x.x:8787`（不暴露公网），或
- 在服务器上 `tailscale serve --bg 8787` 提供带 TLS 的私有 MagicDNS 地址

只有 tailnet 内设备能访问，安全边界更清楚；Windows 端可使用对应的 `https://<机器名>.<tailnet>.ts.net` 地址。

### 家里 Windows 电脑直接做服务器？

如果只有家庭宽带：

- 公网 IP + 路由器端口转发 8787 → 电脑 8787 + 电脑防火墙放行，且 IP 不常变；很多运营商是 CGNAT，端口转发出不去
- 更稳妥的是 Cloudflare Tunnel（方案 C）或 Tailscale（方案 D），不需要公网 IP
- 直接用 HTTP 会把令牌和数据暴露在明文流量中；家庭局域网可以临时测试，跨公网务必 HTTPS

## 环境变量

| 变量 | 默认 | 说明 |
| --- | --- | --- |
| `PORT` | `8787` | 监听端口 |
| `HOST` | `0.0.0.0` | 监听地址 |
| `DATA_DIR` | `server/data` | 状态与历史目录 |
| `FLOAT_SYNC_TOKEN` | 无（必填） | 访问令牌；所有 `/api/state` 请求需 `Authorization: Bearer <token>` |
| `MAX_BODY_MB` | `64` | 请求体上限（MB） |
| `HISTORY_KEEP` | `5` | 保留的历史版本数 |
| `TLS_CERT` / `TLS_KEY` | 无 | 同时提供时直接启用 HTTPS |

## 安全注意事项

- 这是**单用户**服务：一个令牌对应一份快照。任何拿到令牌的人都可以读取和覆盖全部数据
- 令牌长度要足够（建议至少 32 字节随机数），不要复用其他密码
- 公网部署必须用 HTTPS；建议使用防火墙/安全组只开放 80/443（通过 Caddy/Nginx），或只通过 Tailscale/Cloudflare Tunnel 访问
- 令牌在 Windows 客户端明文保存在 `%APPDATA%\Float\sync-config.json`；服务器端只从环境变量读取，不写入状态文件
- 服务器不提供速率限制和多用户隔离；这是个人工具
- 定期备份 `DATA_DIR`（或 Docker 卷）；服务器历史只保留最近 5 个版本，不是长期归档
- `state.json` 保留完整同步快照（包含聊天内容、经期记录等隐私数据），请限制数据目录权限

## 和 Windows 端配合

Windows 端的同步管理器在 `desktop/main.js`：

- 保存设置：`sync-config.json`
- 保存基线：`sync-state.json`（`lastRevision`、`lastHash`）
- 本地写入数据库后约 2.5 秒尝试同步，定时 20 秒检查，启动后约 0.8 秒检查
- 采用“快照 + SHA-256 脏检测”，请求 `GET /api/state?rev=当前版本` 以避免无变化时重复下载
- 云端先变且本地无修改：直接拉取
- 本地先变且云端无修改：直接推送
- 两边都变：根据策略 `ask` / `local` / `remote` 处理；`ask` 时停在冲突状态，等待用户在设置页“立即同步”对话框中选择
- 拉取前备份本机快照到 `%APPDATA%\Float\sync-backups\`；推送/覆盖前服务器保留历史
- 令牌或服务器地址改变会重置同步基线，下一次同步按“从未同步”逻辑重新判断（本机与云端都有数据时会按冲突策略处理）

## Android 端

Android 端已实现同样的 `GET/PUT /api/state` 同步协议：在 Float 左侧抽屉进入「跨设备同步」，填写与电脑端相同的服务器地址和令牌即可。手机端快照包含收藏星标与连线、标签、对话标题/上下文/高亮、周期记录等完整数据。升级安装需要与旧版使用相同签名；签名不一致时请先备份数据，避免直接卸载导致应用私有数据被清空。详见仓库根目录 README 的「跨设备同步」。
