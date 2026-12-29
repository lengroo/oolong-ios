import SwiftUI

/// 回复 / @提到 / 赞, from c/u/feed/replyme, atme and agreeme. The tab row is a
/// capsule, the date sits under the name, and every row opens its thread.
struct MessageView: View {
    enum Mode: String, CaseIterable {
        case privateChat = "私信"
        case replyMe = "回复"
        case atMe = "提到"
        case agreeMe = "赞"
    }

    var mode: Mode = .replyMe

    @State private var selected: Mode = .replyMe
    /// The sub-page swipe's translation, owned by this view — the same split
    /// RootView uses: the live drag offset stays local so a drag only
    /// re-renders this view.
    @State private var dragOffset: CGFloat = 0
    /// The live gesture translation: a @GestureState resets to zero when
    /// the gesture ends OR is cancelled, which is what catches a swipe the
    /// list's scroll stole mid-gesture (onEnded never fires for it).
    @GestureState private var swipeTranslation: CGFloat = 0
    /// One mode's list state: 回复 and 提到 keep their own feeds and paging,
    /// 赞 keeps its own agrees, so switching modes shows the cached list
    /// instead of reloading.
    private struct ModeCache {
        var feeds: [FeedResult.Item] = []
        var agrees: [AgreeMeItem] = []
        var page = 0
        var hasMore = true
        var errorMessage: String? = nil
    }
    @State private var caches: [Mode: ModeCache] = [:]
    /// The live list state, always the current mode's cache: the rest of the
    /// view reads and writes these names as before, and the cache keeps each
    /// mode's list apart. The setters are nonmutating because the storage is
    /// @State, whose own setter is nonmutating too.
    private var feeds: [FeedResult.Item] {
        get { caches[selected]?.feeds ?? [] }
        nonmutating set { caches[selected, default: ModeCache()].feeds = newValue }
    }
    private var agrees: [AgreeMeItem] {
        get { caches[selected]?.agrees ?? [] }
        nonmutating set { caches[selected, default: ModeCache()].agrees = newValue }
    }
    private var page: Int {
        get { caches[selected]?.page ?? 0 }
        nonmutating set { caches[selected, default: ModeCache()].page = newValue }
    }
    private var hasMore: Bool {
        get { caches[selected]?.hasMore ?? true }
        nonmutating set { caches[selected, default: ModeCache()].hasMore = newValue }
    }
    private var errorMessage: String? {
        get { caches[selected]?.errorMessage }
        nonmutating set { caches[selected, default: ModeCache()].errorMessage = newValue }
    }
    @State private var isLoading = false
    @State private var selectedThread: ThreadSummary?
    @State private var path = NavigationPath()

    // Observes the theme: the accent tokens read SettingsStore, and this tab
    // is the one that did not observe it, so it kept the old accent after a
    // theme switch until something else re-rendered it.
    @ObservedObject private var settings = SettingsStore.shared
    @ObservedObject private var router = Router.shared
    @EnvironmentObject private var account: AccountModel
    @State private var showLogin = false

    init(mode: Mode = .replyMe) {
        self.mode = mode
    }

    /// The likes, grouped by thread and day the way upstream aggregates them: one
    /// row per thread per day, with the people who liked it that day.
    private var groupedAgrees: [[AgreeMeItem]] {
        var groups: [[AgreeMeItem]] = []
        var indexByKey: [String: Int] = [:]
        let calendar = Calendar.current
        for item in agrees {
            let day = calendar.startOfDay(for: item.createdDate)
            let key = "\(item.thread?.id ?? 0)-\(day.timeIntervalSince1970)"
            if let index = indexByKey[key] {
                groups[index].append(item)
            } else {
                indexByKey[key] = groups.count
                groups.append([item])
            }
        }
        return groups
    }

    var body: some View {
        NavigationStack(path: $path) {
            // All of it is about an account: signed out, the tab offers
            // signing in rather than entries that lead nowhere.
            if !account.isSignedIn {
                EmptyHint(
                    title: "还没有登录",
                    systemImage: "person.crop.circle",
                    detail: "登录后查看私信、回复和提到你的帖子",
                    actionTitle: "登录",
                    action: { showLogin = true }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(OolongTheme.background)
                .sheet(isPresented: $showLogin) {
                    WebLoginView().environmentObject(account)
                }
            } else {
            List {
                Section {
                    HStack {
                        Spacer()
                        CapsuleTabRow(tabs: Mode.allCases, label: { $0.rawValue }, selection: $selected)
                        Spacer()
                    }
                    .listRowInsets(EdgeInsets(top: 8, leading: OolongTheme.padding, bottom: 8, trailing: OolongTheme.padding))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }

                if selected != .privateChat, let errorMessage, feeds.isEmpty && agrees.isEmpty {
                    Section {
                        ErrorBanner(message: errorMessage) { Task { await reload() } }
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                    }
                }

                if selected != .privateChat, isLoading && feeds.isEmpty && agrees.isEmpty {
                    ForEach(0..<5, id: \.self) { _ in
                        MessageSkeletonRow(overlapAvatars: selected == .agreeMe, showsContentText: selected != .agreeMe)
                    }
                }

                if selected == .privateChat {
                    PrivateChatList()
                } else if selected == .agreeMe {
                    if agrees.isEmpty && !isLoading {
                        EmptyHint(
                            title: "还没有人赞过你",
                            systemImage: "hand.thumbsup",
                            detail: "发点有意思的帖子试试"
                        )
                        .listRowSeparator(.hidden)
                    }
                    ForEach(Array(groupedAgrees.enumerated()), id: \.offset) { index, group in
                        agreeGroupRow(group)
                            .listRowSeparator(index == groupedAgrees.count - 1 ? .hidden : .visible)
                            .task {
                                if index == groupedAgrees.count - 1 { await loadMore() }
                            }
                    }
                } else {
                    if feeds.isEmpty && !isLoading {
                        EmptyHint(
                            title: selected == .replyMe ? "暂时没有新回复" : "暂时没有提到你的",
                            systemImage: "bubble.left.and.bubble.right",
                            detail: nil
                        )
                        .listRowSeparator(.hidden)
                    }
                    ForEach(Array(feeds.enumerated()), id: \.element.id) { index, item in
                        feedRow(item)
                            .listRowSeparator(index == feeds.count - 1 ? .hidden : .visible)
                            .task {
                                if item.id == feeds.last?.id { await loadMore() }
                            }
                    }
                }

                // The end of the list: a spinner while the next page loads, an
                // error with a retry when a page failed, "没有更多了" when it is
                // done. While more pages are still coming and nothing is loading,
                // the row stays out of the way — the last row's .task loads them.
                if selected != .privateChat, !feeds.isEmpty || !agrees.isEmpty {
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
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(OolongTheme.background)
            .offset(x: dragOffset)
            .onAppear { selected = mode }
            .task { await reload() }
            // The floating bar only shows on a tab page: report how deep
            // this tab's stack is, so RootView can slide the bar away.
            .onChange(of: path) { _ in router.tabDepths[2] = path.count }
            .onAppear { router.tabDepths[2] = path.count }
            .onChange(of: selected) { _ in Task { await loadModeIfNeeded() } }
            // A mode switch that lands while another mode's load is still in
            // flight cannot reload yet (reload bails while isLoading), and
            // nothing would retry it — the new mode would sit empty. When a
            // load finishes and the current mode still has nothing, load it.
            // The guards stop this from looping: a completed load either
            // filled the mode, ended the list (hasMore false), or failed
            // (errorMessage set).
            .onChange(of: isLoading) { loading in
                if !loading, feeds.isEmpty, agrees.isEmpty, errorMessage == nil, hasMore {
                    Task { await reload() }
                }
            }
            .refreshable {
                await reload()
            }
            .navigationDestination(isPresented: Binding(get: { selectedThread != nil }, set: { if !$0 { selectedThread = nil } })) {
                if let thread = selectedThread {
                    ThreadDetailView(thread: thread, forumName: thread.forumName)
                }
            }
            .animation(OolongMotion.page, value: selectedThread != nil)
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
        .simultaneousGesture(modeSwipe)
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

    /// Loads the current mode when it has nothing to show yet, or always
    /// when the auto-refresh setting is on. Switching modes never throws
    /// away another mode's list: each mode keeps its own cache, so a mode
    /// with data just shows it.
    private func loadModeIfNeeded() async {
        guard selected != .privateChat else { return }
        if settings.feedAutoRefresh { await reload(); return }
        if feeds.isEmpty && agrees.isEmpty { await reload() }
    }

    /// Whether this tab is on its root page: only then does a swipe switch
    /// modes. A pushed page owns the swipe — it must pop back, not switch
    /// pages — so this gate belongs on both ends of the gesture, the same
    /// rule RootView uses for its tab swipe.
    private var isAtTabRoot: Bool { path.isEmpty && router.openPushes.isEmpty }

    /// One page wide: the swipe never moves a mode past its neighbour.
    private var pageWidth: CGFloat { UIScreen.main.bounds.width }

    /// Spring the content back to the current mode: the swipe did not commit.
    private func snapBack() {
        withAnimation(.spring(response: 0.3, dampingFraction: 1.0)) {
            dragOffset = 0
        }
    }

    /// Swipes between the three modes, the way RootView's swipe moves
    /// between main tabs: same minimum distance, direction latch,
    /// predicted-end commit and springs. Only on the tab's root page. At
    /// the first or last mode the swipe carries on to the next main tab
    /// instead of stopping. When the "滑动切换标签页" setting is on, this
    /// gesture stands down and the pager owns the swipe again.
    private var modeSwipe: some Gesture {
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
                let modes = Mode.allCases
                guard let current = modes.firstIndex(of: selected) else { return }
                let targetIndex = dx < 0 ? current + 1 : current - 1
                guard targetIndex >= 0, targetIndex < modes.count else {
                    // Past the first or last mode: resist a little and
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
                // still moves to the next mode, the way upstream's pager does.
                let predictedDx = value.predictedEndTranslation.width
                let predictedDy = value.predictedEndTranslation.height
                guard abs(predictedDx) > 60, abs(predictedDx) > abs(predictedDy) else {
                    // Not far enough, or not horizontal: snap back.
                    snapBack()
                    return
                }
                let modes = Mode.allCases
                guard let current = modes.firstIndex(of: selected) else {
                    snapBack()
                    return
                }
                let targetIndex = predictedDx < 0 ? current + 1 : current - 1
                if targetIndex < 0 {
                    // Past 回复: carry on to 动态 (or 首页 when 动态 is hidden).
                    withAnimation(.interactiveSpring(response: 0.35, dampingFraction: 0.9, blendDuration: 0)) {
                        router.selectedTab = settings.hideExplore ? 0 : 1
                        dragOffset = 0
                    }
                    return
                }
                if targetIndex >= modes.count {
                    // Past 赞: carry on to 我.
                    withAnimation(.interactiveSpring(response: 0.35, dampingFraction: 0.9, blendDuration: 0)) {
                        router.selectedTab = 3
                        dragOffset = 0
                    }
                    return
                }
                // Commit: flip the mode and reset the offset in the same
                // transaction, so the spring carries the content from where
                // the finger left it to its settled place.
                withAnimation(.interactiveSpring(response: 0.35, dampingFraction: 0.9, blendDuration: 0)) {
                    selected = modes[targetIndex]
                    dragOffset = 0
                }
            }
    }

    // MARK: - Rows

    /// One reply or mention: the avatar and name with the date underneath, the
    /// body in primary text, and the thread title in a quote card. The whole row
    /// opens the thread. The feed sends no user id, only the name and portrait,
    /// so the avatar cannot open the profile — that tap does not exist here.
    private func feedRow(_ item: FeedResult.Item) -> some View {
        Button {
            selectedThread = placeholderThread(for: item)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    AvatarView(url: TiebaUser.portraitURL(item.portrait), name: item.userName, size: 36, ring: true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.userName)
                            .font(.system(size: 14, weight: .medium))
                            .lineLimit(1)
                        Text(Date(timeIntervalSince1970: TimeInterval(item.time)).relativeDescription)
                            .font(.system(size: 12))
                            .foregroundStyle(OolongTheme.secondaryText)
                    }
                    Spacer()
                }
                Text(item.content)
                    .font(.system(size: 15))
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !item.threadTitle.isEmpty {
                    Text(item.threadTitle)
                        .font(.system(size: 14))
                        .foregroundStyle(OolongTheme.secondaryText)
                        .lineLimit(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(OolongTheme.inset, in: RoundedRectangle(cornerRadius: OolongTheme.smallRadius, style: .continuous))
                }
            }
            .padding(.vertical, 12)
        }
        .buttonStyle(.plain)
    }

    /// One thread's likes for one day: the people who liked it, overlapping
    /// avatars, "N人赞了你 · 时间", and the thread title as a quote card. A row
    /// whose thread is gone (deleted) shows at half opacity.
    private func agreeGroupRow(_ group: [AgreeMeItem]) -> some View {
        let first = group[0]
        let latest = group.max(by: { $0.time < $1.time }) ?? first
        let thread = first.thread
        return Button {
            if let thread { selectedThread = thread }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    HStack(spacing: -8) {
                        ForEach(Array(group.prefix(3)), id: \.id) { item in
                            AvatarView(url: item.agreeer?.portraitURL, name: item.agreeer?.displayName ?? "?", size: 28, ring: true)
                        }
                    }
                    Text("\(group.count)人赞了你 · \(latest.createdDate.relativeDescription)")
                        .font(.system(size: 14, weight: .medium))
                        .lineLimit(1)
                    Spacer()
                }
                if let thread, !thread.title.isEmpty {
                    Text(thread.title)
                        .font(.system(size: 14))
                        .foregroundStyle(OolongTheme.secondaryText)
                        .lineLimit(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(OolongTheme.inset, in: RoundedRectangle(cornerRadius: OolongTheme.smallRadius, style: .continuous))
                }
            }
            .padding(.vertical, 12)
        }
        .buttonStyle(.plain)
        .disabled(thread == nil)
        .opacity(thread == nil ? 0.55 : 1)
    }

    /// A stand-in for the thread the message names, enough to open the detail
    /// page: the detail loads the thread itself on arrival and replaces this.
    private func placeholderThread(for item: FeedResult.Item) -> ThreadSummary {
        ThreadSummary(
            id: item.threadId,
            title: item.threadTitle,
            replyNum: 0,
            viewNum: 0,
            agreeNum: 0,
            commentNum: 0,
            createTime: item.time,
            isTop: false,
            isGood: false,
            author: nil,
            abstracts: [],
            forumId: item.forumId,
            forumName: item.forumName
        )
    }

    private func reload() async {
        guard !isLoading, selected != .privateChat else { return }
        page = 0
        hasMore = true
        feeds = []
        agrees = []
        await loadMore()
    }

    private func loadMore() async {
        guard !isLoading, hasMore else { return }
        // The mode this load is for: if the user swiped away while it was in
        // flight, its results belong to the old mode, not the one showing now
        // — drop them instead of appending another mode's rows here. The
        // isLoading safety net then loads the mode that is actually showing.
        let loadMode = selected
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let next = page + 1
            switch selected {
            case .privateChat:
                hasMore = false
            case .replyMe:
                let result = try await FormAPI.shared.replyMe(page: next)
                guard loadMode == selected else { return }
                let fresh = result.items.filter { item in !feeds.contains { $0.id == item.id } }
                feeds.append(contentsOf: fresh)
                hasMore = result.hasMore && !fresh.isEmpty
                page = next
            case .atMe:
                let result = try await FormAPI.shared.atMe(page: next)
                guard loadMode == selected else { return }
                let fresh = result.items.filter { item in !feeds.contains { $0.id == item.id } }
                feeds.append(contentsOf: fresh)
                hasMore = result.hasMore && !fresh.isEmpty
                page = next
            case .agreeMe:
                // The cursor is a thread id, but an item can arrive without a thread (a deleted
                // one, for instance). Falling back to 0 would re-fetch from the start and duplicate
                // the list, so take the last item that actually has one, and drop any overlap.
                let last = agrees.reversed().compactMap { $0.thread?.id }.first ?? 0
                let result = try await ProtobufAPI.shared.agreeMe(after: last)
                guard loadMode == selected else { return }
                let fresh = result.items.filter { item in !agrees.contains { $0.id == item.id } }
                agrees.append(contentsOf: fresh)
                hasMore = result.hasMore && !fresh.isEmpty
                page = next
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
