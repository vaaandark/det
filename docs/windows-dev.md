# Windows 本地构建与调试

在 WSL（Linux）环境下，`flutter build` 只能产出 Linux 目标；构建或热重载 Windows 桌面端需要调用 Windows 侧的 Flutter SDK 与 MSVC 工具链。

---

## 1. Windows 侧前置环境

| 组件 | 说明 |
| --- | --- |
| Flutter（Windows 版） | 版本需与仓库根目录 [`.flutter-version`](../.flutter-version) 一致，加入 `PATH` 或通过脚本配置 |
| Rust（Windows 版） | `%USERPROFILE%\.cargo\bin`，供 `flutter_vodozemac` 原生编译 |
| Visual Studio 2022 Build Tools | 勾选「使用 C++ 的桌面开发」（MSVC + Windows SDK + CMake） |

---

## 2. 常用命令

仓库根目录的 `Makefile` 提供了从 WSL 直接触发 Windows 侧构建的快捷命令：

```bash
make win-build   # Windows release 构建
make win-run     # 在 Windows 侧运行 flutter run -d windows（支持热重载）
```

底层调用 [tool/windows-build.ps1](../tool/windows-build.ps1)。如果 CMake 不支持直接读取 WSL 的 UNC 路径（`\\wsl.localhost\...`），脚本会使用 `-Mirror` 参数自动将 `app/` 增量同步到 Windows 本地构建目录后再编译。

如果你直接在 Windows 原生终端（PowerShell）中开发，可直接运行：

```powershell
cd app
flutter pub get
flutter run -d windows
```

---

## 3. 窗口截图辅助

调试 DPI 缩放与字体渲染时，可使用 [tool/capture-window.ps1](../tool/capture-window.ps1) 仅截取 `det` 应用窗口（不截取整块桌面）：

```bash
make win-shot
```

截图默认输出至 Windows 临时目录下的 `det-window.png`。

---

## 4. 建议人工核对项

- 100% / 125% / 150% DPI 缩放下的排版与字重表现（详见 [windows-text.md](windows-text.md)）
- 音视频内联播放与系统音频输出
- 剪贴板 `Ctrl+V` 粘贴截图与本地文件上传
- CI 中的 `windows` Job 负责产出正式的 `det-windows-x64.zip`
