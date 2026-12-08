# 在本地调试 Windows

WSL 里的 Flutter 只能构建 Linux；Windows 包必须由 Windows 侧的 Flutter + MSVC 构建。
这台机器已经装好：

| 组件 | 位置 |
| --- | --- |
| Flutter 3.50.1（Windows） | `C:\Users\vaaan\flutter\bin\flutter.bat` |
| Rust（Windows） | `%USERPROFILE%\.cargo\bin` |
| VS 2022 Build Tools（VCTools + Windows SDK + CMake） | 由 `install-vs.ps1` 安装 |

## 直接构建 / 运行

```bash
make win-build   # release 构建
make win-run     # flutter run -d windows（支持热重载）
```

底层是 `tool/windows-build.ps1`，它在 Windows 侧执行：

```powershell
Set-Location \\wsl.localhost\Ubuntu\home\vaaan\github.com\vaaandark\det\app
C:\Users\vaaan\flutter\bin\flutter.bat run -d windows
```

如果 CMake 不接受 UNC 路径，脚本会退回把 `app/` 镜像到
`C:\Users\vaaan\det-build\app` 再构建（`-Mirror` 参数）。

## 截图

窗口截图不抓整块桌面，只抓 det 窗口：

```bash
cp tool/capture-window.ps1 /mnt/c/Users/vaaan/AppData/Local/Temp/
powershell.exe -File 'C:\Users\vaaan\AppData\Local\Temp\capture-window.ps1'
```

输出在 `C:\Users\vaaan\AppData\Local\Temp\det-window.png`。

## 只在 CI 验证的部分

- 安装包/签名（当前 release 未签名）
- 真机 DPI 125% / 150% 的肉眼检查（本地改完窗口大小即可）
- 与 Linux/Web/Android 的并排像素对比
