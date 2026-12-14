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
                        Image(systemName: "paperplane.circle.fill")
                            .font(.system(size: 64))
                            .foregroundStyle(appState.accent.color)
                        ProgressView()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(UIColor.systemBackground))
                } else if appState.isAuthenticated {
                    MainTabView()
                } else {
                    AuthView()
                }
            }

            if let toast = appState.toastMessage {
                Text(toast)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.black.opacity(0.82), in: Capsule())
                    .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
                    .padding(.top, 12)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(999)
            }
        }
    }
}
