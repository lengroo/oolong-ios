import SwiftUI

/// 我的收藏, from c/f/post/threadstore.
struct ThreadStoreView: View {
    @EnvironmentObject private var account: AccountModel
    @ObservedObject private var settings = SettingsStore.shared
    @State private var threads: [ThreadSummary] = []
    @State private var page = 0
    @State private var hasMore = true
    @State private var isLoading = false
    @State private var errorMessage: String?
    /// The like and open actions for this list's rows.
    @StateObject private var rowActions = ThreadRowActions()

    var body: some View {
        List {
            if let errorMessage {
                ErrorBanner(message: errorMessage) { Task { await reload() } }
                    .transition(.opacity)
            }
            if threads.isEmpty && isLoading {
                LoadingRow()
            } else if threads.isEmpty && errorMessage == nil {
                EmptyHint(
                    title: "还没有收藏",
                    systemImage: "bookmark",
                    detail: "在帖子的菜单里可以收藏"
                )
                .listRowSeparator(.hidden)
                .transition(.opacity)
            }
            ForEach(threads) { thread in
                NavigationLink {
                    // 收藏页的打开设置: 只看楼主、倒序, from 浏览 → 帖子.
                    ThreadDetailView(
                        thread: thread,
                        forumName: thread.forumName,
                        seeLz: settings.collectThreadSeeLz,
                        initialSortType: settings.collectThreadDescSort ? 1 : 0
                    )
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
                        onOpenThread: { rowActions.selectedThread = thread },
                        onUnstore: {
                            Task {
                                do {
                                    try await FormAPI.shared.removeStore(threadId: thread.id, forumId: thread.forumId)
                                    threads.removeAll { $0.id == thread.id }
                                } catch {
                                    errorMessage = error.localizedDescription
                                }
                            }
                        }
                    )
                }
                .task {
                    if thread.id == threads.last?.id { await loadMore() }
                }
            }
            if hasMore && !threads.isEmpty && !isLoading {
                LoadMoreButton { Task { await loadMore() } }
            }
        }
        .navigationTitle("我的收藏")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await reload() }
        .task { await reload() }
        .navigationDestination(isPresented: rowActions.isThreadPresented) {
            if let thread = rowActions.selectedThread {
                ThreadDetailView(thread: thread, forumName: thread.forumName)
            }
        }
        .animation(OolongMotion.page, value: rowActions.selectedThread != nil)
        .sheet(isPresented: $rowActions.showLogin) { WebLoginView().environmentObject(account) }

        .modifier(PushDepthReporter())
    }

    private func reload() async {
        guard !isLoading else { return }
        page = 0
        hasMore = true
        withAnimation(OolongMotion.fadeOut) { threads = [] }
        await loadMore()
    }

    private func loadMore() async {
        guard !isLoading, hasMore else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let next = page + 1
            let result = try await FormAPI.shared.threadStore(page: next)
            let fresh = result.threads.filter { thread in !threads.contains { $0.id == thread.id } }
            withAnimation(OolongMotion.settle) { threads.append(contentsOf: fresh) }
            // The store page carries no has-more flag: an empty page is the end.
            hasMore = !fresh.isEmpty
            page = next
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
