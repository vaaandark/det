# 架构与模块说明

本文档概述 `det` 的整体分层设计、跨平台适配策略与核心子系统实现。

---

## 1. 分层结构

```text
app/lib/
├── main.dart            应用入口、通知与设置初始化
├── app.dart             DetRoot（多账号 Client 生命周期管理）与 AuthGate
├── core/                与界面无关的核心服务
│   ├── accounts.dart    多账号元数据持久化（SharedPreferences）
│   ├── det_client.dart  Matrix Client 工厂与平台数据库/加密装配
│   ├── crypto*.dart     vodozemac 原生 / Web 条件导入
│   ├── database/        sqflite（桌面/移动）与 IndexedDB（Web）适配
│   ├── notifications.dart 系统本地通知封装与点击跳转路由
│   ├── push_service*.dart Android UnifiedPush 集成与 Matrix pusher 管理
│   └── settings.dart    外观偏好（主题、明暗、聊天布局、语言）
├── features/            按业务域组织的功能模块
│   ├── login/           登录、注册、原生 SSO 本地回环服务
│   ├── rooms/           Space 导航、房间列表、命令面板、房间信息与权限编辑
│   ├── chat/            消息时间线、气泡/消息流渲染、剪贴板粘贴、媒体与附件、表情包、投票、位置、线程
│   ├── search/          Matrix 服务端全文检索
│   └── settings/        资料、加密身份、SAS 验证、UnifiedPush 配置
├── ui/                  共享设计系统与基础组件
│   ├── theme.dart       DetPalette ThemeExtension 与 4×2 主题构建
│   ├── det_mark.dart    品牌几何标识与字标
│   ├── room_avatar.dart 认证媒体头像（房间与用户）与回退首字头像
│   ├── markdown_text.dart 轻量 Markdown / Spoiler / KaTeX / 提及渲染
│   └── save_file*.dart  跨端文件保存适配
└── l10n/                gen-l10n 国际化资源
```

---

## 2. 多账号与存储隔离

- `AccountManager` 维护已登录账号列表与当前活跃账号 ID。
- 每个账号分配独立的数据库名（`det`、`det_<id>`），对应独立的 SQLite 文件（桌面/移动）或 IndexedDB（Web），存放房间缓存与加密密钥。
- 切换账号时，`DetRoot` 会先完整 `dispose()` 旧的 Matrix `Client` 实例再初始化新实例，确保不共享数据库连接或同步流。

---

## 3. 跨端自适应界面

- **响应式断点（900px）**：
  - **宽屏（桌面 / Web）**：三栏布局——左侧垂直 Space 图标轨（64px）+ 房间侧栏（320px，含选中高亮与悬停态）+ 主聊天区域（含日期分割线、发送者头像与鼠标悬停快捷操作栏）。
  - **窄屏（Android / 窄窗口）**：移动端栈式导航——顶部紧凑横向 Space 条 + 触控友好的房间列表 → 独立全屏聊天页，保留右滑回复与双击回应手势。
- **双消息排版**：通过 `AppSettings.chatLayout` 持久化，支持在「外观」中实时切换：
  - **气泡（Bubble）**：适合私聊与移动端习惯，发/收左右分布、高对比度层次。
  - **消息流（Stream）**：类 Cinny / Discord 风格，全部左对齐、头像+用户名+时间紧凑排布，适合桌面多人群聊。
- **色彩与字体系统**：详见 [Windows 文本渲染与字体策略](windows-text.md)。

---

## 4. 桌面与 Web 剪贴板媒体粘贴

Flutter 默认的 `Clipboard` API 仅支持纯文本。`det` 通过按平台条件编译的 `clipboard_paste` 模块支持 `Ctrl/Cmd+V` 粘贴图片和文件：

- **Web**：监听 DOM `paste` 事件，读取 `ClipboardEvent.clipboardData.items` / `files`，无需额外插件。
- **Linux**：在原生 GTK3 Runner（`app/linux/runner/my_application.cc`）中注册 `top.vaaandark.det/clipboard` MethodChannel，直接通过 `gtk_clipboard_wait_for_uris` 与 `gtk_clipboard_wait_for_image` 读取文件 URI 或 PNG 图片字节，X11 与 Wayland 均无需外部 CLI 依赖。
- **Windows**：在原生 Win32 Runner（`app/windows/runner/flutter_window.cpp`）中注册同一通道，支持读取资源管理器复制的文件（`CF_HDROP`）、原生 PNG 格式及截图位图（`CF_DIB` 封装后由 Dart 侧编解码转为 PNG）。
- 无媒体内容时自然回退到常规文本粘贴；粘贴出的图片或文件会先进入输入区上方的**待发送附件预览条**（显示图片缩略图或文件名与大小），可取消或配文后随发送一起上传。

---

## 5. 端到端加密与推送

- **E2EE**：原生端使用 `flutter_vodozemac`（通过 cargokit 在构建阶段编译 Rust）；Web 端加载 `app/web/pkg/` 下的 `vodozemac` WASM 包。
- **通知与推送**：
  - 前台在线时，新消息若不属于当前激活房间，通过 `flutter_local_notifications` 触发系统通知。
  - Android 端支持 UnifiedPush（`PushService`），可将外部推送端点注册为 Matrix HTTP Pusher，实现后台唤醒通知。
