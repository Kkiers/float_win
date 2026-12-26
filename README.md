# Float for Windows

Float 的 Windows 桌面版。界面来自原 Android 应用的 Flutter 代码（`app/`，编译为 Flutter Web），外壳使用 Electron（`desktop/`），并补充了跨设备同步的 Windows 端实现和独立的同步服务器（`server/`）。

> **手机端说明**：原 Android 版 Float 还没有同步客户端代码。装上这个 Windows 版本和同步服务器后，**电脑可以和服务器互通**；但要让你手机上已有的 Float 数据也自动同步，需要重新构建 Android 端（见文末「手机端同步现状」）。

## 功能

- 悬浮球（透明、置顶、不占任务栏）：点击展开径向菜单，拖拽移动
- 文字捕获：选中文字/输入想法，自动带入剪贴板内容
- 剪贴板捕获：自动读取剪贴板文本并保存
- 灵感墙：瀑布流 / 日历视图，支持搜索、详情与追加
- AI 对话：通过 DeepSeek 或任意 OpenAI 兼容接口
- 语音输入：录音后由内置 `whisper.cpp`（tiny 模型）转写
- 月经周期模块：经期记录、周期设置
- **跨设备同步（新增）**：通过自建/公网 HTTPS 同步服务器，在 Windows 端与服务器之间同步整机数据快照，带冲突处理和备份

> 悬浮球菜单中的“截图”沿用原项目，仍为占位提示（原 Android 版也是占位实现）。同步范围不包含 AI 设置/API Key 等本地偏好。

## 直接运行（便携版）

如果已拿到打包好的目录，直接运行：

```
dist\Float-win32-x64\Float.exe
```

- 关闭主窗口只会隐藏到系统托盘，悬浮球和托盘继续运行；退出请右键托盘图标 → **退出 Float**
- 数据默认位于 `%APPDATA%\Float`（`captures.db`、`cycle.db`）
- 这是未签名的本地构建，首次运行可能触发 Windows SmartScreen 提示（选择“更多信息 → 仍要运行”）；整个目录约 530 MB，主要是 Electron 和本地 whisper 模型

## 从源码构建

环境要求：Windows 10/11 x64、Node.js 22.12+（本机使用 24.18 验证）、npm（可选 Flutter SDK）。

```powershell
npm install

# web/ 已经包含编译好的前端。只打包可直接运行：
npm run package
# 产物: dist\Float-win32-x64\Float.exe

# 修改了 app/ 下的 Flutter 代码后，需要 Flutter SDK（建议 3.50+）：
$env:Path = "D:\path\to\flutter\bin;$env:Path"   # 或设置 FLUTTER_BIN
npm run build:web
npm run package

# 开发模式（Electron）：
npm start
```

`package.mjs` 会把 `desktop/`、`web/`、`engine/`（whisper 可执行文件与模型）、必要依赖一起打包；`app/`、`server/`、`scripts/` 不会进入安装包。`engine/models/ggml-tiny.bin` 约 74 MB。

### 调试

设置环境变量 `FLOAT_DEBUG_PORT=9333` 启动后，可用 `scripts/cdp.mjs` / `scripts/cdp-input.mjs` 通过 Chrome DevTools Protocol 操作/截图：

```powershell
$env:FLOAT_DEBUG_PORT = '9333'
Start-Process .\dist\Float-win32-x64\Float.exe
node scripts/cdp.mjs main "window.dfloat.call('info','')"
node scripts/cdp.mjs main --shot docs/screens/main.png
```

## 跨设备同步

同步由三部分组成：

1. Windows 客户端里的同步管理器（`desktop/main.js`）：检测本地数据库变化、定时拉取、推送到服务器
2. 同步服务器（`server/sync-server.mjs`）：保存一份整机快照，带版本号、冲突检测（409）和历史版本
3. 其他客户端：需要实现同样的 HTTP 协议（目前已有 Windows 端，Android 端尚未改造）

### 1. 启动同步服务器

本地测试最快的方式：

```powershell
$env:FLOAT_SYNC_TOKEN = "换成一个足够长的随机令牌"
node server\sync-server.mjs
# 默认监听 0.0.0.0:8787，状态保存在 server\data\state.json
```

部署到公网、HTTPS、Docker、Cloudflare Tunnel、Tailscale 等完整步骤见 [server/README.md](server/README.md)。

> 同一 WiFi 下可以临时用 `http://<电脑局域网IP>:8787`；**不同网络（不同 WiFi、手机流量）不能只靠局域网地址**，必须是两台设备都能访问的公网地址（HTTPS），或通过 Tailscale/Cloudflare Tunnel 这类私有/加密隧道暴露。详见下文。

### 2. 在电脑端配置

打开 Float → 右上角设置 → 滑到 **跨设备同步**：

- **启用同步**：打开
- **服务器地址**：如 `https://sync.example.com` 或测试时的 `http://127.0.0.1:8787`（程序会自动补 `/api/state`）
- **同步令牌**：与服务器环境变量 `FLOAT_SYNC_TOKEN` 相同
- **发生同步冲突时**：`询问我` / `本机优先` / `云端优先`
- 点 **立即同步** 或 **保存**。保存后会很快自动开始同步

行为说明：

- 本地数据库发生写入后约 2.5 秒自动尝试同步；常规定时检查 20 秒一次
- 首次同步时：
  - 本机为空、云端有数据 → 自动拉取云端
  - 本机有数据、云端为空 → 自动上传
  - 两边都有数据且从未同步过 → 按冲突策略处理（默认“询问我”）
- 冲突策略为“询问我”时，自动同步会停下来等你手动处理；点 **立即同步** 会出现对话框：**保留本机** 或 **采用云端**（“采用云端”前会先备份电脑当前数据）
- 每次拉取覆盖电脑本地前，当前数据会备份到 `%APPDATA%\Float\sync-backups\`（保留最近 10 个）；服务器每次覆盖前会把上一版存入 `DATA_DIR/history/`（默认保留 5 个）
- 状态会显示在设置页，也会出现在托盘菜单（同步：已同步 / 有冲突 / 同步失败）
- 错误（服务器暂时连不上、令牌错误等）会自动重试；恢复网络/服务器后会自动恢复正常
- 在另一台设备改了数据，Windows 端最迟约 20 秒自动拉取；主窗口在后台时会自动刷新页面，在前台时会延迟到失焦或隐藏后刷新（灵感墙也会通过 dataVersion 轮询刷新）

### 3. 冲突与数据安全

同步是 **整库快照**，不是逐条合并。两边在离线期间各自新增数据后再同步：

- 选“保留本机”：本机快照覆盖云端；服务器保留上一版历史
- 选“采用云端”：云端快照覆盖本机；本机原数据先备份到 `sync-backups`
- 两边新增的行可能使用相同主键 ID，快照覆盖时以被保留的那一边为准；被覆盖的一边只能从历史/备份恢复内容

因此默认策略是“询问我”；如果更看重自动，请明确选择“本机优先”或“云端优先”并自行承担覆盖。同步令牌是唯一凭证，请使用足够长的随机值，并通过 HTTPS 传输。令牌以明文保存在 `%APPDATA%\Float\sync-config.json`。更多安全说明见 [server/README.md](server/README.md)。

## 局域网服务器能否实现连通？

- **同一个 WiFi / 局域网**：可以。服务器跑在电脑上，手机和电脑都访问 `http://电脑局域网IP:8787`（服务器必须监听 `0.0.0.0`）。
- **不同 WiFi、手机流量**：只设置“本地服务器”不够，因为手机无法访问你电脑的局域网 IP。需要：
  - 有公网 IP 的服务器/VPS，配 HTTPS（推荐 Caddy/Nginx/自带 TLS）
  - 或 Cloudflare Tunnel（把本地 8787 映射到临时/固定 HTTPS 域名）
  - 或 Tailscale（手机和电脑装同一 tailnet，用私有地址/证书；不开公网端口）
- 仅让电脑和服务器同步，不需要手机端参与；要让手机上的 Float 一起同步，手机端也需要有同步客户端（见下）。

## 手机端同步现状（重要）

这个仓库目前包含 Windows 端和同步服务器，**不包含已改造的 Android APK**。原 `Kkiers/Float` Android 客户端没有同步代码，因此：

- 安装这个 Windows 版并部署服务器后，**电脑的数据可以备份到服务器，也可以从服务器恢复**；
- 但手机上现有 Float 里新产生的数据不会自动上传，电脑上看不到；电脑上的新数据也不会自动出现在手机；
- 要实现真正的手机 ↔ 电脑互通，需要修改 Android 端源码，加入本项目相同的同步协议（`GET/PUT /api/state`，整库快照、令牌、冲突策略），然后重新打包安装 Android 应用。

Android 端改造的现实约束：

- 安装包升级要求新 APK 与原安装签名一致。如果你没有原来的签名密钥，就需要卸载旧版再装新版；**卸载一般会清空应用私有数据（灵感、周期记录等）**，请先自行确认是否能导出/备份
- 原项目 `android/app/build.gradle` 的 release 使用 `signingConfigs.debug`；如果手机上的版本是别人构建的，你未必能拿到对应的 debug keystore
- 本机当前环境缺少完整的 Android SDK/命令行工具，也没有原始签名密钥，因此本次没有直接构建和验证 Android APK

可行的后续方案：

1. 你提供原始签名 keystore（及密码）和 Android SDK 环境（或允许安装 SDK 工具），再在 Android 端实现同一套同步并构建可原地升级的 APK；或者
2. 接受“全新安装”新 Android 版（旧手机数据可能需要人工记录/导出），再开始手机同步；或者
3. 先用 Windows 端作为主要记录端，手机端改造后续再做

> 同步服务本身不依赖 Android 端：任何能按协议访问 `/api/state` 的客户端都可以接入。

## 仓库结构

```
app/                 Flutter 前端源码（由原 Float 移植，适配 Web + Bridge）
desktop/             Electron 主进程、preload、双 SQLite 数据库、whisper 封装
  main.js            窗口、悬浮球、IPC、同步管理器
  db.js              SQLite（sql.js）双库：captures.db / cycle.db；快照导入导出
  preload.js         暴露 window.dfloat.call(method, payload)
  whisper.js         调用 whisper-cli.exe 转写
web/                 编译后的 Flutter Web 产物（已包含在仓库中）
engine/              whisper.cpp Windows 可执行文件与 tiny 模型
scripts/             build-web.mjs / package.mjs / CDP 调试辅助
server/              独立同步服务器（Node.js，无第三方依赖，含 Docker 文件）
```

### 数据模型与同步范围

`captures.db`：`captures`、`capture_appends`、`chat_sessions`、`chat_messages`  
`cycle.db`：`period_episodes`、`day_records`、`cycle_settings`

同步快照格式：

```json
{
  "format": 1,
  "app": "float",
  "captures": {
    "captures": [],
    "capture_appends": [],
    "chat_sessions": [],
    "chat_messages": []
  },
  "cycle": {
    "period_episodes": [],
    "day_records": [],
    "cycle_settings": []
  }
}
```

同步状态和配置保存在 `%APPDATA%\Float\sync-config.json`、`sync-state.json`，备份在 `sync-backups/`。

## 测试建议

1. 用全新 `%APPDATA%\Float` 启动 Windows 端，添加几条捕获
2. 启动本地同步服务器（设置 `FLOAT_SYNC_TOKEN`）
3. 在设置页填入 `http://127.0.0.1:8787`、令牌并启用，应看到首次上传（云端为空）
4. 用另一台设备/另一个客户端（或 `PUT /api/state`）提交新版本，等待约 20 秒，确认 Windows 端自动拉取
5. 两边各改一次后手动同步，验证冲突对话框、`sync-backups/` 与服务器 `history/`
6. 停止服务器，确认设置页/托盘显示错误；重启服务器后等待自动恢复

## License

原 `Kkiers/Float` 仓库未附带许可证文件，本仓库也未额外声明开源许可证。界面来自原 Float 项目；在公开再分发前，请先确认原作者对代码的授权范围。
