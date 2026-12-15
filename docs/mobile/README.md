# Echo Chat 三端独立客户端架构

本项目采用 **三端完全独立客户端 + 统一 Rust 后端 API / WebSocket 协议** 架构（已彻底移除旧版 Capacitor `mobile/` 混合壳与所有 WebView 桥接残留）：

| 客户端 | 目录 | 技术栈 | 构建与测试命令 |
| :--- | :--- | :--- | :--- |
| **Web / PWA** | `packages/web`（及 `packages/core`、`packages/ui`） | React 19 + TypeScript + Vite 8 + Ant Design v6（`/admin`） | `bun run typecheck && bun run build` |
| **iOS 原生** | `ios/` (`ios/EchoChat`) | Swift 6 + SwiftUI + UIKit 原生输入框 + APNs | `bun run ios:build && bun run ios:test` |
| **Android 原生** | `android/` | Kotlin 2.2 + Jetpack Compose (Material 3) + OkHttp + Coil + 双引擎强提醒 | `bun run android:test && bun run android:release-apk` |

## Android 原生客户端 (`android/`)

### 核心架构

```text
android/
├── app/
│   ├── build.gradle.kts              # AGP 9.4 + Compose + Kotlinx Serialization + R8 签名发布
│   ├── proguard-rules.pro            # Kotlinx Serialization / OkHttp 混淆保留规则
│   ├── google-services.json          # Firebase 配置（本地保留，已被 .gitignore 忽略）
│   └── src/main/java/com/shinoda/chat/
│       ├── EchoApplication.kt        # 全局认证 Coil ImageLoader + 前后台生命周期追踪
│       ├── MainActivity.kt           # Edge-to-Edge + SplashScreen + Deep Link + 通知权限
│       ├── app/AppState.kt           # 全局会话状态、加密 Token 存储、Account WS、双引擎推送同步
│       ├── core/                     # Config、DateFormatting、AES-256 Keystore、本地消息缓存、语音录制、相册保存
│       ├── core/models/              # 与后端 / iOS 100% 对齐的 Kotlinx Serialization 协议模型
│       ├── core/network/             # ApiClient、AttachmentUploader (OSS V4 直传 + 去重)、AccountSocket、ChatSocket
│       ├── push/                     # EchoBackgroundPushService + EchoFirebaseMessagingService + NotificationHelper
│       ├── ui/                       # Material 3 浅色/深色主题与通用组件
│       └── features/                 # Auth、ChatList、ChatRoom（实时在线/实时输入/已读详情/AI）、Contacts、Saved、Settings
├── echo-chat-release.jks             # 正式发布签名密钥（本地保留，已被 .gitignore 忽略）
└── keystore.properties               # 签名配置（本地保留，已被 .gitignore 忽略）
```

### 常用命令

```bash
# 运行 Kotlin 单元测试
cd android && ./gradlew testDebugUnitTest

# 构建 Debug APK
cd android && ./gradlew assembleDebug

# 构建正式签名 Release APK（输出至 android/app/build/outputs/apk/release/app-release.apk）
cd android && ./gradlew assembleRelease
```

### 推送双引擎说明

1. **原生前台保活通道（`EchoBackgroundPushService`）**：直连 `/ws/account`，配合 `foregroundServiceType="remoteMessaging"` 与 `ConnectivityManager` 断网重连，在国内/无 GMS 环境下也能实现毫秒级退后台与锁屏强提醒。
2. **FCM 通道（`EchoFirebaseMessagingService`）**：与前台服务按 `message_id` 共享去重，统一投递至高优横幅通道 `messages_urgent_v2`。
