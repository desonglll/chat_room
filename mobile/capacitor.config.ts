import type { CapacitorConfig } from '@capacitor/cli'

const liveReloadUrl = process.env.CAP_SERVER_URL?.trim() || undefined
const productionHost = new URL(process.env.VITE_API_BASE?.trim() || 'https://chat.sd-machine.online').hostname

const config: CapacitorConfig = {
  appId: 'com.shinoda.chat',
  appName: 'Echo Chat',
  webDir: '../packages/web/dist',
  server: {
    androidScheme: 'https',
    iosScheme: 'capacitor',
    ...(liveReloadUrl ? { url: liveReloadUrl, cleartext: liveReloadUrl.startsWith('http://') } : {}),
    allowNavigation: [productionHost, '*.aliyuncs.com'],
  },
  ios: {
    contentInset: 'never',
    scrollEnabled: false,
    allowsLinkPreview: false,
    preferredContentMode: 'mobile',
    appendUserAgent: 'EchoChat-iOS/1.0',
    handleApplicationNotifications: true,
    backgroundColor: '#17212b',
  },
  android: {
    allowMixedContent: false,
    captureInput: true,
    webContentsDebuggingEnabled: Boolean(process.env.CAP_DEBUG_WEBVIEW),
    appendUserAgent: 'EchoChat-Android/1.0',
    backgroundColor: '#17212b',
  },
  plugins: {
    Keyboard: {
      // Native iOS EchoRootViewController & Android WindowInsetsAnimationCompat own
      // frame-synchronized WebView + composer resizing; disable plugin body hacks.
      resize: 'none',
      resizeOnFullScreen: false,
    },
    SplashScreen: {
      launchAutoHide: false,
      backgroundColor: '#17212b',
      androidScaleType: 'CENTER_CROP',
      showSpinner: false,
      splashFullScreen: true,
      splashImmersive: true,
    },
    PushNotifications: {
      presentationOptions: ['badge', 'sound', 'alert'],
    },
    LocalNotifications: {
      smallIcon: 'ic_stat_echo',
      iconColor: '#2ea6ff',
    },
    StatusBar: {
      overlaysWebView: true,
    },
  },
}

export default config
