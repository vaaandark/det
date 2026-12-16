<div align="center">

<img src="docs/assets/icon.png" width="80" alt="det">

# det

跨平台 [Matrix](https://matrix.org) 客户端，单套 Flutter 代码覆盖 **Linux · Windows · Android · Web**。

[![build](https://github.com/vaaandark/det/actions/workflows/build.yml/badge.svg)](https://github.com/vaaandark/det/actions/workflows/build.yml)
[![release](https://img.shields.io/github/v/release/vaaandark/det)](https://github.com/vaaandark/det/releases/latest)
[![license](https://img.shields.io/badge/license-AGPL--3.0--or--later-blue.svg)](LICENSE)

[在线体验](https://vaaandark.top/det/) · [截图](#界面预览) · [下载](#下载) · [特性](#特性) · [开发与测试](#开发与测试) · [协议支持](docs/protocol-support.md) · [架构](docs/architecture.md) · [更新日志](CHANGELOG.md)

</div>

## 界面预览

| 桌面端（浅色） | 桌面端（深色） |
| --- | --- |
| <img src="docs/screenshots/desktop-light.png" alt="det 桌面端浅色三栏界面" width="100%"> | <img src="docs/screenshots/desktop-dark.png" alt="det 桌面端深色三栏界面" width="100%"> |

| 移动端房间列表 | 移动端端到端加密会话 |
| :---: | :---: |
| <img src="docs/screenshots/mobile-rooms.png" alt="det 移动端房间列表" width="280"> | <img src="docs/screenshots/mobile-chat.png" alt="det 移动端端到端加密聊天" width="280"> |

## 下载

正式版本见 [GitHub Releases](https://github.com/vaaandark/det/releases)（仅从已通过全量门禁的 `v*` tag 发布，附带 `SHA256SUMS` 与 GitHub SLSA 构建来源证明）。

| 平台 | 下载 | 说明 |
| --- | --- | --- |
| **Android** | [`det-android-arm64.apk`](https://github.com/vaaandark/det/releases/latest/download/det-android-arm64.apk) · [`det-android.apk`](https://github.com/vaaandark/det/releases/latest/download/det-android.apk) | 固定 release keystore 签名（系统覆盖安装强制校签），提供分 ABI 与通用包，支持应用内更新、长按会话快捷方式与通知栏直接回复 |
| **Windows (x64)** | [`det-windows-x64.zip`](https://github.com/vaaandark/det/releases/latest/download/det-windows-x64.zip) | 解压运行 `det.exe`，支持 `SHA256SUMS` 校验后原地热替换重启 |
| **Linux (x64)** | [`det-linux-x64.tar.gz`](https://github.com/vaaandark/det/releases/latest/download/det-linux-x64.tar.gz) | 解压运行 `./det`（音视频播放依赖系统 `libmpv`，密钥库依赖 `libsecret`） |
| **Web** | [在线打开](https://vaaandark.top/det/) · [`det-web.zip`](https://github.com/vaaandark/det/releases/latest/download/det-web.zip) | GitHub Pages 自动部署（JS 编译 + CanvasKit Wasm 渲染 + Rust `vodozemac` Wasm 加密；因 GitHub Pages 不支持自定义 `COOP/COEP` 且强开 `COEP` 会拦第三方 homeserver 媒体，Web 端 `vodozemac` Wasm 运行在无 `SharedArrayBuffer` 的非隔离拷贝路径，详见 [SECURITY.md](SECURITY.md)；待上游 `flutter_rust_bridge` 修复 `DcoCodec` 类型转换后再评估启用 `dart2wasm`） |

## 特性

- **现代同步与认证**：原生 **MSC4186 Simplified Sliding Sync**（兼容 Synapse/Tuwunel 无状态 schema、断pos自愈与 404 自动回退 `/v3/sync`），支持 **Matrix Native OIDC / MAS（MSC2964/2966）**、多 IdP SSO 与密码/Token 注册。
- **端到端加密**：四端内置 Rust `vodozemac`（原生 FFI / Web WASM），支持交叉签名、密钥备份、SAS 表情/数字验证、二维码生成与相机扫码验证、Megolm 密钥文件导入导出及 **MSC3814 Dehydrated Devices**。
- **消息与媒体**：Markdown / 代码块 / 剧透 / KaTeX、SSRF 防护的 Telegram 风格链接预览、原图上传与画廊灯箱、桌面/Web 剪贴板粘贴与拖拽上传、波形语音录制（MSC3245）与倍速播放、自定义表情与贴纸（MSC2545）、投票（MSC3381）、静态与实时位置共享（MSC3672）、话题线程（MSC3440）、批量转发与撤回。
- **音视频通话**：内置 Matrix WebRTC 1:1 语音/视频通话（MSC2746，含画中画与前台浮窗）；群组通话支持 **MatrixRTC / LiveKit（MSC4143）** 发现与 OpenID JWT 鉴权后跳转 Element Call，以及 Jitsi 会议。
- **空间与效率**：Spaces 嵌套大厅、懒加载房间列表、私聊独立分组、公开房间探索、服务端 + E2EE 本地解密混合搜索、命令面板（`Ctrl/Cmd+K`）。
- **多端与安全**：多账号独立库与缓存隔离、4 套主题 × 明暗模式、气泡/消息流双排版、应用锁（PBKDF2-HMAC-SHA256 100k 迭代 + OS 密钥库 + 输错退避 + 生物识别）、自定义代理、Android UnifiedPush 后台推送与 `MessagingStyle` 堆叠通知（本地 SQLite 尚未启用 SQLCipher，详见 [SECURITY.md](SECURITY.md)）。

## 开发与测试

依赖：Flutter（版本见 [`.flutter-version`](.flutter-version)）、Rust 工具链（编译 `flutter_vodozemac`），以及对应平台原生工具链（Linux 需 `clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev libmpv-dev libsecret-1-dev`；Windows 需 VS 2022 C++；Android 需 Android SDK + JDK 17）。

```bash
make setup        # 安装依赖并生成 l10n
make run          # 运行 Linux 桌面端（Web: make run-web）
make check        # 格式 + analyze + 静默 catch/文档断言门禁 + 全量测试 + 敏感串扫描
make test-interop # 拉起本地 Docker Synapse 跑双端真实互操作（含双向 vodozemac E2EE）
make bench        # Dart VM 协议性能基准 + Flutter 大规模 UI 性能基准
make coverage     # 采集 LCOV 覆盖率并校验分层 + 核心模块专项门禁
```

全部构建与测试目标见 [Makefile](Makefile)，贡献流程见 [CONTRIBUTING.md](CONTRIBUTING.md)。

## 文档

- [docs/architecture.md](docs/architecture.md) — 分层架构、Sliding Sync 数据流、多账号隔离与原生桥接
- [docs/protocol-support.md](docs/protocol-support.md) — Matrix Spec 与 MSC 协议支持矩阵
- [docs/TESTING.md](docs/TESTING.md) — 对标 Element X / Cinny 的 L1–L5 测试金字塔、覆盖率门禁与性能基准
- [docs/cinny-parity.md](docs/cinny-parity.md) — 与 Element X / Cinny 的逐项功能对照与路线图
- [docs/windows-dev.md](docs/windows-dev.md) — WSL / Windows 本地构建与调试
- [docs/windows-text.md](docs/windows-text.md) — 打包字体策略与 Windows 文本渲染
- [CONTRIBUTING.md](CONTRIBUTING.md) · [SECURITY.md](SECURITY.md) · [CHANGELOG.md](CHANGELOG.md)

## 许可

[AGPL-3.0-or-later](LICENSE)。内嵌字体与表情素材分别遵循 OFL（Inter、Noto Sans SC 子集）、CC-BY 4.0（Twemoji）与 MIT（emojibase-data）。
