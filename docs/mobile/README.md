# Echo Chat Mobile（Capacitor 9 · iOS & Android）开发与发布规范

本项目采用 **Monorepo + 独立原生壳（`mobile/`）** 架构，在复用 `@tg/core` / `@tg/ui` / `@tg/web` 全部聊天业务与视觉系统的前提下，对移动端核心能力采用 **Swift（iOS）与 Kotlin（Android）原生实现**，并保证 Web 浏览器端首屏零 Capacitor SDK 体积膨胀。

---

## 1. 架构与目录约定

```text
packages/
├── core/                         # 平台无关域模型与 API（零 DOM/浏览器依赖）
├── ui/                           # 设计系统原语
└── web/src/app/
    ├── origin.ts                 # 统一服务源解析（VITE_API_BASE + 运行期覆写 + 媒体/分享链接）
    └── native/                   # 零静态 Capacitor 依赖的轻量原生桥接层（Web 按需跳过）
        ├── detect.ts             # 运行时探测 window.Capacitor（< 200 B gzip）
        ├── types.ts              # 官方插件 + EchoNative 强类型契约
        ├── bootstrap.ts          # 原生启动引导（StatusBar/Keyboard/Lifecycle/Back/DeepLink/Network/Keychain）
        ├── echoNative.ts         # EchoNative 原生方法封装
        ├── fileActions.ts        # 原生流式下载保存相册 / 系统分享 / 内置浏览器
        ├── haptics.ts            # 触觉反馈
        └── nativePush.ts         # APNs / FCM 推送注册与三档隐私详细度同步
mobile/
├── capacitor.config.ts           # 应用标识 online.sdmachine.chat、WKWebView/Android 调优、Live Reload
├── package.json                  # Capacitor 9 + 14 个官方插件与标准构建脚本
├── ios/App/App/
│   ├── EchoViewController.swift  # 自定义 CAPBridgeViewController（注册 EchoNative、内联媒体、禁回弹、后台毛玻璃）
│   ├── EchoNativePlugin.swift    # Swift 6 原生插件（12 项原生能力）
│   ├── KeychainStore.swift       # iOS Keychain 安全会话存储
│   ├── NativeMediaSaver.swift    # URLSession 流式下载 → Photos 相册 / UIActivityViewController
│   ├── AppDelegate.swift         # APNs 设备 Token 转发
│   ├── Info.plist                # 完整权限声明、URL Scheme (echochat://)、remote-notification
│   └── App.entitlements          # Associated Domains (Universal Links) + APS
└── android/app/src/main/
    ├── AndroidManifest.xml       # 权限、FileProvider、Deep Links (echochat://) 与 Android App Links
    └── java/online/sdmachine/chat/
        ├── MainActivity.kt       # 注册 EchoNative、WebChromeClient 音视频权限授权、Edge-to-Edge、通知通道
        └── plugins/
            ├── EchoNativePlugin.kt    # Kotlin 原生插件（12 项原生能力）
            ├── SecurePrefsStore.kt    # Android Keystore AES-256-GCM 硬件加密存储
            ├── NativeMediaSaver.kt    # 流式下载 → Scoped Storage MediaStore / FileProvider 分享
            └── NotificationHelper.kt  # Android 8+ 分级通知通道（messages_default / messages_silent）
```

---

## 2. 日常开发与调试命令

在仓库根目录执行：

```bash
# 1. 安装移动端 Capacitor 9 依赖
bun run mobile:install

# 2. 编译 Web 产物（默认指向 https://chat.sd-machine.online）并同步至 iOS & Android
bun run mobile:sync

# 3. 验证 iOS Simulator 原生编译（无需签名，Xcode 26 + SPM）
bun run mobile:ios:build

# 4. 运行 Android Kotlin 单元测试 + 编译 Debug APK
bun run mobile:android:test
bun run mobile:android:build
```

### 局域网 Live Reload 调试

```bash
# 终端 1：启动前端开发服务
bun run --cwd packages/web dev -- --host

# 终端 2：指向局域网 Vite 地址同步并打开 Xcode / Android Studio
CAP_SERVER_URL=http://<本机局域网IP>:5174 bun run --cwd mobile sync
bun run --cwd mobile open:ios     # 或 open:android
```

---

## 3. 扩展原生能力规范（Extension Protocol）

新增原生能力时严格遵循 **四步契约优先** 流程，避免 Web 与双端漂移：

1. **定义 TypeScript 契约**：在 [packages/web/src/app/native/types.ts](../../packages/web/src/app/native/types.ts) 的 `EchoNativePlugin` 接口增加方法签名与入参/返回类型。
2. **编写安全门面**：在 [packages/web/src/app/native/echoNative.ts](../../packages/web/src/app/native/echoNative.ts)（或独立模块）中包装调用并提供 Web 静默降级，严禁在 Web 首屏入口静态导入重依赖。
3. **双端对称实现**：
   - iOS：在 `EchoNativePlugin.swift` 的 `pluginMethods` 注册并实现 `@objc func ...(_ call: CAPPluginCall)`（遵循 Swift 6 并发安全与 `os.Logger`，禁用 `print`）。
   - Android：在 `EchoNativePlugin.kt` 实现 `@PluginMethod fun ...(call: PluginCall)`（IO 操作走 `ioExecutor`，UI 操作切 `activity.runOnUiThread`）。
4. **双端构建与测试**：在 `mobile/android/app/src/test/` 补齐纯逻辑单测，并执行 `bun run mobile:ios:build` 与 `bun run mobile:android:test && bun run mobile:android:build` 门禁。

---

## 4. 生产环境配置与上架发布清单

### 4.1 服务端环境变量（`.env` / `docker-compose.yaml`）

```env
# 允许 Capacitor iOS & Android WebView 跨域访问 API
CHAT_ROOM_CORS_ALLOWED_ORIGINS=https://chat.sd-machine.online,capacitor://localhost,https://localhost

# Android 原生推送（FCM HTTP v1 服务账号）
CHAT_ROOM_FCM_ENABLED=true
CHAT_ROOM_FCM_PROJECT_ID=your-firebase-project-id
CHAT_ROOM_FCM_CLIENT_EMAIL=firebase-adminsdk-xxx@your-project.iam.gserviceaccount.com
CHAT_ROOM_FCM_PRIVATE_KEY="-----BEGIN PRIVATE KEY-----\n...\n-----END PRIVATE KEY-----\n"

# iOS 原生推送（Apple .p8 Auth Key）
CHAT_ROOM_APNS_ENABLED=true
CHAT_ROOM_APNS_TEAM_ID=YOUR_TEAM_ID
CHAT_ROOM_APNS_KEY_ID=YOUR_KEY_ID
CHAT_ROOM_APNS_BUNDLE_ID=online.sdmachine.chat
CHAT_ROOM_APNS_PRIVATE_KEY="-----BEGIN PRIVATE KEY-----\n...\n-----END PRIVATE KEY-----\n"
CHAT_ROOM_APNS_SANDBOX=false

# Universal Links & Android App Links（自动由 /.well-known/* 提供 JSON）
CHAT_ROOM_APPLE_APP_IDS=YOUR_TEAM_ID.online.sdmachine.chat
CHAT_ROOM_ANDROID_APP_PACKAGE=online.sdmachine.chat
CHAT_ROOM_ANDROID_SHA256_CERT_FINGERPRINTS=AA:BB:CC:...
```

### 4.2 阿里云 OSS Bucket CORS 配置

为确保原生 App 直传/直链下载 OSS 附件与视频 Range 播放正常，OSS Bucket CORS 规则需包含：
- **来源（Allowed Origins）**：`https://chat.sd-machine.online`、`capacitor://localhost`、`https://localhost`
- **方法（Allowed Methods）**：`GET`、`HEAD`、`PUT`、`OPTIONS`
- **允许头（Allowed Headers）**：`Content-Type`、`x-oss-server-side-encryption`、`Range`
- **暴露头（Expose Headers）**：`ETag`、`Content-Range`、`Accept-Ranges`、`Content-Length`

### 4.3 iOS App Store / TestFlight 打包

1. 在 Xcode 中打开 `mobile/ios/App/App.xcodeproj`，选择目标 `App` → **Signing & Capabilities**，绑定 Apple Developer Team。
2. 确认 **Push Notifications** 与 **Associated Domains**（`applinks:chat.sd-machine.online`）生效，Release 归档时 `aps-environment` 自动使用 `production`。
3. 如使用自定义版本/构建号，同步更新 `MARKETING_VERSION` 与 `CURRENT_PROJECT_VERSION`，执行 **Product → Archive** 上传 App Store Connect。

### 4.4 Android Google Play / APK 签名打包

1. 从 Firebase Console 下载 `google-services.json` 放置到 `mobile/android/app/google-services.json`（已被 `.gitignore` 忽略，切勿提交）。
2. 生成正式签名密钥库并创建 `mobile/android/keystore.properties`（已被 `.gitignore` 忽略）：
   ```properties
   storeFile=/absolute/path/to/echo-chat-release.jks
   storePassword=...
   keyAlias=echo-chat
   keyPassword=...
   ```
3. 执行发布构建：
   ```bash
   bun run mobile:sync
   bun run --cwd mobile build:android:release   # 生成 app-release.aab（已启用 R8 混淆与资源裁剪）
   ```
