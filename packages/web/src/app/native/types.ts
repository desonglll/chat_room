/**
 * Strict TypeScript contracts for Capacitor 9 official native plugins and the custom
 * Swift/Kotlin `EchoNative` plugin. Zero runtime imports so web builds stay lean.
 */
export interface PluginListenerHandle {
  remove(): Promise<void>
}

export interface CapacitorAppPlugin {
  addListener(event: 'appStateChange', listener: (state: { isActive: boolean }) => void): Promise<PluginListenerHandle>
  addListener(event: 'appUrlOpen', listener: (data: { url: string }) => void): Promise<PluginListenerHandle>
  addListener(event: 'backButton', listener: (data: { canGoBack: boolean }) => void): Promise<PluginListenerHandle>
  getLaunchUrl(): Promise<{ url?: string } | undefined>
  minimizeApp(): Promise<void>
}

export interface CapacitorBrowserPlugin {
  open(options: { url: string; presentationStyle?: 'fullscreen' | 'popover' }): Promise<void>
}

export interface CapacitorClipboardPlugin {
  write(options: { string: string }): Promise<void>
  read(): Promise<{ value: string; type: string }>
}

export interface CapacitorHapticsPlugin {
  impact(options: { style: 'LIGHT' | 'MEDIUM' | 'HEAVY' }): Promise<void>
  notification(options: { type: 'SUCCESS' | 'WARNING' | 'ERROR' }): Promise<void>
  selectionChanged(): Promise<void>
}

export interface CapacitorKeyboardPlugin {
  addListener(
    event: 'keyboardWillShow' | 'keyboardDidShow',
    listener: (info: { keyboardHeight: number }) => void,
  ): Promise<PluginListenerHandle>
  addListener(event: 'keyboardWillHide' | 'keyboardDidHide', listener: () => void): Promise<PluginListenerHandle>
  hide(): Promise<void>
}

export interface CapacitorNetworkPlugin {
  getStatus(): Promise<{ connected: boolean; connectionType: string }>
  addListener(
    event: 'networkStatusChange',
    listener: (status: { connected: boolean; connectionType: string }) => void,
  ): Promise<PluginListenerHandle>
}

export interface CapacitorPushPlugin {
  checkPermissions(): Promise<{ receive: 'prompt' | 'prompt-with-rationale' | 'granted' | 'denied' }>
  requestPermissions(): Promise<{ receive: 'prompt' | 'prompt-with-rationale' | 'granted' | 'denied' }>
  register(): Promise<void>
  unregister(): Promise<void>
  removeAllDeliveredNotifications(): Promise<void>
  addListener(event: 'registration', listener: (token: { value: string }) => void): Promise<PluginListenerHandle>
  addListener(event: 'registrationError', listener: (err: { error: string }) => void): Promise<PluginListenerHandle>
  addListener(
    event: 'pushNotificationReceived',
    listener: (notification: { title?: string; body?: string; data?: Record<string, string> }) => void,
  ): Promise<PluginListenerHandle>
  addListener(
    event: 'pushNotificationActionPerformed',
    listener: (action: { notification: { data?: Record<string, string> } }) => void,
  ): Promise<PluginListenerHandle>
}

export interface CapacitorSharePlugin {
  canShare(): Promise<{ value: boolean }>
  share(options: { title?: string; text?: string; url?: string; dialogTitle?: string }): Promise<void>
}

export interface CapacitorSplashScreenPlugin {
  hide(options?: { fadeOutDuration?: number }): Promise<void>
}

export interface CapacitorStatusBarPlugin {
  setStyle(options: { style: 'DARK' | 'LIGHT' | 'DEFAULT' }): Promise<void>
  setBackgroundColor(options: { color: string }): Promise<void>
  setOverlaysWebView(options: { overlay: boolean }): Promise<void>
}

/** Custom native Swift (iOS) & Kotlin (Android) plugin for capabilities WebViews lack. */
export interface EchoNativePlugin {
  getSecureItem(options: { key: string }): Promise<{ value: string | null }>
  setSecureItem(options: { key: string; value: string }): Promise<void>
  removeSecureItem(options: { key: string }): Promise<void>
  saveMediaToGallery(options: {
    url: string
    fileName?: string
    mimeType?: string
    authToken?: string
  }): Promise<{ saved: boolean; uri?: string }>
  saveAndOpenFile(options: {
    url: string
    fileName: string
    mimeType?: string
    authToken?: string
  }): Promise<{ shared: boolean }>
  setPrivacyScreen(options: { enabled: boolean }): Promise<void>
  checkBiometrics(): Promise<{ available: boolean; biometryType: 'faceId' | 'touchId' | 'biometric' | 'none' }>
  authenticateBiometric(options: { reason: string }): Promise<{ verified: boolean }>
  setBadgeCount(options: { count: number }): Promise<void>
  clearChatNotifications(options: { tag?: string }): Promise<void>
  configureAudioSession(options: { mode: 'playback' | 'record' }): Promise<void>
  getDeviceInfo(): Promise<{ platform: string; appVersion: string; buildNumber: string; osVersion: string }>
}
