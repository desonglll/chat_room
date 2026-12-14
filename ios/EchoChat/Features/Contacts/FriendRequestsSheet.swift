import SwiftUI

struct FriendRequestsSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    enum Tab: Int, CaseIterable {
        case incoming, outgoing, groupInvites

        var title: String {
            switch self {
            case .incoming: "收到的申请"
            case .outgoing: "我发出的"
            case .groupInvites: "群组邀请"
            }
        }
    }

    @State private var tab: Tab = .incoming
    @State private var busyId: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("类型", selection: $tab) {
                    ForEach(Tab.allCases, id: \.self) { t in
                        Text(t.title).tag(t)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                List {
                    switch tab {
                    case .incoming:
                        if appState.friendRequests.isEmpty {
                            ContentUnavailableView("暂无新的好友申请", systemImage: "person.badge.clock")
                                .listRowSeparator(.hidden)
                        } else {
                            ForEach(appState.friendRequests) { req in
                                HStack(spacing: 12) {
                                    AvatarView(title: req.user.effectiveName, avatarEmoji: req.user.avatarEmoji, seed: req.user.id, size: 44)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(req.user.effectiveName).font(.body.weight(.semibold))
                                        Text("@\(req.user.username)").font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Button("拒绝") {
                                        Task { await respond(req.user.id, accept: false) }
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .disabled(busyId == req.user.id)

                                    Button("同意") {
                                        Task { await respond(req.user.id, accept: true) }
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                                    .disabled(busyId == req.user.id)
                                }
                                .padding(.vertical, 3)
                            }
                        }

                    case .outgoing:
                        if appState.outgoingFriendRequests.isEmpty {
                            ContentUnavailableView("暂无待处理的外发申请", systemImage: "paperplane")
                                .listRowSeparator(.hidden)
                        } else {
                            ForEach(appState.outgoingFriendRequests) { req in
                                HStack(spacing: 12) {
                                    AvatarView(title: req.user.effectiveName, avatarEmoji: req.user.avatarEmoji, seed: req.user.id, size: 44)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(req.user.effectiveName).font(.body.weight(.semibold))
                                        Text("@\(req.user.username) · 等待对方同意").font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Button("撤回") {
                                        Task { await cancelOutgoing(req.user.id) }
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .disabled(busyId == req.user.id)
                                }
                                .padding(.vertical, 3)
                            }
                        }

                    case .groupInvites:
                        if appState.groupInvitations.isEmpty {
                            ContentUnavailableView("暂无群组邀请", systemImage: "person.2")
                                .listRowSeparator(.hidden)
                        } else {
                            ForEach(appState.groupInvitations) { inv in
                                HStack(spacing: 12) {
                                    AvatarView(title: inv.roomName, avatarEmoji: inv.avatarEmoji ?? "", seed: inv.roomId, size: 44)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(inv.roomName).font(.body.weight(.semibold))
                                        if let inviter = inv.inviterName, !inviter.isEmpty {
                                            Text("邀请人：\(inviter)").font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                    Button("拒绝") {
                                        Task { await declineGroupInvite(inv.roomId) }
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .disabled(busyId == inv.roomId)

                                    Button("加入") {
                                        Task { await acceptGroupInvite(inv.roomId) }
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                                    .disabled(busyId == inv.roomId)
                                }
                                .padding(.vertical, 3)
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
            }
            .navigationTitle("新的朋友与邀请")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .refreshable {
                await appState.refreshContacts()
            }
        }
    }

    private func respond(_ userId: String, accept: Bool) async {
        busyId = userId
        defer { busyId = nil }
        do {
            try await appState.api.respondFriendRequest(token: appState.token, userId: userId, accept: accept)
            Haptics.success()
            appState.showToast(accept ? "已同意好友申请" : "已拒绝申请")
            await appState.refreshContacts()
        } catch {
            Haptics.error()
            appState.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", tint: .red)
        }
    }

    private func cancelOutgoing(_ userId: String) async {
        busyId = userId
        defer { busyId = nil }
        do {
            try await appState.api.cancelFriendRequest(token: appState.token, userId: userId)
            Haptics.light()
            appState.showToast("已撤回申请")
            await appState.refreshContacts()
        } catch {
            Haptics.error()
            appState.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", tint: .red)
        }
    }

    private func acceptGroupInvite(_ roomId: String) async {
        busyId = roomId
        defer { busyId = nil }
        do {
            _ = try await appState.api.requestChatJoin(token: appState.token, chatId: roomId)
            Haptics.success()
            await appState.refreshConversations()
            await appState.refreshContacts()
            dismiss()
            appState.openChat(roomId: roomId)
        } catch {
            Haptics.error()
            appState.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", tint: .red)
        }
    }

    private func declineGroupInvite(_ roomId: String) async {
        busyId = roomId
        defer { busyId = nil }
        do {
            try await appState.api.declineMyInvitation(token: appState.token, roomId: roomId)
            Haptics.light()
            appState.showToast("已拒绝群组邀请")
            await appState.refreshContacts()
        } catch {
            Haptics.error()
            appState.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", tint: .red)
        }
    }
}
