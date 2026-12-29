import SwiftUI

/// The tabs upstream's profile shows: 帖子/回复/关注吧, with the reply tab only
/// for the user's own page (UserProfilePage.rememberProfilePages).
private enum ProfileTab: String, Hashable, CaseIterable {
    case threads
    case posts
    case forums

    var title: String {
        switch self {
        case .threads: return "帖子"
        case .posts: return "回复"
        case .forums: return "关注吧"
        }
    }
}

/// A user's page, aligned with upstream's UserProfilePage/UserProfileChrome:
/// a scrolling header (avatar, name, sex mark, verified badge, intro, stats,
/// action button, facts), a capsule tab row, and one list per tab.
struct UserProfileView: View {
    @ObservedObject private var settings = SettingsStore.shared
    @ObservedObject private var router = Router.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.heroNamespace) private var heroNamespace
    let uid: Int64

    @EnvironmentObject private var account: AccountModel
    @StateObject private var rowActions = ThreadRowActions()
    @State private var profile: UserProfile?
    @State private var tab: ProfileTab = .threads
    @State private var postsByTab: [ProfileTab: [UserPostItem]] = [:]
    @State private var pageByTab: [ProfileTab: Int] = [:]
    @State private var loadedTabs: Set<ProfileTab> = []
    @State private var hidePosts = false
    @State private var didLoad = false
    /// The tabs with a post load in flight: per-tab, so switching tabs while
    /// one tab loads still starts the other tab's load instead of dropping it.
    @State private var loadingTabs: Set<ProfileTab> = []
    /// Whether the current tab's posts are loading.
    private var isLoading: Bool { loadingTabs.contains(tab) }
    /// A pull-to-refresh is running: the refresh control already spins, so
    /// the skeleton stays off and the old list is not swapped for placeholders.
    /// The profile header itself is loading: the header is not drawn from the
    /// tab's post load, so it needs its own flag for its skeleton.
    @State private var isLoadingProfile = false
    @State private var errorMessage: String?
    @State private var showLogin = false
    @State private var isFollowing = false
    @State private var isBlocked = false
    @State private var blocking = false
    @State private var forums: [ForumSummary] = []
    @State private var forumsPage = 0
    @State private var forumsHasMore = true
    @State private var forumsLoading = false
    @State private var forumsError = false
    @State private var showFollows = false
    @State private var followsFans = false
    @State private var showEdit = false
    @State private var viewerRequest: ViewerRequest?
    @State private var copiedID = false
    @State private var toast: PendingToast?

    init(uid: Int64) {
        self.uid = uid
    }

    private var isSelf: Bool { account.session?.uidValue == uid }

    private var user: TiebaUser? { profile?.user }

    /// The tabs upstream shows: the reply tab only on the user's own page.
    private var tabs: [ProfileTab] { isSelf ? [.threads, .posts, .forums] : [.threads, .forums] }

    private var currentPosts: [UserPostItem] { postsByTab[tab] ?? [] }

    private func tabLabel(_ tab: ProfileTab) -> String {
        guard let user else { return tab.title }
        switch tab {
        case .threads: return "帖子 \(user.threadNum.abbreviated)"
        case .posts: return "回复 \(user.postNum.abbreviated)"
        case .forums: return "关注吧 \(user.myLikeNum.abbreviated)"
        }
    }

    var body: some View {
        List {
            if user == nil && isLoadingProfile {
                Section {
                    ProfileHeaderSkeleton()
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 12, trailing: 16))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)

                Section {
                    SkeletonBar(height: 38, cornerRadius: 19)
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }

            if let user {
                Section {
                    header(user: user)
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 12, trailing: 16))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)

                Section {
                    CapsuleTabRow(tabs: tabs, label: tabLabel, selection: $tab)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }

            Section {
                if tab == .forums {
                    if forums.isEmpty && forumsLoading {
                        ForEach(0..<4, id: \.self) { _ in ProfileForumSkeletonRow() }
                    } else if forums.isEmpty && !forumsError {
                        EmptyHint(
                            title: "还没有关注吧",
                            systemImage: "star",
                            detail: nil
                        )
                        .listRowSeparator(.hidden)
                    }
                    ForEach(forums) { forum in
                        NavigationLink {
                            ForumThreadListView(forumName: forum.name)
                        } label: {
                            ProfileForumRow(forum: forum)
                        }
                    }
                    if !forums.isEmpty && forumsHasMore && !forumsLoading {
                        LoadMoreButton { Task { await loadForums(reset: false) } }
                    }
                } else {
                    if currentPosts.isEmpty && isLoading {
                        if tab == .posts {
                            ForEach(0..<4, id: \.self) { _ in ProfileReplySkeletonRow() }
                        } else {
                            ForEach(0..<4, id: \.self) { _ in FeedThreadSkeleton(verticalPadding: OolongTheme.rowPadding) }
                        }
                    } else if currentPosts.isEmpty && hidePosts {
                        EmptyHint(
                            title: "该用户已隐藏动态",
                            systemImage: "eye.slash",
                            detail: nil
                        )
                        .listRowSeparator(.hidden)
                    } else if currentPosts.isEmpty && errorMessage == nil {
                        EmptyHint(
                            title: tab == .threads ? "还没有发过帖子" : "还没有回复过",
                            systemImage: "person.crop.circle",
                            detail: nil
                        )
                        .listRowSeparator(.hidden)
                    }
                    ForEach(currentPosts) { item in
                        if tab == .threads {
                            ProfileThreadRow(
                                rowActions: rowActions,
                                item: item,
                                author: user,
                                account: account,
                                onOpenImage: { index in openViewer(item: item, index: index) },
                                onOpenThread: { rowActions.selectedThread = threadSummary(for: item) },
                                onError: { errorMessage = $0 }
                            )
                            .task {
                                if item.id == currentPosts.last?.id { await loadMorePosts() }
                            }
                        } else {
                            ProfileReplyRow(item: item, author: user)
                                .contentShape(Rectangle())
                                .onTapGesture { rowActions.selectedThread = threadSummary(for: item) }
                                .task {
                                    if item.id == currentPosts.last?.id { await loadMorePosts() }
                                }
                        }
                    }
                    if !currentPosts.isEmpty && !isLoading {
                        LoadMoreButton { Task { await loadMorePosts() } }
                    }
                }
            }

            if let errorMessage {
                Section {
                    ErrorBanner(message: errorMessage) { Task { await reload() } }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(OolongTheme.background)
        .navigationTitle(user?.displayName ?? "用户")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            await reload()
        }
        .task {
            if !didLoad {
                didLoad = true
                await reload()
            }
        }
        .onChange(of: tab) { _ in Task { await loadCurrentTabIfNeeded() } }
        .sheet(isPresented: Binding(
            get: { showLogin || rowActions.showLogin },
            set: { if !$0 { showLogin = false; rowActions.showLogin = false } }
        )) { WebLoginView().environmentObject(account) }
        .navigationDestination(isPresented: rowActions.isThreadPresented) {
            if let thread = rowActions.selectedThread {
                ThreadDetailView(thread: thread, forumName: thread.forumName)
            }
        }
        .animation(OolongMotion.page, value: rowActions.selectedThread != nil)
        .navigationDestination(isPresented: $showFollows) {
            UserFollowsView(uid: uid, initialFans: followsFans)
        }
        .animation(OolongMotion.page, value: showFollows)
        .navigationDestination(isPresented: $showEdit) {
            if let user {
                EditProfileView(user: user, uid: uid) { Task { await reload() } }
            }
        }
        .animation(OolongMotion.page, value: showEdit)
        .fullScreenCover(item: $viewerRequest) { request in
            PhotoViewer(images: request.images, startIndex: request.startIndex, threadId: request.threadId, forumId: request.forumId, loadReplies: request.loadReplies, loadSubReplies: request.loadSubReplies)
        }
        .toolbar {
            // Upstream keeps blocking in the page's overflow menu, not as a
            // full button under the header.
            if !isSelf, user != nil {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button(isBlocked ? "解除屏蔽" : "屏蔽这个人", systemImage: isBlocked ? "hand.raised.slash" : "hand.raised") {
                            Task { await toggleBlock() }
                        }
                        .disabled(blocking)
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                }
            }
        }
        // The avatar hero (upstream's pageHero): the profile's avatar starts at
        // the row avatar's frame and flies to this header. The handoff is
        // deferred a frame, so the avatar is laid out at the row first — doing
        // it synchronously would leave nothing to fly from.
        .onAppear {
            Task { @MainActor in
                withAnimation(OolongMotion.page) { router.heroProfileUid = uid }
            }
        }
        .onDisappear {
            Task { @MainActor in
                withAnimation(OolongMotion.page) {
                    if router.heroProfileUid == uid { router.heroProfileUid = nil }
                }
            }
        }
        .actionToast($toast)
        .modifier(PushDepthReporter())
    }

    /// The header, upstream's UserProfileChrome: avatar 80, name 23 bold with
    /// the sex mark and verified badge, intro (max 3 lines), the stats row,
    /// the full-width action button, and the facts row. Padding 16/8/16/12.
    private func header(user: TiebaUser) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            AvatarView(url: user.portraitBigURL, name: user.displayName, size: 80, ring: true)
                .modifier(PageHeroAvatar(userId: uid, namespace: heroNamespace, isSource: false, heroUid: router.heroProfileUid))

            HStack(spacing: 6) {
                Text(user.displayName)
                    .font(.system(size: 23, weight: .bold))
                    .lineLimit(1)
                if user.sex == 1 {
                    Text("♂")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(sexColor(male: true))
                } else if user.sex == 2 {
                    Text("♀")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(sexColor(male: false))
                }
                let verified = !user.bazhuTitle.isEmpty ? user.bazhuTitle : user.godField
                if !verified.isEmpty {
                    Text(verified)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(OolongTheme.accentText)
                        .lineLimit(1)
                }
            }

            Text(user.displayIntro.isEmpty ? "暂无简介" : user.displayIntro)
                .font(.subheadline)
                .foregroundStyle(user.displayIntro.isEmpty ? OolongTheme.secondaryText : Color.primary)
                .lineLimit(3)

            HStack(spacing: 24) {
                Button {
                    followsFans = false
                    showFollows = true
                } label: {
                    VStack(spacing: 2) {
                        Text(user.concernNum.abbreviated)
                            .font(.system(size: 20, weight: .bold))
                        Text("关注")
                            .font(.caption)
                            .foregroundStyle(OolongTheme.secondaryText)
                    }
                }
                .buttonStyle(.plain)
                Button {
                    followsFans = true
                    showFollows = true
                } label: {
                    VStack(spacing: 2) {
                        Text(user.fansNum.abbreviated)
                            .font(.system(size: 20, weight: .bold))
                        Text("粉丝")
                            .font(.caption)
                            .foregroundStyle(OolongTheme.secondaryText)
                    }
                }
                .buttonStyle(.plain)
                VStack(spacing: 2) {
                    Text(user.agreeCount.abbreviated)
                        .font(.system(size: 20, weight: .bold))
                    Text("获赞")
                        .font(.caption)
                        .foregroundStyle(OolongTheme.secondaryText)
                }
            }

            actionButton(user: user)
            factsRow(user: user)
        }
    }

    /// The full-width 38pt capsule, upstream's ProfileButton: following is a
    /// filled accent button with white text; editing your own page and
    /// unfollowing are tonal, accent text on a tinted fill.
    private func actionButton(user: TiebaUser) -> some View {
        Group {
            if isSelf {
                Button { showEdit = true } label: {
                    Label("编辑资料", systemImage: "pencil")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 38)
                        .background(tonalBackground, in: Capsule())
                        .foregroundStyle(OolongTheme.accentText)
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    guard account.isSignedIn else { showLogin = true; return }
                    Task { await toggleFollow(user) }
                } label: {
                    Group {
                        if isFollowing {
                            Text("取消关注")
                        } else {
                            Label("关注", systemImage: "plus")
                        }
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 38)
                    .background(isFollowing ? tonalBackground : OolongTheme.accentDeep, in: Capsule())
                    .foregroundStyle(isFollowing ? OolongTheme.accentText : .white)
                }
                .buttonStyle(.plain)
                .animation(OolongMotion.snap, value: isFollowing)
            }
        }
    }

    /// The tonal fill behind the edit/unfollow button. Upstream uses the accent
    /// at 0.12 (light) / 0.2 (dark), but accent text on that tint reads only
    /// 3.9–4.3:1 in light mode and 4.2–4.4:1 in dark mode (computed in Python),
    /// so light mode takes the neutral inset instead — the text then reads at
    /// the verified on-white numbers — and dark mode takes the accent at 0.12,
    /// which reads 4.63:1 or better for every accent.
    private var tonalBackground: Color {
        colorScheme == .dark ? OolongTheme.accent.opacity(0.12) : OolongTheme.inset
    }

    /// The sex mark's colour. Upstream's ♂ #3B82F6 / ♀ #EC4899 read only
    /// 3.5–3.7:1 on white and 3.9–4.1:1 on the blue-dark card, so light mode
    /// takes a darker blue (#2563EB, 5.17:1 on white) and pink (#C2185B,
    /// 5.87:1), dark mode a lighter blue (#60A5FA, ≥5.65:1 on every dark
    /// background) and pink (#F472B6, ≥5.42:1) — all verified in Python.
    private func sexColor(male: Bool) -> Color {
        if colorScheme == .dark {
            return male
                ? Color(red: 0x60 / 255, green: 0xA5 / 255, blue: 0xFA / 255)
                : Color(red: 0xF4 / 255, green: 0x72 / 255, blue: 0xB6 / 255)
        }
        return male
            ? Color(red: 0x25 / 255, green: 0x63 / 255, blue: 0xEB / 255)
            : Color(red: 0xC2 / 255, green: 0x18 / 255, blue: 0x5B / 255)
    }

    /// The facts row: "ID: …" (tap copies it), the IP location, and the
    /// account age — caption, secondary, 14pt apart.
    private func factsRow(user: TiebaUser) -> some View {
        HStack(spacing: 14) {
            Button {
                UIPasteboard.general.string = user.tiebaUid.isEmpty ? String(uid) : user.tiebaUid
                copiedID = true
                Task {
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    copiedID = false
                }
            } label: {
                HStack(spacing: 4) {
                    Text("ID: \(user.tiebaUid.isEmpty ? String(uid) : user.tiebaUid)")
                    Image(systemName: copiedID ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 12))
                }
            }
            .buttonStyle(.plain)
            if !user.ipLocation.isEmpty, !settings.hideIpLocation {
                Text("IP 属地：\(user.ipLocation)")
            }
            if !user.tbAge.isEmpty {
                Text("吧龄 \(user.tbAge) 年")
            }
        }
        .font(.caption)
        .foregroundStyle(OolongTheme.secondaryText)
    }

    /// The thread the detail page opens for a post-list item: the profile user
    /// is the author, the first post id is what the like button needs.
    private func threadSummary(for item: UserPostItem) -> ThreadSummary {
        ThreadSummary(
            id: item.threadId, title: item.title, replyNum: item.replyNum,
            viewNum: 0, agreeNum: item.agreeNum, commentNum: 0,
            createTime: item.createTime, isTop: false, isGood: false,
            author: user, abstracts: item.contents, forumId: item.forumId,
            forumName: item.forumName, media: item.media,
            firstPostId: item.postId, hasAgree: item.hasAgree
        )
    }

    private func openViewer(item: UserPostItem, index: Int) {
        let images = item.media.filter { $0.isImage }
        viewerRequest = ViewerRequest(
            images: images, startIndex: index,
            threadId: item.threadId, forumId: item.forumId,
            loadReplies: settings.viewerLoadsReplyImages,
            loadSubReplies: settings.viewerLoadsSubReplyImages
        )
    }

    private func reload() async {
        isLoadingProfile = true
        defer { isLoadingProfile = false }
        do {
            let freshProfile = try await ProtobufAPI.shared.userProfile(uid: uid)
            withAnimation(OolongMotion.settle) { profile = freshProfile }
            isFollowing = profile?.isFriend ?? false
            await loadBlockState()
            if errorMessage?.hasPrefix("屏蔽设置") != true {
                errorMessage = nil
            }
        } catch {
            // The profile there stays, so a word says it is not new
            errorMessage = profile == nil
                ? error.localizedDescription
                : "刷新失败：\(error.userMessage)"
        }
        postsByTab = [:]
        pageByTab = [:]
        loadedTabs = []
        forums = []
        forumsPage = 0
        forumsHasMore = true
        forumsError = false
        await loadCurrentTab(reset: true)
    }

    private func loadCurrentTabIfNeeded() async {
        guard !loadedTabs.contains(tab) else { return }
        await loadCurrentTab(reset: true)
    }

    private func loadCurrentTab(reset: Bool) async {
        if tab == .forums {
            await loadForums(reset: reset)
        } else {
            await loadPosts(reset: reset)
        }
    }

    private func loadMorePosts() async {
        await loadPosts(reset: false)
    }

    /// One page of the current tab's posts. Upstream loads each tab the first
    /// time it shows and pages on scroll; a tab that already loaded keeps its
    /// list until a pull-to-refresh.
    private func loadPosts(reset: Bool) async {
        guard !loadingTabs.contains(tab) else { return }
        loadingTabs.insert(tab)
        defer { loadingTabs.remove(tab) }
        do {
            let next = reset ? 1 : (pageByTab[tab] ?? 0) + 1
            let result = try await ProtobufAPI.shared.userPosts(uid: uid, page: next, threads: tab == .threads)
            hidePosts = result.hidePost
            let existing = reset ? [] : (postsByTab[tab] ?? [])
            let fresh = result.items.filter { item in !existing.contains { $0.id == item.id } }
            withAnimation(OolongMotion.settle) {
                postsByTab[tab] = existing + fresh
                pageByTab[tab] = next
                loadedTabs.insert(tab)
            }
            errorMessage = nil
        } catch {
            // What was there stays, so a word says it is not new
            errorMessage = (postsByTab[tab] ?? []).isEmpty
                ? error.localizedDescription
                : "刷新失败：\(error.userMessage)"
        }
    }

    private func loadForums(reset: Bool) async {
        guard !forumsLoading else { return }
        forumsLoading = true
        defer { forumsLoading = false }
        do {
            let next = reset ? 1 : forumsPage + 1
            let result = try await FormAPI.shared.likedForums(uid: uid, page: next)
            let existing = reset ? [] : forums
            let fresh = result.forums.filter { forum in !existing.contains { $0.id == forum.id } }
            withAnimation(OolongMotion.settle) {
                forums = existing + fresh
                forumsPage = next
                forumsHasMore = result.hasMore
                loadedTabs.insert(.forums)
            }
            forumsError = false
        } catch {
            forumsError = true
            errorMessage = forums.isEmpty
                ? error.localizedDescription
                : "刷新失败：\(error.userMessage)"
        }
    }

    /// Whether this account blocks the person, from c/u/user/getUserBlackInfo.
    /// When it doesn't load, why is said where the retry is, instead of the
    /// menu quietly offering the wrong action.
    private func loadBlockState() async {
        guard account.isSignedIn, uid != 0, !isSelf else { return }
        do {
            let info = try await FormAPI.shared.blackInfo(targetUid: uid)
            isBlocked = info.follow || info.interact || info.chat
        } catch {
            errorMessage = "屏蔽设置没加载出来：\(error.userMessage)"
        }
    }

    private func toggleBlock() async {
        guard uid != 0 else { return }
        blocking = true
        defer { blocking = false }
        do {
            let barred = !isBlocked
            try await FormAPI.shared.setBlack(targetUid: uid, follow: barred, interact: barred, chat: barred)
            isBlocked = barred
            if barred {
                // Hiding a user can be undone where it was done
                toast = PendingToast(
                    text: "已屏蔽这个人",
                    buttonTitle: "撤销",
                    action: { Task { await toggleBlock() } }
                )
            }
        } catch {
            errorMessage = "屏蔽设置没保存：\(error.userMessage)"
        }
    }

    /// Following is optimistic, the way upstream does it: the button flips at
    /// once and reverts when the call fails.
    private func toggleFollow(_ user: TiebaUser) async {
        let next = !isFollowing
        isFollowing = next
        do {
            if next {
                try await FormAPI.shared.followUser(portrait: user.portrait)
            } else {
                try await FormAPI.shared.unfollowUser(portrait: user.portrait)
            }
        } catch {
            isFollowing = !next
            errorMessage = error.localizedDescription
        }
    }
}

/// One thread on a profile page, upstream's FeedCard: header, bold title,
/// preview text, pictures, and the forum chip plus share/reply/like actions.
/// A local row, not ThreadRowView: the card here carries the forum chip in its
/// action row, which ThreadRowView does not draw.
private struct ProfileThreadRow: View {
    @ObservedObject private var settings = SettingsStore.shared
    @ObservedObject var rowActions: ThreadRowActions
    let item: UserPostItem
    let author: TiebaUser?
    let account: AccountModel
    let onOpenImage: (Int) -> Void
    let onOpenThread: () -> Void
    let onError: (String) -> Void

    /// The thread the detail page and the like button use: the profile user is
    /// the author, the first post id is what the like call needs.
    private var thread: ThreadSummary {
        ThreadSummary(
            id: item.threadId, title: item.title, replyNum: item.replyNum,
            viewNum: 0, agreeNum: item.agreeNum, commentNum: 0,
            createTime: item.createTime, isTop: false, isGood: false,
            author: author, abstracts: item.contents, forumId: item.forumId,
            forumName: item.forumName, media: item.media,
            firstPostId: item.postId, hasAgree: item.hasAgree
        )
    }

    private var images: [RichContent] { item.media.filter { $0.isImage } }

    /// The like count as shown: the server's number, moved by one when this
    /// row's like button flipped the state away from what the server said.
    private var shownAgreeNum: Int {
        let liked = rowActions.isLiked(thread)
        return thread.agreeNum + (liked && !thread.hasAgree ? 1 : 0) - (!liked && thread.hasAgree ? 1 : 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if let author {
                    AvatarView(url: author.portraitURL, name: author.displayName, size: 36, ring: true)
                    Text(author.displayName)
                        .font(.system(size: 14, weight: .medium))
                        .lineLimit(1)
                }
                Text(item.createdDate.relativeDescription)
                    .font(.system(size: 12))
                    .foregroundStyle(OolongTheme.secondaryText)
                Spacer()
            }

            Text(item.title.isEmpty ? "（无标题）" : item.title)
                .font(.system(size: 16, weight: .bold))
                .lineLimit(2)

            if !item.text.isEmpty {
                Text(item.text)
                    .font(.system(size: 15))
                    .lineLimit(3)
            }

            if !images.isEmpty {
                PreviewImageGrid(images: images, onOpen: onOpenImage)
            }

            HStack(spacing: 18) {
                ForumChip(name: item.forumName)
                ShareLink(item: URL(string: "https://tieba.baidu.com/p/\(item.threadId)")!) {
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
                Button(action: onOpenThread) {
                    HStack(spacing: 4) {
                        Image(systemName: "bubble.right")
                        Text(item.replyNum > 0 ? item.replyNum.abbreviated : "回复").lineLimit(1)
                    }
                    .font(.caption2)
                    .foregroundStyle(OolongTheme.secondaryText)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Button(action: {
                    Task {
                        if let message = await rowActions.agree(thread, account: account) {
                            onError(message)
                        }
                    }
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: rowActions.isLiked(thread) ? "heart.fill" : "heart")
                        Text(shownAgreeNum > 0 ? shownAgreeNum.abbreviated : "点赞").lineLimit(1)
                    }
                    .font(.caption2)
                    .foregroundStyle(rowActions.isLiked(thread) ? OolongTheme.accentText : OolongTheme.secondaryText)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Spacer()
            }
            .padding(.top, 2)
        }
        .padding(.vertical, OolongTheme.rowPadding)
        .contentShape(Rectangle())
        .onTapGesture { onOpenThread() }
    }
}

/// One reply on a profile page: the header, the origin thread's title, and the
/// reply itself in a grey rounded quote card — the layout the upstream
/// screenshots show (title first, "回复：" card under it). Tapping the row
/// opens the thread; the detail page has no scroll-to-the-reply, so it opens
/// at the top.
private struct ProfileReplyRow: View {
    let item: UserPostItem
    let author: TiebaUser?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if let author {
                    AvatarView(url: author.portraitURL, name: author.displayName, size: 36, ring: true)
                    Text(author.displayName)
                        .font(.system(size: 14, weight: .medium))
                        .lineLimit(1)
                }
                Text(item.createdDate.relativeDescription)
                    .font(.system(size: 12))
                    .foregroundStyle(OolongTheme.secondaryText)
                Spacer()
            }

            Text(item.title.isEmpty ? "（无标题）" : item.title)
                .font(.system(size: 16, weight: .bold))
                .lineLimit(2)

            if !item.text.isEmpty {
                Text("回复：\(item.text)")
                    .font(.system(size: 15))
                    .lineLimit(3)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(OolongTheme.inset, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
        }
        .padding(.vertical, OolongTheme.rowPadding)
    }
}

/// One followed forum: avatar 48, name, slogan under it — upstream's
/// UserLikeForumPage row (horizontal 16, vertical 8).
private struct ProfileForumRow: View {
    let forum: ForumSummary

    var body: some View {
        HStack(spacing: 8) {
            AvatarView(url: forum.avatarURL, name: forum.name, size: 48, ring: true)
            VStack(alignment: .leading, spacing: 2) {
                Text(forum.name)
                    .font(.system(size: 16, weight: .medium))
                    .lineLimit(1)
                if !forum.slogan.isEmpty {
                    Text(forum.slogan)
                        .font(.system(size: 14))
                        .foregroundStyle(OolongTheme.secondaryText)
                        .lineLimit(1)
                }
            }
        }
        .padding(.vertical, 8)
    }
}
