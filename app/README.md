# Float Windows 前端（Flutter）

这是 `float_win` 的 Flutter 前端源码，由原 `Kkiers/Float` 的 Flutter 界面移植到 Flutter Web，并通过 `window.dfloat` bridge 调用 Electron 外壳的能力。

- 构建：在仓库根目录运行 `npm run build:web`（需要 Flutter SDK 3.50+，可用 `FLUTTER_BIN` 指定）
- 产物：`web/`（已提交在仓库中）
- Electron 主进程、同步服务器与完整说明见仓库根目录 [README.md](../README.md)

手机端需要另行改造并打包，当前仓库没有包含 Android 同步客户端。
