# Element X & Cinny 功能对照与路线图

对标：[element-hq/element-x](https://github.com/element-hq/element-x-android) 与 [cinnyapp/cinny](https://github.com/cinnyapp/cinny)（v4.x）。状态：✅ 已实现 · 🟡 部分实现 · ⬜ 未开始

协议级 MSC 清单另见 [protocol-support.md](protocol-support.md)。

## 1. 同步、认证与安全

| 能力 | 状态 | 说明 |
| --- | :---: | --- |
| MSC4186 Simplified Sliding Sync | ✅ | 自动探测、独立 `rooms`/`invites`/`spaces` 列表、动态房间订阅、`M_UNKNOWN_POS` 自愈与 404 自动回退 `/v3/sync` |
| Matrix Native OIDC / MAS（MSC2964/2966） | ✅ | PKCE 发现、原生回环与 Web 回调，自动兼容传统 SSO 与密码登录 |
| 密码登录 + well-known 发现 + 多 IdP SSO | ✅ | 支持从 Matrix ID 自动推断服务器、多 IdP 选择与 `m.login.registration_token` 注册 |
| 多账号切换与缓存隔离 | ✅ | 每账号独立 SQLite / IndexedDB，切换自动清理旧实例、通知、快捷方式与预览缓存 |
| 端到端加密（E2EE） | ✅ | 四端内置 Rust `vodozemac`（原生 FFI / Web WASM） |
| 交叉签名 / 密钥备份 / MSC3814 Dehydrated Devices | ✅ | 创建、恢复、重置与离线脱水设备自动恢复 |
| 设备验证（SAS 表情/数字 & 二维码） | ✅ | 支持生成与确认验证二维码，Android 支持相机实时扫码验证 |
| 密钥文件导出 / 导入 | ✅ | 兼容 Element / Cinny 的加密 Megolm 密钥文件（PBKDF2 + AES-256-CTR + HMAC） |
| 设备管理 / 资料 / 密码 / 注销 / 3PID / 屏蔽列表 | ✅ | 支持 `m.login.dummy` 与密码 UIA、设备踢出/改名、3PID 解绑与 `m.ignored_user_list` |
| 应用锁（PIN + 生物识别） | ✅ | 4–6 位 PIN（PBKDF2-HMAC-SHA256 100k 轮 + OS 密钥库 + 退避锁定 + fail-closed）、可配置后台超时自动锁定、系统指纹/面容解锁 |
| 本地数据库静态加密（SQLCipher） | ⬜ | 当前依赖系统应用沙箱隔离，SQLite 尚未启用 SQLCipher 落盘加密（详见 [SECURITY.md](../SECURITY.md)） |

## 2. 房间、私聊与空间

| 能力 | 状态 | 说明 |
| --- | :---: | --- |
| 私聊（DM）分组与发起 | ✅ | 独立 DM 分组 + 用户目录搜索发起私聊 |
| 创建 / 加入 / 探索公开房间 | ✅ | 公开/私有/加密配置、ID 或别名加入、跨服务器公开目录探索 |
| 懒加载房间列表 / 收藏 / 低优先级 / 邀请 | ✅ | `ListView.builder` 懒加载、未读/DM/房间筛选、`m.favourite` 与 `m.lowpriority` 分组 |
| 成员管理与权限矩阵 | ✅ | 邀请、踢出、封禁/解封、角色调整、`m.room.power_levels` 可视化编辑 |
| 别名 / 加入规则 / 历史可见性 / 房间升级 | ✅ | 主副别名、公开目录开关、Knock 敲门、Tombstone 升级跳转 |
| Spaces 空间与大厅 | ✅ | 桌面竖栏与移动横条、子房间增删、Space Lobby（`/v1/rooms/{id}/hierarchy`）与嵌套子空间 |

## 3. 消息、媒体与效率

| 能力 | 状态 | 说明 |
| --- | :---: | --- |
| Markdown / 代码块 / Spoiler / KaTeX | ✅ | 代码块一键复制、`formatted_body` 发送、`||spoiler||`、`$...$` / `$$...$$` |
| 网页链接预览卡片（SSRF 防护） | ✅ | 优先 Matrix Preview API，回退客户端 OpenGraph/Twitter Card（带内网/回环地址拦截） |
| 回复、编辑、撤回、多选转发/删除、已读回执 | ✅ | 右滑回复、批量复制/转发/撤回、引用跳转、Element X 风格已读头像堆叠与详情面板 |
| 表情回应 / 贴纸 / 自定义表情 | ✅ | 1,900+ Twemoji 预索引快速搜索、`io.element.recent_emoji` 跨端同步、移动端内联面板、MSC2545 表情包 |
| 图片 / 文件 / 媒体画廊 | ✅ | 原图上传、画廊灯箱、Android 10+ MediaStore 直存系统相册/下载 |
| 桌面/Web 剪贴板粘贴与拖拽上传 | ✅ | `Ctrl/Cmd+V` 与文件拖拽直入待发条；Android 支持系统分享接收 |
| 音视频播放与语音录制 | ✅ | `media_kit` 懒加载播放、语音 `1x/1.5x/2x` 倍速、MSC3245/MSC1767 波形语音录制 |
| 话题线程 / 投票 / 静态与实时位置 / 置顶 | ✅ | MSC3440 线程、MSC3381 投票、MSC3488 位置卡片、MSC3672 实时位置共享与时间线折叠、置顶列表 |
| 提及补全与斜杠命令 | ✅ | `@` `#` `:` `/` 自动补全（支持中文后内联触发）与 15 项常用斜杠命令 |

## 4. 通话、通知与工程质量

| 能力 | 状态 | 说明 |
| --- | :---: | --- |
| 1:1 语音 / 视频通话（WebRTC） | ✅ | 内置 `flutter_webrtc` + MSC2746，支持摄像头/扬声器切换、画中画与活跃通话浮窗 |
| 群组通话（MatrixRTC / LiveKit + Jitsi） | 🟡 | 已实现 MSC4143 `rtc_foci` 发现、OpenID JWT 鉴权、Element Call 外部跳转联动与 Jitsi Widget；应用内原生 LiveKit 媒体轨道渲染尚未实现 |
| 搜索与命令面板 | ✅ | 服务端 `/search` + 本地已解密 E2EE 时间线混合搜索、`Ctrl/Cmd+K` 全局命令面板 |
| 通知、UnifiedPush 与 Android 快捷方式 | ✅ | Android `MessagingStyle` 堆叠通知（通知栏直接回复/标为已读）、长按图标会话快捷方式、UnifiedPush 后台解密推送 |
| 质量保障（测试金字塔 + 真 Synapse 互操作 + 性能基准） | ✅ | L1–L5 测试体系、真实 Docker Synapse 双向 E2EE CI 门禁、分层 + 核心模块 LCOV 门禁、静默 catch 清零门禁与性能基准预算（实时数据见 CI 产物与 [TESTING.md](TESTING.md)） |
| Web PWA 静态壳缓存与注册多阶段 UIA | 🟡 | 已支持版本化自愈 Service Worker（`det_sw.js`，静态资源秒开 + 自动清理旧缓存）与 `registration_token` 注册；条款/邮箱/验证码多阶段交互注册 UIA 待补 |

## 后续规划

1. **内置原生 MatrixRTC 媒体轨道渲染**：在应用内直接承载 LiveKit SFU 多人音视频网格（当前为 MSC4143 发现/鉴权 + Element Call 外部跳转）。
2. **SQLCipher 本地数据库落盘加密**：将 `MatrixSdkDatabase` 的 SQLite 文件迁移至密钥库派生的 SQLCipher 加密存储。
3. **注册多阶段 UIA**：补全条款同意、邮箱验证与 reCAPTCHA 交互注册流程。
4. **`dart2wasm` 评估**：待上游 `flutter_rust_bridge` 修复 `DcoCodec` 转换问题后重新评估 `dart2wasm`（Web PWA 版本化离线壳缓存已在 `det_sw.js` 落地）。
