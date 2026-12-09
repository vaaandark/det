# det

<p align="center"><img src="docs/assets/icon.png" width="96" alt="det icon"></p>

> `det(A) ≠ 0`

一个轻量的 Matrix 客户端。名字取自行列式：矩阵可逆，消息才可达。

Flutter 一套代码，覆盖 **Linux / Windows / Android / Web**。

[![build](https://github.com/vaaandark/det/actions/workflows/build.yml/badge.svg)](https://github.com/vaaandark/det/actions/workflows/build.yml)

## 状态

| 能力 | 状态 |
| --- | --- |
| well-known 发现 + 密码登录 | ✅ |
| 会话恢复、退出登录 | ✅ |
| 房间列表、未读、邀请、搜索 | ✅ |
| 文本消息、历史分页、重发 | ✅ |
| 图片 / 文件上传与下载 | ✅ |
| 音视频内联播放 | ✅ |
| 贴纸 / 自定义表情 | ✅ |
| 表情搜索 / 分类 / 导入 | ✅ |
| 命令面板（Ctrl/Cmd+K） | ✅ |
| 投票（创建 / 投票 / 结束） | ✅ |
| 启动恢复上次房间 | ✅ |
| 房间升级（版本迁移 + tombstone） | ✅ |
| 收藏 / 低优先级分组 | ✅ |
| 位置分享（坐标 + 地图卡片） | ✅ |
| 注册（registration token UIA） | 🟡 |
| SSO 登录（本地回环回调） | 🟡 |
| UnifiedPush（ntfy 分发器 + 后台通知） | ✅ |
| 移动端手势（滑动回复、双击回应） | ✅ |
| 表情回应 | ✅ |
| 端到端加密（vodozemac，四端） | ✅ |
| 加密身份：创建、恢复密钥、重置 | ✅ |
| 设备验证（SAS 表情） | ✅ |
| 系统通知（桌面 / Android / Web） | ✅ |
| 多账号切换 | ✅ |
| 多主题（4 套 × 明暗） | ✅ |
| 国际化（简体中文 / English） | ✅ |

当前版本 `0.1.0`，M0–M5 完成。

## 下载

- **Android 直接安装**：[latest / det-android.apk](https://github.com/vaaandark/det/releases/download/latest/det-android.apk)
- 每次 `main` 构建都会更新 [latest 预发布](https://github.com/vaaandark/det/releases/tag/latest)，包含 Linux / Windows / Android / Web 原始产物
- 正式版本见 GitHub Releases（`v*` tag）

> GitHub Actions 页面里的 **Artifacts 永远是 zip 包**（里面才是 `det-android.apk`），需要先解压；手机浏览器下载大文件容易中断导致“解压失败”。想直接安装请用上面的 `latest` 链接，它提供的是未压缩的 APK。

Android release 现在使用固定的 release keystore 签名（本地 `android/key.properties`，CI 通过 secrets 注入）。从旧 debug 签名切换需要**最后卸载安装一次**，之后可以直接覆盖更新。

## 开发

```bash
make setup

cp .env.example .env.local     # 填入你自己的测试账号
make run                       # Linux 桌面
make run-web                   # Chrome
make smoke                     # 无界面跑一遍 登录→同步→登出
```

依赖：Flutter 3.50+ / Dart 3.14+。

- Linux：`clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev libmpv-dev mpv`（音视频播放）
- Windows：Visual Studio 2022（Desktop development with C++）
- Android：Android SDK，JDK 17
- Web：Chrome

常用目标：

```bash
make analyze      # flutter analyze
make test         # flutter test
make build-linux  # release 构建
make build-web
make apk
make fonts        # 重新生成子集字体
```

## 目录

```
det/
├── app/                 Flutter 应用
│   ├── lib/
│   │   ├── core/        client、数据库、启动
│   │   ├── features/    login / rooms / chat
│   │   └── ui/          主题、品牌、格式化
│   ├── assets/fonts/    Inter + Noto Sans SC 子集
│   └── tool/            冒烟脚本、字体子集
├── docs/
├── scripts/check-secrets.sh
├── .githooks/pre-commit
└── Makefile
```

## 服务器与隐私

- 客户端**不内置、不预填**任何 homeserver；登录时只做标准的 `/.well-known/matrix/client` 发现。
- release 构建把 SDK 日志降到 `warning`，避免把服务器地址、房间 ID 打进设备日志。
- 测试用的服务器、账号、token 只放在 `.env.local`，该文件被 git 忽略。
- `scripts/check-secrets.sh` 读取本地的 `.secrets-patterns`（同样被忽略）扫描整个仓库；`make hooks` 可以把它装成 pre-commit。

## 视觉与交互

视觉语言在所有端保持一致：同一套 `DetPalette`、`TextTheme`、组件和间距，主题、字体、表情在 Linux / Windows / Android / Web 上看起来是同一个产品。

交互按终端习惯适配，而不是强行统一：

- **宽屏桌面 / Web**：左侧房间列表 + 右侧聊天的主从分栏，没有返回按钮，切换房间不打断当前输入。
- **窄窗口 / 手机**：列表 → 聊天页的栈式导航，保留手势返回和全屏输入。
- 文件选择、系统通知、分享等能力走各平台原生实现。

## 外观与语言

- 四套主题：**青柠 / 石墨 / 紫罗兰 / 落日**，每套都有浅色和深色版本，可跟随系统。
- 主题和亮度存在 `SharedPreferences`，右上角菜单 →「外观」切换。
- 国际化用 Flutter 的 gen-l10n：文案在 `app/lib/l10n/app_en.arb` 与 `app_zh.arb`，语言可选跟随系统 / 简体中文 / English。
- `AppLocalizations` 生成文件不入库，`flutter pub get` 会自动重新生成；`l10n.yaml` 控制输出。
- 新增语言：复制 `app_en.arb` 为 `app_<code>.arb` 翻译后，在支持的 locale 列表里出现即可。
- 日期时间用 `intl` 的 `DateFormat`，跟随当前 locale。

## 通知与多账号

- 通知默认关闭，从右上角菜单「开启通知」触发权限申请。Web 端浏览器只允许在用户手势中申请权限；Android 13+ 会弹系统授权框。
- Web 通知需要 HTTPS（或 localhost）和 Service Worker。`flutter_local_notifications_web` 会在运行时注册自己的 worker，Flutter 默认的离线缓存 worker 会被替换。
- 新消息只在对应房间不在前台时提醒，点击通知直接打开该房间。
- 每个账号使用独立的 SDK 数据库（`det`、`det_<id>`），切换账号时旧 client 会被 `dispose`，不会串数据。
- 退出登录会清除本地会话并从账号列表移除；「添加账号」走一遍登录流程即可。

## 端到端加密

- 原生平台用 `flutter_vodozemac`（cargokit 会在构建时编译 Rust，首次构建需要 Rust 工具链）。
- Web 端用 `vodozemac-web.zip` 里的 wasm，放在 `app/web/pkg/`。
- 加密身份包含交叉签名和密钥备份，由「安全与加密」页面创建；恢复密钥只显示一次，建议存进密码管理器。
- 身份验证用 SAS 表情比较，支持接收和发起。
- 构建需要 Rust：`curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh`。

无界面验证：

```bash
make build-linux   # 先产出一个带 vodozemac 的 debug/release 目录
make smoke-crypto  # 登录 → 同步 → 创建/恢复加密身份 → 登出
```

## 字体与 Windows

Flutter 在 Windows 上用 DirectWrite 渲染、且不走 ClearType，文字会明显偏细，中文还可能落到宋体。det 的做法：

1. 打包 **Inter**（400/500/600/700）与 **Noto Sans SC 子集**（400/600），不依赖系统字体；
2. 字体 fallback 链写死为 `DetCJK → Noto Sans SC → Microsoft YaHei UI → PingFang SC → Segoe UI Emoji`；
3. Windows 上正文权重补偿到 `w500`；
4. 中文只保留 GB2312 常用字，缺字自动回落到系统字体；
5. DPI 125% / 150% 必测，字号全部走 `TextTheme`。

细节见 [docs/windows-text.md](docs/windows-text.md)。

## 持续集成

`.github/workflows/build.yml` 在每次 push / PR 上跑：

| Job | 内容 |
| --- | --- |
| `checks` | 依赖、`dart format`、`flutter analyze`、`flutter test`、敏感串扫描 |
| `linux` | GTK 依赖 + Rust，产出 `det-linux-x64.tar.gz` |
| `windows` | MSVC + Rust，产出 `det-windows-x64.zip` |
| `android` | JDK 17 + NDK + Rust 三架构，产出 `det-android.apk` |
| `web` | 产出 `det-web.zip` |

打 `v*` tag 时 `release` job 汇总四个产物、生成 `SHA256SUMS` 并发布 GitHub Release。
Flutter 版本由 `.flutter-version` 固定，Dependabot 每周检查 pub 与 Actions 更新。

## 许可

**AGPL-3.0-or-later**。Matrix Dart SDK（`matrix`）是 AGPL-3.0，链接它的客户端必须整体使用同一许可。字体遵循各自的 OFL。

emoji 使用 [Twemoji Mozilla](https://github.com/mozilla/twemoji-colr)（CC-BY 4.0）。表情名称与标签来自 [emojibase-data](https://github.com/emojibase/emojibase)（MIT）。

`det(A) ≠ 0` —— 不可逆即不可聊。
