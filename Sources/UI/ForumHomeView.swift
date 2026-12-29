import SwiftUI

/// The home tab: a search field, the forums the account follows as a two-column
/// grid, and the forums read lately as a five-column icon grid — the shape of
/// Oolong's Android home.
struct ForumHomeView: View {
    @EnvironmentObject private var account: AccountModel
    @ObservedObject private var settings = SettingsStore.shared
    @ObservedObject private var router = Router.shared

    @State private var keyword = ""
    @State private var recents: [VisitedForum] = ForumRecents.load()
    @State private var recentsExpanded = false
    @State private var followed: [ForumSummary] = []
    @State private var loadingFollowed = false
    @State private var followedError: String?
    @State private var showLogin = false
    @State private var showAllFollowed = false
    @State private var signing = false
    @State private var signMessage: String?
    @State private var signFailed = false
    @State private var path: [String] = []
    @State private var confirmUnfollow: ForumSummary?
    /// The forum a long-press picked, for the pin/copy/unfollow menu: the menu
    /// itself cannot live on a grid cell inside a List row (the row shows one
    /// shared menu, the first cell's), so the long press only remembers the
    /// forum and a dialog offers the actions.
    @State private var contextForum: ForumSummary?
    /// The recent a long-press picked, for its delete menu (same List-row reason).
    @State private var contextRecent: VisitedForum?
    /// A Tieba link found on the clipboard, offered as a banner until opened or dismissed.
    @State private var clipboardLink: DeepLink?
    /// The thread a clipboard or deep link asked for, fetched by id before it can open.
    @State private var clipboardThread: ThreadSummary?
    @State private var clipboardPostId: Int64?
    @State private var clipboardSubPostId: Int64?
    @State private var clipboardError: String?

    /// Pinned forums first, in pin order, then the rest in server order.
    private var orderedFollowed: [ForumSummary] {
        let pinned = settings.pinnedForumIds
        let pinnedForums = pinned.compactMap { id in followed.first { $0.id == id } }
        let rest = followed.filter { !pinned.contains($0.id) }
        return pinnedForums + rest
    }

    private var visibleRecents: [VisitedForum] {
        recentsExpanded ? recents : Array(recents.prefix(5))
    }

    private var gridColumns: [GridItem] {
        Array(
            repeating: GridItem(.flexible(), spacing: 12),
            count: settings.followedGridColumns
        )
    }

    var body: some View {
        NavigationStack(path: $path) {
            homeList
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(OolongTheme.background)
            .navigationTitle("首页")
            // The floating bar only shows on a tab page: report how deep
            // this tab's stack is, so RootView can slide the bar away.
            .onChange(of: path) { _ in router.tabDepths[0] = path.count }
            .onAppear { router.tabDepths[0] = path.count }
            .navigationDestination(for: String.self) { name in
                ForumThreadListView(forumName: name)
            }
            .navigationDestination(isPresented: Binding(get: { clipboardThread != nil }, set: { if !$0 { clipboardThread = nil; clipboardPostId = nil; clipboardSubPostId = nil } })) {
                if let thread = clipboardThread {
                    ThreadDetailView(thread: thread, forumName: thread.forumName, targetPostId: clipboardPostId, targetSubPostId: clipboardSubPostId)
                }
            }
            .animation(OolongMotion.page, value: clipboardThread != nil)
            .toolbar { homeToolbar }
            .sheet(isPresented: $showLogin) {
                WebLoginView().environmentObject(account)
            }
            .sheet(isPresented: $showAllFollowed) {
                NavigationStack {
                    FollowedForumsView()
                        .environmentObject(account)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("关闭") { showAllFollowed = false }
                            }
                        }
                }
            }
            .confirmationDialog(
                "取消关注\(confirmUnfollow?.name.bidiIsolated ?? "")吧？",
                isPresented: Binding(get: { confirmUnfollow != nil }, set: { if !$0 { confirmUnfollow = nil } })
            ) {
                Button("取消关注", role: .destructive) {
                    if let forum = confirmUnfollow { Task { await unfollow(forum) } }
                }
                Button("再想想", role: .cancel) { confirmUnfollow = nil }
            }
            .confirmationDialog(
                contextForum.map { "\($0.name.bidiIsolated)吧" } ?? "",
                isPresented: Binding(get: { contextForum != nil }, set: { if !$0 { contextForum = nil } })
            ) {
                if let forum = contextForum {
                    Button(settings.pinnedForumIds.contains(forum.id) ? "取消置顶" : "置顶") {
                        togglePin(forum)
                    }
                    Button("复制吧名") {
                        UIPasteboard.general.string = forum.name
                    }
                    Button("取消关注", role: .destructive) {
                        // The unfollow confirmation is a second dialog: hand
                        // it to the next run-loop turn or it is dropped while
                        // this one is still dismissing.
                        Task { @MainActor in confirmUnfollow = forum }
                    }
                    Button("取消", role: .cancel) { contextForum = nil }
                }
            }
            .confirmationDialog(
                contextRecent.map { "\($0.name)" } ?? "",
                isPresented: Binding(get: { contextRecent != nil }, set: { if !$0 { contextRecent = nil } })
            ) {
                if let recent = contextRecent {
                    Button("从最近逛过删除", role: .destructive) {
                        recents.removeAll { $0.name == recent.name }
                        ForumRecents.save(recents)
                    }
                    Button("取消", role: .cancel) { contextRecent = nil }
                }
            }
            .refreshable {
                await loadFollowed(force: true)
            }
            .task {
                if followed.isEmpty { await loadFollowed(force: false) }
            }
            .onChange(of: account.session?.uid) { _ in
                followed = []
                Task { await loadFollowed(force: true) }
            }
            .onChange(of: router.forumToOpen) { name in
                guard let name else { return }
                router.forumToOpen = nil
                open(name)
            }
            .onChange(of: router.threadToOpen) { tid in
                guard let tid else { return }
                router.threadToOpen = nil
                let postId = router.threadPostToOpen
                let subPostId = router.threadSubPostToOpen
                router.threadPostToOpen = nil
                router.threadSubPostToOpen = nil
                Task { await openThreadById(tid, postId: postId, subPostId: subPostId) }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
                checkClipboard()
            }
            .task {
                checkClipboard()
            }
            .onChange(of: router.reselectCount) { _ in
                if router.reselectedTab == 0 {
                    Task { await loadFollowed(force: true) }
                }
            }
            .onChange(of: router.selectedTab) { value in
                // Visits recorded from other tabs (a forum opened from 动态
                // or 搜索) land in UserDefaults; re-read them when coming
                // back to 首页 so 最近逛过 is never stale.
                if value == 0 { refreshRecents() }
            }
            .onChange(of: path) { value in
                // Popping back from a forum to the root does not change the
                // tab, so the tab-change reload above never fires: re-read
                // here, or 最近逛过 keeps showing the list from before the visit.
                if value.isEmpty { refreshRecents() }
            }
        }
        // Pages slide on upstream's page spring (Motion.page: damping 1, 0.35s),
        // not the system's ease — the push and the pop both follow it.
        .animation(OolongMotion.page, value: path)
        .appFontSize()
    }

    @ViewBuilder
    private var clipboardSection: some View {
        // A Tieba link on the clipboard: offer to open it, like upstream's
        // clipboard detector. Dismissing it hides the banner for this link.
        if let clipboardLink {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Image(systemName: "link")
                            .foregroundStyle(OolongTheme.accentText)
                        Text(clipboardBannerText(for: clipboardLink))
                            .font(.subheadline)
                            .lineLimit(2)
                        Spacer()
                        Button("打开") {
                            openClipboardLink(clipboardLink)
                        }
                        .buttonStyle(.borderless)
                        Button("忽略") {
                            self.clipboardLink = nil
                        }
                        .buttonStyle(.borderless)
                    }
                    if let clipboardError {
                        Text(clipboardError)
                            .font(.caption)
                            .foregroundStyle(OolongTheme.errorText)
                    }
                }
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        }
    }

    @ToolbarContentBuilder
    private var homeToolbar: some ToolbarContent {
            // Upstream's GlassTopBar puts its actions in one glass
            // capsule (actionsInCapsule = true): the sign button and
            // the layout toggle share a pill at the top right.
            // Signed out, or with no forum followed, there is none to sign
            // in to nor to lay out: the capsule stays away instead of
            // offering buttons that lead nowhere.
            if account.isSignedIn && (!followed.isEmpty || loadingFollowed || signing) {
            ToolbarItem(placement: .topBarTrailing) {
                HStack(spacing: 0) {
                    if signing {
                        ProgressView()
                            .controlSize(.small)
                            .frame(width: 40, height: 40)
                    } else {
                        Button {
                            Task { await signFollowed() }
                        } label: {
                            Image(systemName: "checkmark.seal")
                                .font(.system(size: 20))
                                .frame(width: 40, height: 40)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PressButtonStyle(scale: 0.9))
                        .accessibilityLabel("一键签到")
                        .disabled(!account.isSignedIn || followed.isEmpty)
                    }
                    Button {
                        settings.followedGridColumns = settings.followedGridColumns == 2 ? 1 : 2
                    } label: {
                        Image(systemName: settings.followedGridColumns == 2 ? "list.bullet" : "rectangle.grid.2x2")
                            .font(.system(size: 20))
                            .frame(width: 40, height: 40)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(settings.followedGridColumns == 2 ? "单列显示" : "双列显示")
                }
                .foregroundStyle(Color.primary)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(Color.primary.opacity(0.15), lineWidth: 1))
            }
            }
    }

    private var homeList: some View {
        List {
            if settings.searchAtTop {
                searchRow
            }
            clipboardSection
            // Upstream puts the visited forums directly under the search
            // box, before the followed list; the port had them at the
            // bottom, past twenty followed forums, where they were never seen.
            recentsSection
            if account.isSignedIn {
                followedSection
            } else {
                signedOutSection
            }
        }
    }

    // MARK: - Rows

    private var searchRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(OolongTheme.secondaryText)
            TextField("搜索帖子、吧或用户", text: $keyword)
                .submitLabel(.go)
                .onSubmit { open(keyword) }
            if !keyword.isEmpty {
                Button {
                    keyword = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(OolongTheme.secondaryText)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("清空搜索框")
                Button {
                    open(keyword)
                } label: {
                    Text("进入").font(.footnote.weight(.semibold))
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(OolongTheme.inset, in: RoundedRectangle(cornerRadius: OolongTheme.smallRadius, style: .continuous))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 8, leading: OolongTheme.padding, bottom: 4, trailing: OolongTheme.padding))
    }

    @ViewBuilder
    private var followedSection: some View {
        Section {
            sectionChip("关注的吧")
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 8, leading: OolongTheme.padding, bottom: 4, trailing: OolongTheme.padding))

            if loadingFollowed && followed.isEmpty {
                LazyVGrid(columns: gridColumns, spacing: 12) {
                    ForEach(0..<(settings.followedGridColumns * 3), id: \.self) { _ in
                        ForumGridSkeletonCell()
                    }
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 4, leading: OolongTheme.padding, bottom: 4, trailing: OolongTheme.padding))
            } else if let followedError {
                VStack(alignment: .leading, spacing: 6) {
                    Text(followedError)
                        .font(.footnote)
                        .foregroundStyle(OolongTheme.secondaryText)
                    Button("重试") { Task { await loadFollowed(force: true) } }
                        .font(.footnote)
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } else if followed.isEmpty {
                // Empty, not still looking: say so and point at what helps.
                VStack(alignment: .leading, spacing: 6) {
                    Text("还没有关注的吧")
                        .font(.footnote.weight(.medium))
                    Text("进吧后点右上角的关注，关注的吧会显示在这里。")
                        .font(.footnote)
                        .foregroundStyle(OolongTheme.secondaryText)
                    Button("随便看看") {
                        withAnimation(OolongMotion.glide) { router.selectedTab = 1 }
                    }
                    .font(.footnote.weight(.semibold))
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } else {
                LazyVGrid(columns: gridColumns, spacing: 12) {
                    ForEach(orderedFollowed.prefix(20)) { forum in
                        FollowedForumGridCell(
                            forum: forum,
                            pinned: settings.pinnedForumIds.contains(forum.id),
                            onOpen: { open(forum.name, avatar: forum.avatar) },
                            onLongPress: { contextForum = forum }
                        )
                    }
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 4, leading: OolongTheme.padding, bottom: 4, trailing: OolongTheme.padding))

                Button {
                    showAllFollowed = true
                } label: {
                    Label("全部关注", systemImage: "list.bullet")
                        .font(.footnote.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(OolongTheme.inset, in: Capsule())
                        .foregroundStyle(OolongTheme.secondaryText)
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 4, leading: OolongTheme.padding, bottom: 4, trailing: OolongTheme.padding))
            }

            if let signMessage {
                HStack(spacing: 10) {
                    Text(signMessage)
                        .contentTransition(.opacity)
                    if signFailed {
                        Spacer()
                        Button("重试") { Task { await signFollowed() } }
                            .font(.caption.weight(.semibold))
                            .disabled(signing)
                    }
                }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(OolongTheme.emphasis)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(OolongTheme.emphasisSoft, in: RoundedRectangle(cornerRadius: OolongTheme.smallRadius, style: .continuous))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
        } footer: {
            // Long-press is real now: it pins, copies the name, or unfollows.
            Text("长按吧可以置顶、复制吧名或取消关注。")
        }
    }

    private var signedOutSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                Text("还没有登录")
                    .font(.title3.weight(.bold))
                Text("登录后可以在这里看到关注的吧，还能一键签到。")
                    .font(.subheadline)
                    .foregroundStyle(OolongTheme.secondaryText)
                HStack(spacing: 10) {
                    Button {
                        showLogin = true
                    } label: {
                        Text("登录")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(OolongTheme.accentDeep)
                    Button {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            router.selectedTab = 1
                        }
                    } label: {
                        Text("随便看看")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(.bordered)
                    .tint(OolongTheme.accentText)
                }
            }
            .padding(4)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        }
    }

    @ViewBuilder
    private var recentsSection: some View {
        if !recents.isEmpty && settings.homePageShowHistoryForum {
            Section {
                HStack {
                    sectionChip("最近逛过")
                    Spacer()
                    if recents.count > 5 {
                        Button {
                            recentsExpanded.toggle()
                        } label: {
                            Image(systemName: recentsExpanded ? "chevron.up" : "chevron.down")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(OolongTheme.secondaryText)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(recentsExpanded ? "收起最近逛过" : "展开最近逛过")
                    }
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 8, leading: OolongTheme.padding, bottom: 4, trailing: OolongTheme.padding))

                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5),
                    spacing: 12
                ) {
                    ForEach(visibleRecents, id: \.name) { recent in
                        VStack(spacing: 6) {
                            AvatarView(url: recent.avatarURL, name: recent.name, size: 56, ring: true, roundedRect: true)
                            Text(recent.name)
                                .font(.system(size: 12))
                                .lineLimit(1)
                                .frame(maxWidth: 64)
                        }
                        .contentShape(Rectangle())
                        .accessibilityAddTraits(.isButton)
                        .onTapGesture { open(recent.name, avatar: recent.avatar) }
                        .onLongPressGesture { contextRecent = recent }
                    }
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 4, leading: OolongTheme.padding, bottom: 8, trailing: OolongTheme.padding))
            }
        }
    }

    /// A section title as a capsule chip, the way upstream draws them.
    private func sectionChip(_ title: String) -> some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(OolongTheme.inset, in: Capsule())
    }

    // MARK: - Work

    /// The clipboard banner's text for the link found.
    private func clipboardBannerText(for link: DeepLink) -> String {
        switch link {
        case .forum(let name):
            return "剪贴板里有「\(name)」吧的链接，要打开吗？"
        case .thread:
            return "剪贴板里有个帖子链接，要打开吗？"
        case .user:
            return "剪贴板里有个用户链接，要打开吗？"
        }
    }

    /// Opens the clipboard link: a forum pushes its list, a user goes to the Me tab,
    /// a thread is fetched by id first (the list only knows its tid).
    private func openClipboardLink(_ link: DeepLink) {
        clipboardLink = nil
        clipboardError = nil
        switch link {
        case .forum(let name):
            open(name)
        case .user:
            router.open(link)
        case .thread(let tid, let postId, let subPostId):
            Task { await openThreadById(tid, postId: postId, subPostId: subPostId) }
        }
    }

    /// Fetches a thread by id so it can open. The request carries forumId 0 — the server
    /// resolves the forum from the thread — and the response carries the real forum.
    /// A failure puts the banner back with the error, so the link can be retried or ignored.
    private func openThreadById(_ tid: Int64, postId: Int64? = nil, subPostId: Int64? = nil) async {
        do {
            let result = try await OolongAPI.shared.threadPage(threadId: tid, forumId: 0, page: 1)
            guard let thread = result.thread, thread.id != 0 else {
                clipboardLink = .thread(tid: tid, postId: postId, subPostId: subPostId)
                clipboardError = "打不开这个帖子"
                return
            }
            clipboardPostId = postId
            clipboardSubPostId = subPostId
            clipboardThread = thread
        } catch {
            clipboardLink = .thread(tid: tid, postId: postId, subPostId: subPostId)
            clipboardError = "打不开这个帖子"
        }
    }

    /// Reads the clipboard for a Tieba link, once per distinct text: the same link is
    /// never offered twice. Reading the clipboard shows iOS's paste prompt the first time.
    private func checkClipboard() {
        guard settings.clipboardLinks else { return }
        guard let text = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty,
              text != settings.lastClipboardLink else { return }
        settings.lastClipboardLink = text
        let pattern = #"https?://[^\s]*tieba\.baidu\.com[^\s]*|tieba://[^\s]*|oolong://[^\s]*"#
        guard let range = text.range(of: pattern, options: .regularExpression),
              let url = URL(string: String(text[range])),
              let link = DeepLink.parse(url) else { return }
        clipboardLink = link
    }

    /// Re-reads 最近逛过 and fills in any missing avatar from the followed
    /// list: visits recorded before build 11 carry no avatar, and the followed
    /// list (JSON API) is the reliable source for them.
    private func refreshRecents() {
        var fresh = ForumRecents.load()
        var changed = false
        for i in fresh.indices {
            if fresh[i].avatar?.isEmpty != false,
               let avatar = followed.first(where: { $0.name == fresh[i].name })?.avatar,
               !avatar.isEmpty {
                fresh[i].avatar = avatar
                changed = true
            }
        }
        if changed { ForumRecents.save(fresh) }
        recents = fresh
    }

    private func open(_ name: String, avatar: String? = nil) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        ForumRecents.record(name: trimmed, avatar: avatar)
        refreshRecents()
        keyword = ""
        path.append(trimmed)
    }

    private func togglePin(_ forum: ForumSummary) {
        var pinned = settings.pinnedForumIds
        if pinned.contains(forum.id) {
            pinned.removeAll { $0 == forum.id }
        } else {
            pinned.insert(forum.id, at: 0)
        }
        settings.pinnedForumIds = pinned
    }

    private func unfollow(_ forum: ForumSummary) async {
        do {
            try await FormAPI.shared.unlikeForum(forumId: forum.id, forumName: forum.name)
            followed.removeAll { $0.id == forum.id }
            settings.pinnedForumIds.removeAll { $0 == forum.id }
        } catch {
            followedError = error.localizedDescription
        }
        confirmUnfollow = nil
    }

    private func loadFollowed(force: Bool) async {
        guard account.isSignedIn else {
            followed = []
            return
        }
        if loadingFollowed { return }
        loadingFollowed = true
        followedError = nil
        defer { loadingFollowed = false }
        do {
            var collected: [ForumSummary] = []
            var page = 1
            repeat {
                let result = try await FormAPI.shared.followedForums(page: page, pageSize: 50)
                collected.append(contentsOf: result.forums)
                page += 1
                if !result.hasMore || page > 4 { break }
            } while true
            followed = collected
            // The followed list is the reliable avatar source for visits
            // recorded before build 11, which carry no avatar of their own.
            refreshRecents()
            // An empty list is a real answer, not an error: it just means the
            // account follows nothing yet.
        } catch {
            if followed.isEmpty { followedError = "无法加载：\(error.userMessage)" }
        }
    }

    private func signFollowed() async {
        guard !signing else { return }
        signing = true
        signFailed = false
        signMessage = "正在签到…"
        defer { signing = false }
        do {
            let report = try await SignAll.run { text in
                signMessage = text
            }
            signMessage = report.summary
            // The result is a note, not a fixture: it clears itself after 1.2s.
            Task {
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                if signMessage == report.summary { signMessage = nil }
            }
            await loadFollowed(force: true)
        } catch {
            // A failed check-in stays on screen with its reason and a way
            // back, instead of clearing like a success note.
            signFailed = true
            signMessage = "无法签到：\(error.userMessage)"
        }
    }
}

/// One followed forum in the home grid: a rounded-square avatar, its name, and at
/// the row's end the level pill (fixed 54pt, chip background) or a checkmark when
/// today is already signed. No member count, no second line.
struct FollowedForumGridCell: View {
    let forum: ForumSummary
    var pinned: Bool = false
    let onOpen: () -> Void
    /// The cell only remembers which forum was long-pressed; the menu itself
    /// lives on the home view, because a context menu on a grid cell inside a
    /// List row resolves to the row's single shared menu (the first cell's).
    /// A Button plus onLongPressGesture does not fire the long press at all
    /// inside a List, so the cell is a plain view with a tap gesture and a
    /// long-press gesture instead (the two never both fire: the long press
    /// wins once it recognises, the tap wins on a quick touch-up).
    let onLongPress: () -> Void

    // Observes the theme: the accent tokens read SettingsStore, and a row
    // that does not observe it keeps the old accent after a theme switch
    // until something else re-renders it.
    @ObservedObject private var settings = SettingsStore.shared

    var body: some View {
        HStack(spacing: 10) {
            AvatarView(url: forum.avatarURL, name: forum.name, size: 40, ring: true, roundedRect: true)
            if pinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(OolongTheme.secondaryText)
            }
            // The name takes all the space left by the avatar and the
            // level badge, so it shows as much of the name as fits
            // (truncating with an ellipsis) instead of being squeezed
            // to a single character by the Spacer + fixed badge.
            Text(forum.name)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            if forum.isSigned {
                Image(systemName: "checkmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(OolongTheme.emphasis)
            } else if forum.level > 0 {
                Text("Lv.\(forum.level)")
                    .font(.system(size: 11, weight: .bold))
                    .padding(.horizontal, 8)
                    .frame(height: 20)
                    .background(OolongTheme.inset, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .background(OolongTheme.inset, in: RoundedRectangle(cornerRadius: OolongTheme.smallRadius, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityAddTraits(.isButton)
        .onTapGesture { onOpen() }
        .onLongPressGesture { onLongPress() }
    }
}

/// A forum the account opened lately, with the avatar the forum page shows.
/// Upstream keeps name, title and avatar for each visit; the port used to keep
/// only the name, which is why 最近逛过 showed a letter tile instead of the logo.
struct VisitedForum: Codable, Hashable {
    var name: String
    /// The avatar URL string, nil when the visit was recorded before the forum
    /// page had loaded its avatar.
    var avatar: String?

    var avatarURL: URL? { avatar.flatMap { $0.isEmpty ? nil : URL(string: $0) } }
}

/// The forums read on this device, newest first.
enum ForumRecents {
    private static let key = "recents.forums"

    static func load() -> [VisitedForum] {
        if let data = UserDefaults.standard.data(forKey: key),
           let saved = try? JSONDecoder().decode([VisitedForum].self, from: data) {
            return saved
        }
        // The old shape: a plain list of names, with no avatar. It reads back
        // as entries with no avatar, and the next save rewrites it as JSON.
        let names = UserDefaults.standard.stringArray(forKey: key) ?? []
        return names.map { VisitedForum(name: $0, avatar: nil) }
    }

    static func save(_ recents: [VisitedForum]) {
        if let data = try? JSONEncoder().encode(recents) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    /// Records a visit: the forum moves to the top, keeping the avatar it
    /// already had when the new call carries none.
    static func record(name: String, avatar: String?) {
        var recents = load()
        let oldAvatar = recents.first { $0.name == name }?.avatar
        recents.removeAll { $0.name == name }
        recents.insert(VisitedForum(name: name, avatar: (avatar?.isEmpty == false ? avatar : oldAvatar)), at: 0)
        if recents.count > 12 { recents.removeLast(recents.count - 12) }
        save(recents)
    }
}
