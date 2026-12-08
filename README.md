# det

> `det(A) ≠ 0`

一个轻量的 Matrix 客户端。名字取自行列式：矩阵可逆，消息才可达。

Flutter 一套代码，覆盖 **Linux / Windows / Android / Web**。

## 状态

| 能力 | 状态 |
| --- | --- |
| well-known 发现 + 密码登录 | ✅ |
| 会话恢复、退出登录 | ✅ |
| 房间列表、未读、邀请、搜索 | ✅ |
| 文本消息、历史分页、重发 | ✅ |
| 图片 / 文件 / 表情回应 | ⬜ |
| 端到端加密（vodozemac、设备验证） | ⬜ M4 |
| 系统通知、多账号 | ⬜ M5 |

当前版本 `0.1.0`，对应里程碑 M0–M3 的骨架部分。

## 开发

```bash
make setup

cp .env.example .env.local     # 填入你自己的测试账号
make run                       # Linux 桌面
make run-web                   # Chrome
make smoke                     # 无界面跑一遍 登录→同步→登出
```

依赖：Flutter 3.50+ / Dart 3.14+。

- Linux：`clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev`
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

## 字体与 Windows

Flutter 在 Windows 上用 DirectWrite 渲染、且不走 ClearType，文字会明显偏细，中文还可能落到宋体。det 的做法：

1. 打包 **Inter**（400/500/600/700）与 **Noto Sans SC 子集**（400/600），不依赖系统字体；
2. 字体 fallback 链写死为 `DetCJK → Noto Sans SC → Microsoft YaHei UI → PingFang SC → Segoe UI Emoji`；
3. Windows 上正文权重补偿到 `w500`；
4. 中文只保留 GB2312 常用字，缺字自动回落到系统字体；
5. DPI 125% / 150% 必测，字号全部走 `TextTheme`。

细节见 [docs/windows-text.md](docs/windows-text.md)。

## 许可

**AGPL-3.0-or-later**。Matrix Dart SDK（`matrix`）是 AGPL-3.0，链接它的客户端必须整体使用同一许可。字体遵循各自的 OFL。

`det(A) ≠ 0` —— 不可逆即不可聊。
