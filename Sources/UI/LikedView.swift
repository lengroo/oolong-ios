import SwiftUI

/// The threads and replies the user liked, latest first.
struct LikedView: View {
    @ObservedObject private var settings = SettingsStore.shared
    enum Mode: String, CaseIterable, Identifiable {
        case threads = "帖子"
        case replies = "回复"

        var id: String { rawValue }
    }

    @State private var mode: Mode = .threads
    @State private var threads: [ThreadSummary] = []
    @State private var replies: [LikedReply] = []
    @State private var page = 0
    @State private var hasMore = true
    @State private var isLoading = false
    @State private var errorMessage: String?
    @EnvironmentObject private var account: AccountModel
    /// The like and open actions for this list's rows.
    @StateObject private var rowActions = ThreadRowActions()

    var body: some View {
        List {
            Picker("类型", selection: $mode) {
                ForEach(Mode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .listRowSeparator(.hidden)
            .onChange(of: mode) { _ in
                Task { await reload() }
            }

            if let errorMessage {
                Section {
                    ErrorBanner(message: errorMessage) { Task { await reload() } }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .transition(.opacity)
                }
            }

            if mode == .threads {
                if threads.isEmpty && isLoading {
                    LoadingRow()
                } else if threads.isEmpty && errorMessage == nil {
                    EmptyHint(
                        title: "还没有赞过的帖子",
                        systemImage: "heart",
                        detail: "给帖子点赞之后，它会出现在这里"
                    )
                    .listRowSeparator(.hidden)
                    .transition(.opacity)
                }
                ForEach(threads) { thread in
                    NavigationLink {
                        ThreadDetailView(thread: thread, forumName: thread.forumName)
                    } label: {
                        ThreadRowView(
                            thread: thread,
                            isLiked: rowActions.isLiked(thread),
                            onAgree: {
                                Task {
                                    if let message = await rowActions.agree(thread, account: account) {
                                        errorMessage = message
                                    }
                                }
                            },
                            onOpenThread: { rowActions.selectedThread = thread }
                        )
                    }
                }
            } else {
                if replies.isEmpty && isLoading {
                    LoadingRow()
                } else if replies.isEmpty && errorMessage == nil {
                    EmptyHint(
                        title: "还没有赞过的回复",
                        systemImage: "heart",
                        detail: "给回复点赞之后，它会出现在这里"
                    )
                    .listRowSeparator(.hidden)
                    .transition(.opacity)
                }
                ForEach(replies) { reply in
                    NavigationLink {
                        ThreadDetailView(thread: reply.thread, forumName: reply.thread.forumName)
                    } label: {
                        likedReplyRow(reply)
                    }
                }
            }

            if hasMore && !isLoading && (mode == .threads ? !threads.isEmpty : !replies.isEmpty) {
                LoadMoreButton { Task { await loadMore() } }
            }
        }
        .opacity(isLoading && !(mode == .threads ? threads.isEmpty : replies.isEmpty) ? 0.55 : 1)
        .animation(OolongMotion.settle, value: isLoading)
        .navigationTitle("赞过的")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            await reload()
        }
        .task {
            await loadMore()
        }
        .navigationDestination(isPresented: rowActions.isThreadPresented) {
            if let thread = rowActions.selectedThread {
                ThreadDetailView(thread: thread, forumName: thread.forumName)
            }
        }
        .animation(OolongMotion.page, value: rowActions.selectedThread != nil)
        .sheet(isPresented: $rowActions.showLogin) { WebLoginView().environmentObject(account) }

        .modifier(PushDepthReporter())
    }

    /// One reply the user liked, under the thread it was made in.
    private func likedReplyRow(_ reply: LikedReply) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                AvatarView(url: TiebaUser.portraitURL(reply.authorPortrait), name: reply.authorName, size: 24, ring: true)
                Text(reply.authorName)
                    .font(.caption.weight(.semibold))
                Spacer()
                Text(reply.createdDate, style: .relative)
                    .font(.caption2)
                    .foregroundStyle(OolongTheme.secondaryText)
            }
            if !reply.content.isEmpty {
                Text(reply.content)
                    .font(.subheadline)
                    .lineLimit(3)
            }
            Text(reply.thread.title)
                .font(.footnote)
                .foregroundStyle(OolongTheme.secondaryText)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(OolongTheme.card, in: RoundedRectangle(cornerRadius: OolongTheme.smallRadius, style: .continuous))
        }
        .padding(.vertical, 2)
    }

    private func reload() async {
        // The list stays, dimmed, until the new first page takes its
        // place; switching 帖子/回复 holds the other list too.
        page = 0
        hasMore = true
        errorMessage = nil
        await loadMore(replacing: true)
    }

    private func loadMore(replacing: Bool = false) async {
        guard !isLoading, hasMore else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let next = page + 1
            let result = try await FormAPI.shared.likes(replies: mode == .replies, page: next)
            if mode == .threads {
                withAnimation(OolongMotion.settle) {
                    if replacing {
                        threads = result.threads
                    } else {
                        threads.append(contentsOf: result.threads.filter { thread in
                            !threads.contains { $0.id == thread.id }
                        })
                    }
                }
            } else {
                withAnimation(OolongMotion.settle) {
                    if replacing {
                        replies = result.replies
                    } else {
                        replies.append(contentsOf: result.replies.filter { reply in
                            !replies.contains { $0.id == reply.id }
                        })
                    }
                }
            }
            page = next
            hasMore = result.hasMore
        } catch {
            errorMessage = error.localizedDescription
            if !replacing { hasMore = false }
        }
    }
}
