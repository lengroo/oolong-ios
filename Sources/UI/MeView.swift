import SwiftUI

/// The account page, the way upstream draws it: the name on the left and the avatar
/// on the right, the stats row, two big cards, and bare-icon menu rows in one
/// continuous column — no grouped sections, no message section, no sign-out row
/// (that lives in Settings now).
struct MeView: View {
    @EnvironmentObject private var account: AccountModel
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var settings = SettingsStore.shared
    @ObservedObject private var router = Router.shared
    @State private var showLogin = false
    @State private var showThemeSelection = false
    @State private var showProfile = false
    @State private var showFollows = false
    @State private var followsFans = false
    @State private var showSignOutConfirm = false
    @State private var statsUser: TiebaUser?
    @State private var storedCount: Int?
    @State private var storedFullPage = false
    @State private var path = NavigationPath()

    /// The counts for the stats row: the profile call's user when it arrived
    /// (its counts were asked for, so they are authoritative even at zero);
    /// otherwise the account's user, but only when it actually carries counts —
    /// a zero there means "not sent", not "none".
    private var stats: TiebaUser? {
        if let statsUser { return statsUser }
        if let user = account.user,
           user.concernNum > 0 || user.fansNum > 0 || user.postNum > 0 {
            return user
        }
        return nil
    }

    /// What the account's own profile currently says, as one comparable
    /// mark: an edit changes it, and the header follows.
    private var ownProfileMark: String {
        guard let user = account.user else { return "" }
        return [user.nameShow, user.portrait, user.intro, String(user.sex)].joined(separator: "\n")
    }

    /// The latest browsed thread, for the 浏览记录 card's subtitle.
    private var latestHistoryTitle: String {
        ThreadHistory.load().first?.title ?? ""
    }

    /// The 收藏 card's subtitle: the first page's count. A full page of 20 may
    /// have more behind it, so it reads "20+条"; a partial page is the whole lot.
    private var storedSubtitle: String {
        guard let storedCount else { return "" }
        return storedFullPage ? "20+条" : "\(storedCount)条"
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if account.isSignedIn {
                        headerSection
                        statsRow
                        bigCards
                        menuSection
                        if account.accounts.count > 1 {
                            accountsSection
                        }
                    } else {
                        loginCard
                        menuSection
                    }
                }
                .padding(16)
                // The floating pill covers this page's last row: the tab
                // bar's 84 pt safe-area inset does not reach this ScrollView
                // on device, so the page carries its own clearance for it.
                .padding(.bottom, 84)
            }
            .background(OolongTheme.background)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        settings.incognito.toggle()
                    } label: {
                        Image(systemName: settings.incognito ? "theatermasks.fill" : "theatermasks")
                            .foregroundStyle(settings.incognito ? OolongTheme.accentText : Color.primary)
                    }
                    .accessibilityLabel(settings.incognito ? "关闭无痕模式" : "开启无痕模式")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        // The moon toggles between forcing dark and forcing light;
                        // back to following the system is in Settings → 外观.
                        settings.appearance = colorScheme == .dark ? 1 : 2
                    } label: {
                        Image(systemName: colorScheme == .dark ? "sun.max" : "moon")
                    }
                    .accessibilityLabel(colorScheme == .dark ? "切换到浅色" : "切换到深色")
                }
            }
            .sheet(isPresented: $showLogin) {
                WebLoginView().environmentObject(account)
            }
            // Tapping 主题选择 goes straight to the theme page itself,
            // not the 外观 list — the preview cards and accent grid live there.
            .navigationDestination(isPresented: $showThemeSelection) {
                ThemeSelectionView()
            }
            .animation(OolongMotion.page, value: showThemeSelection)
            .navigationDestination(isPresented: $showProfile) {
                UserProfileView(uid: account.session?.uidValue ?? 0)
            }
            .animation(OolongMotion.page, value: showProfile)
            .navigationDestination(isPresented: $showFollows) {
                UserFollowsView(uid: account.session?.uidValue ?? 0, initialFans: followsFans)
            }
            .animation(OolongMotion.page, value: showFollows)
            .task {
                await account.refreshUser()
                await loadStats()
            }
            // Edited on the profile page, this page shows it on coming
            // back instead of the copy loadStats fetched earlier.
            .onChange(of: ownProfileMark) { _ in
                guard var stats = statsUser, let edited = account.user else { return }
                stats.nameShow = edited.nameShow
                stats.intro = edited.intro
                stats.sex = edited.sex
                stats.portrait = edited.portrait
                statsUser = stats
            }
            // The floating bar only shows on a tab page: report how deep
            // this tab's stack is, so RootView can slide the bar away.
            .onChange(of: path) { _ in router.tabDepths[3] = path.count }
            .onAppear { router.tabDepths[3] = path.count }
        }
        // Pages slide on upstream's page spring (Motion.page: damping 1, 0.35s),
        // not the system's ease — the push and the pop both follow it.
        .animation(OolongMotion.page, value: path)
        .appFontSize()
    }

    // MARK: - Header

    /// The name on the left (24pt bold) with the intro and a chevron under it,
    /// the 56pt avatar on the right, bottom-aligned. The whole row opens the profile.
    private var headerSection: some View {
        Button {
            showProfile = true
        } label: {
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text(account.user?.displayName ?? account.session?.displayName ?? "已登录")
                            .font(.system(size: 24, weight: .bold))
                            .lineLimit(1)
                        if (stats?.displayIntro ?? "").isEmpty {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(OolongTheme.secondaryText)
                        }
                    }
                    if let intro = stats?.displayIntro, !intro.isEmpty {
                        HStack(spacing: 4) {
                            Text(intro)
                                .font(.subheadline)
                                .foregroundStyle(OolongTheme.secondaryText)
                                .lineLimit(2)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(OolongTheme.secondaryText)
                        }
                    }
                }
                Spacer()
                AvatarView(url: account.user?.portraitURL ?? account.session?.portraitURL, name: account.user?.displayName ?? account.session?.displayName ?? "我", size: 56, ring: true)
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - Stats

    /// 关注 / 粉丝 / 回帖: 28pt numbers over 12pt labels, 32pt apart. Each
    /// opens its own page: 关注 and 粉丝 open the follow/fan lists,
    /// 回帖 opens the profile page, where the account's own posts live.
    private var statsRow: some View {
        HStack(spacing: 32) {
            Button { openFollows(fans: false) } label: {
                statItem(value: stats?.concernNum, label: "关注")
            }
            Button { openFollows(fans: true) } label: {
                statItem(value: stats?.fansNum, label: "粉丝")
            }
            Button { showProfile = true } label: {
                statItem(value: stats?.postNum, label: "回帖")
            }
        }
        .buttonStyle(.plain)
    }

    private func openFollows(fans: Bool) {
        followsFans = fans
        showFollows = true
    }

    private func statItem(value: Int?, label: String) -> some View {
        VStack(spacing: 2) {
            Text(value.map { "\($0)" } ?? "—")
                .font(.system(size: 28, weight: .bold))
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(OolongTheme.secondaryText)
        }
    }

    // MARK: - Cards

    private var bigCards: some View {
        HStack(spacing: 12) {
            bigCard(icon: "bookmark", title: "我的收藏", subtitle: storedSubtitle) {
                ThreadStoreView()
            }
            bigCard(icon: "clock", title: "浏览记录", subtitle: latestHistoryTitle) {
                ThreadHistoryView()
            }
        }
    }

    private func bigCard<Destination: View>(icon: String, title: String, subtitle: String, @ViewBuilder destination: () -> Destination) -> some View {
        NavigationLink(destination: destination) {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 26))
                    .foregroundStyle(Color.primary)
                Text(title)
                    .font(.system(size: 15, weight: .bold))
                // An empty subtitle keeps an empty line, so both cards stay the
                // same height while the count is still loading.
                Text(subtitle.isEmpty ? " " : subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(OolongTheme.secondaryText)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 92, alignment: .leading)
            .padding(14)
            .background(OolongTheme.inset, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Menu

    /// One continuous list, not grouped sections: bare primary-colour icons, 16pt
    /// between icon and text, 14pt bold text, no chevrons except the theme row
    /// (current theme name) and the service centre (external-link icon).
    private var menuSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            if account.isSignedIn {
                menuLink(icon: "heart", title: "我的点赞") {
                    LikedView()
                }
                menuButton(icon: "paintpalette", title: "主题选择", trailing: .themeName) {
                    showThemeSelection = true
                }
                menuLink(icon: "questionmark.circle", title: "服务中心", trailing: .externalLink) {
                    TiebaWebView(url: URL(string: "https://tieba.baidu.com/mo/q/hybrid-main-service/uegServiceCenter")!)
                        .navigationTitle("服务中心")
                        .navigationBarTitleDisplayMode(.inline)
                }
                menuLink(icon: "eye.slash", title: "屏蔽的吧") {
                    DislikedForumsView()
                }
                menuLink(icon: "person.slash", title: "拉黑的用户") {
                    BlackListView()
                }
            }

            Spacer().frame(height: 16)

            menuLink(icon: "arrow.down.circle", title: "离线帖子") {
                OfflineThreadsPage()
            }
            if account.isSignedIn {
                menuLink(icon: "doc.text", title: "草稿箱") {
                    DraftsView()
                }
            }
            menuLink(icon: "gearshape", title: "设置") {
                SettingsView()
            }
            menuLink(icon: "info.circle", title: "关于") {
                AboutView()
            }
        }
    }

    /// What a menu row shows at its right end: nothing, the current theme name
    /// with a chevron, or the external-link mark.
    private enum MenuTrailing {
        case none
        case themeName
        case externalLink
    }

    private func menuLink<Destination: View>(icon: String, title: String, trailing: MenuTrailing = .none, @ViewBuilder destination: () -> Destination) -> some View {
        NavigationLink(destination: destination) {
            menuRowContent(icon: icon, title: title, trailing: trailing)
        }
        .buttonStyle(.plain)
    }

    private func menuButton(icon: String, title: String, trailing: MenuTrailing = .none, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            menuRowContent(icon: icon, title: title, trailing: trailing)
        }
        .buttonStyle(.plain)
    }

    private func menuRowContent(icon: String, title: String, trailing: MenuTrailing) -> some View {
        HStack(spacing: 16) {
            Image(systemName: icon)
                .font(.system(size: 18))
                .foregroundStyle(Color.primary)
                .frame(width: 24)
            Text(title)
                .font(.system(size: 14, weight: .bold))
            Spacer()
            switch trailing {
            case .none:
                EmptyView()
            case .themeName:
                HStack(spacing: 4) {
                    Text(settings.accentName)
                        .font(.subheadline)
                        .foregroundStyle(OolongTheme.secondaryText)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(OolongTheme.secondaryText)
                }
            case .externalLink:
                Image(systemName: "arrow.up.forward.app")
                    .font(.subheadline)
                    .foregroundStyle(OolongTheme.secondaryText)
            }
        }
        .padding(.vertical, 12)
    }

    // MARK: - Accounts

    private var accountsSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("切换账号")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(OolongTheme.inset, in: Capsule())
                .padding(.bottom, 4)
            ForEach(account.accounts) { item in
                Button {
                    account.switchTo(item.id)
                } label: {
                    HStack {
                        Text(item.displayName)
                            .font(.system(size: 14, weight: .bold))
                        Spacer()
                        if item.id == account.session?.id {
                            Image(systemName: "checkmark").foregroundStyle(OolongTheme.emphasis)
                        }
                    }
                    .padding(.vertical, 12)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Signed out

    private var loginCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "person.crop.circle")
                    .font(.system(size: 56, weight: .light))
                    .foregroundStyle(OolongTheme.secondaryText)
                VStack(alignment: .leading, spacing: 4) {
                    Text("未登录")
                        .font(.system(size: 24, weight: .bold))
                    Text("登录后可以使用关注、收藏、签到等功能。")
                        .font(.subheadline)
                        .foregroundStyle(OolongTheme.secondaryText)
                }
            }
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
        }
        .padding(16)
        .background(OolongTheme.inset, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: - Work

    /// The stats and the stored count, from the profile call (which asks the
    /// server for the counts) and the first page of the store.
    private func loadStats() async {
        guard account.isSignedIn, let uid = account.session?.uidValue else { return }
        if let profile = try? await ProtobufAPI.shared.userProfile(uid: uid) {
            statsUser = profile.user
        }
        if let result = try? await FormAPI.shared.threadStore(page: 1) {
            storedCount = result.threads.count
            storedFullPage = result.threads.count >= 20
        }
    }
}

/// The about page: version, build, the client identity, and where the port lives.
/// There is no update check: the port ships as IPAs, not App Store releases, so
/// there is nothing to check against and no red dot to show.
struct AboutView: View {
    var body: some View {
        List {
            Section {
                LabeledContent("版本", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")
                LabeledContent("构建", value: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1")
                LabeledContent("客户端身份", value: TiebaProfile.proto.version)
                Link("GitHub 仓库", destination: URL(string: "https://github.com/lengroo/oolong-ios")!)
                Link("Telegram 频道", destination: URL(string: "https://t.me/fengjimmm")!)
            }
            Section {
                Text("Oolong 的非官方 iOS 移植。贴吧接口随手机会变，出问题时先看帖子页的报错。")
                    .font(.footnote)
                    .foregroundStyle(OolongTheme.secondaryText)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("关于")
        .navigationBarTitleDisplayMode(.inline)
        .modifier(PushDepthReporter())
    }
}
