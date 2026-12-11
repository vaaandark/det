# Windows 构建与调试

在 WSL（Linux）中，`flutter build` 只支持 Linux 目标；构建或运行 Windows 客户端需调用 Windows 侧 Flutter SDK 与 MSVC 工具链。

## 前置环境（Windows 侧）

- **Flutter（Windows）**：版本与 [`.flutter-version`](../.flutter-version) 一致
- **Rust（Windows）**：`%USERPROFILE%\.cargo\bin`（编译 `flutter_vodozemac`）
- **Visual Studio 2022 Build Tools**：勾选「使用 C++ 的桌面开发」

## 常用命令

从 WSL 调用（底层脚本 [tool/windows-build.ps1](../tool/windows-build.ps1)，通过 `-Mirror` 同步至本地目录以规避 CMake UNC 路径问题）：

```bash
make win-build   # Windows release 构建
make win-run     # Windows 侧运行并热重载
make win-shot    # 仅截取 det 应用窗口（输出至 Windows 临时目录 det-window.png）
```

在 Windows 原生 PowerShell 中可直接执行：

```powershell
cd app && flutter pub get && flutter run -d windows
```

正式发布包 `det-windows-x64.zip` 由 GitHub Actions `build windows` 任务产出。
