# Windows 文本渲染

Windows 是四个平台里最容易“看起来不对”的一个。原因是 Flutter 在 Windows 上走
DirectWrite，而且关闭了 ClearType 子像素渲染：同样的字号，字重会显得更细，灰色
文字更容易发虚；如果字体回落到宋体，中文的行高和标点还会跳。

det 的处理方式是**不让平台决定字体**。

## 1. 字体全部打包

| 家族 | 用途 | 权重 |
| --- | --- | --- |
| Inter | 拉丁字母、数字、符号 | 400 / 500 / 600 / 700 |
| DetCJK（Noto Sans SC 子集） | 中文 | 400 / 600 |
| DetEmoji（Twemoji Mozilla，COLRv0） | emoji | 1.5 MB 全量 |

运行时不从系统取字体，`pubspec.yaml` 里显式声明，`ThemeData.fontFamily` 固定为
`Inter`，`fontFamilyFallback` 固定为：

```
DetCJK → DetEmoji → Noto Sans SC → Microsoft YaHei UI → PingFang SC → Segoe UI Emoji
```

这样 Linux / Windows / Android / Web 的拉丁字形一致；中文优先用打包字体，GB2312
之外的生僻字再回落到系统。

## 2. 字重补偿

同一段 `w400` 文本在 Windows 上明显比 Linux 细。`DetTheme.build(id, brightness, platform: …)` 接收当前平台，
Windows 下把 `bodyLarge` / `bodyMedium` / `bodySmall` 提到 `w500`，标题仍用
`w600`。这样跨端截图对比时视觉重量接近。

## 3. 行高与字号

- 正文 `height: 1.5`，小字 `1.45`，不依赖字体的默认行高。
- 所有字号来自 `TextTheme`，不写死像素。
- `MediaQuery.textScaler` 限制在 `0.9 – 1.4`，避免系统缩放把布局撑坏。

## 4. Emoji

彩色 emoji 用 Twemoji Mozilla（COLRv0，1.5 MB），fallback 末尾再挂
`Segoe UI Emoji` / `Noto Color Emoji` 兜底。纯 emoji 消息不会被当成缺字方块，
也不会依赖 Windows 自带字体的版本差异。Twemoji 图形遵循 CC-BY 4.0。

## 5. 验证清单

- [ ] 100% / 125% / 150% 缩放各看一遍房间列表和聊天
- [ ] 中文 + 英文 + emoji 混排不跳行高
- [ ] 生僻字（如 “龘”）能回落到系统字体而不是豆腐块
- [ ] 深色背景下 `textDim` 不发虚
- [ ] Linux / Windows 同尺寸截图并排比较字重

## 6. 重新生成字体

```bash
make fonts
```

需要 `uv`。脚本会下载 Inter 发布包与 Noto Sans SC 变量字体，只保留 GB2312 常用字、
ASCII 和常用标点，生成 400/600 两个静态字重。完整字体不进入仓库。
