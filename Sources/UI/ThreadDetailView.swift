import SwiftUI

/// One thread: its posts, the few replies under each, and what can be done to them — agreeing,
/// storing, reporting, deleting, replying. c/f/pb/page, c/f/pb/floor, c/c/agree/opAgree,
/// c/c/post/addstore, c/c/bawu/delpost.
struct ThreadDetailView: View {
    let thread: ThreadSummary
    let forumName: String

    @EnvironmentObject private var account: AccountModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @ObservedObject private var settings = SettingsStore.shared
    @State private var posts: [PostModel] = []
    @State private var threadInfo: ThreadSummary?
    @State private var page = 0
    @State private var totalPages = 1
    @State private var hasMore = true
    @State private var isLoading = false
    /// A sort/scope change during a load is remembered and run when the load
    /// finishes, and the in-flight result is discarded — see LoadGate.
    @State private var loadGate = LoadGate()
    /// A pull-to-refresh is running: the refresh control already spins, so
    /// the skeleton stays off and the old floors are not swapped for placeholders.
    @State private var errorMessage: String?
    @State private var toast: String?
    /// A note with a button — 继续看 where reading stopped, 查看 a reply just
    /// sent. Local to this page, so it goes away with the page that asked
    /// for it; the token keeps an older note's timer from clearing a newer one.
    private enum ToastAction {
        case resume(postId: Int64, seeLz: Bool)
        case viewReply(postId: Int64)
    }
    private struct ButtonToast {
        let token: UUID
        let text: String
        let button: String
        let action: ToastAction
    }
    @State private var buttonToast: ButtonToast?
    @State private var sortType = 0
    @State private var sortApplied = false
    /// Whether the server has a pick （推荐） of this thread's replies,
    /// as its page last said; without one the menu leaves 推荐 out and
    /// the replies are read oldest first.
    @State private var hasPick = true
    /// How many replies the user knows the thread to have: the most any
    /// copy of it told, and the user's own since. -1 while unknown.
    @State private var knownReplies = -1
    @State private var onlyAuthor = false
    @State private var expanded: [Int64: [SubPostModel]] = [:]
    @State private var loadingFloor: Int64?
    /// One sheet at a time: the composer, the login page, the report page, the
    /// moderation panel. A single .sheet(item:) instead of four booleans, so two
    /// presentations can never collide and the current one is always visible.
    private enum Sheet: Identifiable {
        case composer(replyTo: PostModel?)
        case login
        case report(URL)
        case moderation

        var id: String {
            switch self {
            case .composer: return "composer"
            case .login: return "login"
            case .report: return "report"
            case .moderation: return "moderation"
            }
        }
    }
    @State private var sheet: Sheet?
    @State private var agreedPosts: Set<Int64> = []
    @State private var stored = false
    /// The store mark this thread was opened with, from the store list;
    /// 0 when it was not opened from there. Leaving past it asks whether
    /// to move the mark, as upstream does; a saved copy never asks,
    /// since it cannot move it.
    private let storeMarkPostId: Int64
    @State private var askMoveMark = false
    /// The furthest floor that has been on screen, and its post: where
    /// reading has got to, for the store mark.
    @State private var lastVisiblePostId: Int64 = 0
    @State private var lastVisibleFloor = 0
    @State private var confirmDelete: PostModel?
    /// A reply inside a floor, waiting on its delete confirmation, and
    /// the floor it sits in.
    @State private var confirmDeleteSub: SubPostModel?
    @State private var confirmDeleteSubFloor: PostModel?
    @State private var viewerRequest: ViewerRequest?
    @State private var memberAuthor: TiebaUser?
    @State private var playingVideo: TiebaVideo?
    @State private var isFollowing = false
    /// Whether this page reads a saved copy instead of the network: the list
    /// comes from the archive, and anything that writes to the server is off.
    @State private var offline: Bool
    /// The saved record for this thread, when there is one: the menu's
    /// save/update/delete actions follow it.
    @State private var offlineRecord: OfflineRecord?
    /// The follow check failed, so the button cannot know which way it goes yet.
    @State private var followError = false
    @State private var showJump = false
    @State private var jumpText = ""
    @State private var following = false
    /// The server's like state for the thread itself, overridable by a tap. A tap
    /// toggles it locally and tells the server; the next reload re-reads it.
    @State private var threadLikedOverride: Bool?

    /// The floor whose replies open on their own page, when 楼中楼样式 is 经典.
    @State private var subPostsFloor: PostModel?
    /// The reply tapped in the classic preview block: the replies page opens
    /// scrolled to it and lights it up, as upstream does.
    @State private var subPostsTargetId: Int64?
    /// The floor to scroll to after a reply of mine lands on the last page:
    /// set once the new floor is in the list, consumed by scrollContent.
    @State private var scrollToPostId: Int64?
    /// Whether that scroll lands the floor at the top (a jump, an anchor) or
    /// the bottom (a reply just sent at the end).
    @State private var scrollAnchorTop = false
    /// The floor lit up briefly after an anchor load lands on it.
    @State private var highlightedPostId: Int64?
    /// The opening post, kept apart from the loaded floors: an anchor load
    /// replaces the floors with the page around its target, which need not
    /// carry the first floor, and the header still renders it.
    @State private var firstPost: PostModel?
    /// Floors on screen now, for where a reply just sent comes in and for
    /// the place reading has got to.
    @State private var visiblePostIds: Set<Int64> = []
    /// The pending write of the reading place, debounced a second behind
    /// the last floor that came on screen.
    @State private var readPlaceTask: Task<Void, Never>?
    /// The continue-reading offer is made once per opening.
    @State private var offeredResume = false
    /// A scope change made by resuming, whose reload the anchor load replaces.
    @State private var suppressScopeReload = false
    /// The order and scope the floors on screen belong to, to go back
    /// to when a switch cannot be loaded.
    @State private var shownSortType = 0
    @State private var shownOnlyAuthor = false
    @State private var suppressSortReload = false
    /// The first load has run: coming back from a floor's replies page does
    /// not load the thread again from its start.
    @State private var didInitialLoad = false

    /// seeLz opens the thread showing only the original poster; initialSortType is an
    /// order of the thread's own (0 正序 / 1 倒序 / 2 推荐）, from the 收藏页的打开设置.
    /// Without one the thread opens by the global 楼层排序 setting.
    /// targetPostId opens the thread at that floor, oldest first, and
    /// targetSubPostId at that reply inside it. offline opens a saved copy
    /// instead of the network.
    private let initialSortType: Int?
    private let targetPostId: Int64?
    private let targetSubPostId: Int64?

    init(thread: ThreadSummary, forumName: String, seeLz: Bool = false, initialSortType: Int? = nil, offline: Bool = false, targetPostId: Int64? = nil, targetSubPostId: Int64? = nil, storeMarkPostId: Int64 = 0) {
        self.thread = thread
        self.forumName = forumName
        self.initialSortType = initialSortType
        self.targetPostId = targetPostId
        self.targetSubPostId = targetSubPostId
        self.storeMarkPostId = storeMarkPostId
        _stored = State(initialValue: storeMarkPostId != 0)
        _knownReplies = State(initialValue: thread.replyNum > 0 ? thread.replyNum : -1)
        _onlyAuthor = State(initialValue: seeLz)
        _offline = State(initialValue: offline)
        // Opened at a floor, the replies go from the oldest.
        if targetPostId != nil {
            _sortType = State(initialValue: 0)
            _sortApplied = State(initialValue: true)
        }
    }

    private var current: ThreadSummary { threadInfo ?? thread }
    private var forumId: Int64 { current.forumId }

    /// Whom the reply composer's @ list offers first: the thread author,
    /// then each loaded floor's author with their floor as the role.
    private var mentionParticipants: [(user: TiebaUser, role: String)] {
        var result: [(user: TiebaUser, role: String)] = []
        if let author = current.author {
            result.append((author, "楼主"))
        }
        for post in posts {
            if let author = post.author {
                result.append((author, post.floor > 0 ? "\(post.floor) 楼" : ""))
            }
            for sub in post.subPosts {
                if let author = sub.author {
                    result.append((author, ""))
                }
            }
        }
        return result
    }
    private var isOwnThread: Bool { current.author?.id == account.session?.uidValue }
    /// The first post, when it has loaded. The header renders it as the opening
    /// post, so the list below starts at the second floor instead of repeating it.
    private var opPost: PostModel? { firstPost ?? posts.first { $0.floor == 1 } }
    private var floors: [PostModel] { posts.filter { $0.floor != 1 } }
    /// Whether the pages can be jumped to: both orders by time page by
    /// number — a page holds the same replies in each — but 推荐 has no
    /// pages to jump in, and a saved copy's pages run the other way 倒序.
    private var canJump: Bool {
        (effectiveSort == 0 || effectiveSort == 1) && !(offline && effectiveSort == 1)
    }
    /// The order the replies are in: the one asked for, unless the
    /// server has no pick for this thread.
    private var effectiveSort: Int { sortType == 2 && !hasPick ? 0 : sortType }
    private var sortName: String {
        effectiveSort == 2 ? "推荐" : effectiveSort == 1 ? "倒序" : "正序"
    }
    private var isThreadLiked: Bool { threadLikedOverride ?? current.hasAgree }
    /// The thread's like count, adjusted by a tap until the next reload re-reads it.
    private var shownThreadAgreeNum: Int {
        current.agreeNum + (isThreadLiked ? 1 : 0) - (current.hasAgree ? 1 : 0)
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            scrollContent

            VStack(spacing: 8) {
                toastView
                    .padding(.bottom, !settings.hideReply && !offline ? 0 : 100)
                if !settings.hideReply, !offline {
                    replyCapsule
                }
            }
        }
        .animation(OolongMotion.settle, value: settings.hideReply)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(storeMarkPostId != 0)
        .toolbar { threadToolbar }
        .confirmationDialog(
            "更新收藏进度到第\(lastVisibleFloor)楼？",
            isPresented: $askMoveMark,
            titleVisibility: .visible
        ) {
            Button("更新并返回") {
                let mark = lastVisiblePostId
                Task {
                    try? await FormAPI.shared.addStore(threadId: current.id, postId: mark)
                    dismiss()
                }
            }
            Button("不更新，直接返回") { dismiss() }
            Button("取消", role: .cancel) {}
        }
        .refreshable {
            await reload()
        }
        .task {
            guard !didInitialLoad else { return }
            didInitialLoad = true
            if !sortApplied {
                // 推荐 is the server's pick; a saved copy opens in 正序 instead.
                let wanted = initialSortType ?? settings.threadSort
                sortType = offline && wanted == 2 ? 0 : wanted
                sortApplied = true
            }
            shownSortType = sortType
            shownOnlyAuthor = onlyAuthor
            refreshOfflineState()
            // Where reading stopped last time, read before this visit is
            // recorded over it.
            let place = resumePlace()
            if let targetPostId, !offline {
                await anchorLoad(postId: targetPostId, subPostId: targetSubPostId)
            } else {
                await reload()
            }
            if let place { offerResume(place) }
            if !offline { await loadFollowState() }
        }
        .onChange(of: sortType) { _ in
            if suppressSortReload {
                suppressSortReload = false
            } else {
                Task { await reload() }
            }
        }
        .onChange(of: onlyAuthor) { _ in
            if suppressScopeReload {
                suppressScopeReload = false
            } else {
                Task { await reload() }
            }
        }
        .alert("跳转页", isPresented: $showJump) {
            TextField("页码", text: $jumpText)
                .keyboardType(.numberPad)
                .onChange(of: jumpText) { value in
                    // More digits than any thread's pages take, and still
                    // a number; past the end is the last page.
                    let digits = String(value.filter { $0.isNumber }.prefix(6))
                    if digits != value { jumpText = digits }
                }
            Button("跳转") {
                Task { await jumpToPage(Int(jumpText) ?? 1) }
            }
            .disabled(!canJump)
            Button("取消", role: .cancel) {}
        } message: {
            // Outside 正序 the page on screen isn't known, so the dialog
            // gives the number of pages instead.
            Text(sortType == 0 && page > 0
                ? "当前第 \(page) 页，共 \(totalPages) 页"
                : "共 \(totalPages) 页")
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .composer(let replyTo):
                ReplyComposer(threadId: current.id, forumId: forumId, forumName: forumName, replyTo: replyTo, onSent: { result in
                    Task { await didSendReply(result, replyTo: replyTo) }
                }, participants: mentionParticipants, threadTitle: current.title)
                    .environmentObject(account)
            case .login:
                WebLoginView().environmentObject(account)
            case .report(let url):
                NavigationStack {
                    TiebaWebView(url: url)
                        .navigationTitle("举报")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("关闭") { self.sheet = nil }
                            }
                        }
                }
            case .moderation:
                ModerationPanel(
                    forumName: current.forumName,
                    forumId: current.forumId,
                    threadId: current.id,
                    posts: posts
                ) {
                    await reload()
                }
                .environmentObject(account)
            }
        }
        .sheet(item: $memberAuthor) { author in
            ForumMemberSheetView(author: author, forumId: forumId, forumName: forumName)
        }
        .fullScreenCover(item: $viewerRequest) { request in
            PhotoViewer(images: request.images, startIndex: request.startIndex, threadId: request.threadId, forumId: request.forumId, loadReplies: request.loadReplies, loadSubReplies: request.loadSubReplies)
        }
        .fullScreenCover(item: $playingVideo) { video in
            VideoViewer(video: video, title: current.title)
        }
        .confirmationDialog(
            "删除这条回复？",
            isPresented: Binding(
                get: { confirmDelete != nil || confirmDeleteSub != nil },
                set: { if !$0 { confirmDelete = nil; confirmDeleteSub = nil; confirmDeleteSubFloor = nil } }
            )
        ) {
            Button("删除", role: .destructive) {
                if let sub = confirmDeleteSub, let floor = confirmDeleteSubFloor {
                    Task { await deleteSub(sub, in: floor) }
                } else if let post = confirmDelete {
                    Task { await delete(post) }
                }
            }
            Button("取消", role: .cancel) {
                confirmDelete = nil
                confirmDeleteSub = nil
                confirmDeleteSubFloor = nil
            }
        }
        // 经典样式: the replies under a floor open on their own page.
        .navigationDestination(isPresented: Binding(get: { subPostsFloor != nil }, set: { if !$0 { subPostsFloor = nil; subPostsTargetId = nil } })) {
            if let floor = subPostsFloor {
                SubPostsView(
                    threadId: current.id, forumId: forumId, post: floor,
                    targetSubId: subPostsTargetId,
                    threadAuthorId: current.author?.id, forumName: current.forumName
                )
            }
        }

        .modifier(PushDepthReporter())
    }

    /// Whether leaving should ask about moving the store mark: opened
    /// from the store, still stored, online, and read past the mark.
    private var markMayMove: Bool {
        storeMarkPostId != 0 && stored && !offline
            && lastVisiblePostId != 0 && lastVisiblePostId != storeMarkPostId
    }

    @ToolbarContentBuilder
    private var threadToolbar: some ToolbarContent {
        if storeMarkPostId != 0 {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    if markMayMove {
                        askMoveMark = true
                    } else {
                        dismiss()
                    }
                } label: {
                    HStack(spacing: 2) {
                        Image(systemName: "chevron.left").font(.body.weight(.semibold))
                        Text("返回")
                    }
                }
                .accessibilityLabel("返回")
            }
        }
        ToolbarItem(placement: .principal) {
            NavigationLink {
                ForumThreadListView(forumName: current.forumName)
            } label: {
                HStack(spacing: 6) {
                    AvatarView(url: nil, name: current.forumName, size: 28, ring: true)
                    Text(current.forumName)
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                }
            }
            .buttonStyle(PressButtonStyle(scale: 0.95))
        }

        ToolbarItem(placement: .topBarTrailing) {
            Button {
                Task { await threadAgree() }
            } label: {
                HStack(spacing: 4) {
                    ToggleIcon(checked: isThreadLiked, on: "heart.fill", off: "heart")
                    if shownThreadAgreeNum > 0 {
                        Text(shownThreadAgreeNum.abbreviated)
                            .contentTransition(.opacity)
                    }
                }
                .foregroundStyle(isThreadLiked ? OolongTheme.accentText : Color.primary)
                .animation(OolongMotion.settle, value: shownThreadAgreeNum)
            }
            .buttonStyle(PressButtonStyle(scale: 0.9))
            .accessibilityLabel("给主题点赞")
            .accessibilityValue(isThreadLiked ? "已点赞" : "未点赞")
        }

        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Menu {
                    sortPicker
                } label: {
                    Label("排序：\(sortName)", systemImage: effectiveSort == 2 ? "flame" : "arrow.up.arrow.down")
                }
                Button {
                    jumpText = String(max(page, 1))
                    showJump = true
                } label: {
                    // Outside 正序 the page on screen isn't known, so the
                    // menu gives the number of pages instead.
                    Label(
                        sortType == 0 && page > 0 ? "跳转页（\(page) / \(totalPages)）" : "跳转页（共 \(totalPages) 页）",
                        systemImage: "arrow.up.arrow.down.circle"
                    )
                }
                .disabled(!canJump || totalPages <= 1)
                // Storing and reporting take the thread online; a saved
                // copy leaves them out instead of refusing after the tap.
                if !offline {
                    Button {
                        Task { await toggleStore() }
                    } label: {
                        Label(stored ? "取消收藏" : "收藏", systemImage: stored ? "bookmark.fill" : "bookmark")
                    }
                }
                // Offline saving is manual, the way upstream does it: save here,
                // update the saved copy here, delete it here.
                if offlineRecord == nil {
                    Button {
                        Task { await saveOffline() }
                    } label: {
                        Label("离线保存", systemImage: "arrow.down.circle")
                    }
                } else {
                    Button {
                        Task { await saveOffline() }
                    } label: {
                        Label("更新离线版本", systemImage: "arrow.clockwise.circle")
                    }
                    Button(role: .destructive) {
                        Task { await deleteOffline() }
                    } label: {
                        Label("删除离线版本", systemImage: "trash")
                    }
                }
                // Reporting one's own thread means nothing.
                if !offline, !isOwnThread {
                    Button {
                        Task { await report() }
                    } label: {
                        Label("举报", systemImage: "flag")
                    }
                }
                if isOwnThread, !offline {
                    Button(role: .destructive) {
                        Task { await deleteThread() }
                    } label: {
                        Label("删除主题", systemImage: "trash")
                    }
                }
                Divider()
                Button {
                    if followError {
                        Task { await loadFollowState() }
                    } else {
                        Task { await toggleFollow() }
                    }
                } label: {
                    Label(
                        followError ? "关注状态未知，点按重试" : (isFollowing ? "取消关注本吧" : "关注本吧"),
                        systemImage: followError ? "exclamationmark.circle" : (isFollowing ? "heart.slash" : "heart")
                    )
                }
                .disabled(following || !account.isSignedIn)
                Divider()
                Button {
                    sheet = .moderation
                } label: {
                    Label("吧务管理", systemImage: "shield.lefthalf.filled")
                }
                ShareLink(item: URL(string: "https://tieba.baidu.com/p/\(thread.id)")!) {
                    Label("分享", systemImage: "square.and.arrow.up")
                }
                Button {
                    UIPasteboard.general.string = "https://tieba.baidu.com/p/\(thread.id)"
                } label: {
                    Label("复制链接", systemImage: "link")
                }
                Button {
                    if let url = URL(string: "https://tieba.baidu.com/p/\(thread.id)") {
                        UIApplication.shared.open(url)
                    }
                } label: {
                    Label("在浏览器打开", systemImage: "safari")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .accessibilityLabel("更多操作")
        }
    
    }

    private var scrollContent: some View {
        ScrollViewReader { proxy in
            ScrollView {
                threadContent
            }
            .background(OolongTheme.background)
            .onChange(of: scrollToPostId) { id in
                guard let id else { return }
                // Scrolling (and clearing the request) synchronously inside
                // onChange crashes: the scroll moves the list while the update
                // that set the id is still in flight — build 30 did this and
                // the app died right after the "已回复" toast. Defer both out
                // of the update cycle.
                Task { @MainActor in
                    withAnimation(OolongMotion.settle) {
                        proxy.scrollTo(id, anchor: scrollAnchorTop ? .top : .bottom)
                    }
                    scrollToPostId = nil
                }
            }
        }
    }

    /// The note over the list, plain or with its button. It floats, so it is
    /// seen wherever the reading has got to, not only at the top.
    @ViewBuilder
    private var toastView: some View {
        if let buttonToast {
            HStack(spacing: 12) {
                Text(buttonToast.text)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(OolongTheme.emphasis)
                Spacer()
                Button(buttonToast.button) {
                    let action = buttonToast.action
                    self.buttonToast = nil
                    Task { await runToastAction(action) }
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(OolongTheme.accentText)
                .buttonStyle(PressButtonStyle(scale: 0.95))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(OolongTheme.emphasisSoft, in: RoundedRectangle(cornerRadius: OolongTheme.smallRadius, style: .continuous))
            .padding(.horizontal, OolongTheme.padding)
            .transition(OolongMotion.swap)
        } else if let toast {
            Text(toast)
                .font(.footnote.weight(.medium))
                .foregroundStyle(OolongTheme.emphasis)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(OolongTheme.emphasisSoft, in: RoundedRectangle(cornerRadius: OolongTheme.smallRadius, style: .continuous))
                .padding(.horizontal, OolongTheme.padding)
                .transition(OolongMotion.swap)
        }
    }

    /// The orders the replies can take, 推荐 first; a saved copy has no
    /// server's pick to offer.
    private var sortPicker: some View {
        Picker("排序", selection: $sortType) {
            if !offline, hasPick {
                Text("推荐").tag(2)
            }
            Text("正序").tag(0)
            Text("倒序").tag(1)
        }
    }

    /// The scrollable thread: the opening post, the poll, the pills, the floors.
    /// A separate property so the compiler type-checks it on its own: the whole
    /// body as one expression blew the type-check budget (run #51).
    private var threadContent: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
                    headerTop

                    if let op = opPost {
                        opBody(op)
                    }

                    if let poll = current.poll {
                        PollView(
                            poll: poll,
                            threadId: current.id,
                            forumId: forumId,
                            onNeedLogin: { sheet = .login },
                            onVoted: { await reload() }
                        )
                    }

                    if opPost != nil {
                        actionPills
                    }

                    if let errorMessage {
                        ErrorBanner(message: errorMessage) { Task { await reload() } }
                            .padding(.vertical, 8)
                            .transition(.opacity)
                    }
                    if !posts.isEmpty {
                        replyHeaderRow
                    }

                    if posts.isEmpty && isLoading {
                        // The first load is a skeleton in the page's shape —
                        // the opening post, the pills, the reply header and
                        // three floors — not a bare spinner, so the page does
                        // not jump when the floors arrive.
                        ThreadDetailSkeleton()
                            .transition(.opacity)
                    }

                    floorList
                        .opacity(isLoading && !posts.isEmpty ? 0.55 : 1)
                    if opPost != nil, floors.isEmpty, !isLoading, !hasMore, errorMessage == nil {
                        Text(onlyAuthor ? "楼主还没有回复" : "还没有回复")
                            .font(.subheadline)
                            .foregroundStyle(OolongTheme.secondaryText)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 24)
                            .padding(.bottom, 8)
                    }
                    if posts.isEmpty && !isLoading && errorMessage == nil {
                        EmptyHint(
                            title: "这里还没有楼层",
                            systemImage: "text.bubble",
                            detail: "下拉可以刷新"
                        )
                        .listRowSeparator(.hidden)
                        .transition(.opacity)
                    }

                    if !posts.isEmpty {
                        listFooter
                    }
        }
        .animation(OolongMotion.fadeIn, value: errorMessage)
        .animation(OolongMotion.fadeIn, value: isLoading)
        .safeAreaInset(edge: .bottom) {
            // The reply capsule floats above the tab bar; the list needs room
            // to scroll its last floor above it (the tab bar's own 84 pt inset
            // covers the pill, this covers the capsule).
            Color.clear.frame(height: settings.hideReply ? 0 : 80)
        }
    }

    private var floorList: some View {
                    ForEach(floors) { post in
                        PostCell(
                            post: post,
                            threadId: current.id,
                            agreedPosts: agreedPosts,
                            isOriginalPoster: post.author?.id == current.author?.id && current.author != nil,
                            expandedSubPosts: expanded[post.id],
                            isLoadingFloor: loadingFloor == post.id,
                            canDelete: !offline && account.isSignedIn
                                && (post.author?.id == account.session?.uidValue || isOwnThread),
                            canDeleteSub: { sub in
                                !offline && account.isSignedIn
                                    && (sub.author?.id == account.session?.uidValue || isOwnThread)
                            },
                            onExpand: {
                                // 经典样式 opens the replies on their own page; 时间线 expands them inline.
                                if settings.subPostStyle == "classic" {
                                    subPostsTargetId = nil
                                    subPostsFloor = post
                                } else {
                                    Task { await expandFloor(post) }
                                }
                            },
                            onOpenSubPost: { sub in
                                subPostsTargetId = sub.id
                                subPostsFloor = post
                            },
                            onReply: {
                                guard !offlineBlocked() else { return }
                                guard account.isSignedIn else { sheet = .login; return }
                                sheet = .composer(replyTo: post)
                            },
                            onAgree: { Task { await agree(post) } },
                            onAgreeSub: { sub in Task { await agreeSub(sub) } },
                            onDelete: { confirmDelete = post },
                            onDeleteSub: { sub in
                                confirmDeleteSub = sub
                                confirmDeleteSubFloor = post
                            },
                            onOpenImage: { index in
                                // The viewer pages through every picture the thread has
                                // loaded so far, not just this post's, as the thread's
                                // own picture page does.
                                let before = posts.prefix(while: { $0.id != post.id }).flatMap { $0.images }.count
                                viewerRequest = ViewerRequest(images: posts.flatMap { $0.images }, startIndex: before + index, threadId: current.id, forumId: forumId, loadReplies: settings.viewerLoadsReplyImages, loadSubReplies: settings.viewerLoadsSubReplyImages)
                            },
                            onOpenSubImage: { images, index in
                                viewerRequest = ViewerRequest(images: images, startIndex: index)
                            },
                            onOpenVideo: { video in
                                playingVideo = video
                            },
                            showMedia: !settings.hideMedia,
                            onOpenMember: { memberAuthor = $0 },
                            onToast: { showToast($0) }
                        )
                        .id(post.id)
                        .background(highlightedPostId == post.id ? OolongTheme.accentSoft : Color.clear)
                        .onAppear {
                            visiblePostIds.insert(post.id)
                            if post.floor > lastVisibleFloor {
                                lastVisibleFloor = post.floor
                                lastVisiblePostId = post.id
                            }
                            noteVisible(post)
                        }
                        .onDisappear { visiblePostIds.remove(post.id) }
                        .task {
                            if post.id == floors.last?.id { await loadMore() }
                        }
                    }
    }

    private var listFooter: some View {
        Group {
            if isLoading {
                LoadMoreFooter(isLoading: true)
                    .transition(.opacity)
            } else if let errorMessage {
                LoadMoreFooter(errorMessage: errorMessage, retry: { Task { await loadMore() } })
                    .transition(.opacity)
            } else if !hasMore {
                LoadMoreFooter()
                    .transition(.opacity)
            }
        }
        .animation(OolongMotion.fadeIn, value: isLoading)
    }

    /// Saves every picture of a floor or reply at once, in reading order.
    private func saveAll(_ images: [RichContent]) {
        let urls = images.filter { $0.type != 20 }.compactMap { $0.fullImageURL }
        guard urls.count > 1 else { return }
        showToast("正在保存 \(urls.count) 张图片")
        Task {
            do {
                let saved = try await PhotoSaver.saveAllPictures(urls: urls)
                showToast(saved == urls.count ? "已保存 \(saved) 张图片" : "已保存 \(saved)/\(urls.count) 张图片")
            } catch {
                showToast(error.localizedDescription)
            }
        }
    }

    /// The title and author, with no forum chip and no stats row: the forum lives
    /// in the top bar, and the counts live in the reply header and the pills below.
    private var headerTop: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(current.title.isEmpty ? "（无标题）" : current.title)
                .font(.system(size: 22, weight: .bold))
            HStack(spacing: 8) {
                if let author = current.author {
                    AvatarView(url: author.portraitURL, name: author.displayName, size: 28, ring: true)
                    Text(author.displayName)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                    if author.level > 0 {
                        Button { memberAuthor = author } label: {
                            TagBadge(text: "Lv.\(author.level)", tint: OolongTheme.emphasis)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("查看本吧等级")
                    }
                }
                Text(current.createdDate.relativeDescription)
                    .font(.caption2)
                    .foregroundStyle(OolongTheme.secondaryText)
                Spacer()
            }
        }
        .padding(OolongTheme.padding)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The opening post's body, rendered once here. The list below starts at the
    /// second floor, so the opener is never shown twice.
    private func opBody(_ op: PostModel) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            EmoticonText(contents: op.contents, font: .system(size: 17))
                .contextMenu {
                    if !op.copiedText.isEmpty {
                        Button {
                            UIPasteboard.general.string = op.copiedText
                        } label: {
                            Label("复制文字", systemImage: "doc.on.doc")
                        }
                    }
                    // The first floor's link is the thread's, in the thread's own menu.
                    if op.images.filter({ $0.type != 20 }).count > 1 {
                        Button { saveAll(op.images) } label: {
                            Label("保存全部图片", systemImage: "square.and.arrow.down.on.square")
                        }
                    }
                }
            if !settings.hideMedia {
                if let video = op.video, video.playURL != nil {
                    VideoCard(video: video) {
                        playingVideo = video
                    }
                }
                ForEach(op.images) { image in
                    ContentImageView(
                        content: image,
                        siblings: op.images,
                        fullWidth: true,
                        onOpen: { index in
                            let before = posts.prefix(while: { $0.id != op.id }).flatMap { $0.images }.count
                            viewerRequest = ViewerRequest(images: posts.flatMap { $0.images }, startIndex: before + index, threadId: current.id, forumId: forumId, loadReplies: settings.viewerLoadsReplyImages, loadSubReplies: settings.viewerLoadsSubReplyImages)
                        }
                    )
                }
            } else if op.video != nil || !op.images.isEmpty {
                Text("媒体已按设置隐藏")
                    .font(.caption2)
                    .foregroundStyle(OolongTheme.secondaryText)
            }
        }
        .padding(.horizontal, OolongTheme.padding)
        .padding(.vertical, 8)
    }

    /// 点赞 / 收藏 / 分享, as inset capsules under the opening post (and its poll).
    private var actionPills: some View {
        HStack(spacing: 8) {
            togglePill(
                iconOn: "heart.fill", iconOff: "heart", checked: isThreadLiked,
                text: shownThreadAgreeNum > 0 ? shownThreadAgreeNum.abbreviated : "点赞"
            ) {
                Task { await threadAgree() }
            }
            .accessibilityLabel("给主题点赞")
            .accessibilityValue(isThreadLiked ? "已点赞" : "未点赞")
            togglePill(
                iconOn: "star.fill", iconOff: "star", checked: stored,
                text: stored ? "已收藏" : "收藏"
            ) {
                Task { await toggleStore() }
            }
            ShareLink(item: URL(string: "https://tieba.baidu.com/p/\(thread.id)")!) {
                pillLabel(icon: "square.and.arrow.up", text: "分享", filled: false)
            }
            .buttonStyle(PressButtonStyle(scale: 0.95))
        }
        .padding(.horizontal, OolongTheme.padding)
        .padding(.vertical, 8)
    }

    /// A pill whose icon is a toggle (like, store): the icon pops in on the upstream
    /// ToggleIcon spring when it turns on, and the pill shrinks a little while
    /// pressed, as a capsule button does upstream.
    private func togglePill(iconOn: String, iconOff: String, checked: Bool, text: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                ToggleIcon(checked: checked, on: iconOn, off: iconOff)
                Text(text)
                    .contentTransition(.opacity)
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(checked ? OolongTheme.accentText : Color.primary)
            .padding(.horizontal, 14)
            .frame(height: 36)
            .background(OolongTheme.inset, in: Capsule())
        }
        .buttonStyle(PressButtonStyle(scale: 0.95))
        .animation(OolongMotion.settle, value: text)
    }

    private func pillLabel(icon: String, text: String, filled: Bool) -> some View {
        Label(text, systemImage: icon)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(filled ? OolongTheme.emphasis : Color.primary)
            .padding(.horizontal, 14)
            .frame(height: 36)
            .background(OolongTheme.inset, in: Capsule())
    }

    /// The reply count, the sort menu, and the 全部 / 只看楼主 switch, above the floors.
    private var replyHeaderRow: some View {
        HStack(spacing: 12) {
            Text("回复 \(max(current.replyNum, knownReplies).abbreviated)")
                .font(.subheadline.weight(.semibold))
            Spacer()
            Menu {
                sortPicker
            } label: {
                HStack(spacing: 4) {
                    if effectiveSort == 2 {
                        Image(systemName: "flame.fill")
                    }
                    Text(sortName)
                    Image(systemName: "chevron.up.chevron.down")
                }
                .font(.footnote.weight(.medium))
                .foregroundStyle(OolongTheme.secondaryText)
            }
            .accessibilityLabel("排序")
            .accessibilityValue(sortName)
            Picker("范围", selection: $onlyAuthor) {
                Text("全部").tag(false)
                Text("只看楼主").tag(true)
            }
            .pickerStyle(.segmented)
            .frame(width: 160)
        }
        .padding(.horizontal, OolongTheme.padding)
        .padding(.vertical, 10)
    }

    /// The floating reply capsule, above the tab bar. It replaces the old bottom-bar
    /// button, which the floating tab bar would have covered.
    private var replyCapsule: some View {
        Button {
            guard !offlineBlocked() else { return }
            guard account.isSignedIn else { sheet = .login; return }
            sheet = .composer(replyTo: nil)
        } label: {
            HStack(spacing: 10) {
                AvatarView(url: account.user?.portraitURL, name: account.user?.displayName ?? "我", size: 28, ring: true)
                Text("回复本帖")
                    .font(.subheadline)
                    .foregroundStyle(OolongTheme.secondaryText)
                Spacer()
                Image(systemName: "square.and.pencil")
                    .foregroundStyle(OolongTheme.accentText)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial, in: Capsule())
            .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
        }
        .buttonStyle(PressButtonStyle(scale: 0.98))
        .padding(.horizontal, 16)
        .padding(.bottom, 100)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    /// Opens the replies at the page asked for, in place of what is loaded:
    /// a page holds the same replies 正序 and 倒序, so both can be jumped in.
    private func jumpToPage(_ target: Int) async {
        guard canJump else { return }
        let goal = min(max(1, target), max(1, totalPages))
        await performLoad(replacing: true, page: goal, anchorId: nil, refresh: true)
        await loadPastEmptyPages()
        if let first = floors.first {
            scrollAnchorTop = true
            scrollToPostId = first.id
        }
    }

    private func reload() async {
        // Loading already: the gate remembers this reload and the load in
        // flight runs it when it lands (discarding that page).
        guard loadGate.requestReload(isLoading: isLoading) else { return }
        // The floors stay, dimmed, until the new page takes their place;
        // a failure leaves the thread as it was being read. The like
        // marks are re-read with the page when it lands.
        threadLikedOverride = nil
        hasMore = true
        await performLoad(replacing: true, page: 1, anchorId: nil, refresh: true)
        await loadPastEmptyPages()
    }

    /// A page of only adverts leaves no floor on screen to trigger the next
    /// load, and is not the end of the thread: page on past it.
    private func loadPastEmptyPages() async {
        var steps = 0
        while floors.isEmpty, hasMore, page < totalPages, steps < 10 {
            steps += 1
            await loadMore()
        }
    }

    /// Opens the thread at one floor: the page around it (pn=0, pid), oldest
    /// first unless `sort` says otherwise, lit up once it lands. A reply
    /// inside the floor opens its replies page at it, where that floor is in
    /// the page loaded; otherwise the floor itself is the landing.
    private func anchorLoad(postId: Int64, subPostId: Int64? = nil, sort: Int? = nil, seeLz: Bool? = nil) async {
        await performLoad(
            replacing: true, page: 0, anchorId: postId, refresh: true,
            sortOverride: sort, seeLzOverride: seeLz
        )
        guard posts.contains(where: { $0.id == postId }) else { return }
        highlightedPostId = postId
        scrollAnchorTop = true
        scrollToPostId = postId
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            if highlightedPostId == postId {
                withAnimation(OolongMotion.fadeOut) { highlightedPostId = nil }
            }
        }
        if let subPostId, let floor = posts.first(where: { $0.id == postId }) {
            subPostsTargetId = subPostId
            subPostsFloor = floor
        }
    }

    /// Where reading stopped last time, when offering to go on from there
    /// fits this opening: from the start, oldest first, online, not opened
    /// at a floor and not in an order of the thread's own (the 收藏页）.
    private func resumePlace() -> (postId: Int64, floor: Int, seeLz: Bool)? {
        guard !offline, targetPostId == nil, initialSortType == nil, sortType == 0 else { return nil }
        return ThreadHistory.place(threadId: current.id)
    }

    private func offerResume(_ place: (postId: Int64, floor: Int, seeLz: Bool)) {
        guard !offeredResume else { return }
        offeredResume = true
        showButtonToast(
            "上次看到第\(place.floor)楼", button: "继续看",
            action: .resume(postId: place.postId, seeLz: place.seeLz)
        )
    }

    /// Goes on from where reading stopped, among the author's floors alone
    /// if that is how it was read.
    private func resume(postId: Int64, seeLz: Bool) async {
        if onlyAuthor != seeLz {
            suppressScopeReload = true
            onlyAuthor = seeLz
        }
        await anchorLoad(postId: postId, sort: 0, seeLz: seeLz)
    }

    /// A floor came on screen: oldest first, past the first floors, it is
    /// where reading has got to, written a second behind the last such
    /// floor. A reply without a floor marks no place to go back to.
    private func noteVisible(_ post: PostModel) {
        guard !offline, sortType == 0, post.floor > ThreadHistory.firstFloors else { return }
        let thread = current
        let seeLz = onlyAuthor
        let replies = knownReplies
        readPlaceTask?.cancel()
        readPlaceTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled else { return }
            ThreadHistory.record(
                thread: thread, forumName: forumName,
                readPostId: post.id, readFloor: post.floor,
                readSeeLz: seeLz, readInOrder: true,
                replies: replies >= 0 ? replies : nil
            )
        }
    }

    /// After a reply lands on the server, the page stays where the user was
    /// reading. A reply inside a floor refreshes that floor's replies where
    /// they are shown inline (classic style keeps them on their own page,
    /// fetched fresh when opened) and does not scroll. A new floor right by
    /// what is on screen — the last floor of a thread loaded to its end, or
    /// 倒序 the first — is scrolled to; any other is a button away. In 推荐，
    /// or among the author's floors alone when the user is not the author,
    /// the list as shown has no place for it, so the note is plain.
    private func didSendReply(_ result: AddPostResult, replyTo: PostModel?) async {
        if knownReplies >= 0 { knownReplies += 1 }
        if let replyTo {
            showToast("已回复")
            if expanded[replyTo.id] != nil || settings.subPostStyle != "classic" {
                // The new reply shows up in the floor open, fetched by
                // its own id and merged in where it sits.
                await expandFloor(replyTo, anchorSubId: result.postId)
            }
            return
        }
        guard !offline, result.postId != 0 else {
            showToast("已回复")
            return
        }
        let showsOwn = effectiveSort != 2 && (!onlyAuthor || isOwnThread)
        guard showsOwn else {
            showToast("已回复")
            return
        }
        let near: Bool
        switch sortType {
        case 0:
            near = !hasMore && (floors.last.map { visiblePostIds.contains($0.id) } ?? true)
        case 1:
            near = floors.first.map { visiblePostIds.contains($0.id) } ?? true
        default:
            near = false
        }
        if near {
            showToast("已回复")
            if sortType == 0 {
                await loadLatestFloor()
                guard posts.contains(where: { $0.id == result.postId }) else { return }
                try? await Task.sleep(nanoseconds: 150_000_000)
                scrollAnchorTop = false
                scrollToPostId = result.postId
            } else {
                // Newest first, the new floor comes in at the top.
                await performLoad(replacing: true, page: 1, anchorId: nil, refresh: true)
                guard posts.contains(where: { $0.id == result.postId }) else { return }
                try? await Task.sleep(nanoseconds: 150_000_000)
                scrollAnchorTop = true
                scrollToPostId = result.postId
            }
            return
        }
        // At the end of a thread loaded whole, the new floor appends in its
        // turn without moving the page; further off, it is fetched only
        // when the button asks.
        if sortType == 0, !hasMore {
            await loadLatestFloor()
        }
        showButtonToast("已回复", button: "查看", action: .viewReply(postId: result.postId))
    }

    /// Goes to a reply just sent: scrolled to when it is already loaded,
    /// otherwise the page around it replaces what is loaded, in this order.
    private func viewReply(postId: Int64) async {
        if posts.contains(where: { $0.id == postId }) {
            highlightedPostId = postId
            scrollAnchorTop = true
            scrollToPostId = postId
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_600_000_000)
                if highlightedPostId == postId {
                    withAnimation(OolongMotion.fadeOut) { highlightedPostId = nil }
                }
            }
            return
        }
        await anchorLoad(postId: postId, sort: sortType)
    }

    private func runToastAction(_ action: ToastAction) async {
        switch action {
        case .resume(let postId, let seeLz):
            await resume(postId: postId, seeLz: seeLz)
        case .viewReply(let postId):
            await viewReply(postId: postId)
        }
    }

    /// Fetches the thread's last page again, fresh: the new floor is there, and
    /// the page cache would otherwise hand back the page from before the reply.
    /// If the reply opened a new page, hasMore stays true and the next load
    /// picks it up.
    private func loadLatestFloor() async {
        // A page load already in flight would make loadMore return early and
        // the new floor never arrive: wait for it to finish first (2s cap,
        // then proceed anyway).
        for _ in 0..<20 {
            if !isLoading { break }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        if hasMore {
            await performLoad(replacing: false, page: totalPages, anchorId: nil, refresh: true)
            if hasMore { await loadMore() }
        } else {
            page = max(0, totalPages - 1)
            hasMore = true
            await performLoad(replacing: false, page: totalPages, anchorId: nil, refresh: true)
            if hasMore { await loadMore() }
        }
    }

    private func loadMore() async {
        guard hasMore else { return }
        // 倒序， older replies go on from the oldest loaded, as new ones move
        // the numbered pages along: anchored at that floor (pn=0, pid), not
        // the next page number. A saved copy's floors are all here already,
        // cut into pages, so it pages by number either way.
        if sortType == 1, !offline, page >= 1, let last = floors.last {
            await performLoad(replacing: false, page: 0, anchorId: last.id, refresh: false)
        } else {
            await performLoad(replacing: false, page: page + 1, anchorId: nil, refresh: false)
        }
    }

    /// One page of the thread, appended or in place of what is loaded. The
    /// page is asked by number, or anchored at a floor (page 0, anchorId
    /// set). `sortOverride`/`seeLzOverride` ask in an order or scope the
    /// state has not caught up with yet, as resuming does.
    private func performLoad(
        replacing: Bool, page requestedPage: Int, anchorId: Int64?,
        refresh: Bool, sortOverride: Int? = nil, seeLzOverride: Bool? = nil
    ) async {
        guard !isLoading else { return }
        if !replacing, !hasMore { return }
        isLoading = true
        errorMessage = nil
        let generation = loadGate.generation
        defer {
            isLoading = false
            if loadGate.consumePendingReload() {
                Task { await reload() }
            }
        }
        let sort = sortOverride ?? effectiveSort
        let seeLz = seeLzOverride ?? onlyAuthor
        do {
            // Offline reads the saved pages, re-cut into pages of 15; online
            // asks the server. The rest — appending, the like marks, the
            // paging — is the same either way.
            let result: ThreadPage
            if offline {
                // 推荐 is the server's own ranking and cannot be redone offline.
                let offlineSort = sort == 2 ? 0 : sort
                guard anchorId == nil,
                      let archived = ArchivedThread.page(threadId: current.id, page: requestedPage, sortType: offlineSort, onlyAuthor: seeLz) else {
                    throw OfflineSaveError.archiveMissing
                }
                result = archived
            } else {
                result = try await OolongAPI.shared.threadPage(
                    threadId: current.id,
                    forumId: forumId,
                    page: requestedPage,
                    seeLz: seeLz,
                    sortType: sort,
                    refresh: refresh,
                    postId: anchorId ?? 0
                )
            }
            // The sort/scope changed while this page loaded: it belongs to
            // the old selection, so drop it — the pending reload refetches.
            guard loadGate.isCurrent(generation) else { return }
            if !offline, result.thread != nil { hasPick = result.hasPick }
            if let thread = result.thread, thread.id != 0 {
                var shown = thread
                if seeLz {
                    // The server counts only the author's floors then;
                    // the thread's reply count is the one already known,
                    // not that smaller one.
                    shown.replyNum = max(shown.replyNum, knownReplies, self.thread.replyNum)
                }
                threadInfo = shown
                // With no list's copy to go by, one more, which some
                // threads' lists tell.
                let told = thread.replyNum + (self.thread.replyNum > 0 ? 0 : 1)
                knownReplies = max(knownReplies, told)
            }
            if let op = result.posts.first(where: { $0.floor == 1 }) { firstPost = op }
            totalPages = max(1, result.page.totalPage)
            if replacing {
                shownSortType = sort
                shownOnlyAuthor = seeLz
                expanded = [:]
                agreedPosts = []
                visiblePostIds = []
                withAnimation(OolongMotion.settle) { posts = result.posts }
            } else {
                let fresh = result.posts.filter { post in !posts.contains { $0.id == post.id } }
                withAnimation(OolongMotion.settle) { posts.append(contentsOf: fresh) }
            }
            // The server says which floors this account already liked, so the mark survives a
            // relaunch instead of starting blank every time. The replies under a floor
            // carry the same mark.
            for post in result.posts {
                if post.hasAgree { agreedPosts.insert(post.id) }
                for sub in post.subPosts where sub.hasAgree { agreedPosts.insert(sub.id) }
            }
            // An anchored page says which numbered page it is; when it
            // doesn't, the page already known stands, so paging on by
            // number (正序） or by anchor （倒序） still goes forward.
            page = result.page.currentPage > 0 ? result.page.currentPage : max(page, requestedPage)
            if requestedPage == 1, anchorId == nil, !offline {
                ThreadHistory.record(
                    thread: current, forumName: forumName,
                    replies: knownReplies >= 0 ? knownReplies : nil
                )
            }
            hasMore = result.page.hasMore && !result.posts.isEmpty
        } catch {
            // A stale load's failure is not this selection's error either.
            guard loadGate.isCurrent(generation) else { return }
            // The network failed and this thread is saved: fall back to the saved
            // copy instead of an error page. An anchored page has no saved
            // counterpart to fall back to.
            if !offline, anchorId == nil, OfflineStore.shared.record(for: current.id) != nil {
                isLoading = false
                offline = true
                if sortType == 2 { sortType = 0 }
                posts = []
                page = 0
                totalPages = 1
                hasMore = true
                errorMessage = nil
                showToast("网络不可用，正在看离线版本")
                await performLoad(replacing: replacing, page: requestedPage, anchorId: nil, refresh: refresh)
                return
            }
            if replacing, anchorId == nil, !posts.isEmpty,
               sortType != shownSortType || onlyAuthor != shownOnlyAuthor {
                // The floors shown are still the ones before: the choice
                // goes back to them.
                if sortType != shownSortType {
                    suppressSortReload = true
                    sortType = shownSortType
                }
                if onlyAuthor != shownOnlyAuthor {
                    suppressScopeReload = true
                    onlyAuthor = shownOnlyAuthor
                }
                showToast("刷新失败，已回到之前的列表")
                hasMore = true
            } else {
                errorMessage = error.localizedDescription
                hasMore = false
            }
        }
    }

    /// Shows a short note over the list, then clears it, so it never sits there.
    /// Four seconds, not two: a two-second note can vanish before a VoiceOver user
    /// finishes hearing it. While VoiceOver is running the note stays until the
    /// next one or a navigation, so it can always be re-read.
    private func showToast(_ text: String) {
        buttonToast = nil
        withAnimation(OolongMotion.settle) { toast = text }
        guard !voiceOverEnabled else { return }
        Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if toast == text { withAnimation(OolongMotion.fadeOut) { toast = nil } }
        }
    }

    /// Shows a note with a button, cleared by its own token after six
    /// seconds — long enough to read and reach the button — so a newer
    /// note is never cleared by an older one's timer.
    private func showButtonToast(_ text: String, button: String, action: ToastAction) {
        let token = UUID()
        toast = nil
        withAnimation(OolongMotion.settle) {
            buttonToast = ButtonToast(token: token, text: text, button: button, action: action)
        }
        guard !voiceOverEnabled else { return }
        Task {
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if buttonToast?.token == token {
                withAnimation(OolongMotion.fadeOut) { buttonToast = nil }
            }
        }
    }


    /// Anything that writes to the server is off while reading a saved copy.
    private func offlineBlocked() -> Bool {
        guard offline else { return false }
        showToast("离线浏览时不可用")
        return true
    }

    /// Reads the saved record for this thread, for the menu's save/update/delete.
    private func refreshOfflineState() {
        offlineRecord = OfflineStore.shared.record(for: current.id)
    }

    /// Saves (or updates) the offline copy of this thread, page by page, with
    /// the progress in the toast. The app has to stay open while it saves.
    private func saveOffline() async {
        do {
            try await OfflineSaver.save(thread: current, onlyAuthor: onlyAuthor) { page, total in
                showToast("正在保存第 \(page)/\(total) 页")
            }
            refreshOfflineState()
            if offlineRecord?.state == .gone {
                showToast("原帖已删，已保留离线版本")
            } else {
                showToast("已保存离线版本")
            }
        } catch {
            refreshOfflineState()
            errorMessage = error.localizedDescription
        }
    }

    /// Deletes the saved copy of this thread.
    private func deleteOffline() async {
        OfflineSaver.delete(threadId: current.id)
        refreshOfflineState()
        showToast("已删除离线版本")
    }

    /// Whether the account follows the forum this thread is in.
    private func loadFollowState() async {
        guard current.forumId != 0 else { return }
        followError = false
        guard let detail = try? await ProtobufAPI.shared.forumDetail(forumId: current.forumId) else {
            // A failed check must not pose as "not following": the button offers a retry
            // instead of flipping the forum to followed by mistake.
            followError = true
            return
        }
        isFollowing = detail.isLike
    }

    private func toggleFollow() async {
        guard current.forumId != 0 else { return }
        following = true
        defer { following = false }
        do {
            if isFollowing {
                try await FormAPI.shared.unlikeForum(
                    forumId: current.forumId,
                    forumName: current.forumName
                )
            } else {
                try await FormAPI.shared.likeForum(
                    forumId: current.forumId,
                    forumName: current.forumName,
                    hasHead: true
                )
            }
            isFollowing.toggle()
            showToast(isFollowing ? "已关注本吧" : "已取消关注")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func expandFloor(_ post: PostModel, anchorSubId: Int64 = 0) async {
        guard loadingFloor == nil else { return }
        loadingFloor = post.id
        defer { loadingFloor = nil }
        do {
            let result = try await OolongAPI.shared.floorPage(
                threadId: current.id,
                postId: post.id,
                forumId: forumId,
                page: 1,
                subPostId: anchorSubId,
                byTime: SettingsStore.shared.subPostSort == "earliest" || anchorSubId != 0,
                previewIds: post.subPosts.map { $0.id }
            )
            withAnimation(OolongMotion.settle) {
                if anchorSubId != 0, let open = expanded[post.id] {
                    // Merged into what is open, so the floor does not
                    // jump back to its first page around the new reply.
                    let fresh = result.posts.filter { sub in !open.contains { $0.id == sub.id } }
                    expanded[post.id] = open + fresh
                } else {
                    expanded[post.id] = result.posts
                }
            }
            for sub in result.posts where sub.hasAgree { agreedPosts.insert(sub.id) }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Likes or unlikes one floor. A reply under a floor goes through the same
    /// endpoint with its own post id.
    private func agree(_ post: PostModel) async {
        guard !offlineBlocked() else { return }
        guard account.isSignedIn else { sheet = .login; return }
        let agreed = agreedPosts.contains(post.id)
        do {
            _ = try await FormAPI.shared.opAgree(
                target: .post(threadId: current.id, postId: post.id),
                forumId: forumId,
                undo: agreed
            )
            if agreed { agreedPosts.remove(post.id) } else { agreedPosts.insert(post.id) }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func agreeSub(_ sub: SubPostModel) async {
        guard !offlineBlocked() else { return }
        guard account.isSignedIn else { sheet = .login; return }
        let agreed = agreedPosts.contains(sub.id)
        do {
            _ = try await FormAPI.shared.opAgree(
                target: .subPost(threadId: current.id, subPostId: sub.id),
                forumId: forumId,
                undo: agreed
            )
            if agreed { agreedPosts.remove(sub.id) } else { agreedPosts.insert(sub.id) }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Likes or unlikes the thread itself. The thread is identified by its first
    /// floor, which is the opening post when it has loaded.
    private func threadAgree() async {
        guard !offlineBlocked() else { return }
        guard account.isSignedIn else { sheet = .login; return }
        let firstPostId = current.firstPostId != 0 ? current.firstPostId : (posts.first?.id ?? 0)
        do {
            _ = try await FormAPI.shared.opAgree(
                target: .thread(threadId: current.id, firstPostId: firstPostId),
                forumId: forumId,
                undo: isThreadLiked
            )
            threadLikedOverride = !isThreadLiked
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func toggleStore() async {
        guard !offlineBlocked() else { return }
        guard account.isSignedIn else { sheet = .login; return }
        do {
            if stored {
                try await FormAPI.shared.removeStore(threadId: current.id, forumId: forumId)
            } else {
                // Stored read up to where reading has got to.
                let mark = lastVisiblePostId != 0 ? lastVisiblePostId : (posts.first?.id ?? 0)
                try await FormAPI.shared.addStore(threadId: current.id, postId: mark)
            }
            stored.toggle()
            showToast(stored ? "已收藏" : "已取消收藏")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Opens the report page for the thread's first post, the way the Android app does:
    /// checkjubao hands back the page's address, and the page itself takes the report.
    private func report() async {
        do {
            let check = try await FormAPI.shared.reportUrl(postId: posts.first?.id ?? 0)
            if let raw = check.url, let url = URL(string: raw) {
                sheet = .report(url)
            } else {
                showToast(check.canReport ? "服务器没有给出举报页面" : "这个帖子不能举报")
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func delete(_ post: PostModel) async {
        do {
            try await FormAPI.shared.deletePost(threadId: current.id, postId: post.id, forumId: forumId)
            withAnimation(OolongMotion.dismiss) { posts.removeAll { $0.id == post.id } }
            if knownReplies > 0 { knownReplies -= 1 }
            showToast("已删除")
        } catch {
            errorMessage = error.localizedDescription
        }
        confirmDelete = nil
    }

    /// Deletes a reply inside a floor where it sits: out of the floor's
    /// preview and its expanded replies, and off the counts, instead of
    /// reloading the page around the reader.
    private func deleteSub(_ sub: SubPostModel, in floor: PostModel) async {
        do {
            try await FormAPI.shared.deleteSubPost(
                threadId: current.id, postId: sub.id, forumId: forumId,
                forumName: current.forumName,
                ownPost: sub.author?.id == account.session?.uidValue
            )
            withAnimation(OolongMotion.dismiss) {
                if let index = posts.firstIndex(where: { $0.id == floor.id }) {
                    posts[index].subPosts.removeAll { $0.id == sub.id }
                    posts[index].subPostNumber = max(0, posts[index].subPostNumber - 1)
                }
                expanded[floor.id]?.removeAll { $0.id == sub.id }
            }
            if knownReplies > 0 { knownReplies -= 1 }
            showToast("已删除")
        } catch {
            errorMessage = error.localizedDescription
        }
        confirmDeleteSub = nil
        confirmDeleteSubFloor = nil
    }

    private func deleteThread() async {
        do {
            try await FormAPI.shared.deleteThread(threadId: current.id, forumId: forumId)
            showToast("已删除主题")
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// One post: who, what floor, the text and pictures, the replies shown under it, and its actions.
struct PostCell: View {
    let post: PostModel
    let threadId: Int64
    /// Every post id this account has liked, floors and replies alike, keyed by post id.
    let agreedPosts: Set<Int64>
    let isOriginalPoster: Bool
    let expandedSubPosts: [SubPostModel]?
    let isLoadingFloor: Bool
    let canDelete: Bool
    var canDeleteSub: (SubPostModel) -> Bool = { _ in false }
    let onExpand: () -> Void
    /// A reply tapped in the classic preview block: open the replies page at it.
    let onOpenSubPost: (SubPostModel) -> Void
    let onReply: () -> Void
    let onAgree: () -> Void
    let onAgreeSub: (SubPostModel) -> Void
    let onDelete: () -> Void
    var onDeleteSub: (SubPostModel) -> Void = { _ in }
    let onOpenImage: (Int) -> Void
    let onOpenSubImage: ([RichContent], Int) -> Void
    let onOpenVideo: (TiebaVideo) -> Void
    let showMedia: Bool
    var onOpenMember: (TiebaUser) -> Void = { _ in }
    var onToast: (String) -> Void = { _ in }

    // Observes the theme: the accent tokens read SettingsStore, and a row
    // that does not observe it keeps the old accent after a theme switch
    // until something else re-renders it.
    @ObservedObject private var settings = SettingsStore.shared

    private var isAgreed: Bool { agreedPosts.contains(post.id) }

    /// Floors show a few replies; "楼中楼默认折叠" hides even those until the cell is expanded.
    /// 经典样式 never shows replies inline: the capsule opens the replies page instead.
    /// Either way the replies come out in the 楼中楼排序 order.
    private var subPosts: [SubPostModel] {
        if SettingsStore.shared.subPostStyle == "classic" { return [] }
        let base: [SubPostModel]
        if let expandedSubPosts {
            base = expandedSubPosts
        } else {
            base = SettingsStore.shared.subPostsCollapsed ? [] : post.subPosts
        }
        return SettingsStore.shared.sortedSubPosts(base)
    }

    /// The replies are hidden even from the preview, so only the capsule shows.
    /// In 经典样式 the capsule is the way in when previews are collapsed or the
    /// floor brought none with it.
    private var isSubCollapsed: Bool {
        if SettingsStore.shared.subPostStyle == "classic" {
            return SettingsStore.shared.subPostsCollapsed || post.subPosts.isEmpty
        }
        return expandedSubPosts == nil && SettingsStore.shared.subPostsCollapsed
    }

    private func saveAllPictures(_ images: [RichContent]) {
        let urls = images.filter { $0.type != 20 }.compactMap { $0.fullImageURL }
        guard urls.count > 1 else { return }
        onToast("正在保存 \(urls.count) 张图片")
        Task {
            do {
                let saved = try await PhotoSaver.saveAllPictures(urls: urls)
                onToast(saved == urls.count ? "已保存 \(saved) 张图片" : "已保存 \(saved)/\(urls.count) 张图片")
            } catch {
                onToast(error.localizedDescription)
            }
        }
    }

    /// 经典样式 preview replies: the ones the floor brought with it, shown as
    /// paragraph lines in the block; tapping one opens the replies page at it.
    private var classicPreviews: [SubPostModel] {
        guard SettingsStore.shared.subPostStyle == "classic",
              !SettingsStore.shared.subPostsCollapsed else { return [] }
        return SettingsStore.shared.sortedSubPosts(post.subPosts)
    }

    /// The time, plus the IP location when the server sent one and it is not hidden.
    private var timeAndIP: String {
        guard !SettingsStore.shared.hideIpLocation, !post.location.isEmpty else {
            return post.createdDate.relativeDescription
        }
        return "\(post.createdDate.relativeDescription) · \(post.location)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                if post.floor > 0 {
                    ZStack(alignment: .bottom) {
                        AvatarView(url: post.author?.portraitURL, name: post.author?.displayName ?? "?", size: 36)
                        // The floor number hangs off the avatar's bottom edge.
                        Text(post.floorLabel)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(OolongTheme.secondaryText)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(OolongTheme.inset, in: Capsule())
                            .offset(y: 5)
                    }
                } else {
                    AvatarView(url: post.author?.portraitURL, name: post.author?.displayName ?? "?", size: 36)
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(post.author?.displayName ?? "匿名")
                            .font(.system(size: 15, weight: .semibold))
                            .lineLimit(1)
                        if let author = post.author, author.level > 0 {
                            Button { onOpenMember(author) } label: {
                                TagBadge(text: "Lv.\(author.level)", tint: OolongTheme.emphasis)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("查看本吧等级")
                        }
                        if isOriginalPoster {
                            TagBadge(text: "楼主", tint: OolongTheme.emphasis)
                        }
                    }
                }
                Spacer()
            }

            EmoticonText(contents: post.contents)
                .contextMenu {
                    if !post.copiedText.isEmpty {
                        Button {
                            UIPasteboard.general.string = post.copiedText
                        } label: {
                            Label("复制文字", systemImage: "doc.on.doc")
                        }
                    }
                    // The first floor's link is the thread's, in the thread's own menu.
                    if post.floor > 1 {
                        Button {
                            UIPasteboard.general.string = postUrl(threadId: threadId, postId: post.id)
                        } label: {
                            Label("复制链接", systemImage: "link")
                        }
                    }
                    if post.images.filter({ $0.type != 20 }).count > 1 {
                        Button { saveAllPictures(post.images) } label: {
                            Label("保存全部图片", systemImage: "square.and.arrow.down.on.square")
                        }
                    }
                }

            if !showMedia {
                if post.video != nil || !post.images.isEmpty {
                    Text("媒体已按设置隐藏")
                        .font(.caption2)
                        .foregroundStyle(OolongTheme.secondaryText)
                }
            } else {
                if let video = post.video, video.playURL != nil {
                    VideoCard(video: video) {
                        onOpenVideo(video)
                    }
                }

                ForEach(post.images) { image in
                    ContentImageView(
                        content: image,
                        siblings: post.images,
                        fullWidth: true,
                        onOpen: onOpenImage
                    )
                }
            }

            // The time, the reply and delete actions, and the like at the bottom right.
            HStack(spacing: 10) {
                Text(timeAndIP)
                    .font(.caption2)
                    .foregroundStyle(OolongTheme.secondaryText)
                Spacer()
                Button("回复", action: onReply)
                    .font(.caption2)
                    .foregroundStyle(OolongTheme.secondaryText)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                    .buttonStyle(.plain)
                if canDelete {
                    Button("删除", action: onDelete)
                        .font(.caption2)
                        .foregroundStyle(Color.red)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                        .buttonStyle(.plain)
                }
                Button(action: onAgree) {
                    ToggleIcon(checked: isAgreed, on: "heart.fill", off: "heart")
                        .font(.system(size: 16))
                        .foregroundStyle(isAgreed ? OolongTheme.accentText : OolongTheme.secondaryText)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(OolongTheme.inset, in: RoundedRectangle(cornerRadius: 4))
                }
                .buttonStyle(PressButtonStyle(scale: 0.9))
                .accessibilityLabel("点赞")
                .accessibilityValue(isAgreed ? "已点赞" : "未点赞")
            }

            if post.subPostNumber > 0 && (isSubCollapsed || !subPosts.isEmpty || !classicPreviews.isEmpty) {
                subBox
            }
        }
        .padding(OolongTheme.padding)
        .overlay(alignment: .bottom) {
            Rectangle().fill(OolongTheme.separator).frame(height: 0.5)
        }
    }

    /// The replies under a floor: a collapsed capsule, or a Timeline — a thin vertical
    /// line with the replies hanging off it.
    private var subBox: some View {
        Group {
            if !classicPreviews.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(classicPreviews) { sub in
                        Button {
                            onOpenSubPost(sub)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(alignment: .top, spacing: 4) {
                                    Text(sub.author?.displayName ?? "匿名")
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(OolongTheme.secondaryText)
                                        .lineLimit(1)
                                    EmoticonText(contents: sub.contents, font: .system(size: 15), selectable: false)
                                        .lineLimit(2)
                                    Text(sub.createdDate.relativeDescription)
                                        .font(.caption2)
                                        .foregroundStyle(OolongTheme.secondaryText)
                                        .lineLimit(1)
                                }
                                if !sub.images.isEmpty {
                                    HStack(spacing: 3) {
                                        ForEach(Array(sub.images.prefix(3))) { image in
                                            if let url = image.imageURL {
                                                PhotoImage(url: url)
                                                    .frame(width: 20, height: 20)
                                                    .clipped()
                                                    .clipShape(RoundedRectangle(cornerRadius: 3))
                                            }
                                        }
                                        Text(sub.images.count == 1 ? "图片" : "\(sub.images.count) 张图片")
                                            .font(.system(size: 15))
                                            .foregroundStyle(OolongTheme.accentText)
                                    }
                                    .onTapGesture { onOpenSubImage(sub.images, 0) }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressButtonStyle(scale: 0.99))
                        .contextMenu {
                            if !sub.copiedText.isEmpty {
                                Button {
                                    UIPasteboard.general.string = sub.copiedText
                                } label: {
                                    Label("复制文字", systemImage: "doc.on.doc")
                                }
                            }
                            Button {
                                UIPasteboard.general.string = postUrl(threadId: threadId, postId: post.id, subPostId: sub.id)
                            } label: {
                                Label("复制链接", systemImage: "link")
                            }
                            if sub.images.filter({ $0.type != 20 }).count > 1 {
                                Button { saveAllPictures(sub.images) } label: {
                                    Label("保存全部图片", systemImage: "square.and.arrow.down.on.square")
                                }
                            }
                            if canDeleteSub(sub) {
                                Button(role: .destructive) { onDeleteSub(sub) } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                        }
                    }
                    if post.subPostNumber > classicPreviews.count {
                        Button(action: onExpand) {
                            Text("展开全部 \(post.subPostNumber) 条回复")
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PressButtonStyle(scale: 0.99))
                        .foregroundStyle(OolongTheme.accentText)
                    }
                }
                .padding(10)
                .transition(OolongMotion.swap)
            } else if isSubCollapsed {
                Button(action: onExpand) {
                    HStack(spacing: 6) {
                        HStack(spacing: -6) {
                            ForEach(Array(post.subPosts.prefix(3)), id: \.id) { sub in
                                AvatarView(url: sub.author?.portraitURL, name: sub.author?.displayName ?? "?", size: 22, ring: true)
                            }
                        }
                        Text("\(post.subPostNumber) 条回复")
                            .font(.caption)
                            .foregroundStyle(OolongTheme.secondaryText)
                        Spacer()
                        if isLoadingFloor {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "chevron.down")
                                .font(.caption2)
                                .foregroundStyle(OolongTheme.secondaryText)
                        }
                    }
                    .padding(10)
                }
                .buttonStyle(PressButtonStyle(scale: 0.98))
                .transition(OolongMotion.swap)
            } else {
                HStack(alignment: .top, spacing: 8) {
                    Rectangle()
                        .fill(OolongTheme.separator)
                        .frame(width: 1.25)
                        .padding(.top, 6)
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(subPosts) { sub in
                            SubReplyRow(
                                sub: sub,
                                threadId: threadId,
                                postId: post.id,
                                isAgreed: agreedPosts.contains(sub.id),
                                canDelete: canDeleteSub(sub),
                                onDelete: { onDeleteSub(sub) },
                                onAgree: { onAgreeSub(sub) },
                                onOpenImage: onOpenSubImage,
                                onOpenMember: onOpenMember,
                                onToast: onToast
                            )
                        }
                        if post.subPostNumber > subPosts.count {
                            Button(action: onExpand) {
                                if isLoadingFloor {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Text("展开 \(post.subPostNumber) 条回复").font(.caption2)
                                }
                            }
                            .buttonStyle(PressButtonStyle(scale: 0.95))
                            .foregroundStyle(OolongTheme.accentText)
                        }
                    }
                }
                .padding(10)
                .transition(OolongMotion.swap)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(OolongTheme.inset, in: RoundedRectangle(cornerRadius: OolongTheme.smallRadius, style: .continuous))
        .animation(OolongMotion.fadeIn, value: isLoadingFloor)
    }
}

/// One reply under a floor, in the Timeline style: a small avatar, the name inline at
/// the start of the body, the time and IP below, and the like at the right.
struct SubReplyRow: View {
    let sub: SubPostModel
    let threadId: Int64
    let postId: Int64
    let isAgreed: Bool
    var canDelete: Bool = false
    var onDelete: () -> Void = {}
    let onAgree: () -> Void
    let onOpenImage: ([RichContent], Int) -> Void
    var onOpenMember: (TiebaUser) -> Void = { _ in }
    var onToast: (String) -> Void = { _ in }

    @State private var expanded = false

    // Observes the theme: the accent tokens read SettingsStore, and a row
    // that does not observe it keeps the old accent after a theme switch
    // until something else re-renders it.
    @ObservedObject private var settings = SettingsStore.shared

    /// The like count, adjusted by a tap until the next reload re-reads it.
    private var shownAgreeNum: Int {
        sub.agreeNum + (isAgreed ? 1 : 0) - (sub.hasAgree ? 1 : 0)
    }

    private var timeAndIP: String {
        guard !SettingsStore.shared.hideIpLocation, !sub.location.isEmpty else {
            return sub.createdDate.relativeDescription
        }
        return "\(sub.createdDate.relativeDescription) · \(sub.location)"
    }

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            AvatarView(url: sub.author?.portraitURL, name: sub.author?.displayName ?? "?", size: 22, ring: true)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .top, spacing: 4) {
                    Text(sub.author?.displayName ?? "匿名")
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                    if let author = sub.author, author.level > 0 {
                        Button { onOpenMember(author) } label: {
                            TagBadge(text: "Lv.\(author.level)", tint: OolongTheme.emphasis)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("查看本吧等级")
                    }
                    EmoticonText(contents: sub.contents, font: .system(size: 15))
                        .lineLimit(expanded ? nil : 4)
                        .contextMenu {
                            if !sub.copiedText.isEmpty {
                                Button {
                                    UIPasteboard.general.string = sub.copiedText
                                } label: {
                                    Label("复制文字", systemImage: "doc.on.doc")
                                }
                            }
                            Button {
                                UIPasteboard.general.string = postUrl(threadId: threadId, postId: postId, subPostId: sub.id)
                            } label: {
                                Label("复制链接", systemImage: "link")
                            }
                            if canDelete {
                                Button(role: .destructive, action: onDelete) {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                            if sub.images.filter({ $0.type != 20 }).count > 1 {
                                Button {
                                    let urls = sub.images.filter { $0.type != 20 }.compactMap { $0.fullImageURL }
                                    onToast("正在保存 \(urls.count) 张图片")
                                    Task {
                                        do {
                                            let saved = try await PhotoSaver.saveAllPictures(urls: urls)
                                            onToast(saved == urls.count ? "已保存 \(saved) 张图片" : "已保存 \(saved)/\(urls.count) 张图片")
                                        } catch {
                                            onToast(error.localizedDescription)
                                        }
                                    }
                                } label: {
                                    Label("保存全部图片", systemImage: "square.and.arrow.down.on.square")
                                }
                            }
                        }
                }
                if sub.text.count > 100 {
                    Button(expanded ? "收起" : "展开") { withAnimation(OolongMotion.settle) { expanded.toggle() } }
                        .font(.caption2)
                        .foregroundStyle(OolongTheme.accentText)
                        .buttonStyle(PressButtonStyle(scale: 0.95))
                }
                // A reply that is only a picture used to show as the literal
                // text "[图片]"; its pictures are thumbnails here instead,
                // opening the same viewer as the post's own pictures.
                if !sub.images.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(Array(sub.images.prefix(3).enumerated()), id: \.element.id) { index, image in
                            Button { onOpenImage(sub.images, index) } label: {
                                ZStack {
                                    if let url = image.imageURL {
                                        PhotoImage(url: url)
                                            .frame(width: 72, height: 72)
                                            .clipped()
                                    }
                                    if index == 2, sub.images.count > 3 {
                                        Color.black.opacity(0.45)
                                        Text("+\(sub.images.count - 3)")
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundStyle(.white)
                                    }
                                }
                                .frame(width: 72, height: 72)
                                .clipShape(RoundedRectangle(cornerRadius: OolongTheme.smallRadius, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                HStack(spacing: 8) {
                    Text(timeAndIP)
                        .font(.caption2)
                        .foregroundStyle(OolongTheme.secondaryText)
                    Spacer()
                    Button(action: onAgree) {
                        HStack(spacing: 3) {
                            ToggleIcon(checked: isAgreed, on: "heart.fill", off: "heart")
                                .font(.system(size: 16))
                            if shownAgreeNum > 0 {
                                Text(shownAgreeNum.abbreviated)
                                    .font(.caption)
                                    .contentTransition(.opacity)
                            }
                        }
                        .foregroundStyle(isAgreed ? OolongTheme.accentText : OolongTheme.secondaryText)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(OolongTheme.inset, in: RoundedRectangle(cornerRadius: 4))
                    }
                    .buttonStyle(PressButtonStyle(scale: 0.9))
                    .animation(OolongMotion.settle, value: shownAgreeNum)
                    .accessibilityLabel("给这条回复点赞")
                    .accessibilityValue(isAgreed ? "已点赞" : "未点赞")
                }
            }
        }
    }
}
