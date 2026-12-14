import SwiftUI

struct SavedMessagesRoute: Hashable {}

struct MainTabView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        @Bindable var state = appState

        TabView(selection: $state.selectedTab) {
            NavigationStack(path: $state.navigationPath) {
                ChatListView()
                    .navigationDestination(for: String.self) { roomId in
                        ChatScreen(roomId: roomId)
                    }
                    .navigationDestination(for: SavedMessagesRoute.self) { _ in
                        SavedMessagesView()
                    }
            }
            .tabItem {
                Label("消息", systemImage: "bubble.left.and.bubble.right.fill")
            }
            .badge(appState.totalUnreadCount)
            .tag(0)

            NavigationStack {
                ContactsView()
            }
            .tabItem {
                Label("联系人", systemImage: "person.2.fill")
            }
            .badge(appState.friendRequests.count)
            .tag(1)

            NavigationStack {
                SettingsView()
            }
            .tabItem {
                Label("设置", systemImage: "gearshape.fill")
            }
            .tag(2)
        }
    }
}
