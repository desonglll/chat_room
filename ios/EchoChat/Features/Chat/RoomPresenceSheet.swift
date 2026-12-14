import SwiftUI

struct RoomPresenceSheet: View {
    let viewModel: ChatViewModel
    let accentColor: Color

    @Environment(\.dismiss) private var dismiss
    @State private var snapshot: RoomPresenceSnapshot?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                            .font(.subheadline)
                    }
                }

                if let snapshot {
                    Section {
                        HStack(spacing: 12) {
                            statPill(title: "在聊天室内", value: "\(snapshot.onlineInRoomCount)", tint: .green)
                            statPill(title: "全局在线", value: "\(snapshot.onlineTotalCount)", tint: accentColor)
                            statPill(title: "总成员", value: "\(snapshot.totalMembersCount)", tint: .secondary)
                        }
                        .padding(.vertical, 4)
                    }

                    let inRoom = snapshot.members.filter { $0.state == "in_room" }
                    let elsewhere = snapshot.members.filter { $0.state == "online_elsewhere" }
                    let offline = snapshot.members.filter { $0.state == "offline" }

                    if !inRoom.isEmpty {
                        Section("当前在聊天室内 (\(inRoom.count))") {
                            ForEach(inRoom) { member in
                                memberRow(member)
                            }
                        }
                    }

                    if !elsewhere.isEmpty {
                        Section("在线 · 其他页面 (\(elsewhere.count))") {
                            ForEach(elsewhere) { member in
                                memberRow(member)
                            }
                        }
                    }

                    if !offline.isEmpty {
                        Section("离线 (\(offline.count))") {
                            ForEach(offline) { member in
                                memberRow(member)
                            }
                        }
                    }
                } else if errorMessage == nil {
                    Section {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("正在加载实时在线状态…")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 8)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("实时在线成员")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .task {
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(for: .seconds(4))
            }
        }
    }

    private func refresh() async {
        do {
            let latest = try await viewModel.fetchRoomPresence()
            snapshot = latest
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func statPill(title: String, value: String, tint: Color) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.headline.weight(.bold))
                .foregroundStyle(tint)
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func memberRow(_ member: RoomPresenceMember) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Circle()
                .fill(dotColor(for: member.state))
                .frame(width: 9, height: 9)
                .padding(.top, 6)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    if !member.avatarEmoji.isEmpty {
                        Text(member.avatarEmoji)
                    }
                    Text(member.effectiveName)
                        .font(.subheadline.weight(.semibold))
                    Text("@\(member.username)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 2) {
                    if let connectedAt = member.connectedAt {
                        Text("上线时间：\(formatTimestamp(connectedAt))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Text("最近活跃：\(formatTimestamp(member.lastActiveAt))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                if let typing = member.typingContent, !typing.isEmpty {
                    HStack(alignment: .top, spacing: 4) {
                        Image(systemName: "ellipsis.bubble.fill")
                            .font(.caption2)
                            .foregroundStyle(accentColor)
                            .padding(.top, 2)
                        Text("正在输入：\(typing)")
                            .font(.caption)
                            .foregroundStyle(accentColor)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func dotColor(for state: String) -> Color {
        switch state {
        case "in_room": .green
        case "online_elsewhere": accentColor.opacity(0.75)
        default: .secondary.opacity(0.35)
        }
    }

    private func formatTimestamp(_ iso: String?) -> String {
        guard let date = DateFormatting.parseISO(iso) else { return "未知" }
        let sec = Int(Date().timeIntervalSince(date))
        let clock = date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits))
        if sec < 15 { return "刚刚 (\(clock))" }
        if sec < 3600 { return "\(max(1, sec / 60)) 分钟前 (\(clock))" }
        if Calendar.current.isDateInToday(date) { return "今天 \(clock)" }
        return "\(date.formatted(.dateTime.month(.twoDigits).day(.twoDigits))) \(clock)"
    }
}
