import SwiftUI

/// One floor's replies on their own page, upstream's SubPostsRoute — the 经典楼中楼样式.
/// The floor's preview replies load first, then the rest page by page (c/f/pb/floor).
struct SubPostsView: View {
    let threadId: Int64
    let forumId: Int64
    let post: PostModel
    /// The reply tapped in the classic preview block, if any: the page opens
    /// scrolled to it and lights it up, as upstream does.
    var targetSubId: Int64? = nil

    @EnvironmentObject private var account: AccountModel
    @ObservedObject private var settings = SettingsStore.shared

    @State private var subs: [SubPostModel] = []
    @State private var page = 0
    @State private var hasMore = true
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var agreedPosts: Set<Int64> = []
    @State private var viewerRequest: ViewerRequest?
    @State private var highlightedId: Int64?
    @State private var didLocate = false

    var body: some View {
        ScrollViewReader { proxy in
            list
                .task {
                    if subs.isEmpty { await loadMore() }
                    locateTarget(proxy)
                }
        }
    }

    private var list: some View {
        List {
            if let errorMessage {
                ErrorBanner(message: errorMessage) {
                    Task { await reload() }
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .transition(.opacity)
            }
            if subs.isEmpty && isLoading {
                LoadingRow()
            } else if subs.isEmpty && errorMessage == nil {
                EmptyHint(
                    title: "这里还没有回复",
                    systemImage: "text.bubble",
                    detail: "下拉可以刷新再看一次"
                )
                .listRowSeparator(.hidden)
                .transition(.opacity)
            }
            ForEach(subs) { sub in
                SubReplyRow(
                    sub: sub,
                    threadId: threadId,
                    postId: post.id,
                    isAgreed: agreedPosts.contains(sub.id),
                    onAgree: { Task { await agreeSub(sub) } },
                    onOpenImage: { images, index in
                        viewerRequest = ViewerRequest(images: images, startIndex: index)
                    }
                )
                .id(sub.id)
                .listRowBackground(highlightedId == sub.id ? OolongTheme.accentSoft : Color.clear)
                .task {
                    if sub.id == subs.last?.id { await loadMore() }
                }
            }
            if !subs.isEmpty {
                if isLoading {
                    LoadMoreFooter(isLoading: true)
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                } else if !hasMore {
                    LoadMoreFooter()
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(OolongTheme.background)
        .navigationTitle(post.floor > 0 ? "\(post.floor) 楼的回复" : "回复")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await reload() }
        .fullScreenCover(item: $viewerRequest) { request in
            PhotoViewer(images: request.images, startIndex: request.startIndex)
        }

        .modifier(PushDepthReporter())
    }

    /// After the first page loads, bring the tapped reply into view and light
    /// it up briefly. Looked for on the first page only, as upstream does: a
    /// reply the floor brought with it is there, and a later page must not
    /// pull the list away.
    private func locateTarget(_ proxy: ScrollViewProxy) {
        guard !didLocate, let targetSubId else { return }
        didLocate = true
        guard subs.contains(where: { $0.id == targetSubId }) else { return }
        highlightedId = targetSubId
        Task { @MainActor in
            // Let the list lay the rows out before scrolling to one of them.
            try? await Task.sleep(nanoseconds: 150_000_000)
            withAnimation(OolongMotion.settle) {
                proxy.scrollTo(targetSubId, anchor: .center)
            }
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            withAnimation(OolongMotion.fadeOut) { highlightedId = nil }
        }
    }

    private func reload() async {
        // The like marks are re-read with the page, not kept over it.
        agreedPosts = []
        page = 0
        withAnimation(OolongMotion.fadeOut) { subs = [] }
        hasMore = true
        await loadMore()
    }

    private func loadMore() async {
        guard !isLoading, hasMore else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let next = page + 1
            let result = try await OolongAPI.shared.floorPage(
                threadId: threadId,
                postId: post.id,
                forumId: forumId,
                page: next,
                // Opened at one reply, the first page is the one around it,
                // read by time so the pages before and after are its neighbours.
                subPostId: next == 1 ? (targetSubId ?? 0) : 0,
                byTime: settings.subPostSort == "earliest" || (next == 1 && targetSubId != nil),
                previewIds: next == 1 ? post.subPosts.map { $0.id } : []
            )
            // The server returns the replies in its own order; the 楼中楼排序
            // setting decides the order shown, hottest first or earliest first.
            let fresh = settings.sortedSubPosts(result.posts.filter { sub in !subs.contains { $0.id == sub.id } })
            withAnimation(OolongMotion.settle) { subs.append(contentsOf: fresh) }
            for sub in fresh where sub.hasAgree { agreedPosts.insert(sub.id) }
            page = next
            hasMore = result.page.hasMore && !fresh.isEmpty
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Likes or unlikes one reply, through the same endpoint as the floors.
    private func agreeSub(_ sub: SubPostModel) async {
        guard account.isSignedIn else { return }
        let agreed = agreedPosts.contains(sub.id)
        do {
            _ = try await FormAPI.shared.opAgree(
                target: .subPost(threadId: threadId, subPostId: sub.id),
                forumId: forumId,
                undo: agreed
            )
            if agreed { agreedPosts.remove(sub.id) } else { agreedPosts.insert(sub.id) }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
