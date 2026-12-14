import SwiftUI

@main
struct EchoChatApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    @State private var appState = AppState.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(appState)
                .tint(appState.accent.color)
                .preferredColorScheme(appState.appearance.colorScheme)
                .task {
                    await appState.bootstrap()
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        appState.handleForegroundResume()
                    }
                }
        }
    }
}

private struct RootView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        ZStack(alignment: .top) {
            Group {
                if appState.isBootstrapping {
                    VStack(spacing: 16) {
                        ZStack {
                            Circle()
                                .fill(appState.accent.color.gradient)
                                .frame(width: 72, height: 72)
                                .shadow(color: appState.accent.color.opacity(0.28), radius: 14, y: 6)
                            Image(systemName: "paperplane.fill")
                                .font(.system(size: 32, weight: .semibold))
                                .foregroundStyle(.white)
                                .offset(x: -1, y: 1)
                        }
                        ProgressView()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(UIColor.systemBackground))
                } else if appState.isAuthenticated {
                    MainTabView()
                        .transition(.opacity)
                } else {
                    AuthView()
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.22), value: appState.isAuthenticated)

            VStack(spacing: 8) {
                if let banner = appState.inAppBanner {
                    InAppNotificationBanner(
                        banner: banner,
                        onTap: {
                            appState.dismissInAppBanner()
                            appState.openChat(roomId: banner.roomId)
                        },
                        onDismiss: {
                            appState.dismissInAppBanner()
                        }
                    )
                    .transition(.move(edge: .top).combined(with: .opacity))
                }

                if let toast = appState.toast {
                    ToastBannerView(toast: toast) {
                        appState.dismissToast()
                    }
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .padding(.top, 8)
            .zIndex(999)
        }
    }
}
