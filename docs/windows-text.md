# Windows 文本渲染与字体策略

Windows 是四个平台中最容易出现字体观感偏差的环境：Flutter 在 Windows 上使用 DirectWrite 且关闭了 ClearType 子像素渲染，同字号下字重会显得偏细、低对比度灰字容易发虚；若中文回落到默认宋体，行高与标点也会产生抖动。

`det` 的策略是**统一打包核心字体，不把渲染质量交给系统默认配置**。

---

## 1. 打包字体清单

| 字体家族 | 用途 | 打包字重 |
| --- | --- | --- |
| `Inter` | 拉丁字母、数字与符号 | `400` / `500` / `600` / `700` |
| `DetCJK`（Noto Sans SC 子集） | 简体中文常用字（GB2312 + 标点） | `400` / `500` / `600` |
| `DetEmoji`（Twemoji Mozilla，COLRv0） | 跨端一致彩色 Emoji | 全量（约 1.5 MB） |

在 [app/pubspec.yaml](../app/pubspec.yaml) 中显式声明字体，并在 [app/lib/ui/theme.dart](../app/lib/ui/theme.dart) 中将主字体固定为 `Inter`，`fontFamilyFallback` 固定为：

```text
DetCJK → DetEmoji → Noto Sans SC → Microsoft YaHei UI → PingFang SC → Segoe UI Emoji → Noto Color Emoji
```

这样四端的拉丁字形、中文常用字与 Emoji 保持一致，生僻字再平滑回落至系统字体。

---

## 2. Windows 字重补偿

同为 `FontWeight.w400` 的正文在 Windows 上视觉明显偏细。`DetTheme.build(id, brightness, platform: …)` 会在 `TargetPlatform.windows` 下将 `bodyLarge` / `bodyMedium` / `bodySmall` 自动补偿至 `FontWeight.w500`，标题维持 `w600` / `w700`，使跨端观感趋于一致。

---

## 3. 行高与缩放约束

- 正文固定 `height: 1.5`，辅助文字固定 `1.45`，避免因回落字体不同引起行高跳动。
- 文本字号统一来自 `TextTheme`。
- `MediaQuery.textScaler` 钳位在 `0.9 – 1.4`，防止极端系统缩放破坏聊天与侧栏布局。

---

## 4. 验证清单

- [ ] 100% / 125% / 150% 缩放下检查房间列表、Space 栏与聊天消息
- [ ] 中文 + 英文 + Emoji 混排不跳行高
- [ ] 生僻字（如「龘」）能正常回落到系统字体而非缺字方块
- [ ] 深色与浅色主题下辅助文字（`textDim`）均清晰可读
- [ ] Linux / Windows 同尺寸窗口并排对比字重一致

---

## 5. 重新生成字体子集

```bash
make fonts
```

需要本地安装 `uv`。脚本会自动拉取 Inter 与 Noto Sans SC 变量字体，保留常用中文、ASCII 与标点并产出静态字重，完整大字体不提交进仓库。
