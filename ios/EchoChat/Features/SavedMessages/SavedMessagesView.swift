import SwiftUI

struct SavedMessagesView: View {
    @Environment(AppState.self) private var appState

    @State private var items: [FavoriteItem] = []
    @State private var isLoading = true
    @State private var noteText = ""
    @State private var isSavingNote = false
    @State private var activePhoto: PhotoViewerItem?
    @State private var shareFile: SavedFileWrapper?

    var body: some View {
        List {
            if isLoading && items.isEmpty {
                HStack {
                    Spacer()
                    ProgressView("加载收藏…")
                        .padding(.vertical, 48)
                    Spacer()
                }
                .listRowSeparator(.hidden)
            } else if items.isEmpty {
                ContentUnavailableView(
                    "收藏夹为空",
                    systemImage: "bookmark",
                    description: Text("在任意聊天中长按消息点击「收藏」，或在下方直接记一条云端备忘")
                )
                .listRowSeparator(.hidden)
                .padding(.top, 40)
            } else {
                ForEach(items) { item in
                    favoriteCard(item)
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                Task { await remove(item) }
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle("收藏夹")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .refreshable {
            await load()
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack(spacing: 8) {
                TextField("写一条个人备忘…", text: $noteText, axis: .vertical)
                    .lineLimit(1...4)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(Color(UIColor.systemBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .stroke(Color(UIColor.separator).opacity(0.45), lineWidth: 0.5)
                    )

                Button {
                    Task { await addNote() }
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .background(
                            noteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                ? Color(UIColor.systemGray4)
                                : appState.accent.color,
                            in: Circle()
                        )
                }
                .disabled(noteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSavingNote)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.bar)
            .overlay(alignment: .top) { Divider().opacity(0.5) }
        }
        .task {
            await load()
        }
        .fullScreenCover(item: $activePhoto) { photo in
            PhotoViewer(item: photo)
        }
        .sheet(item: $shareFile) { wrapper in
            ActivityShareSheet(items: [wrapper.url]).ignoresSafeArea()
        }
    }

    private func favoriteCard(_ item: FavoriteItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(item.sourceRoomName.isEmpty ? "个人备忘" : "\(item.sourceRoomName) · \(item.sourceSender)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(appState.accent.color)
                Spacer()
                Text(DateFormatting.chatListTime(item.createdAt))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if let att = item.attachment {
                if att.isImage, let original = att.originalAbsoluteURL {
                    Button {
                        Haptics.light()
                        activePhoto = PhotoViewerItem(
                            id: att.id,
                            title: item.sourceSender.isEmpty ? "收藏图片" : item.sourceSender,
                            subtitle: DateFormatting.chatListTime(item.createdAt),
                            previewURL: att.previewAbsoluteURL,
                            originalURL: original,
                            fileName: att.fileName
                        )
                    } label: {
                        CachedAsyncImage(url: att.previewAbsoluteURL, fallbackURL: original) { image in
                            image.resizable().scaledToFill()
                                .frame(maxWidth: 260, maxHeight: 220)
                                .clipped()
                        } placeholder: {
                            ZStack {
                                Color(UIColor.secondarySystemFill)
                                ProgressView()
                            }
                            .frame(width: 220, height: 150)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                } else {
                    Button {
                        Task { await downloadFile(att) }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "doc.fill")
                                .foregroundStyle(appState.accent.color)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(att.fileName)
                                    .font(.subheadline.weight(.medium))
                                    .lineLimit(1)
                                Text(DateFormatting.formatBytes(att.sizeBytes))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "arrow.down.circle")
                                .foregroundStyle(appState.accent.color)
                        }
                        .padding(10)
                        .background(Color(UIColor.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                }
            }

            if !item.content.isEmpty {
                Text(item.content)
                    .font(.body)
                    .textSelection(.enabled)
            }
        }
        .padding(.vertical, 6)
    }

    private func load() async {
        isLoading = items.isEmpty
        defer { isLoading = false }
        if let loaded = try? await appState.api.listFavorites(token: appState.token) {
            items = loaded
        }
    }

    private func addNote() async {
        let trimmed = noteText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isSavingNote = true
        defer { isSavingNote = false }
        do {
            let created = try await appState.api.addFavoriteNote(token: appState.token, content: trimmed)
            noteText = ""
            items.insert(created, at: 0)
            Haptics.success()
        } catch {
            Haptics.error()
            appState.showToast(error.localizedDescription)
        }
    }

    private func remove(_ item: FavoriteItem) async {
        do {
            try await appState.api.removeFavorite(token: appState.token, favoriteId: item.id)
            items.removeAll { $0.id == item.id }
            Haptics.light()
        } catch {
            appState.showToast(error.localizedDescription)
        }
    }

    private func downloadFile(_ att: Attachment) async {
        guard let url = att.originalAbsoluteURL else { return }
        do {
            let local = try await MediaCache.shared.downloadFile(from: url, fileName: att.fileName)
            shareFile = SavedFileWrapper(url: local)
        } catch {
            appState.showToast("下载失败：\(error.localizedDescription)")
        }
    }
}

private struct SavedFileWrapper: Identifiable {
    let id = UUID()
    let url: URL
}
