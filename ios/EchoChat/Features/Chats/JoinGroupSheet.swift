import SwiftUI

struct JoinGroupSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var inviteInput = ""
    @State private var preview: InvitePreview?
    @State private var previewToken = ""
    @State private var isCheckingLink = false
    @State private var isJoining = false
    @State private var linkError: String?

    @State private var discoverGroups: [Chat] = []
    @State private var isLoadingDiscover = true
    @State private var joiningGroupId: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 8) {
                        Image(systemName: "link")
                            .foregroundStyle(.secondary)
                        TextField("粘贴群邀请链接或邀请码", text: $inviteInput)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.go)
                            .onSubmit { Task { await checkInviteLink() } }
                        if isCheckingLink {
                            ProgressView().controlSize(.small)
                        }
                    }

                    Button {
                        Task { await checkInviteLink() }
                    } label: {
                        HStack {
                            Spacer()
                            Text("解析邀请链接")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                        }
                    }
                    .disabled(extractInviteToken(from: inviteInput).isEmpty || isCheckingLink)

                    if let linkError {
                        Text(linkError)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }

                    if let preview {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 12) {
                                AvatarView(title: preview.title, avatarEmoji: preview.avatarEmoji, seed: preview.title, size: 48)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(preview.title)
                                        .font(.headline)
                                    Text("\(preview.memberCount) 位成员\(preview.requiresApproval ? " · 需审核" : "")")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                            if !preview.description.isEmpty {
                                Text(preview.description)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Button {
                                Task { await joinByPreview() }
                            } label: {
                                HStack {
                                    Spacer()
                                    if isJoining { ProgressView().tint(.white) }
                                    Text(preview.requiresApproval ? "申请加入群组" : "立即加入群组")
                                        .font(.subheadline.weight(.semibold))
                                    Spacer()
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(isJoining)
                        }
                        .padding(.vertical, 6)
                    }
                } header: {
                    Text("通过邀请链接加入")
                } footer: {
                    Text("支持粘贴完整链接（如 https://chat.sd-machine.online/joinchat/xxx）或仅邀请码")
                }

                Section("发现公开群组") {
                    if isLoadingDiscover {
                        HStack {
                            Spacer()
                            ProgressView("加载公开群组…")
                                .padding(.vertical, 16)
                            Spacer()
                        }
                    } else if discoverGroups.isEmpty {
                        Text("暂无可发现的公开群组")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(discoverGroups) { group in
                            HStack(spacing: 12) {
                                AvatarView(title: group.title, avatarEmoji: group.avatarEmoji, seed: group.id, size: 44)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(group.title)
                                        .font(.body.weight(.semibold))
                                    Text("\(group.memberCount) 位成员" + (group.description.isEmpty ? "" : " · \(group.description)"))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()

                                if group.membershipStatus == "active" {
                                    Button("进入") {
                                        dismiss()
                                        appState.openChat(roomId: group.id)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                } else if group.membershipStatus == "pending" {
                                    Text("审核中")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                } else {
                                    Button(group.joinPolicy == "approval" ? "申请" : "加入") {
                                        Task { await joinPublicGroup(group) }
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                                    .disabled(joiningGroupId == group.id)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("加入群组")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .task {
                isLoadingDiscover = true
                defer { isLoadingDiscover = false }
                discoverGroups = (try? await appState.api.discoverChats(token: appState.token)) ?? []
            }
        }
    }

    private func extractInviteToken(from raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if let range = trimmed.range(of: "/joinchat/") {
            let after = trimmed[range.upperBound...]
            return String(after.split(separator: "?").first ?? after).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }
        return trimmed
    }

    private func checkInviteLink() async {
        let token = extractInviteToken(from: inviteInput)
        guard !token.isEmpty else { return }
        isCheckingLink = true
        linkError = nil
        preview = nil
        defer { isCheckingLink = false }
        do {
            preview = try await appState.api.previewInviteLink(token: appState.token, inviteToken: token)
            previewToken = token
        } catch {
            Haptics.error()
            linkError = error.localizedDescription
        }
    }

    private func joinByPreview() async {
        guard !previewToken.isEmpty else { return }
        isJoining = true
        defer { isJoining = false }
        do {
            let result = try await appState.api.joinByInviteLink(token: appState.token, inviteToken: previewToken)
            Haptics.success()
            await appState.refreshConversations()
            if result.status == "active", let chatId = result.chatId {
                dismiss()
                appState.openChat(roomId: chatId)
            } else {
                appState.showToast("已提交入群申请，等待管理员审核", icon: "clock.fill", tint: .orange)
                dismiss()
            }
        } catch {
            Haptics.error()
            linkError = error.localizedDescription
        }
    }

    private func joinPublicGroup(_ group: Chat) async {
        joiningGroupId = group.id
        defer { joiningGroupId = nil }
        do {
            let membership = try await appState.api.requestChatJoin(token: appState.token, chatId: group.id)
            Haptics.success()
            await appState.refreshConversations()
            if membership.status == "active" {
                dismiss()
                appState.openChat(roomId: group.id)
            } else {
                appState.showToast("已提交入群申请，等待管理员审核", icon: "clock.fill", tint: .orange)
                discoverGroups = (try? await appState.api.discoverChats(token: appState.token)) ?? discoverGroups
            }
        } catch {
            Haptics.error()
            appState.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", tint: .red)
        }
    }
}
