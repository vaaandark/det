# Windows 文本渲染与字体策略

Flutter 在 Windows 上通过 DirectWrite 渲染且不启用 ClearType 子像素抗锯齿，默认字重偏细，中英文混排回落到系统宋体时也容易导致行高跳动。`det` 通过统一打包字体与字重补偿解决跨端观感差异。

## 打包字体

| 字体家族 | 用途 | 字重 |
| --- | --- | --- |
| `Inter` | 拉丁字符、数字与符号 | `400` / `600` / `700` |
| `DetCJK`（Noto Sans SC 子集） | 简体中文常用字（GB2312 一级 3,755 字 + 全部界面文案字形 + 标点，单字重 ~1.16 MB 原始 / ~0.74 MB gzip） | `400` |
| `DetEmoji`（Twemoji COLRv0） | 跨端彩色 Emoji | 全量（约 1.5 MB） |

在 [app/lib/ui/theme.dart](../app/lib/ui/theme.dart) 中：
- **Windows**：主字体优先使用系统 ClearType 字体 `Segoe UI`，回退链为 `Microsoft YaHei UI → DetEmoji → Segoe UI Emoji → DetCJK → Segoe UI Symbol`。
- **Web / Linux**：主字体为 `Inter`，回退链为 `DetCJK → DetEmoji → Noto Sans SC → Microsoft YaHei UI → PingFang SC → Segoe UI Emoji → Noto Color Emoji`。
- **Android**：主字体为 `Inter`，回退链将 `DetEmoji` / `Noto Color Emoji` 置于 `DetCJK` 之前以保证彩色表情优先。

## 渲染补偿与约束

- **Windows 字重补偿**：`TargetPlatform.windows` 下正文 `bodyLarge` / `bodyMedium` / `bodySmall` 自动抬升至 `FontWeight.w500`，标题保持 `w600` / `w700`。
- **行高与缩放**：正文固定行高 `1.5`，辅助文字 `1.45`；`MediaQuery.textScaler` 钳位在 `0.9 – 1.4`。

## 重新生成字体子集

```bash
make fonts   # 需本地安装 uv；拉取变量字体并产出静态子集
```
