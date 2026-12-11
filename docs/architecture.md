# 架构说明

## 1. 目录分层

```text
app/lib/
├── main.dart              入口、通知/代理/设置初始化
├── app.dart               DetRoot（多账号 Client 生命周期）、AuthGate、AppLockGate
├── core/                  与 UI 无关的核心服务
│   ├── accounts.dart      多账号列表与活跃账号持久化
│   ├── det_client.dart    Matrix Client 工厂与平台数据库/加密装配
│   ├── crypto*.dart       vodozemac 原生 FFI / Web WASM 条件导入
│   ├── database/          sqflite（移动/桌面）与 IndexedDB（Web）
│   ├── network_monitor.dart 前后台切换与 Android NetworkCallback 瞬时重连
│   ├── proxy_config*.dart 系统/直连/手动 HTTP 代理配置与热切换
│   ├── notifications.dart 本地通知与冷启动点击直达房间
│   ├── push_service*.dart Android UnifiedPush 注册与 Matrix Pusher 管理
│   ├── voip_manager.dart  Matrix WebRTC 1:1 音视频通话状态机
│   ├── app_lock.dart      PIN 哈希、超时锁定与系统生物识别
│   ├── app_updater*.dart  GitHub Release 检查、SHA-256 校验与平台更新
│   ├── share_receiver*.dart Android 系统分享意图接收
│   ├── drafts.dart        按账号/房间持久化的草稿缓存
│   └── settings.dart      外观、布局、语言与隐私开关
├── features/
│   ├── login/             密码登录、注册、多 IdP SSO（本地回环 / Web 跳转）
│   ├── rooms/             Space 导航与大厅、房间列表、命令面板、探索、房间信息与权限、媒体画廊
│   ├── chat/              时间线、内联表情面板、粘贴/拖拽附件、音视频播放、录音、投票、位置、线程、转发、通话页
│   ├── search/            服务端 `/search` + 本地 E2EE 解密时间线混合搜索
│   └── settings/          个人资料、安全与 E2EE、SAS/QR 验证、Megolm 密钥文件、代理、更新、开发者工具
├── ui/                    主题体系、Markdown/KaTeX、自适应浮层、头像、跨端文件保存
└── l10n/                  中英文 ARB 与 gen-l10n 输出
```

## 2. 多账号与数据隔离

- `AccountManager` 持久化账号列表与当前活跃账号 ID。
- 每个账号分配独立数据库名（`det` / `det_<id>`），隔离房间状态与加密密钥。
- 切换账号时，`DetRoot` 先完整释放旧 `Client` 实例与同步流，再初始化目标账号。

## 3. 跨端自适应与交互

- **布局断点（900px / 700px）**：宽屏为三栏（Space 竖栏 + 房间列表 + 聊天主区，支持右侧常驻成员栏）；窄屏为移动端栈式导航，表情面板采用内联停靠在输入框正下方（不遮挡输入区与发送按钮）。
- **双消息排版**：支持在「外观」中切换「现代气泡」与「紧凑消息流」。
- **字体与 Windows 渲染**：详见 [windows-text.md](windows-text.md)。

## 4. 原生平台桥接

- **Android（`app/android/.../MainActivity.kt`）**：
  - `network`：`ConnectivityManager.NetworkCallback` 监听 Wi-Fi/蜂窝切换，触发即时重连。
  - `media_picker`：系统 Photo Picker 多选、Android 10+ 零权限 `MediaStore` 流式保存至公共 `Pictures/det`、`Movies/det`、`Download/det`。
  - `voice_recorder`：`MediaRecorder`（AAC）+ 实时波形采样。
  - `app_updater`：未知来源权限检查与 `FileProvider` 拉起 APK 安装。
  - `app_lock` / `share_receiver` / `call_permissions`：生物识别、系统分享接收、通话权限申请。
- **Linux（`app/linux/runner/my_application.cc`） & Windows（`app/windows/runner/flutter_window.cpp`）**：
  - `clipboard` / 拖拽通道：原生读取系统剪贴板图片（PNG / DIB）与文件 URI（`gtk_clipboard` / `CF_HDROP`），并支持直接拖入窗口上传。
- **Web**：监听 DOM `paste` / `drag-and-drop` 与 `vodozemac` WASM（`app/web/pkg/`）。

## 5. 更新与安全

- 应用内更新从 GitHub Releases 读取版本元数据与 `SHA256SUMS`，下载并核对哈希后，Android 拉起系统安装器（复用已校验本地 APK），Windows/Linux 原子替换可执行目录并重启。
- Release 构建将 Matrix SDK 日志降至 `warning`，避免敏感元数据泄漏到系统日志。
