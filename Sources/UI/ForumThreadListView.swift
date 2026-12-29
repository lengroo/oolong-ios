import SwiftUI

/// One forum's threads: c/f/frs/page, paged the way the Android list pages it.
struct ForumThreadListView: View {
    let forumName: String

    @EnvironmentObject private var account: AccountModel
    @State private var forum: ForumDetail?
    @State private var threads: [ThreadSummary] = []
    @State private var page = 0
    @State private var hasMore = true
    @State private var isLoading = false
    /// A tab/sort change during a load is remembered and run when the load
    /// finishes, and the in-flight result is discarded — see LoadGate.
    @State private var loadGate = LoadGate()
    /// A pull-to-refresh is running: the refresh control already spins, so
    /// the skeleton stays off and the old list is not swapped for placeholders.
    @State private var errorMessage: String?
    @State private var toast: String?
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @State private var sortType = 0
    /// Whether the sort order has been taken from the forum's own pick (or the global
    /// default) yet, so the first page already comes in the picked order.
    @State private var sortApplied = false
    /// Whether the first page has loaded: returning from a thread re-runs .task, and
    /// without this the list would clear and refetch on every return. Pull-to-refresh,
    /// posting and sort changes still call reload() directly.
    @State private var didLoad = false
    @State private var viewerRequest: ViewerRequest?
    @ObservedObject private var settings = SettingsStore.shared
    @ObservedObject private var blockRules = BlockRuleStore.shared
    @ObservedObject private var blockedForums = BlockedForumsStore.shared
    /// The like and open actions for this list's rows.
    @StateObject private var rowActions = ThreadRowActions()
    @State private var following = false
    @State private var followBusy = false
    /// Whether today is already signed in this forum, and for how many days in a
    /// row: the guide knows the first, a fresh sign result knows the second.
    @State private var signedToday = false
    @State private var signedDays = 0
    @State private var signBusy = false
    @State private var showUnfollowConfirm = false
    @State private var showSortDialog = false
    @State private var pinnedExpanded = false
    @State private var tabs: [ForumTab] = []
    /// The forum's tabs, the way upstream lists them: 精华 / 最新 / 热门, then
    /// the forum's own. 最新 is the plain page in the picked sort; 精华 and 热门
    /// are the server's fixed tabs (301/12 and 1/13); the rest are custom tabs.
    private enum ListTab: Hashable {
        case good
        case latest
        case hot
        case custom(ForumTab)
    }
    @State private var selectedTab: ListTab = .latest
    /// The tab and sort the list on screen belongs to, to go back to when
    /// a switch cannot be loaded: the label never tells what the list
    /// is not.
    @State private var shownTab: ListTab = .latest
    @State private var shownSortType = 0
    /// Choices put back after a failed switch, whose reloads are not
    /// wanted: their list is already on screen.
    @State private var suppressReloads = 0
    /// Where the held list had paged to, restored when a reload fails.
    @State private var heldPage = 0
    @State private var heldHasMore = true
    @State private var sheet: Sheet?
    @State private var ruleText: String?
    @State private var ruleError: String?
    /// The head picture that failed to load, by address: it gives its room
    /// back instead of leaving a blank band over the header.
    @State private var headImageFailedURL: String?
    /// The header row's top in the list's coordinates, and where it rests:
    /// past rest is a pull (the picture grows), above it the page is
    /// scrolled (the bar's white icons go).
    @State private var headerMinY: CGFloat?
    @State private var headerRestMinY: CGFloat?
    @ObservedObject private var network = NetworkMonitor.shared

    /// Whether the forum's head picture gets room: it has one, the
    /// data-saving setting lets it load (始终无图 never, 智能无图 only on
    /// Wi-Fi — the same rule PhotoImage waits by), and it has not failed.
    private var headImageExpected: Bool {
        guard let headImage = forum?.headImage, !headImage.isEmpty,
              headImageFailedURL != headImage else { return false }
        switch settings.imageLoadType {
        case 3: return false
        case 1: return network.isOnWiFi
        default: return true
        }
    }

    private var headImageURL: URL? {
        guard headImageExpected, let headImage = forum?.headImage else { return nil }
        return URL(string: headImage)
    }

    /// How far the page is pulled past rest, for the picture to grow by.
    private var pullDistance: CGFloat {
        guard let headerMinY, let headerRestMinY else { return 0 }
        return max(0, headerMinY - headerRestMinY)
    }

    /// The bar sits over the picture, unscrolled: its icons go white.
    private var barOverPicture: Bool {
        guard headImageExpected, let headerMinY, let headerRestMinY else { return false }
        return headerMinY >= headerRestMinY - 30
    }

    /// One sheet at a time for this list's own presentations: the composer and
    /// the forum rules. (The login sheet stays on `rowActions.showLogin`: that
    /// state belongs to the row actions shared with the explore feed, and the
    /// compose button only opens the composer when signed in, so the two can
    /// never be up together.)
    private enum Sheet: Identifiable {
        case composer
        case rule
        case detail

        var id: String {
            switch self {
            case .composer: return "composer"
            case .rule: return "rule"
            case .detail: return "detail"
            }
        }
    }

    init(forumName: String) {
        self.forumName = forumName
    }

    var body: some View {
        ScrollViewReader { proxy in
            ZStack(alignment: .bottomTrailing) {
                threadList

                // The floating button follows the 悬浮按钮 setting: hidden by default
                // (upstream), back to the top, or a refresh.
                if settings.forumFabFunction != "hide" {
                    Button {
                        if settings.forumFabFunction == "refresh" {
                            Task { await reload() }
                        } else {
                            withAnimation { proxy.scrollTo("forumTop", anchor: .top) }
                        }
                    } label: {
                        Image(systemName: settings.forumFabFunction == "refresh" ? "arrow.clockwise" : "arrow.up")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 56, height: 56)
                            .background(OolongTheme.accentDeep, in: Circle())
                            .shadow(color: .black.opacity(0.15), radius: 8, y: 4)
                    }
                    .buttonStyle(PressButtonStyle(scale: 0.9))
                    .accessibilityLabel(settings.forumFabFunction == "refresh" ? "刷新" : "回到顶部")
                    .padding(.trailing, 16)
                    .padding(.bottom, 100)
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
                }
            }
            .animation(OolongMotion.settle, value: settings.forumFabFunction)
        }
        .navigationTitle(forumName)
        .navigationBarTitleDisplayMode(.inline)
        // Over the forum's picture the bar's title and icons go white,
        // until the page scrolls and the bar's own background comes in.
        .toolbarColorScheme(barOverPicture ? .dark : nil, for: .navigationBar)
        .toolbar { forumToolbar }
        .refreshable {
            await reload()
        }
        .task {
            if !sortApplied {
                sortType = ForumSortStore.sortType(for: forumName, default: settings.defaultSortType)
                // The sort menu no longer offers 按热度 (it is a tab now), so a
                // stored 2 falls back to the default order.
                if sortType == 2 { sortType = 0 }
                shownSortType = sortType
                sortApplied = true
            }
            if !didLoad {
                await reload()
                // A failed or empty first load retries on the next appear; a loaded
                // list stays put when coming back from a thread.
                didLoad = !threads.isEmpty
            }
        }
        .confirmationDialog("取消关注\(forumName)吧？", isPresented: $showUnfollowConfirm) {
            Button("取消关注", role: .destructive) {
                Task { await toggleFollow() }
            }
            Button("再想想", role: .cancel) {}
        }
        .confirmationDialog("排序", isPresented: $showSortDialog) {
            Button("按回复时间") { sortType = 0 }
            Button("按发帖时间") { sortType = 1 }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只对「最新」有效")
        }
        .navigationDestination(isPresented: rowActions.isThreadPresented) {
            if let thread = rowActions.selectedThread {
                ThreadDetailView(thread: thread, forumName: forumName)
            }
        }
        .animation(OolongMotion.page, value: rowActions.selectedThread != nil)
        .sheet(isPresented: $rowActions.showLogin) { WebLoginView().environmentObject(account) }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .composer:
                NewThreadComposer(forumId: forum?.id ?? 0, forumName: forumName, onPosted: { _ in
                    Task { await reload() }
                }, tabs: tabs)
                .environmentObject(account)
            case .detail:
                forumDetailSheet
            case .rule:
                NavigationStack {
                    ScrollView {
                        if let ruleText {
                            Text(ruleText)
                                .font(.body)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding()
                        } else if let ruleError {
                            Text(ruleError)
                                .font(.footnote)
                                .foregroundStyle(OolongTheme.secondaryText)
                                .padding()
                        } else {
                            ProgressView()
                                .frame(maxWidth: .infinity)
                                .padding()
                        }
                    }
                    .navigationTitle("\(forumName)吧规")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭") { self.sheet = nil }
                        }
                    }
                }
            }
        }
        .fullScreenCover(item: $viewerRequest) { request in
            PhotoViewer(images: request.images, startIndex: request.startIndex, threadId: request.threadId, forumId: request.forumId, loadReplies: request.loadReplies, loadSubReplies: request.loadSubReplies)
        }
        .onChange(of: sortType) { _ in
            if suppressReloads > 0 {
                suppressReloads -= 1
            } else {
                Task { await reload() }
            }
        }

        .modifier(PushDepthReporter())
    }
    /// The forum's web address for sharing. Built with URLComponents so
    /// the (usually Chinese) forum name is percent-encoded: on iOS 16
    /// URL(string:) returns nil for an unencoded name, and force-unwrapping
    /// it crashed the moment a forum page opened (issue #2).
    private var forumShareURL: URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "tieba.baidu.com"
        components.path = "/f"
        components.queryItems = [URLQueryItem(name: "kw", value: forumName)]
        return components.url
    }

    /// The thread list, split out of `body` so the type checker can
    /// handle each piece in reasonable time.
    @ToolbarContentBuilder
    private var forumToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                // Until the forum is known only sharing works, so only
                // that is there. Unfollowing sits at the end, in red.
                if forum != nil {
                    Button {
                        if account.isSignedIn {
                            sheet = .composer
                        } else {
                            rowActions.showLogin = true
                        }
                    } label: {
                        Label("发帖", systemImage: "square.and.pencil")
                    }
                    Button {
                        sheet = .detail
                    } label: {
                        Label("吧详情", systemImage: "info.circle")
                    }
                    Button {
                        Task { await loadRule() }
                    } label: {
                        Label("查看吧规", systemImage: "doc.text")
                    }
                }
                if let forumShareURL {
                    ShareLink(item: forumShareURL) {
                        Label("分享", systemImage: "square.and.arrow.up")
                    }
                }
                if following {
                    Button(role: .destructive) {
                        showUnfollowConfirm = true
                    } label: {
                        Label("取消关注", systemImage: "star.slash")
                    }
                    .disabled(followBusy)
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .accessibilityLabel("更多操作")
        }
        ToolbarItem(placement: .topBarTrailing) {
            NavigationLink {
                ForumSearchView(forumName: forumName, forumId: forum?.id ?? 0)
            } label: {
                Image(systemName: "magnifyingglass")
            }
            .accessibilityLabel("吧内搜索")
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                if account.isSignedIn {
                    sheet = .composer
                } else {
                    rowActions.showLogin = true
                }
            } label: {
                Image(systemName: "square.and.pencil")
            }
            .accessibilityLabel("发帖")
            .disabled(forum == nil)
        }
    
    }

    private var threadList: some View {
        // The forum's picture is pinned to the top of the screen behind the
        // list, melting into the page where the header is; the header row
        // leaves room for it and the opaque rows below cover it as they
        // scroll up. It grows from the top as the page is pulled.
        ZStack(alignment: .top) {
            OolongTheme.background.ignoresSafeArea()
            if let headImageURL {
                ForumHeadImage(url: headImageURL, pull: pullDistance) {
                    withAnimation(OolongMotion.settle) {
                        headImageFailedURL = forum?.headImage
                    }
                }
            }
            list
        }
        .coordinateSpace(name: "forumList")
        .onPreferenceChange(ForumHeaderOffsetKey.self) { minY in
            guard let minY else { return }
            if headerRestMinY == nil { headerRestMinY = minY }
            if abs((headerMinY ?? minY) - minY) > 0.5 { headerMinY = minY }
        }
        .onChange(of: headImageExpected) { _ in
            // The room above the header changed, so where it rests did too.
            headerRestMinY = nil
            headerMinY = nil
        }
    }

    private var list: some View {
        List {
            if let forum {
                Section {
                    VStack(spacing: 0) {
                        if headImageExpected {
                            Color.clear.frame(height: 96)
                        }
                        ForumHeaderView(
                            forum: forum,
                            isFollowing: following,
                            isSignedToday: signedToday,
                            signedDays: signedDays,
                            busy: followBusy,
                            signBusy: signBusy,
                            onToggleFollow: { Task { await toggleFollow() } },
                            onSign: { Task { await signToday() } },
                            onOpenRules: { sheet = .detail }
                        )
                    }
                    .background(
                        GeometryReader { proxy in
                            Color.clear.preference(
                                key: ForumHeaderOffsetKey.self,
                                value: proxy.frame(in: .named("forumList")).minY
                            )
                        }
                    )
                    .listRowInsets(EdgeInsets(top: 8, leading: OolongTheme.padding, bottom: 8, trailing: OolongTheme.padding))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .transition(OolongMotion.swap)
                }
            }

            // The header is still loading on the first open: a
            // skeleton in its shape, so the page does not jump when
            // the forum detail arrives.
            if forum == nil && isLoading {
                Section {
                    ForumHeaderSkeleton()
                        .listRowInsets(EdgeInsets(top: 8, leading: OolongTheme.padding, bottom: 8, trailing: OolongTheme.padding))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
            }

            // Pinned threads get their own foldable section above the list,
            // and stay out of the main list below.
            if !pinnedThreads.isEmpty {
                Section {
                    // 置顶折叠 opens the section as one row ("置顶（N）") instead of
                    // showing the first two threads.
                    if settings.forumTopsFolded, pinnedFoldable, !pinnedExpanded {
                        Button {
                            withAnimation(OolongMotion.settle) { pinnedExpanded = true }
                        } label: {
                            HStack(spacing: 8) {
                                TagBadge(text: "置顶")
                                Text("置顶（\(pinnedThreads.count)）")
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                Image(systemName: "chevron.down")
                                    .font(.caption2)
                                    .foregroundStyle(OolongTheme.secondaryText)
                            }
                            .padding(.vertical, 4)
                        }
                        .buttonStyle(PressButtonStyle(scale: 0.95))
                    } else {
                        ForEach(pinnedThreads.prefix(pinnedExpanded || !pinnedFoldable ? pinnedThreads.count : min(2, pinnedThreads.count))) { thread in
                        NavigationLink {
                            ThreadDetailView(thread: thread, forumName: forumName)
                        } label: {
                            HStack(spacing: 8) {
                                TagBadge(text: "置顶")
                                if let reason = blockRules.foldedReason(for: thread) {
                                    Image(systemName: "eye.slash")
                                        .foregroundStyle(OolongTheme.secondaryText)
                                    Text("已屏蔽：\(reason)")
                                        .font(.subheadline)
                                        .foregroundStyle(OolongTheme.secondaryText)
                                        .lineLimit(1)
                                } else {
                                    Text(thread.title.isEmpty ? "（无标题）" : thread.title)
                                        .font(.subheadline.weight(.semibold))
                                        .lineLimit(1)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                    if pinnedFoldable && pinnedThreads.count > 2 {
                        Button {
                            withAnimation(OolongMotion.settle) { pinnedExpanded.toggle() }
                        } label: {
                            Text(pinnedExpanded ? "收起置顶" : "展开其余 \(pinnedThreads.count - 2) 条置顶")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(OolongTheme.accentText)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(PressButtonStyle(scale: 0.95))
                    }
                    }
                } header: {
                    Text("置顶")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(OolongTheme.inset, in: Capsule())
                }
                .listRowBackground(OolongTheme.background)
            }

            if let errorMessage {
                Section {
                    ErrorBanner(message: errorMessage) {
                        Task { await reload() }
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .transition(.opacity)
                }
            }

            if let toast {
                Section {
                    Text(toast)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(OolongTheme.emphasis)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(OolongTheme.emphasisSoft, in: RoundedRectangle(cornerRadius: OolongTheme.smallRadius, style: .continuous))
                }
                .listRowInsets(EdgeInsets(top: 4, leading: OolongTheme.padding, bottom: 4, trailing: OolongTheme.padding))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }

            Section {
                if threads.isEmpty && isLoading {
                    ForEach(0..<5, id: \.self) { _ in
                        FeedThreadSkeleton(verticalPadding: OolongTheme.rowPadding)
                    }
                } else if threads.isEmpty && errorMessage == nil {
                    EmptyHint(
                        title: "这个吧还没有帖子",
                        systemImage: "text.bubble",
                        detail: "下拉可以刷新再看一次"
                    )
                    .listRowSeparator(.hidden)
                    .transition(.opacity)
                }
                ForEach(visibleThreads) { thread in
                    threadRow(thread)
                }
                if !threads.isEmpty {
                    if isLoading {
                        LoadMoreFooter(isLoading: true)
                            .listRowInsets(EdgeInsets())
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                    } else if let errorMessage {
                        LoadMoreFooter(errorMessage: errorMessage, retry: { Task { await loadMore() } })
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
            } header: {
                // The tabs pin under the nav bar while the threads scroll:
                // a section header sticks, the rows scroll under it.
                tabRow
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(OolongTheme.background)
            }
            .listRowBackground(OolongTheme.background)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .opacity(isLoading && didLoad && !threads.isEmpty ? 0.55 : 1)
        .animation(OolongMotion.settle, value: isLoading)
        .id("forumTop")
    }


    /// The pinned threads, kept out of the main list. One the rules let
    /// show leads, as the fold button sits on the first; blocked ones
    /// that stay visible follow, folded to their reason.
    private var pinnedThreads: [ThreadSummary] {
        threads
            .filter { $0.isTop && !blockedForums.isBlocked($0) && !blockRules.shouldRemove($0) && !blockRules.shouldHide($0) }
            .sorted { (blockRules.foldedReason(for: $0) == nil ? 0 : 1) < (blockRules.foldedReason(for: $1) == nil ? 0 : 1) }
    }

    /// Whether the pinned section may fold to its first thread: one line
    /// alone is not worth folding, and neither is a blocked first line.
    private var pinnedFoldable: Bool {
        pinnedThreads.count >= 2
            && pinnedThreads.first.map { blockRules.foldedReason(for: $0) == nil } == true
    }

    /// The main list, without the pinned threads.
    private var visibleThreads: [ThreadSummary] {
        threads.filter { !$0.isTop && !blockedForums.isBlocked($0) && !blockRules.shouldRemove($0) && !blockRules.shouldHide($0) }
    }

    /// The tab row: 精华 / 最新 / 热门, then the forum's own tabs. Tapping 最新
    /// while it is selected opens the sort menu — the sort only applies there.
    private var tabRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                tabButton(.good, label: "精华")
                tabButton(.latest, label: selectedTab == .latest && sortType == 1 ? "最新 · 发帖" : "最新")
                tabButton(.hot, label: "热门")
                ForEach(tabs) { tab in
                    tabButton(.custom(tab), label: tab.tabName)
                }
            }
            .padding(.vertical, 2)
            .animation(OolongMotion.snap, value: selectedTab)
        }
    }

    /// One of the forum's tabs.
    private func tabButton(_ tab: ListTab, label: String) -> some View {
        let active = selectedTab == tab
        return Button {
            if tab == .latest && selectedTab == .latest {
                showSortDialog = true
            } else {
                withAnimation(OolongMotion.snap) { selectTab(tab) }
            }
        } label: {
            Text(label)
                .font(.footnote.weight(active ? .semibold : .regular))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                // The active pill is an emphasis bubble with primary text, not a
                // white-on-accent pill: selection reads emphasis, actions read accent.
                .background(active ? OolongTheme.emphasisSoft : OolongTheme.inset, in: Capsule())
                .foregroundStyle(active ? Color.primary : OolongTheme.secondaryText)
        }
        .buttonStyle(PressButtonStyle(scale: 0.95))
    }

    private func selectTab(_ tab: ListTab) {
        guard tab != selectedTab else { return }
        selectedTab = tab
        Task { await reload() }
    }

    /// Collects the thread from the long-press menu. Liking and collecting both need
    /// the thread's first floor, which the list does not always send; without it the
    /// thread opens, where the first floor is known. (ExploreView.collect.)
    private func collect(_ thread: ThreadSummary) async {
        guard account.isSignedIn else { rowActions.showLogin = true; return }
        guard thread.firstPostId != 0 else {
            rowActions.selectedThread = thread
            return
        }
        do {
            try await FormAPI.shared.addStore(threadId: thread.id, postId: thread.firstPostId)
            showToast("已收藏")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Tells the server this thread is not wanted, and hides it here too — the thread itself
    /// for 不感兴趣, the whole forum for 屏蔽这个吧. (ExploreView.dislike.)
    private func dislike(_ thread: ThreadSummary, reasonId: Int, extra: String) async {
        guard account.isSignedIn else { rowActions.showLogin = true; return }
        // Local first, same as ExploreView: a server refusal must not leave the
        // thread in place. A forum blocked here also lands in the shared store,
        // so the recommend feed stops showing it too.
        if reasonId == 7 {
            blockedForums.block(id: thread.forumId, name: thread.forumName)
            threads.removeAll {
                (thread.forumId != 0 && $0.forumId == thread.forumId)
                    || (!$0.forumName.isEmpty && $0.forumName == thread.forumName)
            }
            showToast("已屏蔽这个吧")
        } else {
            threads.removeAll { $0.id == thread.id }
            showToast("已减少此类推荐")
        }
        let clickTime = Int64(Date().timeIntervalSince1970 * 1000)
        do {
            try await FormAPI.shared.submitDislike(
                threadId: thread.id, forumId: thread.forumId,
                reasonIds: [reasonId], extras: [extra], clickTime: clickTime
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Shows a short note above the list, then clears it, so it never sits there.
    /// Four seconds, not two: a two-second note can vanish before a VoiceOver user
    /// finishes hearing it. While VoiceOver is running the note stays until the
    /// next one or a navigation, so it can always be re-read. (ExploreView.showToast.)
    private func showToast(_ text: String) {
        toast = text
        guard !voiceOverEnabled else { return }
        Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if toast == text { toast = nil }
        }
    }

    /// Follows or unfollows the forum this list shows, then keeps the header in step.
    /// One tap on 关注 follows and then signs in, the way upstream's button does;
    /// unfollowing goes through the ⋮ menu's confirmation, not through this.
    private func toggleFollow() async {
        guard let forum, forum.id != 0 else { return }
        guard account.isSignedIn else { rowActions.showLogin = true; return }
        guard !followBusy else { return }
        followBusy = true
        defer { followBusy = false }
        do {
            if following {
                try await FormAPI.shared.unlikeForum(forumId: forum.id, forumName: forum.name)
                following = false
                signedToday = false
                signedDays = 0
            } else {
                try await FormAPI.shared.likeForum(forumId: forum.id, forumName: forum.name, hasHead: true)
                following = true
                await signToday()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Signs in to this forum for today. The result says how many days in a row
    /// the account has signed, which is what the button shows afterwards.
    private func signToday() async {
        guard let forum, forum.id != 0 else { return }
        guard !signBusy else { return }
        signBusy = true
        defer { signBusy = false }
        do {
            let result = try await FormAPI.shared.signForum(forumId: forum.id, forumName: forum.name)
            if result.isSigned {
                signedToday = true
                signedDays = result.continuousDays
            } else {
                errorMessage = "签到没有成功，再试一次"
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Whether today is already signed in this forum, from the first page of the
    /// followed list. It only answers for forums on that page; anything else
    /// starts as "not signed" and the sign call corrects it.
    private func loadSignState() async {
        guard let forum, forum.id != 0, following, account.isSignedIn else { return }
        guard let result = try? await FormAPI.shared.followedForums(page: 1, pageSize: 50),
              let entry = result.forums.first(where: { $0.id == forum.id }) else { return }
        signedToday = entry.isSigned
    }

    /// What there is to know about the forum: its name, slogan, counts
    /// and the account's level in it, with the rules a tap away. The
    /// menu and the header both open it.
    @ViewBuilder
    private var forumDetailSheet: some View {
        NavigationStack {
            ScrollView {
                if let forum {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(spacing: 12) {
                            AvatarView(url: forum.avatarURL, name: forum.name, size: 64, ring: true)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("\(forum.name.bidiIsolated)吧")
                                    .font(.title3.weight(.bold))
                                if !forum.slogan.isEmpty {
                                    Text(forum.slogan)
                                        .font(.subheadline)
                                        .foregroundStyle(OolongTheme.secondaryText)
                                }
                            }
                        }
                        HStack(spacing: 24) {
                            detailStat(value: forum.memberNum.abbreviated, label: "关注")
                            detailStat(value: forum.threadNum.abbreviated, label: "主题")
                            detailStat(value: forum.postNum.abbreviated, label: "帖子")
                            if forum.userLevel > 0 {
                                detailStat(
                                    value: forum.levelName.isEmpty ? "LV\(forum.userLevel)" : "\(forum.levelName) LV\(forum.userLevel)",
                                    label: "我的等级"
                                )
                            }
                        }
                        Button {
                            Task { await loadRule() }
                        } label: {
                            Label("查看吧规", systemImage: "doc.text")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                    .padding(OolongTheme.padding)
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ProgressView().padding()
                }
            }
            .navigationTitle("吧详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { sheet = nil }
                }
            }
        }
    }

    private func detailStat(value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.system(size: 18, weight: .bold))
            Text(label).font(.caption).foregroundStyle(OolongTheme.secondaryText)
        }
    }

    /// The forum's rules, from c/f/forum/forumRuleDetail.
    private func loadRule() async {
        guard let id = forum?.id, id != 0 else { return }
        sheet = .rule
        ruleText = nil
        ruleError = nil
        do {
            ruleText = try await ProtobufAPI.shared.forumRule(forumId: id)
        } catch {
            ruleError = error.localizedDescription
        }
    }

    /// One thread row, kept out of `body` so the list stays cheap for the compiler to
    /// type-check: the row (link + like/comment actions) is the biggest single
    /// expression in this view, and the compiler gives up on the whole body when it
    /// has to solve it inline with everything else.
    private func threadRow(_ thread: ThreadSummary) -> some View {
        NavigationLink {
            ThreadDetailView(thread: thread, forumName: forumName)
        } label: {
            // A blocked thread folds to one row with the reason; tapping it still opens it.
            if let reason = blockRules.foldedReason(for: thread) {
                HStack(spacing: 8) {
                    Image(systemName: "eye.slash")
                        .foregroundStyle(OolongTheme.secondaryText)
                    Text("已屏蔽：\(reason)")
                        .font(.subheadline)
                        .foregroundStyle(OolongTheme.secondaryText)
                        .lineLimit(1)
                    Spacer()
                    Text("点开查看")
                        .font(.caption)
                        .foregroundStyle(OolongTheme.secondaryText)
                }
                .padding(.vertical, 8)
            } else {
                ThreadRowView(
                thread: thread,
                markRead: true,
                onOpenImage: { index in
                    viewerRequest = ViewerRequest(
                        images: thread.previewImages,
                        startIndex: index,
                        threadId: thread.id,
                        forumId: thread.forumId,
                        loadReplies: settings.viewerLoadsReplyImages,
                        loadSubReplies: settings.viewerLoadsSubReplyImages
                    )
                },
                isLiked: rowActions.isLiked(thread),
                onAgree: {
                    Task {
                        if let message = await rowActions.agree(thread, account: account) {
                            errorMessage = message
                        }
                    }
                },
                onOpenThread: { rowActions.selectedThread = thread },
                onCollect: { Task { await collect(thread) } },
                onCopyLink: {
                    UIPasteboard.general.string = "https://tieba.baidu.com/p/\(thread.id)"
                    showToast("链接已复制")
                },
                onDislikeOption: { option in
                    Task { await dislike(thread, reasonId: option.id, extra: option.extra) }
                },
                onDislikeFallback: { Task { await dislike(thread, reasonId: 1, extra: "") } },
                onBlockForum: { Task { await dislike(thread, reasonId: 7, extra: "fid") } },
                onKeywordAdded: { keyword in showToast("已屏蔽关键词：\(keyword)") }
            )
            }
        }
        .task {
            if thread.id == visibleThreads.last?.id { await loadMore() }
        }
    }

    private func reload() async {
        // A custom tab cannot load until a page has told the forum's id.
        // Bail before clearing: the list on screen stays until it can load,
        // instead of emptying for a load that never runs.
        if case .custom = selectedTab, forum == nil { return }
        // Loading already: the gate remembers this reload and loadMore runs
        // it when the current page lands (discarding that page).
        guard loadGate.requestReload(isLoading: isLoading) else { return }
        // The list stays, dimmed, until the new tab or order comes and
        // takes its place; clearing it first left a failure with nothing
        // and a label telling what the list was not.
        heldPage = page
        heldHasMore = hasMore
        page = 0
        hasMore = true
        await loadMore(refresh: true, replacing: true)
    }

    private func loadMore(refresh: Bool = false, replacing: Bool = false) async {
        guard !isLoading, hasMore else { return }
        isLoading = true
        errorMessage = nil
        let generation = loadGate.generation
        defer {
            isLoading = false
            if loadGate.consumePendingReload() {
                Task { await reload() }
            }
        }
        // A page can come back with no new threads while the server still has
        // more (the list shifted between pages, or the page was all adverts):
        // keep asking for the next page, at most 3 in a row, instead of
        // stopping with a wrong "没有更多了". Upstream trusts pageHasMore alone.
        var addedAny = false
        var failed = false
        var attempts = 0
        while hasMore, attempts < 3 {
            attempts += 1
            do {
                let next = page + 1
                let result: ForumPage
                // Every fixed tab names itself in the request, 最新 included
                // (503/最新/14), with the forum's id when a page has told it
                // and 0 until then: opening asks once, for the tab shown,
                // instead of taking the server's pick and asking again.
                // 精华 and 热门 need no forum guard for the same reason.
                switch selectedTab {
                case .latest:
                    result = try await OolongAPI.shared.forumPage(
                        forumName: forumName,
                        page: next,
                        sortType: sortType,
                        loadType: next == 1 ? 1 : 3,
                        refresh: refresh && next == 1,
                        tabId: 503,
                        tabName: "最新",
                        tabType: 14,
                        forumId: forum?.id ?? 0
                    )
                case .good:
                    result = try await OolongAPI.shared.forumPage(
                        forumName: forumName,
                        page: next,
                        sortType: -1,
                        loadType: next == 1 ? 1 : 3,
                        refresh: refresh && next == 1,
                        tabId: 301,
                        tabName: "精华",
                        tabType: 12,
                        forumId: forum?.id ?? 0
                    )
                case .hot:
                    result = try await OolongAPI.shared.forumPage(
                        forumName: forumName,
                        page: next,
                        sortType: -1,
                        loadType: next == 1 ? 1 : 3,
                        refresh: refresh && next == 1,
                        tabId: 1,
                        tabName: "热门",
                        tabType: 13,
                        forumId: forum?.id ?? 0
                    )
                case .custom(let tab):
                    guard let forum else { return }
                    result = try await ProtobufAPI.shared.generalTabList(
                        forumId: forum.id,
                        forumName: forumName,
                        tabId: tab.tabId,
                        tabName: tab.tabName,
                        tabType: tab.tabType,
                        page: next,
                        shownThreads: threads.count
                    )
                }
                // The tab/sort changed while this page loaded: it belongs
                // to the old selection, so drop it — the pending reload
                // refetches with the new one.
                guard loadGate.isCurrent(generation) else { return }
                if let detail = result.forum, detail.id != 0 {
                    forum = detail
                    following = detail.isLike
                    if next == 1 {
                        // Opening a forum is a visit: record it with the avatar the
                        // page itself carries, so 最近逛过 shows the real logo and
                        // fills in from every tab, not just from 首页.
                        ForumRecents.record(name: detail.name, avatar: detail.avatar)
                        Task { await loadSignState() }
                    }
                }
                if !result.tabs.isEmpty { tabs = result.tabs }
                if replacing && next == 1 {
                    // The new list takes the held one's place.
                    withAnimation(OolongMotion.settle) { threads = result.threads }
                    if !result.threads.isEmpty { addedAny = true }
                    page = next
                    hasMore = result.page.hasMore
                    shownTab = selectedTab
                    shownSortType = sortType
                    ForumSortStore.save(sortType, for: forumName)
                    if !result.threads.isEmpty { break }
                    continue
                }
                let fresh = result.threads.filter { thread in
                    !threads.contains { $0.id == thread.id }
                }
                if !fresh.isEmpty { addedAny = true }
                withAnimation(OolongMotion.settle) { threads.append(contentsOf: fresh) }
                page = next
                hasMore = result.page.hasMore
                if !fresh.isEmpty { break }
            } catch {
                // A stale load's failure is not this selection's error.
                guard loadGate.isCurrent(generation) else { return }
                if replacing && !threads.isEmpty {
                    // The held list is still the one before: the choice
                    // goes back to it, and paging resumes where it was.
                    page = heldPage
                    hasMore = heldHasMore
                    if selectedTab != shownTab || sortType != shownSortType {
                        if sortType != shownSortType { suppressReloads += 1 }
                        selectedTab = shownTab
                        sortType = shownSortType
                        showToast("刷新失败，已回到之前的列表")
                    } else {
                        errorMessage = error.localizedDescription
                    }
                } else {
                    errorMessage = error.localizedDescription
                    hasMore = false
                }
                failed = true
                break
            }
        }
        // Three pages in a row added nothing: nothing more is coming from the
        // client's view, so show the end instead of stalling silently.
        if !addedAny && !failed { hasMore = false }
    }
}

/// The header row's top in the list's coordinates, for the head picture's
/// pull-to-grow and the bar's white icons.
private struct ForumHeaderOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat? = nil
    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) {
        if let next = nextValue() { value = next }
    }
}

/// The picture a forum has set for the top of its page, from the top of
/// the screen, melting into the page where the header's avatar and name
/// are. Black over its top keeps the bar's white buttons clear of a light
/// picture. Pulled down by [pull], it grows from the top of the screen
/// and darkens a little, so it stays behind the header going down and
/// the refresh spinner shows on it.
private struct ForumHeadImage: View {
    let url: URL
    let pull: CGFloat
    var onFailed: () -> Void

    @StateObject private var loader = RemoteImageLoader()

    /// From the top of the screen to below the header's name row.
    private static let height: CGFloat = 250

    var body: some View {
        Group {
            if let image = loader.image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Color.clear
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.height)
        .clipped()
        .overlay {
            // The shade under the bar, then darker as it is pulled.
            ZStack {
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.6), location: 0),
                    .init(color: .black.opacity(0.35), location: 0.31),
                    .init(color: .clear, location: 0.52),
                ],
                startPoint: .top, endPoint: .bottom
            )
            Color.black.opacity(0.3 * min(1, pull / 56))
            }
        }
        .mask {
            LinearGradient(
                stops: [
                    .init(color: .black, location: 0.4),
                    .init(color: .clear, location: 0.88),
                ],
                startPoint: .top, endPoint: .bottom
            )
        }
        .scaleEffect(1 + pull / Self.height, anchor: .top)
        .opacity(loader.image == nil ? 0 : 1)
        .animation(OolongMotion.fadeIn, value: loader.image != nil)
        .ignoresSafeArea(.container, edges: .top)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: url) { loader.load(url) }
        .onChange(of: loader.failed) { failed in
            if failed { onFailed() }
        }
    }
}

/// The forum's own header: avatar, name, member and thread counts, the level the account is at,
/// and the follow/sign capsule beside the name. Tapping the avatar or name opens the forum rules; the
/// stats sit value-over-label, and when the forum is followed the level block sits
/// at the row's right end instead of a third stat.
struct ForumHeaderView: View {
    let forum: ForumDetail
    var isFollowing: Bool = false
    var isSignedToday: Bool = false
    var signedDays: Int = 0
    var busy: Bool = false
    var signBusy: Bool = false
    var onToggleFollow: (() -> Void)?
    var onSign: (() -> Void)?
    var onOpenRules: (() -> Void)?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    // Observes the theme: the accent tokens read SettingsStore, and a row
    // that does not observe it keeps the old accent after a theme switch
    // until something else re-renders it.
    @ObservedObject private var settings = SettingsStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // The follow/sign capsule sits at the end of the name's row,
            // not on a row of its own: the threads start higher.
            HStack(spacing: 12) {
                Button(action: { onOpenRules?() }) {
                    HStack(spacing: 12) {
                        AvatarView(url: forum.avatarURL, name: forum.name, size: 64, ring: true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(forum.name)
                                .font(.system(size: 24, weight: .bold))
                                .lineLimit(1)
                            if !forum.slogan.isEmpty {
                                Text(forum.slogan)
                                    .font(.system(size: 13))
                                    .foregroundStyle(OolongTheme.secondaryText)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
                .buttonStyle(.plain)
                Spacer(minLength: 8)
                if onToggleFollow != nil {
                    joinCapsule
                }
            }

            // The stats, value over label. When followed, the level block takes
            // the row's right end; otherwise the level is the third stat.
            // At accessibility text sizes the row stacks vertically instead of
            // truncating or crowding on one line.
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 6) {
                    statsTexts
                    if isFollowing { levelBlock }
                }
            } else {
                HStack(spacing: 24) {
                    statsTexts
                    Spacer()
                    if isFollowing { levelBlock }
                }
            }

        }
    }

    /// One capsule, three jobs: 关注 follows (and signs), 签到 signs,
    /// 已签 N 天 is a state, not an action. The tap routes by state, so
    /// tapping 签到 never unfollows by mistake. VoiceOver hears the full
    /// 已连续签到 N 天 where the capsule shows the short count.
    private var joinCapsule: some View {
        Button(action: {
            if isFollowing {
                onSign?()
            } else {
                onToggleFollow?()
            }
        }) {
            Group {
                if busy || signBusy {
                    ProgressView().controlSize(.small)
                        .transition(.opacity)
                } else if !isFollowing {
                    Text("关注")
                        .transition(.opacity)
                } else if isSignedToday {
                    Label(signedDays > 0 ? "已签 \(signedDays) 天" : "已签", systemImage: "checkmark")
                        .transition(.opacity)
                } else {
                    Text("签到")
                        .transition(.opacity)
                }
            }
            .lineLimit(1)
            .padding(.horizontal, 16)
            .frame(minWidth: 76, minHeight: 36)
        }
        .font(.subheadline.weight(.semibold))
        .background(
            (!isFollowing || !isSignedToday) ? OolongTheme.accentDeep : OolongTheme.inset,
            in: Capsule()
        )
        .foregroundStyle(
            (!isFollowing || !isSignedToday) ? Color.white : OolongTheme.accentText
        )
        .buttonStyle(PressButtonStyle(scale: 0.98))
        .animation(OolongMotion.snap, value: isFollowing)
        .animation(OolongMotion.snap, value: isSignedToday)
        .animation(OolongMotion.snap, value: busy || signBusy)
        .disabled(busy || signBusy || (isFollowing && isSignedToday))
        .accessibilityLabel(
            !isFollowing ? "关注"
                : isSignedToday
                    ? (signedDays > 0 ? "已连续签到 \(signedDays) 天" : "已签到")
                    : "签到"
        )
    }

    @ViewBuilder
    private var statsTexts: some View {
        statItem(value: forum.memberNum.abbreviated, label: "关注")
        statItem(value: forum.postNum.abbreviated, label: "帖子")
        if !isFollowing, forum.userLevel > 0 {
            statItem(value: "\(forum.userLevel)", label: "等级")
        }
    }

    private func statItem(value: String, label: String) -> some View {
        VStack(spacing: 1) {
            Text(value)
                .font(.system(size: 20, weight: .bold))
            Text(label)
                .font(.caption)
                .foregroundStyle(OolongTheme.secondaryText)
        }
    }

    /// The level block, shown when the forum is followed: the level name in accent
    /// over a large LV numeral. There is no progress data in the header response,
    /// so no progress bar is drawn.
    private var levelBlock: some View {
        VStack(alignment: .trailing, spacing: 0) {
            if !forum.levelName.isEmpty {
                Text(forum.levelName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(OolongTheme.accentText)
            }
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text("LV")
                    .font(.system(size: 14))
                    .foregroundStyle(OolongTheme.secondaryText)
                Text("\(forum.userLevel)")
                    .font(.system(size: 30, weight: .bold))
            }
        }
        .frame(minWidth: 88, alignment: .trailing)
    }
}

/// One thread in the list: author, title, preview, pictures, and the share / reply /
/// like row — the way upstream draws a forum thread row. The 精 mark is an emphasis
/// prefix in the title, not a badge; the view count is gone.
struct ThreadRowView: View {
    let thread: ThreadSummary
    /// Whether to show that the thread was read before, and what is new
    /// in it since.
    var markRead: Bool = false
    var onOpenImage: ((Int) -> Void)?
    /// Whether the thread shows as liked: the server's hasAgree, flipped by a tap
    /// on this row's like button since the list last loaded.
    var isLiked: Bool = false
    var onAgree: (() -> Void)?
    var onOpenThread: (() -> Void)?
    /// The long-press menu's actions, all optional: a list that cannot do one
    /// leaves it out, so the menu never shows a dead item.
    var onCollect: (() -> Void)? = nil
    var onUnstore: (() -> Void)? = nil
    var onCopyLink: (() -> Void)? = nil
    var onDislikeOption: ((DislikeOption) -> Void)? = nil
    var onDislikeFallback: (() -> Void)? = nil
    var onBlockForum: (() -> Void)? = nil
    var onKeywordAdded: ((String) -> Void)? = nil

    @ObservedObject private var readThreads = ReadThreadsStore.shared

    /// How many replies came since the thread was read; nil unread.
    private var newReplies: Int? {
        markRead ? readThreads.mark(threadId: thread.id, replyCount: thread.replyNum) : nil
    }

    /// The like count as shown: the server's number, moved by one when this row's
    /// like button flipped the state away from what the server said.
    private var shownAgreeNum: Int {
        thread.agreeNum + (isLiked && !thread.hasAgree ? 1 : 0) - (!isLiked && thread.hasAgree ? 1 : 0)
    }

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    // Observes the theme: the accent tokens read SettingsStore, and a row
    // that does not observe it keeps the old accent after a theme switch
    // until something else re-renders it.
    @ObservedObject private var settings = SettingsStore.shared

    /// Whether the keyword sheet from the long-press menu is open.
    @State private var showKeywordSheet = false

    /// The row's actions, without the spacer: at accessibility text sizes the row
    /// stacks them vertically instead of truncating or crowding them on one line.
    @ViewBuilder
    private var actionsContent: some View {
        // A Label stacks its icon above its title when it is squeezed; an
        // explicit row truncates instead (see ExploreRow's action row).
        ShareLink(item: URL(string: "https://tieba.baidu.com/p/\(thread.id)")!) {
            HStack(spacing: 4) {
                Image(systemName: "square.and.arrow.up")
                Text("分享").lineLimit(1)
            }
            .font(.caption2)
            .foregroundStyle(OolongTheme.secondaryText)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        Button(action: { onOpenThread?() }) {
            HStack(spacing: 4) {
                Image(systemName: "bubble.right")
                Text(thread.replyNum > 0 ? thread.replyNum.abbreviated : "回复").lineLimit(1)
            }
            .font(.caption2)
            .foregroundStyle(OolongTheme.secondaryText)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        Button(action: { onAgree?() }) {
            HStack(spacing: 4) {
                Image(systemName: isLiked ? "heart.fill" : "heart")
                Text(shownAgreeNum > 0 ? shownAgreeNum.abbreviated : "点赞").lineLimit(1)
            }
            .font(.caption2)
            .foregroundStyle(isLiked ? OolongTheme.accentText : OolongTheme.secondaryText)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if let author = thread.author {
                    AvatarView(url: author.portraitURL, name: author.displayName, size: 36, ring: true)
                    Text(author.displayName)
                        .font(.system(size: 14, weight: .medium))
                        .lineLimit(1)
                }
                (Text(thread.createdDate.relativeDescription)
                    + (newReplies.flatMap { $0 > 0 ? Text(" · 新增 \($0.abbreviated) 条").foregroundColor(OolongTheme.accentText).fontWeight(.medium) : nil } ?? Text("")))
                    .font(.system(size: 12))
                    .foregroundStyle(OolongTheme.secondaryText)
                Spacer()
            }

            // The 精 mark is an emphasis prefix inside the title, not a badge. The
            // font and line limit wrap the whole concatenation, or the prefix
            // would keep the default body size while the title is 16 bold.
            (
                // foregroundColor, not foregroundStyle: the prefix is a Text inside a
            // ternary that must stay a Text for the + concatenation, and the
            // Text-returning foregroundStyle is iOS 17+. foregroundColor returns
            // Text and works on iOS 16.
            (thread.isGood ? Text("精 ").foregroundColor(OolongTheme.emphasis) : Text(""))
                + Text(thread.title.isEmpty ? "（无标题）" : thread.title)
                    .foregroundColor(newReplies != nil ? OolongTheme.secondaryText : Color.primary)
            )
            .font(.system(size: 16, weight: .bold))
            .lineLimit(2)

            if thread.hasPreview {
                EmoticonText(contents: thread.abstracts, font: .system(size: 15), selectable: false)
                    .foregroundStyle(newReplies != nil ? OolongTheme.secondaryText : Color.primary)
                    .lineLimit(3)
            }

            // A video thread shows its cover inline, with a play mark and the
            // duration; tapping it opens the thread, where the video plays.
            if let video = thread.video, let thumbURL = video.thumbnailURL {
                Button(action: { onOpenThread?() }) {
                    ZStack {
                        PhotoImage(url: thumbURL)
                            .aspectRatio(video.aspect, contentMode: .fit)
                            .frame(maxWidth: .infinity, maxHeight: 220)
                            .clipShape(RoundedRectangle(cornerRadius: OolongTheme.smallRadius, style: .continuous))
                        Image(systemName: "play.circle.fill")
                            .font(.system(size: 44))
                            .foregroundStyle(.white)
                            .shadow(radius: 4)
                        if !video.durationText.isEmpty {
                            Text(video.durationText)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 4))
                                .padding(6)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        }
                    }
                }
                .buttonStyle(.plain)
            } else {
                PreviewImageGrid(images: thread.previewImages, onOpen: onOpenImage)
            }

            // Real buttons, not labels: the like button likes the thread from the
            // list, the comment button opens it. Both are padded to a tappable
            // height with room above, so a tap aimed here cannot land on the
            // picture grid right above it and open the viewer instead.
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 6) {
                    actionsContent
                }
                .padding(.top, 2)
            } else {
                HStack(spacing: 18) {
                    actionsContent
                    Spacer()
                }
                .padding(.top, 2)
            }
        }
        .padding(.vertical, OolongTheme.rowPadding)
        // The long-press menu, the way upstream's thread menu does it: the
        // row itself is the List row, so .contextMenu lands on this row, not
        // on a shared menu the way a grid cell's would.
        .contextMenu {
            ThreadRowMenuContent(
                thread: thread,
                onCollect: onCollect,
                onUnstore: onUnstore,
                onCopyLink: onCopyLink,
                onDislikeOption: onDislikeOption,
                onDislikeFallback: onDislikeFallback,
                onBlockForum: onBlockForum,
                onAskKeywords: { showKeywordSheet = true }
            )
        }
        .sheet(isPresented: $showKeywordSheet) {
            KeywordBlockSheet(initialText: thread.title, onAdded: onKeywordAdded)
        }
    }
}
