# Matrix Protocol & MSC Support

`det` targets **Matrix Client-Server API v1.11+** and modern Element X / Cinny MSC extensions.

Status legend: ✅ Supported · 🟡 Partial · ⬜ Planned

## Sync & Transport

| Spec / MSC | Feature | Status | Implementation |
| --- | --- | :---: | --- |
| **MSC4186** (`org.matrix.simplified_msc3575`) | Simplified Sliding Sync (stateless Synapse/Tuwunel schema, `rooms`/`invites`/`spaces` lists, dynamic room subscriptions, `M_UNKNOWN_POS` recovery) | ✅ | `core/sliding_sync.dart`, `core/sliding_sync_translator.dart` |
| **Matrix v1.11** `/_matrix/client/v3/sync` | Legacy sync with lean filter (`lazy_load_members`, `unread_thread_notifications`) & automatic runtime 404 fallback | ✅ | `core/det_client.dart` |
| **MSC3773** | Per-thread unread notification counts | ✅ | `core/det_client.dart` |

## Authentication & Security

| Spec / MSC | Feature | Status | Implementation |
| --- | --- | :---: | --- |
| **MSC2964 / MSC2966 / MSC3861** | Matrix Native OIDC / MAS (PKCE, loopback & web redirect) | ✅ | `features/login/oidc_login.dart`, `sso_session*.dart` |
| **Matrix v1.11** | Password login, well-known discovery, multi-IdP legacy SSO, `m.login.registration_token` registration | ✅ | `features/login/login_page.dart`, `sso_providers.dart` |
| **Olm / Megolm (`vodozemac`)** | Cross-platform E2EE (native FFI + Web WASM), SSSS secret storage, cross-signing, key backup | ✅ | `core/crypto*.dart`, `features/settings/security_page.dart` |
| **SAS & QR Verification** | Emoji/decimal SAS + QR display/reciprocate + Android camera QR scan | ✅ | `features/settings/verification_page.dart`, `core/qr_scanner.dart` |
| **MSC3814** | Dehydrated Devices (offline E2EE device recovery) | ✅ | `features/settings/crypto_recovery.dart`, `core/det_client.dart` |
| **UIA** (`m.login.dummy` / `m.login.password`) | Device deletion, account management, registration token flows | ✅ | `features/settings/security_page.dart` |
| **MSC3916** | Authenticated media endpoints (`/_matrix/client/v1/media/...`) | ✅ | Handled via `matrix` SDK + `UrlPreviewService` |

## Messaging, Rich Media & Spaces

| Spec / MSC | Feature | Status | Implementation |
| --- | --- | :---: | --- |
| **Matrix v1.11** | Replies, edits (`m.replace`), reactions (`m.annotation`), redactions, read receipts, typing, pinned events | ✅ | `features/chat/chat_page.dart`, `message_sheets.dart` |
| **MSC3440** | Threaded messaging (`m.thread`) & dedicated thread view | ✅ | `features/chat/thread_page.dart` |
| **MSC3381** | Disclosed & undisclosed polls (create, vote, tally, end) | ✅ | `features/chat/poll_card.dart` |
| **MSC2545** | Image packs (`im.ponies.user_emotes` / `im.ponies.room_emotes`) for custom emotes & stickers | ✅ | `features/chat/image_packs.dart`, `emoji_picker.dart` |
| **MSC3245 / MSC1767** | Voice messages with real-time waveform sampling & variable-speed playback | ✅ | `features/chat/voice_recorder*.dart`, `attachments.dart` |
| **MSC3488 / MSC3489 / MSC3672** | Static `m.location` cards & Live Location Beacons (`beacon_info` / `beacon`) with timeline collapsing | ✅ | `features/chat/location_card.dart`, `live_location_service.dart` |
| **Matrix Spaces** | Nested Space hierarchy (`/v1/rooms/{id}/hierarchy`), Space lobby, sub-spaces, direct child management | ✅ | `features/rooms/space_lobby_page.dart`, `room_list_page.dart` |
| **Element Recent Emoji** | Cross-device recent emoji sync (`io.element.recent_emoji`) | ✅ | `features/chat/emoji_picker.dart` |

## Voice, Video & Push

| Spec / MSC | Feature | Status | Implementation |
| --- | --- | :---: | --- |
| **MSC2746** | 1:1 WebRTC voice & video calls (camera/speaker switch, PiP, active call banner) | ✅ | `core/voip_manager.dart`, `features/chat/call_page.dart` |
| **MSC4143 / MSC4195 / MSC3401** | MatrixRTC / LiveKit SFU discovery (`rtc_foci`), OpenID → `lk-jwt-service` credentials, native in-app `livekit_client` multi-party audio/video & screen-share rendering (`VideoTrackRenderer`) with Element Call fallback | ✅ | `core/matrix_rtc_livekit.dart`, `features/chat/group_call_page.dart` |
| **Jitsi Widgets** | `im.vector.modular.widgets` / `m.widget` group conferences | ✅ | `features/chat/jitsi_call.dart` |
| **UnifiedPush** | Android UnifiedPush distributor registration & Matrix HTTP pusher (`event_id_only` + headless E2EE decrypt) | ✅ | `core/push_service_io.dart`, `core/background_client_io.dart` |
