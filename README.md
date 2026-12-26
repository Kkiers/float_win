# Float（Windows + Android）

本仓库同时包含 Float 的 Windows 桌面版、Android 手机端和跨设备同步服务器：

- **Windows 桌面版**：界面由 Flutter Web（`app/`）构建，Electron 外壳（`desktop/`、`web/`）负责窗口、悬浮球、双 SQLite 数据库和同步管理器。
- **Android 手机端**：根目录 `lib/`、`android/`、`assets/`、`test/` 是最新的手机端源码，保留了收藏星图、标签、AI 对话标题/高亮/改写分支、周期记录等本地功能，并加入了与 Windows 端一致的跨设备同步。
- **同步服务器**：`server/sync-server.mjs`，无第三方依赖，保存整机快照、revision、冲突检测所需状态和历史版本。

> Windows 端与手机最新版使用同源的收藏、标签、对话历史、高亮与改写分支界面，并通过桌面桥接层适配 Web/Electron 数据库。悬浮球窗口、录音/转写和系统集成仍保留 Windows 自己的 Electron 实现。

## 功能

### Android 手机端

- 悬浮球、文字/剪贴板/语音捕获、灵感瀑布流、搜索、日历、追问与周期记录
- **收藏星图**：收藏列表、星图节点拖动、星图连线、清单视图与排序
- **标签**：内置/自定义标签、手动标签、AI/本地自动分类与筛选
- **AI 对话增强**：跨灵感对话历史、自动/手动标题、消息荧光笔高亮、编辑并改写追问分支
- **跨设备同步**：通过同步服务器与 Windows 端同步整机数据快照

### Windows 桌面端

- 悬浮球（透明、置顶、不占任务栏）：点击展开径向菜单，拖拽移动
- 文字捕获、剪贴板捕获、灵感墙（瀑布流 / 收藏 / 日历）、追加与搜索
- **收藏星图、标签、自动分类**：与手机端共用同一套界面和数据模型
- **AI 对话增强**：对话历史、标题、高亮、编辑并改写追问分支
- 语音转写（内置 `whisper.cpp` tiny 模型）、月经周期模块
- **跨设备同步**：本地写入后自动上传，定时拉取云端更新，带冲突策略与本地/服务器双重备份

> 悬浮球菜单中的“截图”沿用原项目，仍为占位提示。同步范围不包含 AI API Key、同步令牌等本机偏好。

## 直接运行

### Windows

如果已拿到打包好的目录，直接运行：

```powershell
dist\Float-win32-x64\Float.exe
```

- 关闭主窗口只会隐藏到系统托盘；退出请右键托盘图标 → **退出 Float**
- 数据默认位于 `%APPDATA%\Float`（`captures.db`、`cycle.db`）
- 这是未签名的本地构建，首次运行可能触发 Windows SmartScreen 提示

### Android

已构建的 APK：`dist\Float-Android-sync.apk`。连接手机后覆盖安装：

```powershell
adb install -r -d dist\Float-Android-sync.apk
```

本 APK 使用 Android Debug 证书签名（与原手机上的 Float 证书一致）；如果另一台手机的旧版 Float 使用了不同签名，覆盖安装会被拒绝。此时需要先自行备份数据，再卸载旧版安装，或使用相同 keystore 重新签名。

## 从源码构建

### Windows 端

环境要求：Windows 10/11 x64、Node.js 22.12+、npm；修改 Flutter Web 界面时需要 Flutter SDK（本仓库已用 Flutter 3.44.4 验证）。

```powershell
npm install

# web/ 已包含编译好的前端，只打包可直接运行的程序：
npm run package
# 产物：dist\Float-win32-x64\Float.exe

# 修改 app/ 下的 Flutter Web 代码后：
npm run build:web
npm run package

# 开发模式（Electron）：
npm start
```

`package.mjs` 会把 `desktop/`、`web/`、`engine/`（whisper 可执行文件与模型）、必要依赖一起打包；`app/`、`server/`、`scripts/` 不会进入安装包。

### Android 端

环境要求：Flutter（已验证 3.44.4 / Dart 3.12.2）、Android SDK（已验证 platform/build-tools 36）、JDK 21。

```powershell
$env:JAVA_HOME = "D:\AndroidStudio\jbr"   # 改成本机 JDK 路径
flutter pub get
flutter build apk --release
# 产物：build\app\outputs\flutter-apk\app-release.apk
```

`android/gradle.properties` 关闭了 Kotlin 增量缓存，用于规避 Windows 上 Pub 缓存在 C 盘而项目在 D 盘时出现的 `RelocatableFileToPathConverter` 收尾报错。

### 调试

Windows 设置环境变量 `FLOAT_DEBUG_PORT=9333` 后启动，可用 `scripts/cdp.mjs` 调试：

```powershell
$env:FLOAT_DEBUG_PORT = '9333'
npm start
node scripts/cdp.mjs main "window.dfloat.call('syncStatus','')"
node scripts/cdp.mjs main --shot docs/screens/main.png
```

如果当前终端由 Electron 派生，启动独立 Electron 前需要先移除 `ELECTRON_RUN_AS_NODE`，否则 `electron.exe` 会按 Node.js 运行。

## 跨设备同步

同步由三部分组成：

1. **Android 同步客户端**（`lib/services/sync_service.dart`）：直接读写手机上的 `sqflite` 数据库，自动/手动上传与拉取
2. **Windows 同步管理器**（`desktop/main.js` + `desktop/db.js`）：本地写入后防抖上传、定时拉取，数据库自动迁移以支持新字段
3. **同步服务器**（`server/sync-server.mjs`）：`GET/PUT /api/state`，Bearer 令牌，revision 与内容哈希检测冲突，保留历史版本

### 1. 启动同步服务器

最快的方式（Windows PowerShell）：

```powershell
powershell -ExecutionPolicy Bypass -File server\run-local.ps1
```

脚本会：

- 首次运行生成随机同步令牌，保存在 `server\data\token.txt`（已加入 `.gitignore`）
- 在本机启动同步服务器，默认监听 `0.0.0.0:8787`
- 打印电脑本机地址、所有局域网地址和令牌，供两端填写

也可以手动指定令牌运行：

```powershell
$env:FLOAT_SYNC_TOKEN = "换成一个足够长的随机令牌"
node server\sync-server.mjs
# 默认监听 0.0.0.0:8787，状态保存在 server\data\state.json
```

部署到公网、HTTPS、Docker、Cloudflare Tunnel、Tailscale 等步骤见 [server/README.md](server/README.md)。

> 同一 WiFi 下使用 `http://<电脑局域网IP>:8787`。**不同 WiFi 或手机流量不能只靠局域网地址**，需要使用公网 HTTPS 地址，或 Tailscale / Cloudflare Tunnel 等私有加密隧道。Android 端已允许 HTTP 以支持局域网连接，公网访问请务必使用 HTTPS。

### 2. 配置手机端

打开 Float → 左侧抽屉 → **跨设备同步**：

- **启用同步**：打开
- **服务器地址**：同一 WiFi 下填写脚本打印的局域网地址，例如 `http://192.168.1.100:8787`
- **同步令牌**：与电脑端 `server\data\token.txt` / `FLOAT_SYNC_TOKEN` 相同
- **发生同步冲突时**：`询问我` / `本机优先` / `云端优先`
- 点 **保存**，再点 **立即同步**。保存后也会自动开始同步

### 3. 配置 Windows 端

打开 Float → 右上角设置 → 滑到 **跨设备同步**：

- **启用同步**：打开
- **服务器地址**：本机服务器填 `http://127.0.0.1:8787`，远程服务器填相同 HTTPS 地址
- **同步令牌**：与手机端一致
- **发生同步冲突时**：建议先用 `询问我`
- 点 **立即同步** 或 **保存**

### 行为说明

- Android/Windows 本地数据库写入后约 2.5 秒自动尝试同步；App 运行期间每 20 秒检查一次远端改动
- Android 回到前台、Windows 恢复焦点时会立即检查；拉取成功后灵感墙、周期页、对话历史会重新读取数据
- 首次同步：
  - 本机为空、云端有数据 → 自动拉取云端
  - 本机有数据、云端为空 → 自动上传
  - 两边都有数据且从未同步过 → 按冲突策略处理（默认“询问我”）
- 冲突策略为“询问我”时，自动同步会等待手动处理；点 **立即同步** 会出现对话框：**保留本机** 或 **采用云端**。“采用云端”前会先备份本机数据
- Windows 拉取覆盖前，本机快照备份到 `%APPDATA%\Float\sync-backups\`（保留最近 10 个）；Android 备份到应用文档目录的 `sync-backups`（同样保留最近 10 个）；服务器每次覆盖前把上一版存入 `DATA_DIR/history/`（默认保留 5 个）
- 错误（服务器连不上、令牌错误等）会记录在同步状态中，恢复网络/服务器后自动重试
- Android 系统可能在 App 进程被彻底关闭后暂停定时同步；重新打开 Float 会立即继续同步。悬浮球处理写入时，主界面存活期间由 20 秒定时任务补传

### 冲突与数据安全

同步是**整库快照**，不是逐条合并。两边离线期间各自新增数据后再同步：

- 选“保留本机”：本机快照覆盖云端；服务器保留上一版历史
- 选“采用云端”：云端快照覆盖本机；本机原数据先备份到 `sync-backups`
- 两边新增的记录可能使用相同主键 ID，快照覆盖时以被保留的一边为准

因此默认策略是“询问我”；如果更看重自动，请明确选择“本机优先”或“云端优先”。同步令牌是唯一凭证，请使用足够长的随机值，通过 HTTPS 传输。令牌以明文保存在 Windows 的 `%APPDATA%\Float\sync-config.json` 和 Android 的应用私有 SharedPreferences 中。

## 同步数据范围

`captures.db`（Android 为 schema version 7）：

- `captures`：正文、反应、来源、捕获时间、收藏时间、收藏备注、标签状态、标签生成时间
- `capture_appends`：想法下的追加块
- `chat_sessions`：会话、来源灵感 ID 集合、上下文、标题及来源、更新时间
- `chat_messages`：对话消息
- `chat_highlights`：消息荧光笔高亮
- `tags` / `capture_tags`：标签定义与灵感标签关联
- `favorite_nodes` / `favorite_links`：收藏星图节点坐标与连线
- `app_meta`：收藏星图布局版本等应用元数据

`cycle.db`：`period_episodes`、`day_records`、`cycle_settings`

快照仍使用 `format: 1` 和 `captures` / `cycle` 两个顶层分组。新表属于向后兼容的扩展字段：旧客户端发来的快照可以继续导入，缺失的新表按空表处理并补齐内置标签、布局元数据和周期默认设置；新客户端导出的完整快照会包含全部扩展数据。

## 仓库结构

```
lib/                 Android 手机端 Flutter/Dart 源码（含同步客户端与本地最新功能）
android/             Android 工程（Kotlin 插件、JNI whisper 库、Gradle 配置）
assets/              Android 内置资源（含 dontbesilent 对话技能）
test/                Android/Flutter 单测与同步测试
pubspec.yaml         Android 工程依赖
app/                 Windows 端 Flutter Web 界面源码（与手机最新版同源，适配 Web + Bridge）
desktop/             Electron 主进程、preload、双 SQLite 数据库、whisper 封装
  main.js            窗口、悬浮球、IPC、同步管理器
  db.js              SQLite（sql.js）双库、schema 迁移、快照导入导出
web/                 Windows 端编译后的 Flutter Web 产物
engine/              whisper.cpp Windows 可执行文件与 tiny 模型
server/              同步服务器与本地启动脚本 run-local.ps1、Docker 配置
scripts/             构建、打包、CDP 调试、Windows 同步数据库测试
docs/screens/        截图
```

## 测试

```powershell
# Android/Flutter 全量测试（含同步快照、服务层、冲突、数据库迁移）
flutter test

# 真实 Node 同步服务器 + Android 同步客户端端到端测试（默认跳过）
$env:FLOAT_RUN_SERVER_E2E = '1'
flutter test test/sync_server_e2e_test.dart

# Windows 旧数据库迁移、完整快照导入导出、旧快照兼容
npm run test:sync-db
```

同步快照测试覆盖：首次上传、增量上传、拉取后 UI 数据版本递增、本地备份、冲突询问/本机优先/云端优先、409 冲突、损坏快照不覆盖本机、令牌错误、收藏/标签/星图/对话标题/高亮往返保留等。

## License

原 `Kkiers/Float` 仓库未附带许可证文件，本仓库也未额外声明开源许可证。界面与 Android 源码来自原 Float 项目及本机本地版本；在公开再分发前，请先确认原作者对代码的授权范围。
