<div align="center">

<img src="docs/assets/icon.png" width="88" alt="det icon">

# det

**`det(A) ≠ 0` — 不可逆，即不可聊。**

一款轻量、现代、跨平台的 [Matrix](https://matrix.org) 客户端。  
一套 Flutter 代码，原生覆盖 **Linux · Windows · Android · Web**。

[![build](https://github.com/vaaandark/det/actions/workflows/build.yml/badge.svg)](https://github.com/vaaandark/det/actions/workflows/build.yml)
[![license](https://img.shields.io/badge/license-AGPL--3.0--or--later-blue.svg)](LICENSE)
[![flutter](https://img.shields.io/badge/Flutter-3.50+-02569B.svg)](.flutter-version)

[下载体验](#下载与安装) · [功能特性](#功能特性) · [与 Cinny 对照](docs/cinny-parity.md) · [架构说明](docs/architecture.md) · [开发指南](#本地开发)

</div>

---

## 设计理念

**det** 的名字取自线性代数中的行列式（determinant）：矩阵可逆，消息才可达。

- **克制、统一的跨端视觉**：Linux / Windows / Android / Web 共享同一套色彩体系、排版、打包字体与图标语言；交互则尊重各端习惯——桌面/Web 为三栏式（Space 竖栏 + 房间侧栏 + 聊天主视图），移动端为手势友好的栈式导航。
- **不绑定服务器**：不内置、不预填任何 homeserver，通过标准 `/.well-known/matrix/client` 发现接入任意 Matrix 服务器。
- **端到端加密一等公民**：全四端基于 `vodozemac`（原生 FFI / Web WASM）提供 E2EE、交叉签名、密钥备份与 SAS 表情验证。

---

## 功能特性

### 消息与富文本
- 文本消息、多行输入、历史分页、发送失败重试、编辑与撤回
- 回复引用、全量表情回应（1900+ Twemoji 检索 + 自定义表情）、话题线程（Threads）、置顶消息（`m.room.pinned_events`）
- 行内 Markdown（粗体 / 斜体 / 删除线 / 代码 / 链接）、剧透折叠（`||spoiler||`）、KaTeX 数学公式（`$...$` / `$$...$$`）、`@用户` / `@room` / `#房间` 高亮提及
- 输入框实时补全（`/` 斜杠命令、`@` 成员、`#` 房间、`:` 表情短码）与常用斜杠命令（`/me` `/shrug` `/tableflip` `/nick` `/topic` `/join` `/invite` `/kick` `/ban` `/ignore` `/leave`）
- 图片、文件上传与加密附件解密下载；**桌面端与 Web 端支持 `Ctrl/Cmd+V` 直接粘贴图片或文件**（带发送前预览）
- 内联音频与视频播放（`media_kit`）
- 1900+ Twemoji 分类搜索、自定义表情与贴纸包（MSC2545 `im.ponies.*`）导入与发送
- 投票（MSC3381 创建 / 投票 / 结束）与位置分享（GPS / 手动坐标 + 地图卡片）
- 正在输入提示、阅读回执、全局与房间内全文搜索（含上下文与命中高亮）

### 房间、空间与多账号
- **私聊（DM）独立分组**与用户目录搜索发起私聊、**公开房间探索（Explore）**、创建/加入公开或私有房间、接受或拒绝邀请、收藏与低优先级折叠分组
- 单房间通知规则（全部消息 / 仅提及 / 静音）与 `@提及` 高亮未读徽章
- Spaces 空间创建、加入、过滤浏览与子房间增删管理
- 成员管理（邀请 / 角色调整 / 踢出 / 封禁与解封 / 屏蔽用户）、加入规则（含 Knock 敲门）、历史可见性、开启加密、权限矩阵（`m.room.power_levels`）可视化编辑、房间版本升级与 Tombstone 跳转
- 多账号无缝切换，每个账号独立本地数据库与加密存储，支持服务端设备列表管理（重命名 / 踢出其他设备）

### 通知、外观与跨端交互
- **双消息排版**：可在「外观」中自由切换 **现代气泡** 与 **紧凑消息流（类 Cinny）** 两种视图
- **4 套主题 × 明暗模式**：青柠（Lime）/ 石墨（Graphite）/ 紫罗兰（Violet）/ 落日（Sunset），支持跟随系统
- **多端快捷交互**：命令面板（`Ctrl/Cmd+K`）、房间切换（`Alt+↑/↓`）、移动端右滑回复与双击 ❤️ 回应、桌面端消息悬停操作条
- 系统通知（桌面 / Android / Web 点击直达房间）与 **UnifiedPush**（Android 后台推送，兼容 ntfy 等分发器）
- 简体中文 / English 双语界面（基于 Flutter `gen-l10n`，可扩展）

> 详细功能实现进度与对标 `cinnyapp/cinny` 的差距追踪见 **[docs/cinny-parity.md](docs/cinny-parity.md)**。

---

## 下载与安装

每次推送到 `main` 分支都会自动构建并更新 **[latest 预发布](https://github.com/vaaandark/det/releases/tag/latest)**；正式版本请前往 **[GitHub Releases](https://github.com/vaaandark/det/releases)**。

| 平台 | 构建产物 | 说明 |
| --- | --- | --- |
| **Android** | [`det-android.apk`](https://github.com/vaaandark/det/releases/download/latest/det-android.apk) | 直链未压缩 APK（GitHub Actions 页面的 Artifacts 为 zip，推荐直接从 Release 下载） |
| **Linux (x64)** | [`det-linux-x64.tar.gz`](https://github.com/vaaandark/det/releases/download/latest/det-linux-x64.tar.gz) | 解压后运行 `./det`；音视频播放需系统安装 `mpv` / `libmpv` |
| **Windows (x64)** | [`det-windows-x64.zip`](https://github.com/vaaandark/det/releases/download/latest/det-windows-x64.zip) | 解压后运行 `det.exe` |
| **Web** | [`det-web.zip`](https://github.com/vaaandark/det/releases/download/latest/det-web.zip) | 静态产物，部署到任意 HTTPS 站点即可（通知依赖 HTTPS） |

> Android 发布包使用固定 release keystore 签名，可直接覆盖升级。

---

## 本地开发

### 环境准备

- **Flutter** `3.50+` / **Dart** `3.14+`（版本固定在 [`.flutter-version`](.flutter-version)）
- **Rust 工具链**（原生端编译 `flutter_vodozemac` 需要：`curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh`）
- 各平台构建依赖：
  - **Linux**：`clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev libmpv-dev mpv`
  - **Windows**：Visual Studio 2022（Desktop development with C++）
  - **Android**：Android SDK + JDK 17
  - **Web**：Chrome

### 常用命令

```bash
make setup          # 安装依赖并生成国际化文件
make run            # 运行 Linux 桌面端
make run-web        # 运行 Web 端（Chrome）
make check          # 格式检查 + flutter analyze + flutter test + 敏感串扫描
```

测试与发布构建：

```bash
cp .env.example .env.local   # 填入测试服务器与账号（被 .gitignore 忽略）
make smoke                   # 无界面冒烟测试：登录 → 同步 → 登出
make smoke-crypto            # 验证 E2EE 身份创建与恢复

make build-linux             # 构建 Linux release
make build-windows           # 构建 Windows release（Windows 主机）
make win-build               # 在 WSL 中调用 Windows 侧 Flutter 构建
make build-web               # 构建 Web release
make apk                     # 构建 Android release
make fonts                   # 重新拉取并子集化打包字体
make hooks                   # 安装 pre-commit 敏感信息扫描钩子
```

---

## 项目结构

```text
det/
├── app/                         Flutter 应用源码
│   ├── lib/
│   │   ├── core/                Matrix Client、本地数据库、加密、通知、UnifiedPush、设置
│   │   ├── features/
│   │   │   ├── login/           密码登录、注册、SSO 回调
│   │   │   ├── rooms/           Space 栏、房间列表、命令面板、房间信息与权限矩阵
│   │   │   ├── chat/            时间线、气泡/消息流、附件、音视频、剪贴板粘贴、表情包、投票、位置、线程
│   │   │   ├── search/          全局与房间内全文搜索
│   │   │   └── settings/        个人资料、安全与加密、SAS 验证、UnifiedPush 设置
│   │   ├── ui/                  主题配色、品牌标识、Markdown/KaTeX 渲染、头像与格式化
│   │   └── l10n/                中英文 ARB 与生成的本地化代码
│   ├── assets/                  打包字体（Inter / Noto Sans SC 子集 / Twemoji）、图标与表情目录
│   ├── test/                    单元与组件测试
│   └── tool/                    无界面冒烟脚本与测试数据脚本
├── docs/                        架构、对标清单与平台文档
├── scripts/                     敏感信息检查脚本
├── tool/                        字体子集化与 Windows 辅助构建脚本
└── Makefile                     统一开发与构建入口
```

---

## 文档索引

- [Cinny 功能对照与路线图](docs/cinny-parity.md) — 与 `cinnyapp/cinny` 的逐项能力对比及后续计划
- [架构与模块说明](docs/architecture.md) — 多账号、E2EE、跨端排版、剪贴板与推送机制说明
- [Windows 本地构建与调试](docs/windows-dev.md) — WSL + Windows 混合调试与窗口截图流程
- [Windows 文本渲染与字体策略](docs/windows-text.md) — DirectWrite 字重补偿、打包字体与 CJK 子集方案

---

## 隐私与安全

- Release 构建将 Matrix SDK 日志级别降至 `warning`，避免服务器地址或房间 ID 泄漏到系统日志。
- `.env.local` 与 `.secrets-patterns` 均被 `.gitignore` 忽略；可通过 `make hooks` 启用本地提交前敏感信息扫描。
- 加密恢复密钥仅在创建时展示一次，请妥善保存至密码管理器。

---

## 许可与致谢

本项目采用 **[AGPL-3.0-or-later](LICENSE)** 许可（与上游 Matrix Dart SDK 保持一致）。

- 字体：[Inter](https://rsms.me/inter/)（OFL）、[Noto Sans SC](https://fonts.google.com/noto/specimen/Noto+Sans+SC) 子集（OFL）
- 表情：[Twemoji Mozilla](https://github.com/mozilla/twemoji-colr)（CC-BY 4.0）、[emojibase-data](https://github.com/emojibase/emojibase)（MIT）
