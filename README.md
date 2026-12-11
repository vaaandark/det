<div align="center">

<img src="docs/assets/icon.png" width="80" alt="det">

# det

跨平台 [Matrix](https://matrix.org) 客户端，单套 Flutter 代码覆盖 **Linux · Windows · Android · Web**。

[![build](https://github.com/vaaandark/det/actions/workflows/build.yml/badge.svg)](https://github.com/vaaandark/det/actions/workflows/build.yml)
[![release](https://img.shields.io/github/v/release/vaaandark/det)](https://github.com/vaaandark/det/releases/latest)
[![license](https://img.shields.io/badge/license-AGPL--3.0--or--later-blue.svg)](LICENSE)

[在线体验](https://vaaandark.top/det/) · [下载](#下载) · [特性](#特性) · [开发](#开发) · [功能对照](docs/cinny-parity.md) · [架构说明](docs/architecture.md)

</div>

## 下载

正式版本见 [GitHub Releases](https://github.com/vaaandark/det/releases)，`main` 分支最新构建见 [`latest`](https://github.com/vaaandark/det/releases/tag/latest)。

| 平台 | 下载 | 说明 |
| --- | --- | --- |
| **Android** | [`det-android.apk`](https://github.com/vaaandark/det/releases/latest/download/det-android.apk) | 固定 release keystore 签名，支持覆盖安装与应用内更新 |
| **Windows (x64)** | [`det-windows-x64.zip`](https://github.com/vaaandark/det/releases/latest/download/det-windows-x64.zip) | 解压运行 `det.exe`，支持应用内自动替换重启 |
| **Linux (x64)** | [`det-linux-x64.tar.gz`](https://github.com/vaaandark/det/releases/latest/download/det-linux-x64.tar.gz) | 解压运行 `./det`（音视频播放依赖系统 `libmpv`） |
| **Web (Wasm)** | [在线打开](https://vaaandark.top/det/) · [`det-web.zip`](https://github.com/vaaandark/det/releases/latest/download/det-web.zip) | GitHub Pages 自动部署（`dart2wasm` + `skwasm`，旧浏览器自动回退 JS）；也支持静态包自托管 |

## 特性

- **端到端加密**：四端内置 `vodozemac`（原生 FFI / Web WASM），支持交叉签名、密钥备份、SAS 表情验证、二维码验证与 Megolm 密钥导入导出。
- **消息与媒体**：Markdown / 代码块 / 剧透 / KaTeX、Telegram 风格链接预览、原图上传与画廊灯箱、桌面/Web 剪贴板粘贴与拖拽上传、语音录制与倍速播放、自定义表情与贴纸（MSC2545）、投票、位置、话题线程、批量转发与撤回。
- **通话**：内置 Matrix WebRTC 1:1 语音/视频通话（含画中画与前台浮窗），兼容 Jitsi 群组会议。
- **空间与发现**：Spaces 嵌套大厅、私聊独立分组、公开房间探索、全局与房间内搜索（兼容 E2EE 本地解密检索）、命令面板（`Ctrl/Cmd+K`）。
- **多端与安全**：多账号独立库隔离、4 套主题 × 明暗模式、气泡/消息流双排版、应用锁（PIN + 生物识别）、自定义代理、Android UnifiedPush 推送与系统分享/相册保存。

完整能力清单与 Cinny 对标进度见 [docs/cinny-parity.md](docs/cinny-parity.md)。

## 开发

依赖：Flutter `3.50+`（见 [`.flutter-version`](.flutter-version)）、Rust 工具链（编译 `flutter_vodozemac`），以及对应平台原生工具链（Linux 需 `clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev libmpv-dev`；Windows 需 VS 2022 C++；Android 需 Android SDK + JDK 17）。

```bash
make setup        # 安装依赖并生成 l10n
make run          # 运行 Linux 桌面端（Web: make run-web）
make check        # 格式检查 + flutter analyze + flutter test + 敏感串扫描
```

常用构建与验证命令：`make build-linux`、`make build-windows`（WSL 下 `make win-build`）、`make build-web`、`make apk`、`make smoke`、`make hooks`。全部目标见 [Makefile](Makefile)。

## 文档

- [docs/cinny-parity.md](docs/cinny-parity.md) — 与 `cinnyapp/cinny` 的逐项功能对照与路线图
- [docs/architecture.md](docs/architecture.md) — 模块分层、跨端桥接与存储设计
- [docs/windows-dev.md](docs/windows-dev.md) — WSL / Windows 本地构建与调试
- [docs/windows-text.md](docs/windows-text.md) — 打包字体策略与 Windows 文本渲染

## 许可

[AGPL-3.0-or-later](LICENSE)。内嵌字体与表情素材分别遵循 OFL（Inter、Noto Sans SC 子集）、CC-BY 4.0（Twemoji）与 MIT（emojibase-data）。
