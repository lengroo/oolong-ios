import SwiftUI

/// 发现: the recommended feed (c/f/excellent/personalized), the threads of the users one follows
/// (c/f/concern/userlike), and the hot page (c/f/forum/hotThreadList) as rankings, the way
/// upstream draws it: hot topics, then ranked threads. The topics tab is gone — its list
/// lives inside 热门 now.
struct ExploreView: View {
    enum Tab: String, CaseIterable {
        case following = "关注"
        case recommend = "推荐"
        case hot = "热门"
    }

    /// How the hot thread ranking sorts: most views or most likes.
    enum HotRankSort: String, CaseIterable {
        case views = "浏览最多"
        case likes = "点赞最多"
    }

    /// What the hot forum ranking goes by, with the measure code the server asks for.
    enum ForumMeasure: String, CaseIterable {
        case followed = "关注最多"
        case posted = "发帖最多"
        case answered = "回答最快"
        case read = "阅读最多"

        var code: String {
            switch self {
            case .followed: return "forum_like_num"
            case .posted: return "forum_post_num"
            case .answered: return "forum_thread_qa_avg_time"
            case .read: return "forum_thread_view"
            }
        }
    }

    @EnvironmentObject private var account: AccountModel
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @ObservedObject private var settings = SettingsStore.shared
    @ObservedObject private var blockRules = BlockRuleStore.shared
    @ObservedObject private var router = Router.shared
    @State private var tab: Tab = .recommend
    @State private var path = NavigationPath()
    /// The sub-page swipe's translation, owned by this view — the same split
    /// RootView uses: the live drag offset stays local so a drag only
    /// re-renders this view.
    @State private var dragOffset: CGFloat = 0
    /// The live gesture translation: a @GestureState resets to zero when
    /// the gesture ends OR is cancelled, which is what catches a swipe the
    /// list's scroll stole mid-gesture (onEnded never fires for it).
    @GestureState private var swipeTranslation: CGFloat = 0
    /// One tab's list state: each of 关注/推荐/热门 keeps its own threads,
    /// paging and error, so switching tabs shows the cached list instead of
    /// reloading. The hot tab's threads and topics are its own list, not the
    /// feed's — they never mix.
    private struct TabCache {
        var threads: [ThreadSummary] = []
        var topics: [HotTopic] = []
        var page = 0
        var pageTag = ""
        var lastRequestUnix: Int64 = 0
        var hasMore = true
        /// The first thread of the recommend list before its last refresh: the
        /// "seen here" mark goes in front of it when newer threads pushed it down.
        var seenFrom: Int64? = nil
        var errorMessage: String? = nil
    }
    @State private var caches: [Tab: TabCache] = [:]
    /// The live list state, always the current tab's cache: the rest of the
    /// view reads and writes these names as before, and the cache keeps each
    /// tab's list apart. The setters are nonmutating because the storage is
    /// @State, whose own setter is nonmutating too.
    private var threads: [ThreadSummary] {
        get { caches[tab]?.threads ?? [] }
        nonmutating set { caches[tab, default: TabCache()].threads = newValue }
    }
    private var topics: [HotTopic] {
        get { caches[tab]?.topics ?? [] }
        nonmutating set { caches[tab, default: TabCache()].topics = newValue }
    }
    private var page: Int {
        get { caches[tab]?.page ?? 0 }
        nonmutating set { caches[tab, default: TabCache()].page = newValue }
    }
    private var pageTag: String {
        get { caches[tab]?.pageTag ?? "" }
        nonmutating set { caches[tab, default: TabCache()].pageTag = newValue }
    }
    private var lastRequestUnix: Int64 {
        get { caches[tab]?.lastRequestUnix ?? 0 }
        nonmutating set { caches[tab, default: TabCache()].lastRequestUnix = newValue }
    }
    private var hasMore: Bool {
        get { caches[tab]?.hasMore ?? true }
        nonmutating set { caches[tab, default: TabCache()].hasMore = newValue }
    }
    private var seenFrom: Int64? {
        get { caches[tab]?.seenFrom }
        nonmutating set { caches[tab, default: TabCache()].seenFrom = newValue }
    }
    private var errorMessage: String? {
        get { caches[tab]?.errorMessage }
        nonmutating set { caches[tab, default: TabCache()].errorMessage = newValue }
    }
    @State private var isLoading = false
    /// A reload is holding the tab's list, dimmed, until its first page
    /// comes and takes its place.
    @State private var replacingList = false
    @State private var viewerRequest: ViewerRequest?
    /// A video tapped open from a feed row, with the thread's title for the player.
    @State private var playingVideo: PlayingFeedVideo?
    @State private var toast: String?
    @State private var dislikedThreadIds: Set<Int64> = []
    @ObservedObject private var blockedForums = BlockedForumsStore.shared
    @State private var hotRankSort: HotRankSort = .views
    @State private var hotRankExpanded = false
    /// What the forum ranking goes by, the ranking itself, and whether a fetch
    /// is in flight.
    @State private var forumMeasure: ForumMeasure = .followed
    @State private var forumRanking: ForumRanking?
    @State private var forumRankingLoading = false
    /// The ranked forums followed from this page, so the chip flips at once.
    @State private var rankingFollowedIds: Set<Int64> = []
    /// The like and open actions for this list's rows.
    @StateObject private var rowActions = ThreadRowActions()

    /// The hot threads, ranked the way the picker says. The server returns one
    /// list; the ranking is a client-side sort of it.
    private var rankedHotThreads: [ThreadSummary] {
        switch hotRankSort {
        case .views: return threads.sorted { $0.viewNum > $1.viewNum }
        case .likes: return threads.sorted { $0.agreeNum > $1.agreeNum }
        }
    }

    /// One row of the thread list: a thread, or the "seen here" mark.
    private enum ExploreListRow: Identifiable {
        case mark
        case thread(ThreadSummary)

        var id: String {
            switch self {
            case .mark: return "seen-mark"
            case .thread(let thread): return "thread-\(thread.id)"
            }
        }
    }

    /// A video tapped open from a feed row, with the thread's title for the player.
    private struct PlayingFeedVideo: Identifiable {
        let video: TiebaVideo
        let title: String
        let threadId: Int64

        var id: Int64 { threadId }
    }

    /// The thread list with the "seen here" mark in front of the thread that was
    /// first when the recommend list was last refreshed — only when newer threads
    /// pushed it down. When that thread was filtered out of the new list, there
    /// is no mark, the way upstream does it.
    private var seenMarkedRows: [ExploreListRow] {
        guard tab == .recommend, let seen = seenFrom else { return threads.map(ExploreListRow.thread) }
        var rows: [ExploreListRow] = []
        for (index, thread) in threads.enumerated() {
            if index > 0, thread.id == seen { rows.append(.mark) }
            rows.append(.thread(thread))
        }
        return rows
    }

    /// The line between the threads that arrived since the last refresh and the
    /// ones already seen: a divider, "上次看到这里", and a 刷新 that reloads.
    private var seenMarkRow: some View {
        HStack(spacing: 8) {
            Rectangle()
                .fill(OolongTheme.separator)
                .frame(width: 1)
            Text("上次看到这里")
                .font(.footnote)
                .foregroundStyle(OolongTheme.secondaryText)
            Text("·")
                .foregroundStyle(OolongTheme.secondaryText)
            Button("刷新") { Task { await reload() } }
                .font(.footnote.weight(.medium))
                .foregroundStyle(OolongTheme.accentText)
                .buttonStyle(.plain)
            Spacer()
        }
        .padding(.vertical, 8)
        .listRowInsets(EdgeInsets(top: 8, leading: OolongTheme.padding, bottom: 8, trailing: OolongTheme.padding))
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    HStack {
                        Spacer()
                        CapsuleTabRow(tabs: Tab.allCases, label: { $0.rawValue }, selection: $tab)
                        Spacer()
                    }
                    .listRowInsets(EdgeInsets(top: 8, leading: OolongTheme.padding, bottom: 8, trailing: OolongTheme.padding))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }

                if let errorMessage {
                    ErrorBanner(message: errorMessage) { Task { await reload() } }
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
                }

                // Signed out on the 关注 tab: an inline note with a 登录 button,
                // the way the home screen handles the same state. Tapping the tab
                // used to throw a full login sheet up unasked.
                if tab == .following && !account.isSignedIn {
                    Section {
                        EmptyHint(
                            title: "登录后查看关注的吧",
                            systemImage: "person.crop.circle",
                            detail: "关注的人发的新帖会出现在这里"
                        )
                        Button("登录") { rowActions.showLogin = true }
                            .buttonStyle(.borderedProminent)
                            .tint(OolongTheme.accentDeep)
                            .frame(maxWidth: .infinity)
                    }
                    .listRowInsets(EdgeInsets(top: 4, leading: OolongTheme.padding, bottom: 4, trailing: OolongTheme.padding))
                    .listRowBackground(Color.clear)
                } else if tab == .hot {
                    hotPage
                } else {
                    if threads.isEmpty && isLoading {
                        ForEach(0..<5, id: \.self) { _ in
                            FeedThreadSkeleton(verticalPadding: 8)
                                .listRowInsets(EdgeInsets(top: 8, leading: OolongTheme.padding, bottom: 8, trailing: OolongTheme.padding))
                        }
                    }
                    if threads.isEmpty && !isLoading && errorMessage == nil && page > 0 {
                        EmptyHint(title: "这里还没有内容", systemImage: "tray", detail: "下拉刷新试试")
                    }
                    ForEach(seenMarkedRows) { row in
                        switch row {
                        case .mark:
                            seenMarkRow
                        case .thread(let thread):
                            threadRow(thread)
                        }
                    }
                    if !threads.isEmpty {
                        LoadMoreFooter(
                            isLoading: isLoading,
                            errorMessage: isLoading ? nil : errorMessage,
                            retry: { Task { await loadMore() } }
                        )
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(OolongTheme.background)
            .opacity(replacingList && isLoading && !threads.isEmpty ? 0.55 : 1)
            .animation(OolongMotion.settle, value: isLoading)
            .offset(x: dragOffset)
            .refreshable {
                await reload(showRefreshToast: true)
            }
            // The first open always loads: the refresh setting only decides whether
            // coming back to this tab reloads it, never whether it loads at all.
            // Before this, turning "打开时刷新信息流" off left the recommend page
            // blank until another tab was opened and switched back from.
            .task { if threads.isEmpty && topics.isEmpty { await reload() } }
            // The floating bar only shows on a tab page: report how deep
            // this tab's stack is, so RootView can slide the bar away.
            .onChange(of: path) { _ in router.tabDepths[1] = path.count }
            .onAppear { router.tabDepths[1] = path.count }
            .onChange(of: tab) { _ in Task { await loadTabIfNeeded() } }
            // Signing in while sitting on the 关注 tab loads it: the load is
            // skipped while signed out, so nothing would appear otherwise.
            .onChange(of: account.isSignedIn) { signedIn in
                if signedIn && tab == .following { Task { await reload() } }
            }
            .onChange(of: router.selectedTab) { value in
                if value == 1 {
                    Task { await loadTabIfNeeded() }
                }
            }
            .onChange(of: router.reselectCount) { _ in
                if router.reselectedTab == 1 {
                    Task { await reload() }
                }
            }
            // A tab switch that lands while another tab's load is still in
            // flight cannot reload yet (reload bails while isLoading), and
            // nothing would retry it — the new tab would sit empty. When a
            // load finishes and the current tab still has nothing, load it.
            // The guards stop this from looping: a completed load either
            // filled the tab, ended the list (hasMore false), or failed
            // (errorMessage set); the signed-out 关注 tab never loads.
            .onChange(of: isLoading) { loading in
                if !loading, threads.isEmpty, topics.isEmpty, errorMessage == nil, hasMore,
                   !(tab == .following && !account.isSignedIn) {
                    Task { await reload() }
                }
            }
            .sheet(isPresented: $rowActions.showLogin) { WebLoginView().environmentObject(account) }
            .navigationDestination(isPresented: rowActions.isThreadPresented) {
                if let thread = rowActions.selectedThread {
                    ThreadDetailView(thread: thread, forumName: thread.forumName)
                }
            }
            .animation(OolongMotion.page, value: rowActions.selectedThread != nil)
            .fullScreenCover(item: $viewerRequest) { request in
                PhotoViewer(images: request.images, startIndex: request.startIndex, threadId: request.threadId, forumId: request.forumId, loadReplies: request.loadReplies, loadSubReplies: request.loadSubReplies)
            }
            .fullScreenCover(item: $playingVideo) { item in
                VideoViewer(video: item.video, title: item.title)
            }
        }
        // Pages slide on upstream's page spring (Motion.page: damping 1, 0.35s),
        // not the system's ease — the push and the pop both follow it.
        .animation(OolongMotion.page, value: path)
        .appFontSize()
        // The sub-page swipe lives on the stack, not on the list, for the
        // same reason RootView's swipe lives on the pager: a gesture on the
        // list is starved by the scroll view, which delays touches to its
        // content until it decides the touch is not a vertical scroll.
        .simultaneousGesture(subpageSwipe)
        .onChange(of: swipeTranslation) { value in
            // The gesture state reset to zero: the swipe ended or was
            // cancelled. If onEnded already settled it, the offset is
            // already zero and there is nothing to do. If the offset is
            // still non-zero, onEnded never ran — spring the content back
            // instead of leaving it stranded mid-offset.
            guard value == 0, dragOffset != 0 else { return }
            snapBack()
        }
    }

    /// Loads the current tab when it has nothing to show yet, or always
    /// when the auto-refresh setting is on. Switching tabs never throws
    /// away another tab's list: each tab keeps its own cache, so a tab with
    /// data just shows it.
    private func loadTabIfNeeded() async {
        if settings.feedAutoRefresh { await reload(); return }
        if threads.isEmpty && topics.isEmpty { await reload() }
    }

    /// Whether this tab is on its root page: only then does a swipe switch
    /// sub-pages. A pushed page owns the swipe — it must pop back, not
    /// switch pages — so this gate belongs on both ends of the gesture,
    /// the same rule RootView uses for its tab swipe.
    private var isAtTabRoot: Bool { path.isEmpty && router.openPushes.isEmpty }

    /// One page wide: the swipe never moves a sub-page past its neighbour.
    private var pageWidth: CGFloat { UIScreen.main.bounds.width }

    /// Spring the content back to the current sub-page: the swipe did not commit.
    private func snapBack() {
        withAnimation(.spring(response: 0.3, dampingFraction: 1.0)) {
            dragOffset = 0
        }
    }

    /// Swipes between the three sub-pages, the way RootView's swipe moves
    /// between main tabs: same minimum distance, direction latch,
    /// predicted-end commit and springs. Only on the tab's root page. At
    /// the first or last sub-page the swipe carries on to the next main
    /// tab instead of stopping. When the "滑动切换标签页" setting is on,
    /// this gesture stands down and the pager owns the swipe again.
    private var subpageSwipe: some Gesture {
        DragGesture(minimumDistance: 10)
            .updating($swipeTranslation) { value, state, _ in
                state = value.translation.width
            }
            .onChanged { value in
                guard !settings.swipeSwitchesTab, isAtTabRoot else { return }
                let dx = value.translation.width
                let dy = value.translation.height
                // The swipe locks to horizontal once it starts: before it
                // starts, the drag must be more horizontal than vertical,
                // or the list keeps the touch for its scroll; after it
                // starts, the content keeps following the finger even if
                // the finger drifts diagonally.
                let dragging = dragOffset != 0
                guard dragging || abs(dx) > abs(dy) else { return }
                let tabs = Tab.allCases
                guard let current = tabs.firstIndex(of: tab) else { return }
                let targetIndex = dx < 0 ? current + 1 : current - 1
                guard targetIndex >= 0, targetIndex < tabs.count else {
                    // Past the first or last sub-page: resist a little and
                    // spring back, instead of moving nowhere at all.
                    dragOffset = dx * 0.2
                    return
                }
                dragOffset = max(-pageWidth, min(pageWidth, dx))
            }
            .onEnded { value in
                guard !settings.swipeSwitchesTab, isAtTabRoot else {
                    snapBack()
                    return
                }
                // A fling commits on its predicted end, not just on how far
                // the finger travelled: a quick flick over a short distance
                // still moves to the next sub-page, the way upstream's pager does.
                let predictedDx = value.predictedEndTranslation.width
                let predictedDy = value.predictedEndTranslation.height
                guard abs(predictedDx) > 60, abs(predictedDx) > abs(predictedDy) else {
                    // Not far enough, or not horizontal: snap back.
                    snapBack()
                    return
                }
                let tabs = Tab.allCases
                guard let current = tabs.firstIndex(of: tab) else {
                    snapBack()
                    return
                }
                let targetIndex = predictedDx < 0 ? current + 1 : current - 1
                if targetIndex < 0 {
                    // Past 关注: carry on to 首页.
                    withAnimation(.interactiveSpring(response: 0.35, dampingFraction: 0.9, blendDuration: 0)) {
                        router.selectedTab = 0
                        dragOffset = 0
                    }
                    return
                }
                if targetIndex >= tabs.count {
                    // Past 热门: carry on to 消息.
                    withAnimation(.interactiveSpring(response: 0.35, dampingFraction: 0.9, blendDuration: 0)) {
                        router.selectedTab = 2
                        dragOffset = 0
                    }
                    return
                }
                // Commit: flip the sub-page and reset the offset in the same
                // transaction, so the spring carries the content from where
                // the finger left it to its settled place.
                withAnimation(.interactiveSpring(response: 0.35, dampingFraction: 0.9, blendDuration: 0)) {
                    tab = tabs[targetIndex]
                    dragOffset = 0
                }
            }
    }

    /// Drops a thread from every tab's cache, not just the one showing it:
    /// a dislike on 推荐 must not leave the same thread sitting in 关注's
    /// cached list.
    private func removeThreadFromAllTabs(_ id: Int64) {
        // The keys are snapshotted first: updating a dictionary's values
        // while iterating its live keys traps.
        for key in Array(caches.keys) {
            caches[key, default: TabCache()].threads.removeAll { $0.id == id }
        }
    }

    /// Drops a whole forum's threads from every tab's cache, with the same
    /// match a single tab used to use: by forum id, or by forum name when
    /// the id is unknown.
    private func removeForumFromAllTabs(id: Int64, name: String) {
        // The keys are snapshotted first: updating a dictionary's values
        // while iterating its live keys traps.
        for key in Array(caches.keys) {
            caches[key, default: TabCache()].threads.removeAll {
                (id != 0 && $0.forumId == id)
                    || (!$0.forumName.isEmpty && $0.forumName == name)
            }
        }
    }

    // MARK: - 热门 rankings

    /// The hot page is rankings, not a post stream: hot topics with rank numbers,
    /// then the hot threads ranked by views or likes, then the ranked forums.
    @ViewBuilder
    private var hotPage: some View {
        if threads.isEmpty && topics.isEmpty && isLoading {
            Section {
                ForEach(0..<5, id: \.self) { _ in HotRankSkeletonRow() }
            } header: {
                Text("热议话题")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(OolongTheme.inset, in: Capsule())
            }
            Section {
                ForEach(0..<5, id: \.self) { _ in HotRankSkeletonRow() }
            } header: {
                Text("帖子榜")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(OolongTheme.inset, in: Capsule())
            }
        }
        if threads.isEmpty && topics.isEmpty && !isLoading && errorMessage == nil {
            EmptyHint(title: "这里还没有内容", systemImage: "tray", detail: "下拉刷新试试")
        }
        if !topics.isEmpty {
            Section {
                ForEach(Array(topics.prefix(10).enumerated()), id: \.element.id) { index, topic in
                    NavigationLink {
                        TopicDetailView(topic: topic)
                    } label: {
                        HStack(spacing: 12) {
                            Text("\(index + 1)")
                                .font(.headline.weight(.bold))
                                .frame(width: 24, alignment: .leading)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(topic.name)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                Text("\(topic.discussCount.abbreviated) 讨论")
                                    .font(.caption2)
                                    .foregroundStyle(OolongTheme.secondaryText)
                            }
                            Spacer()
                        }
                        .padding(.vertical, 4)
                    }
                }
            } header: {
                Text("热议话题")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(OolongTheme.inset, in: Capsule())
            }
        }
        if !threads.isEmpty {
            Section {
                Picker("帖子排行", selection: $hotRankSort) {
                    ForEach(HotRankSort.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowInsets(EdgeInsets(top: 8, leading: OolongTheme.padding, bottom: 8, trailing: OolongTheme.padding))
                ForEach(Array((hotRankExpanded ? rankedHotThreads : Array(rankedHotThreads.prefix(10))).enumerated()), id: \.element.id) { index, thread in
                    NavigationLink {
                        ThreadDetailView(thread: thread, forumName: thread.forumName)
                    } label: {
                        HStack(spacing: 12) {
                            Text("\(index + 1)")
                                .font(.headline.weight(.bold))
                                .frame(width: 24, alignment: .leading)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(thread.title.isEmpty ? "（无标题）" : thread.title)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                Text(hotRankSort == .views ? "\(thread.viewNum.abbreviated) 浏览" : "\(thread.agreeNum.abbreviated) 点赞")
                                    .font(.caption2)
                                    .foregroundStyle(OolongTheme.secondaryText)
                            }
                            Spacer()
                        }
                        .padding(.vertical, 4)
                    }
                }
                if rankedHotThreads.count > 10 {
                    Button {
                        hotRankExpanded.toggle()
                    } label: {
                        Text(hotRankExpanded ? "收起" : "展开其余 \(rankedHotThreads.count - 10) 条")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(OolongTheme.accentText)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Text("帖子榜")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(OolongTheme.inset, in: Capsule())
            }
        }
        // The forum ranking, from a separate endpoint the hot thread list does not
        // carry: four measures to switch between, the rule in a sentence, and the
        // top five forums. A failed fetch hides the section, it never fails the page.
        if let ranking = forumRanking, !ranking.forums.isEmpty {
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(ForumMeasure.allCases, id: \.self) { measure in
                            Button { Task { await selectForumMeasure(measure) } } label: {
                                Text(measure.rawValue)
                                    .font(.footnote.weight(.medium))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(measure == forumMeasure ? OolongTheme.accent : OolongTheme.inset, in: Capsule())
                                    .foregroundStyle(measure == forumMeasure ? Color.white : Color.primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .listRowInsets(EdgeInsets(top: 8, leading: OolongTheme.padding, bottom: 4, trailing: OolongTheme.padding))
                .listRowSeparator(.hidden)
                if !ranking.rule.isEmpty {
                    Text(ranking.rule)
                        .font(.caption)
                        .foregroundStyle(OolongTheme.secondaryText)
                        .listRowInsets(EdgeInsets(top: 0, leading: OolongTheme.padding, bottom: 4, trailing: OolongTheme.padding))
                        .listRowSeparator(.hidden)
                }
                ForEach(Array(ranking.forums.prefix(5).enumerated()), id: \.element.id) { index, forum in
                    forumRankRow(forum, rank: index + 1)
                }
            } header: {
                Text("吧榜")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(OolongTheme.inset, in: Capsule())
            }
        } else if forumRankingLoading {
            Section {
                ForEach(0..<5, id: \.self) { _ in ForumRankSkeletonRow() }
            } header: {
                Text("吧榜")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(OolongTheme.inset, in: Capsule())
            }
        }
    }

    /// One thread row, kept out of `body` so the list stays cheap for the compiler to
    /// type-check: the row (link + like/comment actions + dislike menu) is the biggest
    /// single expression in this view, and the compiler gives up on the whole body
    /// when it has to solve it inline with everything else.
    private func threadRow(_ thread: ThreadSummary) -> some View {
        NavigationLink {
            ThreadDetailView(thread: thread, forumName: thread.forumName)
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
                ExploreRow(
                thread: thread,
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
                onOpenVideo: { video in
                    playingVideo = PlayingFeedVideo(video: video, title: thread.title, threadId: thread.id)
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
                onShare: {
                    UIPasteboard.general.string = "https://tieba.baidu.com/p/\(thread.id)"
                    showToast("链接已复制")
                },
                onCollect: {
                    Task { await collect(thread) }
                },
                onDislike: { Task { await dislike(thread, reasonId: 1, extra: "") } },
                onDislikeOption: { option in
                    Task { await dislike(thread, reasonId: option.id, extra: option.extra) }
                },
                onBlockForum: { Task { await dislike(thread, reasonId: 7, extra: "fid") } },
                showDislike: tab == .recommend,
                onKeywordAdded: { keyword in showToast("已屏蔽关键词：\(keyword)") }
            )
            }
        }
        .task {
            if thread.id == threads.last?.id { await loadMore() }
        }
        .listRowInsets(EdgeInsets(top: 8, leading: OolongTheme.padding, bottom: 8, trailing: OolongTheme.padding))
    }

    private func reload(showRefreshToast: Bool = false) async {
        guard !isLoading else { return }
        // The mark remembers where the list ended: the first thread now, so the
        // refreshed list can show where the new threads stop and the old ones start.
        if tab == .recommend { seenFrom = threads.first?.id }
        page = 0
        hasMore = true
        pageTag = ""
        hotRankExpanded = false
        replacingList = true
        await loadMore()
        replacingList = false
        if showRefreshToast {
            let count = threads.count + topics.count
            if count > 0 { showToast("更新了 \(count) 条") }
        }
    }

    private func loadMore() async {
        guard !isLoading else { return }
        // The thread tabs stop when the server says so; the hot page is one list.
        guard tab != .hot || threads.isEmpty || replacingList else { return }
        guard hasMore else { return }
        // The tab this load is for: if the user swiped away while it was in
        // flight, its results belong to the old tab, not the one showing now
        // — drop them instead of appending another tab's threads here. The
        // isLoading safety net then loads the tab that is actually showing.
        let loadTab = tab
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            switch tab {
            case .recommend:
                let result = try await ProtobufAPI.shared.personalized(refresh: page == 0, page: page + 1)
                guard loadTab == tab else { return }
                let held = replacingList && page == 0 ? [] : threads
                let fresh = result.threads.filter { thread in
                    !held.contains { $0.id == thread.id }
                        && !dislikedThreadIds.contains(thread.id)
                        && !blockedForums.isBlocked(thread)
                        && !blockRules.shouldRemove(thread)
                        && !blockRules.shouldHide(thread)
                }
                if replacingList && page == 0 {
                    threads = fresh
                    topics = []
                } else {
                    threads.append(contentsOf: fresh)
                }
                // The recommend feed has no end: PersonalizedResponseData carries no
                // page field at all (proto: only thread_list 2 and thread_personalized 7),
                // so result.page is always PageInfo.first with hasMore false — trusting it
                // stopped the feed after page 1. Upstream never reads a hasMore here either:
                // its pager always asks for page + 1 and stops only when a page adds no new
                // threads. Same rule here.
                hasMore = !fresh.isEmpty
                page += 1
            case .following:
                guard account.isSignedIn else { return }
                let result = try await ProtobufAPI.shared.userLike(pageTag: pageTag, lastRequestUnix: lastRequestUnix)
                guard loadTab == tab else { return }
                let held = replacingList && page == 0 ? [] : threads
                let fresh = result.threads.filter { thread in
                    !held.contains { $0.id == thread.id }
                        && !blockedForums.isBlocked(thread)
                        && !blockRules.shouldRemove(thread)
                        && !blockRules.shouldHide(thread)
                }
                if replacingList && page == 0 {
                    threads = fresh
                    topics = []
                } else {
                    threads.append(contentsOf: fresh)
                }
                hasMore = result.hasMore && !fresh.isEmpty
                pageTag = result.pageTag
                lastRequestUnix = Int64(Date().timeIntervalSince1970)
                page += 1
            case .hot:
                let result = try await ProtobufAPI.shared.hotThreads(tabCode: "all")
                guard loadTab == tab else { return }
                threads = result.threads.filter { thread in
                    !dislikedThreadIds.contains(thread.id)
                        && !blockedForums.isBlocked(thread)
                        && !blockRules.shouldRemove(thread)
                        && !blockRules.shouldHide(thread)
                }
                topics = result.topics
                hasMore = false
                page += 1
                await loadForumRanking()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Fetches the forum ranking for the measure picked. The ranking is a bonus
    /// section: a failed fetch leaves the old list (or hides the section) instead
    /// of failing the page.
    private func loadForumRanking() async {
        guard !forumRankingLoading else { return }
        forumRankingLoading = true
        defer { forumRankingLoading = false }
        if let ranking = try? await FormAPI.shared.forumRanking(tabCode: forumMeasure.code) {
            forumRanking = ranking
        }
    }

    /// Switches the forum ranking's measure and fetches it.
    private func selectForumMeasure(_ measure: ForumMeasure) async {
        guard measure != forumMeasure else { return }
        forumMeasure = measure
        await loadForumRanking()
    }

    /// One ranked forum: its place, a 40pt round-corner avatar, the name, why it
    /// is on the ranking and how many members it has, and a follow chip.
    /// Tapping the row opens the forum.
    private func forumRankRow(_ forum: RankedForum, rank: Int) -> some View {
        NavigationLink {
            ForumThreadListView(forumName: forum.name)
        } label: {
            HStack(spacing: 12) {
                Text("\(rank)")
                    .font(.headline.weight(.bold))
                    .frame(width: 24, alignment: .leading)
                AvatarView(url: URL(string: forum.avatar), name: forum.name, size: 40, roundedRect: true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(forum.name.bidiIsolated)吧")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text([forum.score, "\(forum.members.abbreviated)成员"].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption2)
                        .foregroundStyle(OolongTheme.secondaryText)
                        .lineLimit(1)
                }
                Spacer()
                if forum.liked || rankingFollowedIds.contains(forum.id) {
                    Text("已关注")
                        .font(.footnote)
                        .foregroundStyle(OolongTheme.secondaryText)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(OolongTheme.inset, in: Capsule())
                } else {
                    Button("关注") { Task { await followRankedForum(forum) } }
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(OolongTheme.accentText)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(OolongTheme.accent.opacity(0.12), in: Capsule())
                        .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 4)
        }
    }

    /// Follows a ranked forum. The chip flips at once; a failed follow reports
    /// instead of pretending it worked.
    private func followRankedForum(_ forum: RankedForum) async {
        guard account.isSignedIn else { rowActions.showLogin = true; return }
        do {
            try await FormAPI.shared.likeForum(forumId: forum.id, forumName: forum.name, hasHead: true)
            rankingFollowedIds.insert(forum.id)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Collects the thread from the card menu. Liking and collecting both need the
    /// thread's first floor, which the feed does not always send; without it the
    /// thread opens, where the first floor is known.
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
    /// for 不感兴趣, the whole forum for 屏蔽这个吧.
    private func dislike(_ thread: ThreadSummary, reasonId: Int, extra: String) async {
        guard account.isSignedIn else { rowActions.showLogin = true; return }
        // The local block goes in first, before the server call: when the server
        // refuses the dislike (a promo thread can carry forum id 0, which it will
        // not record), the thread must still vanish here instead of staying put.
        // A server failure afterwards only means the server-side record did not
        // land; the local block stands.
        if reasonId == 7 {
            blockedForums.block(id: thread.forumId, name: thread.forumName)
            removeForumFromAllTabs(id: thread.forumId, name: thread.forumName)
            showToast("已屏蔽这个吧")
        } else {
            dislikedThreadIds.insert(thread.id)
            removeThreadFromAllTabs(thread.id)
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
    /// next one or a navigation, so it can always be re-read.
    private func showToast(_ text: String) {
        toast = text
        guard !voiceOverEnabled else { return }
        Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if toast == text { toast = nil }
        }
    }
}

/// A row of the explore feeds, the way upstream draws a feed card: the author up top
/// with the time and a ⋮ menu, then the title and preview, then the pictures, then an
/// action row that starts with the forum chip and runs 分享 / 回复 / 点赞.
struct ExploreRow: View {
    let thread: ThreadSummary
    var onOpenImage: ((Int) -> Void)? = nil
    /// Called with the thread's video when its cover is tapped.
    var onOpenVideo: ((TiebaVideo) -> Void)? = nil
    /// Whether the thread shows as liked: the server's hasAgree, flipped by a tap
    /// on this row's like button since the list last loaded.
    var isLiked: Bool = false
    var onAgree: (() -> Void)?
    var onOpenThread: (() -> Void)?
    var onShare: (() -> Void)?
    var onCollect: (() -> Void)?
    var onDislike: (() -> Void)?
    var onDislikeOption: ((DislikeOption) -> Void)?
    var onBlockForum: (() -> Void)?
    var showDislike: Bool = false
    /// Called with the keyword the user added from the row menu's 关键词… sheet.
    var onKeywordAdded: ((String) -> Void)? = nil

    // Observes the theme: the accent tokens read SettingsStore, and a row
    // that does not observe it keeps the old accent after a theme switch
    // until something else re-renders it.
    @ObservedObject private var settings = SettingsStore.shared
    @ObservedObject private var readThreads = ReadThreadsStore.shared

    /// Whether the keyword sheet from the row menu is open.
    @State private var showKeywordSheet = false

    /// How many replies came since the thread was read; nil unread.
    private var newReplies: Int? {
        readThreads.mark(threadId: thread.id, replyCount: thread.replyNum)
    }

    /// The like count as shown: the server's number, moved by one when this row's
    /// like button flipped the state away from what the server said.
    private var shownAgreeNum: Int {
        thread.agreeNum + (isLiked && !thread.hasAgree ? 1 : 0) - (!isLiked && thread.hasAgree ? 1 : 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if let author = thread.author {
                    AvatarView(url: author.portraitURL, name: author.displayName, size: 36, ring: true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(author.displayName)
                            .font(.system(size: 14, weight: .medium))
                            .lineLimit(1)
                        // The time under the name: the last reply when the feed says the
                        // thread was replied to after it was posted, else the post time.
                        (Text(thread.displayTimeText)
                            + (newReplies.flatMap { $0 > 0 ? Text(" · 新增 \($0.abbreviated) 条").foregroundColor(OolongTheme.accentText).fontWeight(.medium) : nil } ?? Text("")))
                            .font(.system(size: 12))
                            .foregroundStyle(OolongTheme.secondaryText)
                    }
                } else {
                    (Text(thread.displayTimeText)
                        + (newReplies.flatMap { $0 > 0 ? Text(" · 新增 \($0.abbreviated) 条").foregroundColor(OolongTheme.accentText).fontWeight(.medium) : nil } ?? Text("")))
                        .font(.system(size: 12))
                        .foregroundStyle(OolongTheme.secondaryText)
                }
                Spacer()
                Menu {
                    // The same menu the long-press shows, so the two never drift
                    // apart. This also fixes a gap in the old menu: a report
                    // option used to be sent to the server as a dislike instead
                    // of opening its page.
                    ThreadRowMenuContent(
                        thread: thread,
                        showDislike: showDislike,
                        onCollect: onCollect,
                        onCopyLink: onShare,
                        onDislikeOption: onDislikeOption,
                        onDislikeFallback: onDislike,
                        onBlockForum: onBlockForum,
                        onAskKeywords: { showKeywordSheet = true }
                    )
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(OolongTheme.secondaryText)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("更多操作")
            }

            Text(thread.title.isEmpty ? "（无标题）" : thread.title)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(newReplies != nil ? OolongTheme.secondaryText : Color.primary)
                .lineLimit(2)
            if thread.hasPreview {
                EmoticonText(contents: thread.abstracts, font: .system(size: 15), selectable: false)
                    .foregroundStyle(newReplies != nil ? OolongTheme.secondaryText : Color.primary)
                    .lineLimit(3)
            }
            // A video thread shows its cover instead of the pictures, the way
            // upstream's feed card does; the cover opens the player.
            if let video = thread.video, video.playURL != nil {
                VideoCard(video: video) {
                    onOpenVideo?(video)
                }
            } else {
                PreviewImageGrid(images: thread.previewImages, onOpen: onOpenImage)
            }

            // The action row, in upstream's order: the forum chip on the left, then
            // 分享 / 回复 / 点赞. A zero count shows the word, not a zero.
            // A Label stacks its icon above its title when it is squeezed, which
            // is how the counts ended up one digit per line; an explicit row
            // truncates instead, and the buttons take their full width first.
            HStack(spacing: 18) {
                if !thread.forumName.isEmpty {
                    // The forum chip: a 20pt round-corner avatar when the feed sent one
                    // (4pt of padding then), else text only (10pt). 13pt medium, on the
                    // inset surface, at least 28pt tall.
                    HStack(spacing: 4) {
                        if let avatarURL = URL(string: thread.forumAvatar) {
                            AvatarView(url: avatarURL, name: thread.forumName, size: 20, roundedRect: true)
                        }
                        Text("\(thread.forumName.bidiIsolated)吧")
                            .font(.system(size: 13, weight: .medium))
                            .lineLimit(1)
                    }
                    .padding(.leading, thread.forumAvatar.isEmpty ? 10 : 4)
                    .padding(.trailing, 10)
                    .padding(.vertical, 4)
                    .frame(minHeight: 28)
                    .background(OolongTheme.inset, in: Capsule())
                    .foregroundStyle(Color.primary)
                }
                Spacer()
                ShareLink(item: URL(string: "https://tieba.baidu.com/p/\(thread.id)")!) {
                    HStack(spacing: 4) {
                        Image(systemName: "square.and.arrow.up")
                        Text("分享").lineLimit(1)
                    }
                    .font(.caption2)
                    .foregroundStyle(OolongTheme.secondaryText)
                }
                .buttonStyle(.plain)
                .layoutPriority(1)
                Button(action: { onOpenThread?() }) {
                    HStack(spacing: 4) {
                        Image(systemName: "bubble.right")
                        Text(thread.replyNum > 0 ? thread.replyNum.abbreviated : "回复").lineLimit(1)
                    }
                    .font(.caption2)
                    .foregroundStyle(OolongTheme.secondaryText)
                }
                .buttonStyle(.plain)
                .layoutPriority(1)
                Button(action: { onAgree?() }) {
                    HStack(spacing: 4) {
                        Image(systemName: isLiked ? "heart.fill" : "heart")
                        Text(shownAgreeNum > 0 ? shownAgreeNum.abbreviated : "点赞").lineLimit(1)
                    }
                    .font(.caption2)
                    .foregroundStyle(isLiked ? OolongTheme.accentText : OolongTheme.secondaryText)
                }
                .buttonStyle(.plain)
                .layoutPriority(1)
            }
            .padding(.top, 2)
        }
        .padding(.vertical, 8)
        // The long-press menu, the same items as the ⋮ button: the row
        // itself is the List row, so .contextMenu lands on this row.
        .contextMenu {
            ThreadRowMenuContent(
                thread: thread,
                showDislike: showDislike,
                onCollect: onCollect,
                onCopyLink: onShare,
                onDislikeOption: onDislikeOption,
                onDislikeFallback: onDislike,
                onBlockForum: onBlockForum,
                onAskKeywords: { showKeywordSheet = true }
            )
        }
        .sheet(isPresented: $showKeywordSheet) {
            KeywordBlockSheet(initialText: thread.title, onAdded: onKeywordAdded)
        }
    }
}
