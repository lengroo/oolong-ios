import SwiftUI

@main
struct OolongApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var account = AccountModel()
    @ObservedObject private var settings = SettingsStore.shared

    init() {
        DiagnosticsStore.installUncaughtExceptionHandler()
        NetworkStatus.shared.start()
        FrameRateManager.shared.apply()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(account)
                .tint(AccentPalette.current)
                .preferredColorScheme(settings.appearance == 1 ? .light : settings.appearance == 2 ? .dark : nil)
                .transaction { transaction in
                    // The app's own toggle and the system setting both count: a user
                    // who turned on Reduce Motion system-wide gets it here too.
                    if settings.reduceMotion || UIAccessibility.isReduceMotionEnabled {
                        transaction.animation = nil
                    }
                }
        }
    }
}

/// The tabs, matching the Android app's main navigation: 首页, 动态, 消息, 我的.
/// The bar itself is not the system tab bar: upstream floats a glass capsule above
/// the content, with search as a separate floating button that opens the search
/// page. There is no TabView underneath either (see the body comment): the four
/// tab pages live in a plain ZStack and only the selected one shows.
struct RootView: View {
    @EnvironmentObject private var account: AccountModel
    @ObservedObject private var settings = SettingsStore.shared
    @ObservedObject private var router = Router.shared
    @State private var tab: Int
    @State private var mountedTabs: Set<Int>

    /// The tab the app opens on, from the 启动时打开 setting: 动态 chosen and
    /// then hidden (or an unknown value) opens on 首页, the way upstream
    /// resolves it. The router starts on the same tab, so the indicator and
    /// the page offsets agree from the first frame.
    private static var didResolveStartTab = false

    init() {
        let settings = SettingsStore.shared
        let start: Int
        switch settings.startTab {
        case "explore": start = settings.hideExplore ? 0 : 1
        case "notification": start = 2
        default: start = 0
        }
        _tab = State(initialValue: start)
        _mountedTabs = State(initialValue: [start])
        // Once only: this initializer runs again whenever the app body
        // re-renders (a settings change does it), and the router must
        // not be pulled back to the start tab from wherever the user is.
        if !Self.didResolveStartTab {
            Self.didResolveStartTab = true
            Router.shared.selectedTab = start
        }
    }
    @State private var showSearch = false
    /// What launch has to say — a login that ran out, a crash last time —
    /// waits in a toast that can be ignored instead of stopping the user
    /// with a sheet or a dialog, the way upstream now does it.
    @State private var launchToast: PendingToast?
    @State private var showRelogin = false
    @State private var showCrashLog = false
    /// The shared namespace for page heroes (upstream's pageHero): an avatar in
    /// a list and the same avatar in the profile it opens fly between each
    /// other through this while the page slides.
    @Namespace private var heroNamespace
    /// The in-progress swipe's translation, owned by this view — not by the
    /// Router. It used to live on Router as a @Published property, and every
    /// drag event then re-rendered all four tab views (they all observe
    /// Router), which dropped frames and made the pages lag the finger and
    /// twitch. A @State here invalidates only this view, so a drag only
    /// moves the offsets.
    @State private var dragOffset: CGFloat = 0
    /// The live gesture translation: a @GestureState resets to zero when
    /// the gesture ends OR is cancelled, which is what catches a swipe the
    /// list's scroll stole mid-gesture (onEnded never fires for it).
    @GestureState private var swipeTranslation: CGFloat = 0

    /// The floating bar only shows on a tab page: when the selected tab has
    /// pushed a page, the bar slides away. Each tab reports its pushed depth
    /// into router.tabDepths.
    private var showBar: Bool { (router.tabDepths[tab] ?? 0) == 0 && router.openPushes.isEmpty }

    private var tabs: [(index: Int, label: String, systemImage: String)] {
        var list: [(index: Int, label: String, systemImage: String)] = [(0, "首页", "house")]
        if !settings.hideExplore {
            list.append((1, "动态", "sparkles"))
        }
        list.append((2, "消息", "bell"))
        list.append((3, "我", "person.crop.circle"))
        return list
    }

    /// A tab's horizontal offset: its place in the tab order relative to the
    /// selected tab, in pages, plus the in-progress swipe's translation. The
    /// selected tab sits at 0; its neighbours sit a page off-screen, so the
    /// content follows the finger while swiping, the way upstream's pager does.
    /// The place is read from router.selectedTab, not the local tab state:
    /// the swipe commit flips selectedTab and resets the offset in one
    /// transaction, so the spring carries the pages straight from where the
    /// finger left them. Reading the local tab instead made the commit first
    /// spring the pages back toward the old tab (its offset still said old)
    /// and then jump a full page when the local state caught up through
    /// onChange — the twitch at the end of every swipe.
    private func tabOffset(_ index: Int) -> CGFloat {
        var order = [0, 1, 2, 3]
        if settings.hideExplore { order.removeAll { $0 == 1 } }
        let width = UIScreen.main.bounds.width
        let current = order.firstIndex(of: router.selectedTab) ?? 0
        let place = order.firstIndex(of: index) ?? 0
        return CGFloat(place - current) * width + dragOffset
    }

    /// The selection indicator's fractional place in the tab order — the
    /// selected tab's place, shifted by the in-progress swipe. Upstream's
    /// FloatingNavBar drives the same value from its lens: it glides to the
    /// new tab on a spring and follows the finger while the pages are
    /// swiped, then springs to the tab they settle on.
    private var indicatorPlace: CGFloat {
        let place = CGFloat(tabs.firstIndex(where: { $0.index == router.selectedTab }) ?? 0)
        return place - dragOffset / UIScreen.main.bounds.width
    }

    /// The tab order, following the pill (动态 drops out when hidden).
    private var order: [Int] { tabs.map { $0.index } }

    /// One page wide: the swipe never moves a tab past its neighbour.
    private var pageWidth: CGFloat { UIScreen.main.bounds.width }

    /// Spring the pages back to the selected tab: the swipe did not commit.
    private func snapBack() {
        withAnimation(.spring(response: 0.3, dampingFraction: 1.0)) {
            dragOffset = 0
        }
    }

    /// Whether the selected tab is on its root page: only then does a swipe
    /// switch tabs. A pushed page owns the swipe — it must pop back, not
    /// switch tabs — so this gate belongs on both ends of the gesture: the
    /// onChanged gate alone only stops the pages following the finger, and a
    /// swipe that travelled far enough still committed in onEnded.
    private var isAtTabRoot: Bool {
        (router.tabDepths[router.selectedTab] ?? 0) == 0 && router.openPushes.isEmpty
    }

    /// The tab swipe, on the pager itself — the way upstream's pager owns
    /// the gesture. It runs alongside the lists' scroll, so vertical
    /// scrolling is untouched; only a clearly horizontal, far-enough swipe
    /// moves. minimumDistance must stay above zero: at 0 the drag claims
    /// the touch the moment it lands, so no tap and no vertical scroll ever
    /// reaches the list or a button (build 18 broke both). At 10 a tap never
    /// reaches the threshold and the list still gets its scroll.
    private var swipeGesture: some Gesture {
        DragGesture(minimumDistance: 10)
            .updating($swipeTranslation) { value, state, _ in
                state = value.translation.width
            }
            .onChanged { value in
                // Only the tab's root page swipes: a pushed page must stay on
                // the system's back gesture. The depth rule is the same one
                // that hides the floating bar.
                guard isAtTabRoot else { return }
                // The sub-page swipe owns the gesture on tabs that have
                // sub-pages (动态, 消息) while the "滑动切换标签页" setting
                // is off: without this, one swipe would switch both the
                // sub-page and the main tab.
                guard settings.swipeSwitchesTab || (router.selectedTab != 1 && router.selectedTab != 2) else { return }
                let dx = value.translation.width
                let dy = value.translation.height
                // The swipe locks to horizontal once it starts: before it
                // starts, the drag must be more horizontal than vertical,
                // or the list keeps the touch for its scroll; after it
                // starts, the page keeps following the finger even if the
                // finger drifts diagonally.
                let dragging = dragOffset != 0
                guard dragging || abs(dx) > abs(dy) else { return }
                guard let current = order.firstIndex(of: router.selectedTab) else { return }
                let targetIndex = dx < 0 ? current + 1 : current - 1
                guard targetIndex >= 0, targetIndex < order.count else {
                    // Past the first or last tab: resist a little and spring
                    // back, instead of moving nowhere at all.
                    dragOffset = dx * 0.2
                    return
                }
                dragOffset = max(-pageWidth, min(pageWidth, dx))
            }
            .onEnded { value in
                // A pushed page owns the swipe: it must pop, not switch tabs.
                guard isAtTabRoot else {
                    snapBack()
                    return
                }
                guard settings.swipeSwitchesTab || (router.selectedTab != 1 && router.selectedTab != 2) else {
                    snapBack()
                    return
                }
                // A fling commits on its predicted end, not just on how far
                // the finger travelled: a quick flick over a short distance
                // still moves to the next tab, the way upstream's pager does.
                // The settle keeps the finger's velocity (interactive spring)
                // instead of a fixed 0.25s ease, so the motion continues from
                // where the finger left it.
                let predictedDx = value.predictedEndTranslation.width
                let predictedDy = value.predictedEndTranslation.height
                guard abs(predictedDx) > 60, abs(predictedDx) > abs(predictedDy),
                      let current = order.firstIndex(of: router.selectedTab) else {
                    // Not far enough, or not horizontal: snap back.
                    snapBack()
                    return
                }
                let targetIndex = predictedDx < 0 ? current + 1 : current - 1
                guard targetIndex >= 0, targetIndex < order.count else {
                    // Past the first or last tab: snap back.
                    snapBack()
                    return
                }
                // Commit: flip the tab and reset the offset in the same
                // transaction, so the spring carries the pages from where
                // the finger left them to their settled places.
                withAnimation(.interactiveSpring(response: 0.35, dampingFraction: 0.9, blendDuration: 0)) {
                    router.selectedTab = order[targetIndex]
                    dragOffset = 0
                }
            }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            // The four tabs, kept alive once visited. A TabView is deliberately
            // not used here: it brings the system tab bar with it, and the bar's
            // glass background keeps rendering as a blurred band under the
            // floating pill even when the bar itself is hidden
            // (.toolbar(.hidden, for: .tabBar) does not remove it on this iOS).
            // A plain switch would destroy a tab's state on every leave, so the
            // tabs stay mounted once visited. Each sits a page off-screen by
            // its place in the tab order and only the selected one is
            // hit-testable; a swipe offsets them so the content follows the
            // finger, the way upstream's pager does.
            ZStack {
                if mountedTabs.contains(0) {
                    ForumHomeView()
                        .offset(x: tabOffset(0))
                        .allowsHitTesting(tab == 0)
                }
                if !settings.hideExplore, mountedTabs.contains(1) {
                    ExploreView()
                        .offset(x: tabOffset(1))
                        .allowsHitTesting(tab == 1)
                }
                if mountedTabs.contains(2) {
                    MessageView()
                        .offset(x: tabOffset(2))
                        .allowsHitTesting(tab == 2)
                }
                if mountedTabs.contains(3) {
                    MeView()
                        .offset(x: tabOffset(3))
                        .allowsHitTesting(tab == 3)
                }
            }
            // No animation modifier here: a tab change animates only at its
            // source — the swipe commit settles with the finger's velocity
            // in swipeGesture (and the sub-page fall-throughs carry their
            // own spring). A tap switches the pages instantly; only the
            // indicator glides, on its quicker spring (see the capsule
            // below). A value-based animation here would fight the swipe's
            // spring on every commit, and would put the tap's slide back.
            // The pill floats over the content, so the lists need room at the
            // bottom or their last row would slide underneath it.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Color.clear.frame(height: 84)
            }
            // The swipe lives on the pager, not on a tab's list: a gesture
            // on the list is starved by the scroll view, which delays
            // touches to its content until it decides the touch is not a
            // vertical scroll — the page then sits still and jumps to catch
            // up instead of following the finger.
            .simultaneousGesture(swipeGesture)
            .onChange(of: swipeTranslation) { value in
                // The gesture state reset to zero: the swipe ended or was
                // cancelled. If onEnded already settled it, the offset is
                // already zero and there is nothing to do. If the offset is
                // still non-zero, onEnded never ran (the gesture was
                // cancelled, e.g. the list's scroll took the touch) — spring
                // the pages back to the selected tab instead of leaving
                // them stranded mid-offset.
                guard value == 0, dragOffset != 0 else { return }
                snapBack()
            }

            // Liquid Glass bar (geometry from Nagram-iOS, NextAlone/Nagram-iOS): a glass pill with a
            // thin border, a sliding selection indicator behind the active tab,
            // and a matching glass search circle.
            HStack(spacing: 8) {
                HStack(spacing: 2) {
                    ForEach(tabs, id: \.index) { item in
                        tabButton(item)
                    }
                }
                .padding(4)
                .background {
                    // Upstream's FloatingNavBar selection indicator: a 12%
                    // emphasis capsule behind the selected tab. It follows
                    // the finger while the pages are swiped (indicatorPlace
                    // is the lens value) and settles on the swipe's spring;
                    // on a tap it glides to the new tab on the quicker
                    // glide spring while the pages switch instantly. The
                    // pill's own layout never animates, only this capsule
                    // moves. Clamped to the end tabs so it never pokes out
                    // of the pill when a swipe resists past an end.
                    GeometryReader { geo in
                        let width = geo.size.width
                        let count = CGFloat(max(tabs.count, 1))
                        let buttonWidth = (width - 8 - 2 * (count - 1)) / count
                        let place = min(max(indicatorPlace, 0), count - 1)
                        Capsule()
                            .fill(Color.clear)
                            .frame(width: buttonWidth, height: 56)
                            .modifier(LiquidGlassSurface(shape: Capsule(), style: .indicator))
                            .offset(x: 4 + place * (buttonWidth + 2), y: 4)
                            .animation(OolongMotion.glide, value: router.selectedTab)
                    }
                    .allowsHitTesting(false)
                }
                .modifier(LiquidGlassSurface(shape: Capsule(), style: .bar))
                // The active-state change must not animate the bar's layout:
                // an animated font-weight change squeezes the buttons and the
                // labels wrap to two lines mid-switch.
                .animation(nil, value: tab)

                if !settings.searchAtTop {
                    Button {
                        showSearch = true
                    } label: {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundStyle(Color.primary)
                            .frame(width: 64, height: 64)
                            .modifier(LiquidGlassSurface(shape: Circle(), style: .bar, interactive: true))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("搜索")
                }
            }
            .modifier(LiquidGlassContainer())
            // A horizontal drag that starts on the bar itself switches tabs
            // too (the indicator follows): the bar sits above the pager, so
            // without this the touch never reaches the pager's gesture.
            // minimumDistance 10 keeps taps on the buttons untouched.
            .simultaneousGesture(swipeGesture)
            .padding(.horizontal, 16)
            .padding(.bottom, 6)
            // The bar only belongs on a tab page: once a tab pushes a page
            // (forum, thread, profile, settings...), it slides away so the
            // pushed page has the whole screen, the way upstream does.
            .opacity(showBar ? 1 : 0)
            .offset(y: showBar ? 0 : 120)
            .allowsHitTesting(showBar)
            .animation(.easeInOut(duration: 0.25), value: showBar)
        }
        .environment(\.heroNamespace, heroNamespace)
        .task {
            if DiagnosticsStore.shared.crashedLastLaunch {
                launchToast = PendingToast(
                    text: "上次启动崩溃了",
                    buttonTitle: "查看",
                    action: { showCrashLog = true }
                )
            }
            await account.refreshUser()
        }
        .onChange(of: account.sessionInvalid) { invalid in
            guard invalid else { return }
            launchToast = PendingToast(
                text: "登录已失效",
                buttonTitle: "重新登录",
                action: {
                    account.sessionInvalid = false
                    showRelogin = true
                },
                onExpire: { account.sessionInvalid = false }
            )
        }
        .actionToast($launchToast, bottomPadding: 96)
        .sheet(isPresented: $showRelogin) {
            WebLoginView(notice: "登录已失效，请重新登录").environmentObject(account)
        }
        .sheet(isPresented: $showCrashLog) {
            NavigationStack {
                DiagnosticsView()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭") { showCrashLog = false }
                        }
                    }
            }
        }
        .fullScreenCover(isPresented: $showSearch) {
            SearchView(onClose: { showSearch = false })
        }
        .onOpenURL { url in
            if let link = DeepLink.parse(url) {
                router.open(link)
            }
        }
        .onChange(of: router.selectedTab) { value in
            if tab != value { tab = value }
        }
        .onAppear {
            // The neighbours are mounted from the start, not only when the
            // tab changes: on a fresh launch the first swipe would otherwise
            // build the incoming tab mid-gesture, which hitches it.
            mountNeighbours(of: tab)
        }
        .onChange(of: tab) { value in
            mountNeighbours(of: value)
        }
        // Hiding 动态 while it is selected leaves a blank tab: the selection
        // would point at a tab that no longer exists, so move back to 首页.
        .onChange(of: settings.hideExplore) { value in
            // The router moves too: tabOffset and the indicator read
            // router.selectedTab, so moving only the local tab left the
            // pages offset to a tab that no longer exists.
            if value && tab == 1 {
                tab = 0
                router.selectedTab = 0
            }
        }
    }

    /// Keep a tab and its neighbours mounted, the way a pager keeps the
    /// pages beside the one in view: the next swipe then has nothing to
    /// build, so it starts without a hitch.
    private func mountNeighbours(of value: Int) {
        mountedTabs.insert(value)
        let order = tabs.map { $0.index }
        if let place = order.firstIndex(of: value) {
            if place > 0 { mountedTabs.insert(order[place - 1]) }
            if place + 1 < order.count { mountedTabs.insert(order[place + 1]) }
        }
    }

    /// One tab in the floating pill. Tapping the tab that is already selected
    /// reloads its feed, the way upstream's does.
    private func tabButton(_ item: (index: Int, label: String, systemImage: String)) -> some View {
        // The colour follows the indicator, not the committed tab: while a
        // swipe is in progress the tab under the indicator lights up, the
        // way upstream's highlighted item does (lens.value.roundToInt()).
        let place = tabs.firstIndex(where: { $0.index == item.index }) ?? 0
        let active = Int(indicatorPlace.rounded()) == place
        return Button {
            if tab == item.index {
                router.reselectedTab = item.index
                router.reselectCount += 1
            } else {
                // A tap switches the pages straight to the tab, with no
                // animation; the indicator still glides over, on its
                // quicker spring. Swiping still animates (its commit
                // settles on the interactive spring in swipeGesture).
                tab = item.index
                router.selectedTab = item.index
            }
        } label: {
            VStack(spacing: 2) {
                ZStack(alignment: .topTrailing) {
                    if item.index == 3, account.isSignedIn,
                       let url = account.user?.portraitURL ?? account.session?.portraitURL {
                        AvatarView(url: url, name: account.user?.displayName ?? "我", size: 24, ring: true)
                    } else {
                        Image(systemName: item.systemImage)
                            .font(.system(size: 24, weight: active ? .semibold : .regular))
                    }
                    if item.index == 2, unreadCount > 0 {
                        CountPill(count: unreadCount)
                            .offset(x: 10, y: -6)
                    }
                }
                Text(item.label)
                    .font(.system(size: 10, weight: active ? .semibold : .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(active ? OolongTheme.emphasis : OolongTheme.secondaryText)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .frame(height: 56)
            .contentShape(Rectangle())
        }
        // Equal-width buttons that fill the pill: a content-sized button lets
        // a semibold label wrap to two lines and the whole pill grows taller.
        .frame(maxWidth: .infinity)
        .buttonStyle(.plain)
        .accessibilityLabel(item.label)
    }

    private var unreadCount: Int {
        guard let reminder = account.reminder else { return 0 }
        return reminder.replyMe + reminder.atMe + reminder.agreeMe
    }
}

/// Liquid Glass surface for the floating bar. On iOS 26 (and built with a
/// compiler/SDK that knows the symbols — Swift 6.2 / Xcode 26) the pill,
/// search circle and selection indicator are real Liquid Glass; everywhere
/// else they fall back to a pseudo-glass treatment (layered material,
/// specular sheen, gradient rim) approximating the same look. The compiler guard matters: `#available` alone
/// does not hide a missing SDK symbol from an older toolchain, and CI may
/// still be on one — there the glass code is not compiled at all and the
/// fallback is what ships.
private struct LiquidGlassSurface<S: Shape>: ViewModifier {
    enum Style { case bar, indicator }
    let shape: S
    let style: Style
    var interactive: Bool = false

    @ViewBuilder
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            // The glass is a background shape behind the content, never a
            // layer over it: glassEffect applied to the pill itself (which
            // contains the tab buttons) swallowed every tap and drag on
            // the bar (build 51). Behind the content and out of hit
            // testing, the buttons and the bar's drag gesture own touches.
            switch style {
            case .bar:
                content.background {
                    shape.fill(.clear)
                        .glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
                        .allowsHitTesting(false)
                }
            case .indicator:
                // The selected tab's lens: tinted glass, the way the system
                // tab bar marks its selection. No glow, no extra animation —
                // the glide spring that already moves it does the work.
                content.background {
                    shape.fill(.clear)
                        .glassEffect(.regular.tint(OolongTheme.emphasis.opacity(0.28)), in: shape)
                        .allowsHitTesting(false)
                }
            }
        } else {
            fallback(content)
        }
        #else
        fallback(content)
        #endif
    }

    /// Pseudo Liquid Glass for iOS < 26 (rob: 旧系统做个伪液态玻璃）:
    /// layered ultra-thin blur, a specular sheen falling from the top edge,
    /// a bright gradient rim that catches light at the top and fades at the
    /// bottom, and a faint darkening at the lower edge for the refraction
    /// illusion. All static gradients over the system material — no extra
    /// blur passes, nothing recalculated per frame, no glow.
    @ViewBuilder
    private func fallback(_ content: Content) -> some View {
        switch style {
        case .bar:
            content
                .background(.ultraThinMaterial, in: shape)
                .overlay {
                    shape.fill(
                        LinearGradient(
                            stops: [
                                .init(color: .white.opacity(0.28), location: 0),
                                .init(color: .white.opacity(0.06), location: 0.38),
                                .init(color: .clear, location: 0.62),
                                .init(color: .black.opacity(0.05), location: 1),
                            ],
                            startPoint: .top, endPoint: .bottom
                        )
                    )
                    .allowsHitTesting(false)
                }
                .overlay {
                    shape.stroke(
                        LinearGradient(
                            colors: [.white.opacity(0.65), .white.opacity(0.18), Color.primary.opacity(0.10)],
                            startPoint: .top, endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
                    .allowsHitTesting(false)
                }
                .shadow(color: .black.opacity(0.14), radius: 12, y: 4)
        case .indicator:
            content
                .background(OolongTheme.emphasis.opacity(0.14), in: shape)
                .overlay {
                    shape.fill(
                        LinearGradient(
                            stops: [
                                .init(color: .white.opacity(0.38), location: 0),
                                .init(color: .white.opacity(0.10), location: 0.45),
                                .init(color: .clear, location: 1),
                            ],
                            startPoint: .top, endPoint: .bottom
                        )
                    )
                    .allowsHitTesting(false)
                }
                .overlay {
                    shape.stroke(
                        LinearGradient(
                            colors: [.white.opacity(0.55), .white.opacity(0.12)],
                            startPoint: .top, endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
                    .allowsHitTesting(false)
                }
        }
    }
}

/// Groups the pill and the search circle in one GlassEffectContainer so the
/// two glass shapes refract and morph as a set, per Liquid Glass guidance.
/// A no-op where glass is unavailable.
private struct LiquidGlassContainer: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: 8) { content }
        } else {
            content
        }
        #else
        content
        #endif
    }
}
