import SwiftUI

/// The forums the account keeps out of its recommendations, from c/u/user/getDislikeList.
/// Each row can let its forum back in.
struct DislikedForumsView: View {
    @State private var forums: [DislikedForum] = []
    @State private var page = 0
    @State private var hasMore = false
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var cancelling: Int64?
    @State private var cancellingLocal: BlockedForum?
    @ObservedObject private var blockedForums = BlockedForumsStore.shared

    /// Locally blocked forums the server does not list (a promo thread can carry
    /// forum id 0, which the server never records): shown here so they can be
    /// let back in, instead of being stuck with no way out.
    private var localOnlyForums: [BlockedForum] {
        blockedForums.forums.filter { blocked in
            !forums.contains {
                (blocked.id != 0 && $0.id == blocked.id)
                    || (!$0.name.isEmpty && $0.name == blocked.name)
            }
        }
    }

    var body: some View {
        List {
            if let errorMessage {
                Section {
                    ErrorBanner(message: errorMessage) { Task { await reload() } }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .transition(.opacity)
                }
            }
            if forums.isEmpty && isLoading {
                LoadingRow()
            } else if forums.isEmpty && localOnlyForums.isEmpty && errorMessage == nil {
                EmptyHint(
                    title: "没有屏蔽的吧",
                    systemImage: "eye.slash",
                    detail: "在发现页长按帖子选「屏蔽这个吧」，就会出现在这里"
                )
                .listRowSeparator(.hidden)
                .transition(.opacity)
            }
            ForEach(forums) { forum in
                HStack(spacing: 12) {
                    AvatarView(url: forum.avatar.isEmpty ? nil : URL(string: forum.avatar), name: forum.name, size: 44, ring: true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(forum.name).font(.subheadline.weight(.semibold))
                        if !forum.slogan.isEmpty {
                            Text(forum.slogan)
                                .font(.caption2)
                                .foregroundStyle(OolongTheme.secondaryText)
                                .lineLimit(1)
                        }
                    }
                    Spacer()
                    if cancelling == forum.id {
                        ProgressView().controlSize(.small)
                    } else {
                        Button("取消屏蔽") { Task { await cancel(forum) } }
                            .font(.footnote.weight(.medium))
                            .buttonStyle(.bordered)
                            .tint(OolongTheme.secondaryText)
                    }
                }
                .padding(.vertical, 2)
                // Dimmed at once, as the server takes a moment to let it go
                .opacity(cancelling == forum.id ? 0.45 : 1)
                .animation(OolongMotion.fadeOut, value: cancelling)
            }
            if !localOnlyForums.isEmpty {
                Section("仅本地屏蔽") {
                    ForEach(localOnlyForums, id: \.self) { forum in
                        HStack(spacing: 12) {
                            AvatarView(url: nil, name: forum.name, size: 44, ring: true)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(forum.name.isEmpty ? "未知吧" : forum.name).font(.subheadline.weight(.semibold))
                                Text("服务端没有记录，仅在这台设备上屏蔽")
                                    .font(.caption2)
                                    .foregroundStyle(OolongTheme.secondaryText)
                                    .lineLimit(1)
                            }
                            Spacer()
                            if cancellingLocal == forum {
                                ProgressView().controlSize(.small)
                            } else {
                                Button("取消屏蔽") { Task { await cancelLocal(forum) } }
                                    .font(.footnote.weight(.medium))
                                    .buttonStyle(.bordered)
                                    .tint(OolongTheme.secondaryText)
                            }
                        }
                        .padding(.vertical, 2)
                        .opacity(cancellingLocal == forum ? 0.45 : 1)
                        .animation(OolongMotion.fadeOut, value: cancellingLocal)
                    }
                }
            }
            if hasMore && !isLoading {
                LoadMoreButton { Task { await loadMore() } }
            }
        }
        .navigationTitle("屏蔽的吧")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await reload() }
        .task { await reload() }

        .modifier(PushDepthReporter())
    }

    private func reload() async {
        page = 0
        withAnimation(OolongMotion.fadeOut) { forums = [] }
        hasMore = false
        await loadMore()
    }

    private func loadMore() async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let next = page + 1
            let result = try await FormAPI.shared.dislikedForums(page: next)
            let fresh = result.forums.filter { forum in !forums.contains { $0.id == forum.id } }
            withAnimation(OolongMotion.settle) { forums.append(contentsOf: fresh) }
            hasMore = result.hasMore && !fresh.isEmpty
            page = next
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func cancel(_ forum: DislikedForum) async {
        cancelling = forum.id
        defer { cancelling = nil }
        do {
            try await FormAPI.shared.cancelDislike(forumId: forum.id)
            withAnimation(OolongMotion.dismiss) { forums.removeAll { $0.id == forum.id } }
            // The local block goes with it, or the forum would stay hidden here
            // even after the server-side unblock.
            BlockedForumsStore.shared.unblock(id: forum.id, name: forum.name)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Lets a locally-only blocked forum back in. The server is asked too when
    /// the entry carries a real id, but its answer does not gate the local
    /// unblock — the server never recorded this entry in the first place.
    private func cancelLocal(_ forum: BlockedForum) async {
        cancellingLocal = forum
        defer { cancellingLocal = nil }
        if forum.id != 0 {
            try? await FormAPI.shared.cancelDislike(forumId: forum.id)
        }
        blockedForums.unblock(id: forum.id, name: forum.name)
    }
}
