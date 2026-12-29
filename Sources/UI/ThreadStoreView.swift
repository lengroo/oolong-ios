import SwiftUI

/// 我的收藏, from c/f/post/threadstore.
struct ThreadStoreView: View {
    @EnvironmentObject private var account: AccountModel
    @ObservedObject private var settings = SettingsStore.shared
    @State private var threads: [ThreadSummary] = []
    @State private var page = 0
    @State private var hasMore = true
    @State private var isLoading = false
    /// Whether the first page has come back: until then an empty list is
    /// still loading, not empty.
    @State private var hasLoaded = false
    @State private var errorMessage: String?
    @State private var undoOffer: UndoOffer?
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    /// The like and open actions for this list's rows.
    @StateObject private var rowActions = ThreadRowActions()

    var body: some View {
        List {
            if let errorMessage {
                ErrorBanner(message: errorMessage) { Task { await reload() } }
                    .transition(.opacity)
            }
            if threads.isEmpty && (isLoading || !hasLoaded) {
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
                        initialSortType: settings.collectThreadDescSort ? 1 : 0,
                        storeMarkPostId: thread.storeMarkPostId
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
                        onUnstore: { Task { await remove(thread) } }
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
        .opacity(isLoading && hasLoaded && !threads.isEmpty ? 0.55 : 1)
        .animation(OolongMotion.settle, value: isLoading)
        .undoToast($undoOffer, voiceOverEnabled: voiceOverEnabled)
        // A thread read on from here comes back with its mark moved, or
        // gone if it was taken out of the store there.
        .onReceive(NotificationCenter.default.publisher(for: .threadStoreChanged)) { note in
            guard let threadId = note.userInfo?["threadId"] as? Int64 else { return }
            if let mark = note.userInfo?["markPostId"] as? Int64 {
                if let index = threads.firstIndex(where: { $0.id == threadId }) {
                    threads[index].storeMarkPostId = mark
                    // Read up to the newest post the list knew of: nothing
                    // is left after the mark. Short of it, how much is
                    // left is not known here, so the count stands.
                    if mark >= threads[index].storeMaxPostId, threads[index].storeMaxPostId > 0 {
                        threads[index].storeNewPostCount = 0
                    }
                }
            } else {
                withAnimation(OolongMotion.dismiss) {
                    threads.removeAll { $0.id == threadId }
                }
            }
        }
        .sheet(isPresented: $rowActions.showLogin) { WebLoginView().environmentObject(account) }

        .modifier(PushDepthReporter())
    }

    /// Takes a thread out of the store and off the list once the server
    /// agrees, with a way to put it back read up to where it was.
    private func remove(_ thread: ThreadSummary) async {
        // Read before the call: the store-change note it sends takes the
        // thread off this list too.
        let place = threads.firstIndex { $0.id == thread.id } ?? threads.count
        do {
            try await FormAPI.shared.removeStore(threadId: thread.id, forumId: thread.forumId)
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        withAnimation(OolongMotion.dismiss) {
            threads.removeAll { $0.id == thread.id }
        }
        undoOffer = UndoOffer(text: "已取消收藏") {
            Task { await putBack(thread, at: place) }
        }
    }

    /// Stores a removed thread again, read up to its old mark, back in
    /// its place in the list.
    private func putBack(_ thread: ThreadSummary, at place: Int) async {
        do {
            let mark = thread.storeMarkPostId != 0 ? thread.storeMarkPostId : thread.firstPostId
            try await FormAPI.shared.addStore(threadId: thread.id, postId: mark)
            guard !threads.contains(where: { $0.id == thread.id }) else { return }
            withAnimation(OolongMotion.settle) {
                threads.insert(thread, at: min(max(place, 0), threads.count))
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Reloads from the first page, holding the list in place, dimmed,
    /// until the new first page takes its place; a failure leaves the
    /// list as it was.
    private func reload() async {
        guard !isLoading else { return }
        page = 0
        hasMore = true
        await loadMore(replacing: true)
    }

    private func loadMore(replacing: Bool = false) async {
        guard !isLoading, hasMore else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let next = page + 1
            let result = try await FormAPI.shared.threadStore(page: next)
            if replacing {
                withAnimation(OolongMotion.settle) { threads = result.threads }
                hasMore = !result.threads.isEmpty
            } else {
                let fresh = result.threads.filter { thread in !threads.contains { $0.id == thread.id } }
                withAnimation(OolongMotion.settle) { threads.append(contentsOf: fresh) }
                // The store page carries no has-more flag: an empty page is the end.
                hasMore = !fresh.isEmpty
            }
            page = next
            hasLoaded = true
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
            hasLoaded = true
        }
    }
}
