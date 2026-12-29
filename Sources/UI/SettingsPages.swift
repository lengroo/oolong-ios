import SwiftUI
import UniformTypeIdentifiers

/// Applies the chosen text size, or nothing when the system size is followed.
/// The four tab roots call this so the size reaches every page pushed from them.
extension View {
    @ViewBuilder
    func appFontSize() -> some View {
        if let category = SettingsStore.shared.effectiveSizeCategory {
            self.environment(\.sizeCategory, category)
        } else {
            self
        }
    }
}

// MARK: - 外观

/// 外观：主题选择、搜索栏、楼中楼、字体大小和界面效果的入口 — upstream's
/// CustomSettingsPage (settings/custom). Android-only rows are left out:
/// 语言由 iOS 系统按应用管理；应用图标没有可换的备选包，动态取色是 Android
/// Monet（需要 Material tonal palette 生成）；界面风格与材质是悬浮条本身
/// （OolongApp.swift）；通透度要全站半透明主题；预测性返回是 Android 系统
/// 手势；左右滑动切换页面的开关要改 Components.swift 里的手势，这轮没动
/// 那个文件。刷新率是 iOS 才有的，留在页面底部。
struct AppearanceSettingsView: View {
    @ObservedObject private var settings = SettingsStore.shared

    /// The font size as the appearance page shows it: following the system,
    /// or the percentage chosen — upstream's fontSizeValue (CustomSettingsPage.kt).
    private var fontSizeValue: String {
        settings.fontScaleFollowSystem ? "跟随系统" : "\(Int((settings.fontScale * 100).rounded()))%"
    }

    var body: some View {
        Form {
            Section {
                NavigationLink {
                    ThemeSelectionView()
                } label: {
                    HStack {
                        Text("主题选择")
                        Spacer()
                        Text(settings.accentName)
                            .foregroundStyle(OolongTheme.secondaryText)
                    }
                }
            } header: {
                Text("主题")
            }

            Section {
                NavigationLink {
                    SearchPlacementView()
                } label: {
                    HStack {
                        Text("搜索栏")
                        Spacer()
                        Text(settings.searchAtTop ? "首页顶部" : "底栏旁")
                            .foregroundStyle(OolongTheme.secondaryText)
                    }
                }
                Picker("楼中楼样式", selection: $settings.subPostStyle) {
                    Text("时间线").tag("timeline")
                    Text("经典").tag("classic")
                }
                if settings.subPostStyle == "timeline" {
                    Toggle("默认收起楼中楼", isOn: $settings.subPostsCollapsed)
                }
            } footer: {
                Text("时间线把回复直接展开在楼层下；经典把回复收到一个单独的页面里。")
            }

            Section {
                NavigationLink {
                    FontSizeView()
                } label: {
                    HStack {
                        Text("字体大小")
                        Spacer()
                        Text(fontSizeValue)
                            .foregroundStyle(OolongTheme.secondaryText)
                    }
                }
            } header: {
                Text("字体与图标")
            }

            Section {
                Toggle("减弱动态效果", isOn: $settings.reduceMotion)
            } header: {
                Text("界面效果")
            }

            // Only where the screen can do it: on a 60Hz display the
            // choice changes nothing, so it is not offered.
            if UIScreen.main.maximumFramesPerSecond > 60 {
            Section {
                Picker("刷新率", selection: $settings.frameRate) {
                    Text("120Hz").tag(120)
                    Text("60Hz").tag(60)
                }
                .pickerStyle(.segmented)
            } footer: {
                Text("仅在支持 ProMotion 的设备上生效；低电量模式下系统会强制 60Hz。")
            }
            }
        }
        .navigationTitle("外观")
        .navigationBarTitleDisplayMode(.inline)
        .modifier(PushDepthReporter())
    }
}

/// The theme page: light/dark/system preview cards, the dark background, the
/// accent grid and the colour style — upstream's AppThemePage (settings/theme).
/// Reached from 外观 → 主题选择 and from 我 → 主题选择. Monet, the system
/// wallpaper swatch and the wallpaper switch are Android-only and stay out,
/// the way build 17 left them.
struct ThemeSelectionView: View {
    @ObservedObject private var settings = SettingsStore.shared
    @State private var showCustomColor = false
    @Namespace private var appearanceMark

    /// The colour-style description under the theme section, upstream's strings.
    private var colorStyleDescription: String {
        settings.colorStyle == "bright" ? "主题色用于界面各处" : "以黑白为主，主题色只作点缀"
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    AppearanceOption(name: "浅色", selected: settings.appearance == 1, markNamespace: appearanceMark) {
                        withAnimation(OolongMotion.glide) { settings.appearance = 1 }
                    } preview: {
                        HomePreview(colors: .light(settings: settings))
                    }
                    AppearanceOption(name: "深色", selected: settings.appearance == 2, markNamespace: appearanceMark) {
                        withAnimation(OolongMotion.glide) { settings.appearance = 2 }
                    } preview: {
                        HomePreview(colors: .dark(settings: settings))
                    }
                    AppearanceOption(name: "跟随系统", selected: settings.appearance == 0, markNamespace: appearanceMark) {
                        withAnimation(OolongMotion.glide) { settings.appearance = 0 }
                    } preview: {
                        ZStack {
                            HomePreview(colors: .light(settings: settings))
                            HomePreview(colors: .dark(settings: settings))
                                .clipShape(LowerRightHalf())
                        }
                    }
                }
                if settings.appearance != 1 {
                Picker("深色背景", selection: $settings.darkTheme) {
                    Text("静谧蓝").tag("blue_dark")
                    Text("深邃灰").tag("grey_dark")
                    Text("纯黑").tag("amoled_dark")
                }
                }
            } header: {
                Text("外观")
            }

            Section {
                AccentGrid(onCustom: { showCustomColor = true })
                Picker("配色风格", selection: $settings.colorStyle) {
                    Text("素雅").tag("plain")
                    Text("明快").tag("bright")
                }
            } header: {
                Text("主题色")
            } footer: {
                Text(colorStyleDescription)
            }
        }
        .navigationTitle("主题选择")
        .navigationBarTitleDisplayMode(.inline)
        .modifier(PushDepthReporter())
        .sheet(isPresented: $showCustomColor) {
            CustomColorSheet()
        }
    }
}

/// The text size page: a thread and one of its floors at the size being
/// chosen, a follow-the-system switch, and a slider over upstream's nine
/// TextScale steps. The choice is a draft until the page is left, so the app
/// isn't laid out again at every step — upstream's FontSizePage (settings/custom).
struct FontSizeView: View {
    @ObservedObject private var settings = SettingsStore.shared

    /// Upstream's TextScale.Steps (designsystem/theme/TextScale.kt:26).
    static let steps: [Double] = [0.8, 0.9, 1.0, 1.1, 1.2, 1.35, 1.5, 1.75, 2.0]
    static let stepNames = ["特小", "较小", "默认", "稍大", "大", "更大", "很大", "超大", "最大"]

    @State private var followSystem: Bool
    @State private var step: Int

    init() {
        let store = SettingsStore.shared
        _followSystem = State(initialValue: store.fontScaleFollowSystem)
        _step = State(initialValue: Self.nearestStep(to: store.fontScale))
    }

    /// The system's own size, from the body's preferred size at the
    /// application's category: iOS exposes no scale factor directly, so it is
    /// read off the font itself (17pt is the unscaled body size).
    private var systemScale: Double {
        let traits = UITraitCollection(preferredContentSizeCategory: UIApplication.shared.preferredContentSizeCategory)
        return Double(UIFont.preferredFont(forTextStyle: .body, compatibleWith: traits).pointSize) / 17.0
    }

    /// The step nearest a scale — upstream's TextScale.stepOf.
    private static func nearestStep(to scale: Double) -> Int {
        steps.indices.min(by: { abs(steps[$0] - scale) < abs(steps[$1] - scale) }) ?? 2
    }

    /// Where a scale falls along the steps, between two of them if it isn't
    /// one — upstream's positionOf (FontSizePage.kt).
    private func positionOf(_ scale: Double) -> Double {
        let steps = Self.steps
        if scale <= steps.first! { return 0 }
        if scale >= steps.last! { return Double(steps.count - 1) }
        let upper = steps.firstIndex { $0 >= scale }!
        let lower = upper - 1
        return Double(lower) + (scale - steps[lower]) / (steps[upper] - steps[lower])
    }

    private var draftScale: Double { followSystem ? systemScale : Self.steps[step] }

    private var valueLabel: String {
        if followSystem { return "跟随系统 · \(Int((systemScale * 100).rounded()))%" }
        return "\(Self.stepNames[step]) · \(Int((Self.steps[step] * 100).rounded()))%"
    }

    var body: some View {
        Form {
            Section {
                FontSizePreview(scale: draftScale)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            Section {
                Toggle("跟随系统", isOn: $followSystem)
            } footer: {
                Text("系统当前 \(Int((systemScale * 100).rounded()))%")
            }
            if !followSystem {
            Section {
                VStack(spacing: 4) {
                    HStack {
                        Text("字体大小")
                        Spacer()
                        Text(valueLabel)
                            .foregroundStyle(OolongTheme.secondaryText)
                    }
                    HStack(spacing: 12) {
                        Text("A")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(OolongTheme.secondaryText)
                        FontSizeSlider(
                            last: Self.steps.count - 1,
                            systemPosition: positionOf(systemScale),
                            followSystem: $followSystem,
                            step: $step
                        )
                        Text("A")
                            .font(.system(size: 21, weight: .bold))
                            .foregroundStyle(OolongTheme.secondaryText)
                    }
                    FontSizeTicks(systemAt: positionOf(systemScale) / Double(Self.steps.count - 1))
                        .padding(.horizontal, 14)
                }
                .padding(.vertical, 4)
            }
            }
        }
        .navigationTitle("字体大小")
        .navigationBarTitleDisplayMode(.inline)
        .modifier(PushDepthReporter())
        .onDisappear { save() }
    }

    /// Save the draft on leaving, the way upstream's leave() does.
    private func save() {
        if settings.fontScaleFollowSystem != followSystem || settings.fontScale != Self.steps[step] {
            settings.fontScaleFollowSystem = followSystem
            settings.fontScale = Self.steps[step]
        }
    }
}

/// The font-size slider, drawn and dragged by hand. The stock SwiftUI Slider
/// inside a Form barely moves: the list's scroll gesture wins the drag, and a
/// stepped slider whose value sits off its grid (the system's 124% between two
/// steps) snaps the knob back while the finger is still moving. Upstream's own
/// Slider is custom for the same reason: the knob follows the finger while
/// held, and only the committed value snaps to a step.
private struct FontSizeSlider: View {
    /// The last step, so the steps are 0...last.
    let last: Int
    /// Where the system's size falls along the steps, 0...last.
    let systemPosition: Double
    /// Whether the size follows the system (the knob then stands at the system position).
    @Binding var followSystem: Bool
    /// The step the knob stands on when it is not being dragged.
    @Binding var step: Int

    /// The knob's place along the track, 0...1, while it is being dragged; nil otherwise.
    @State private var dragFraction: Double?
    /// The last step a tick haptic played for, so a drag plays one per step.
    @State private var hapticStep: Int?

    private var shownFraction: Double {
        if let dragFraction { return dragFraction }
        let position = followSystem ? systemPosition : Double(step)
        return position / Double(last)
    }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let knobDiameter: CGFloat = 28
            let travel = max(width - knobDiameter, 1)
            let centerX = knobDiameter / 2 + shownFraction * travel
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(OolongTheme.secondaryText.opacity(0.3))
                    .frame(height: 4)
                Capsule()
                    .fill(OolongTheme.accent)
                    .frame(width: max(centerX, knobDiameter / 2), height: 4)
                Circle()
                    .fill(Color.white)
                    .frame(width: knobDiameter, height: knobDiameter)
                    .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                    .offset(x: centerX - knobDiameter / 2)
            }
            .frame(height: 28)
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let fraction = min(max((value.location.x - knobDiameter / 2) / travel, 0), 1)
                        dragFraction = fraction
                        let nextStep = min(max(Int((fraction * Double(last)).rounded()), 0), last)
                        if nextStep != step {
                            step = nextStep
                            if hapticStep != nextStep {
                                hapticStep = nextStep
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            }
                        }
                        if followSystem { followSystem = false }
                    }
                    .onEnded { _ in
                        dragFraction = nil
                        hapticStep = nil
                    }
            )
            .accessibilityLabel("字体大小")
            .accessibilityAdjustableAction { direction in
                followSystem = false
                switch direction {
                case .increment: step = min(step + 1, last)
                case .decrement: step = max(step - 1, 0)
                @unknown default: break
                }
            }
        }
        .frame(height: 28)
    }
}

/// A tick under each step, a longer one under the default, and the word for
/// the system's size under where it is — upstream's Ticks (FontSizePage.kt).
private struct FontSizeTicks: View {
    /// Where the system's size falls along the steps, 0...1.
    let systemAt: Double

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .topLeading) {
                ForEach(0..<9, id: \.self) { i in
                    Capsule()
                        .fill(Color.primary.opacity(i == 2 ? 0.4 : 0.2))
                        .frame(width: 2, height: i == 2 ? 8 : 4)
                        .offset(x: w * Double(i) / 8 - 1)
                }
                Text("系统")
                    .font(.system(size: 11))
                    .foregroundStyle(OolongTheme.secondaryText)
                    .offset(x: max(0, min(w - 24, w * systemAt - 12)), y: 12)
            }
        }
        .frame(height: 28)
    }
}

/// A thread in a list and a floor of it, as they show at the size being
/// chosen — upstream's FontSizePreview (FontSizePage.kt). Only a picture:
/// taps do nothing. The text uses semantic fonts so it follows the draft
/// size; the preview runs on past its box, fading out at the bottom.
private struct FontSizePreview: View {
    let scale: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                Circle()
                    .fill(OolongTheme.inset)
                    .frame(width: 36, height: 36)
                    .overlay(
                        Image(systemName: "person.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(OolongTheme.secondaryText)
                    )
                VStack(alignment: .leading, spacing: 2) {
                    Text("我").font(.headline)
                    Text("刚刚").font(.caption).foregroundStyle(OolongTheme.secondaryText)
                }
                Spacer()
            }
            Text("字大一点看帖更舒服")
                .font(.headline)
                .padding(.top, 8)
            Text("拖动下面的滑块，这里会跟着变。离开这个页面后，整个应用都会用新的大小。")
                .font(.body)
                .padding(.top, 4)
            HStack(spacing: 16) {
                Text("Oolong吧")
                    .font(.subheadline)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(OolongTheme.inset, in: Capsule())
                Spacer()
                Label("分享", systemImage: "square.and.arrow.up").font(.subheadline)
                Label("1", systemImage: "text.bubble").font(.subheadline)
                Label("点赞", systemImage: "heart").font(.subheadline)
            }
            .foregroundStyle(OolongTheme.secondaryText)
            .padding(.top, 10)
            Divider().padding(.vertical, 12)
            HStack(spacing: 8) {
                Text("Oolong").font(.headline)
                Text("2L").font(.caption).foregroundStyle(OolongTheme.secondaryText)
            }
            Text("顶栏、底栏和标签里的字不会无限变大，免得放不下。")
                .font(.body)
                .padding(.top, 4)
            HStack {
                Text("刚刚").font(.caption).foregroundStyle(OolongTheme.secondaryText)
                Spacer()
                Image(systemName: "heart").foregroundStyle(OolongTheme.secondaryText)
            }
            .padding(.top, 6)
            HStack(alignment: .top, spacing: 8) {
                Circle()
                    .fill(OolongTheme.inset)
                    .frame(width: 28, height: 28)
                    .overlay(
                        Image(systemName: "person.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(OolongTheme.secondaryText)
                    )
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text("我").font(.subheadline).fontWeight(.semibold)
                        Text("楼主")
                            .font(.caption)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(OolongTheme.emphasisSoft)
                            .foregroundStyle(OolongTheme.emphasis)
                    }
                    Text("拖动下面的滑块，这里会跟着变。离开这个页面后，整个应用都会用新的大小。")
                        .font(.subheadline)
                }
            }
            .padding(.top, 10)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(OolongTheme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(OolongTheme.separator, lineWidth: 1))
        .overlay(alignment: .bottom) {
            LinearGradient(colors: [OolongTheme.card.opacity(0), OolongTheme.card], startPoint: .top, endPoint: .bottom)
                .frame(height: 40)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .environment(\.sizeCategory, SettingsStore.sizeCategory(for: scale))
        .frame(height: 340, alignment: .top)
        .clipped()
    }
}

/// The fixed colours one preview card draws with. The light card always draws
/// the light values, the dark card always the chosen dark theme — the cards
/// show both appearances side by side, so they cannot use the trait-resolved
/// tokens.
private struct ThemePreviewColors {
    let background: Color
    let card: Color
    let searchField: Color
    let chip: Color
    let topBarContent: Color
    let text: Color
    let textSecondary: Color
    let accent: Color
    let emphasis: Color

    static func light(settings: SettingsStore) -> ThemePreviewColors {
        let accent = AccentPalette.current
        let grey = Color(red: 0xF8 / 255, green: 0xF8 / 255, blue: 0xF8 / 255)
        return ThemePreviewColors(
            background: .white, card: .white,
            searchField: grey, chip: grey,
            topBarContent: .black,
            text: .black.opacity(0.87), textSecondary: .black.opacity(0.60),
            accent: accent,
            emphasis: settings.colorStyle == "bright" ? accent : .black)
    }

    static func dark(settings: SettingsStore) -> ThemePreviewColors {
        let surfaces = OolongTheme.darkPalette(settings.darkTheme)
        let text = Color(red: 0xEE / 255, green: 0xEE / 255, blue: 0xEE / 255)
        return ThemePreviewColors(
            background: surfaces.background, card: surfaces.card,
            searchField: surfaces.searchField, chip: surfaces.chip,
            topBarContent: text,
            text: text.opacity(0.87), textSecondary: text.opacity(0.60),
            accent: OolongTheme.darkAccent,
            emphasis: OolongTheme.emphasis(forDark: true))
    }
}

/// A home page in miniature: the title, the search field, the tabs, two posts
/// and the bottom bar. Upstream's HomePreview, in the preview's own colours.
private struct HomePreview: View {
    let colors: ThemePreviewColors

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let contentW = w - 16
            let cardW = contentW - 12
            ZStack(alignment: .bottom) {
                colors.background
                VStack(alignment: .leading, spacing: 6) {
                    Capsule()
                        .fill(colors.topBarContent)
                        .frame(width: contentW * 0.45, height: 6)
                    Capsule()
                        .fill(colors.searchField)
                        .frame(height: 10)
                    HStack(spacing: 4) {
                        Capsule().fill(colors.emphasis).frame(width: 18, height: 6)
                        Capsule().fill(colors.chip).frame(width: 14, height: 6)
                        Capsule().fill(colors.chip).frame(width: 14, height: 6)
                    }
                    ForEach(0..<2, id: \.self) { _ in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 4) {
                                Circle().fill(colors.emphasis).frame(width: 8, height: 8)
                                Capsule().fill(colors.text).frame(width: cardW * 0.5, height: 4)
                            }
                            Capsule().fill(colors.textSecondary).frame(width: cardW * 0.9, height: 3)
                            Capsule().fill(colors.accent).frame(width: cardW * 0.6, height: 3)
                        }
                        .padding(6)
                        .background(colors.card, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.horizontal, 8)
                .padding(.vertical, 12)
                HStack(spacing: 0) {
                    Spacer()
                    Circle().fill(colors.emphasis).frame(width: 5, height: 5)
                    Spacer()
                    Circle().fill(colors.textSecondary).frame(width: 5, height: 5)
                    Spacer()
                    Circle().fill(colors.textSecondary).frame(width: 5, height: 5)
                    Spacer()
                }
                .frame(height: 12)
                .background(colors.chip, in: Capsule())
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
        }
    }
}

/// The lower-right triangle: from the top-right corner down the right edge to
/// the bottom-right, then to the bottom-left — upstream's LowerRightHalf, the
/// half of the 跟随系统 preview that turns with the system.
private struct LowerRightHalf: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// The chosen mark travels from the choice left to the one come to,
/// instead of one vanishing and another appearing — upstream's ChoiceMark.
private struct ChoiceMarkGeometry: ViewModifier {
    let namespace: Namespace.ID?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let namespace {
            content.matchedGeometryEffect(id: "choiceMark", in: namespace)
        } else {
            content
        }
    }
}

/// One appearance choice (浅色/深色/跟随系统）: a 9:17 home-page preview, a
/// 2pt emphasis ring and a check badge when selected, the name below.
private struct AppearanceOption<Preview: View>: View {
    @ObservedObject private var settings = SettingsStore.shared
    let name: String
    let selected: Bool
    var markNamespace: Namespace.ID? = nil
    let onTap: () -> Void
    @ViewBuilder let preview: () -> Preview

    var body: some View {
        Button(action: onTap) {
            VStack(spacing: 0) {
                preview()
                    .aspectRatio(9.0 / 17.0, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(alignment: .topTrailing) {
                        if selected {
                            ZStack {
                                Circle().fill(OolongTheme.emphasis).frame(width: 20, height: 20)
                                Image(systemName: "checkmark")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(OolongTheme.onEmphasis)
                            }
                            .modifier(ChoiceMarkGeometry(namespace: markNamespace))
                            .padding(6)
                        }
                    }
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(OolongTheme.separator, lineWidth: 1))
                    .padding(4)
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(selected ? OolongTheme.emphasis : .clear, lineWidth: 2))
                Text(name)
                    .font(.system(size: 13, weight: selected ? .bold : .medium))
                    .foregroundStyle(selected ? Color.primary : OolongTheme.secondaryText)
                    .padding(.top, 8)
                    .padding(.bottom, 8)
            }
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .animation(OolongMotion.snap, value: selected)
    }
}

/// Where search lives, as two miniature home pages: a round button beside
/// the bottom bar, or a field under the home page's title — upstream's
/// SearchPlacementPage (settings/custom).
private struct SearchPlacementView: View {
    @ObservedObject private var settings = SettingsStore.shared
    @Namespace private var placementMark

    var body: some View {
        HStack(spacing: 20) {
            AppearanceOption(name: "底栏旁", selected: !settings.searchAtTop, markNamespace: placementMark) {
                withAnimation(OolongMotion.glide) { settings.searchAtTop = false }
            } preview: {
                SearchPlacementPreview(atTop: false)
            }
            AppearanceOption(name: "首页顶部", selected: settings.searchAtTop, markNamespace: placementMark) {
                withAnimation(OolongMotion.glide) { settings.searchAtTop = true }
            } preview: {
                SearchPlacementPreview(atTop: true)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .navigationTitle("搜索栏")
        .navigationBarTitleDisplayMode(.inline)
        .modifier(PushDepthReporter())
    }
}

/// A miniature home page for the search placement choice: the title bar, an
/// optional search field under it, a few list rows, and the tab pill at the
/// bottom — with the search circle beside the pill when search lives there.
/// Upstream's SearchPlacementPreview (settings/custom), sizes in its dp.
private struct SearchPlacementPreview: View {
    @ObservedObject private var settings = SettingsStore.shared
    let atTop: Bool

    var body: some View {
        GeometryReader { geo in
            let contentW = geo.size.width - 20
            ZStack(alignment: .bottom) {
                OolongTheme.background
                VStack(alignment: .leading, spacing: 8) {
                    Capsule()
                        .fill(Color.primary)
                        .frame(width: contentW * 0.4, height: 7)
                    if atTop {
                        HStack {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 9))
                                .foregroundStyle(Color.primary)
                            Spacer()
                        }
                        .padding(.horizontal, 5)
                        .frame(height: 16)
                        .background(OolongTheme.card, in: Capsule())
                        .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
                    }
                    ForEach(0..<(atTop ? 6 : 7), id: \.self) { _ in
                        HStack(spacing: 5) {
                            Circle()
                                .fill(OolongTheme.inset)
                                .frame(width: 10, height: 10)
                            Capsule()
                                .fill(OolongTheme.secondaryText)
                                .frame(width: contentW * 0.55, height: 4)
                        }
                    }
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 14)
                HStack(spacing: 5) {
                    HStack(spacing: 0) {
                        Spacer()
                        ForEach(0..<4, id: \.self) { i in
                            Circle()
                                .fill(i == 0 ? OolongTheme.emphasis : OolongTheme.secondaryText)
                                .frame(width: 5, height: 5)
                            if i < 3 { Spacer() }
                        }
                        Spacer()
                    }
                    .frame(width: atTop ? 92 : 76, height: 20)
                    .background(OolongTheme.card, in: Capsule())
                    .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
                    if !atTop {
                        ZStack {
                            Circle()
                                .fill(OolongTheme.card)
                                .frame(width: 20, height: 20)
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 10))
                                .foregroundStyle(Color.primary)
                        }
                        .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 10)
            }
        }
    }
}

/// The theme colours, four to a row: a 52pt round swatch in its colours, a
/// 2pt emphasis ring and a check when selected, the palette icon on the
/// unselected custom swatch. Upstream's AccentGrid/Swatch.
private struct AccentGrid: View {
    @ObservedObject private var settings = SettingsStore.shared
    @Namespace private var accentMark
    var onCustom: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                swatch(.blue)
                swatch(.black)
                swatch(.pink)
                swatch(.red)
            }
            HStack(spacing: 0) {
                swatch(.green)
                swatch(.purple)
                swatch(.custom)
                Spacer()
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
    }

    private func swatch(_ choice: AccentChoice) -> some View {
        AccentSwatch(choice: choice, selected: settings.accentName == choice.rawValue, markNamespace: accentMark) {
            if choice == .custom
                && (settings.accentName == AccentChoice.custom.rawValue || settings.customAccentHex == nil) {
                onCustom()
            } else {
                withAnimation(OolongMotion.glide) { settings.accentName = choice.rawValue }
            }
        }
    }
}

private struct AccentSwatch: View {
    let choice: AccentChoice
    let selected: Bool
    var markNamespace: Namespace.ID? = nil
    let onTap: () -> Void
    @ObservedObject private var settings = SettingsStore.shared
    @Environment(\.colorScheme) private var colorScheme

    /// The swatch's fill for the current appearance: upstream's radial gradient
    /// from the emphasis to the accent. In dark mode both ends are the lifted
    /// colour (NightBlue for the default blue); in light plain mode the centre
    /// is black and the edge is the colour itself.
    private var fill: (emphasis: Color, accent: Color) {
        if colorScheme == .dark {
            if choice == .blue {
                return (Color(red: 0x55 / 255, green: 0x88 / 255, blue: 0xD7 / 255),
                        Color(red: 0x44 / 255, green: 0x77 / 255, blue: 0xE0 / 255))
            }
            let c = choice.textRGB(dark: true)
            let lifted = Color(red: c.r, green: c.g, blue: c.b)
            return (lifted, lifted)
        }
        let accent = choice.color
        return (settings.colorStyle == "bright" ? accent : .black, accent)
    }

    /// What sits on the swatch: white, except in dark mode with a lifted
    /// colour, where the dark background reads better (upstream's onEmphasis).
    private var contentColor: Color {
        if colorScheme == .dark && choice != .blue {
            OolongTheme.darkPalette(settings.darkTheme).background
        } else {
            .white
        }
    }

    var body: some View {
        Button(action: onTap) {
            VStack(spacing: 0) {
                ZStack {
                    Circle()
                        .fill(RadialGradient(colors: [fill.emphasis, fill.accent], center: .center, startRadius: 0, endRadius: 22))
                        .frame(width: 44, height: 44)
                        .overlay(Circle().stroke(OolongTheme.separator, lineWidth: 1))
                    if selected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(contentColor)
                            .modifier(ChoiceMarkGeometry(namespace: markNamespace))
                    } else if choice == .custom {
                        Image(systemName: "paintpalette")
                            .font(.system(size: 20))
                            .foregroundStyle(contentColor)
                    }
                }
                .frame(width: 52, height: 52)
                .overlay(Circle().stroke(selected ? OolongTheme.emphasis : .clear, lineWidth: 2))
                Text(choice.rawValue)
                    .font(.system(size: 12, weight: selected ? .bold : .regular))
                    .foregroundStyle(selected ? Color.primary : OolongTheme.secondaryText)
                    .lineLimit(1)
                    .padding(.top, 6)
            }
            .padding(.vertical, 8)
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .animation(OolongMotion.snap, value: selected)
    }
}

/// Picks the custom theme's colour on a wheel or as a hex code.
/// Upstream's CustomColorDialog, as a sheet: a ColorPicker plus a hex field
/// (only ^#([0-9a-fA-F]{0,6})$ while typing, ^#([0-9a-fA-F]{6})$ to finish),
/// 完成 saves it and selects 自定义，取消 drops it.
private struct CustomColorSheet: View {
    @ObservedObject private var settings = SettingsStore.shared
    @Environment(\.dismiss) private var dismiss

    @State private var draft: Color
    @State private var hexText: String

    init() {
        let saved = SettingsStore.shared.customAccentHex.flatMap { Color(hex: $0) } ?? AccentChoice.blue.color
        _draft = State(initialValue: saved)
        _hexText = State(initialValue: saved.toHex())
    }

    /// The hex is complete: only then does 完成 enable.
    private var isValidHex: Bool {
        hexText.range(of: "^#([0-9a-fA-F]{6})$", options: .regularExpression) != nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    // Color is not Equatable, so the picker cannot drive an
                    // onChange: the binding keeps the hex text in step instead.
                    ColorPicker("颜色", selection: Binding(
                        get: { draft },
                        set: { draft = $0; hexText = $0.toHex() }
                    ))
                    HStack(spacing: 12) {
                        Circle()
                            .fill(draft)
                            .frame(width: 44, height: 44)
                            .overlay(Circle().stroke(OolongTheme.separator, lineWidth: 1))
                        TextField("#RRGGBB", text: $hexText)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                            .onChange(of: hexText) { text in
                                let filtered = Self.filterHex(text)
                                if filtered != text {
                                    hexText = filtered
                                    return
                                }
                                if let color = Color(hex: text) {
                                    draft = color
                                }
                            }
                    }
                } footer: {
                    Text("保存后，主题色会用这个自定义颜色。")
                }
            }
            .navigationTitle("自定义颜色")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        settings.customAccentHex = draft.toHex()
                        settings.accentName = AccentChoice.custom.rawValue
                        dismiss()
                    }
                    .disabled(!isValidHex)
                }
            }
        }
    }

    /// Keeps only a leading # and up to six hex digits, like upstream's
    /// ^#([0-9a-fA-F]{0,6})$ filter while typing.
    private static func filterHex(_ text: String) -> String {
        let digits = String(text.filter { $0.isHexDigit }.prefix(6))
        if digits.isEmpty && text.isEmpty { return "" }
        return "#" + digits
    }
}


// MARK: - 浏览

/// 浏览：首页列表、动态、排序、悬浮按钮、显示、图片与视频。
struct BrowseSettingsView: View {
    @ObservedObject private var settings = SettingsStore.shared

    /// The single-column switch writes the home grid's column count: 1 or 2.
    private var listSingle: Binding<Bool> {
        Binding(
            get: { settings.followedGridColumns == 1 },
            set: { settings.followedGridColumns = $0 ? 1 : 2 }
        )
    }

    var body: some View {
        Form {
            Section {
                Toggle("吧列表单列显示", isOn: listSingle)
                Toggle("显示最近浏览的吧", isOn: $settings.homePageShowHistoryForum)
                Picker("启动时打开", selection: $settings.startTab) {
                    Text("首页").tag("home")
                    // Hidden, 动态 can't be what the app starts on
                    if !settings.hideExplore {
                        Text("动态").tag("explore")
                    }
                    Text("消息").tag("notification")
                }
                Toggle("隐藏「动态」入口", isOn: $settings.hideExplore)
                if !settings.hideExplore {
                    Toggle("切换页面时自动刷新", isOn: $settings.feedAutoRefresh)
                }
                Toggle("滑动切换标签页", isOn: $settings.swipeSwitchesTab)
            } header: {
                Text("首页")
            }

            Section {
                Picker("默认排序", selection: $settings.defaultSortType) {
                    Text("按回复时间").tag(0)
                    Text("按发帖时间").tag(1)
                    Text("按热度").tag(2)
                }
                Picker("悬浮按钮", selection: $settings.forumFabFunction) {
                    Text("隐藏").tag("hide")
                    Text("回到顶部").tag("back_to_top")
                    Text("刷新").tag("refresh")
                }
                Picker("楼中楼排序", selection: $settings.subPostSort) {
                    Text("热门").tag("hot")
                    Text("最早").tag("earliest")
                }
                Picker("楼层排序", selection: $settings.threadSort) {
                    Text("推荐").tag(2)
                    Text("正序").tag(0)
                    Text("倒序").tag(1)
                }
                if settings.recordThreadHistory {
                    Toggle("标记看过的帖子", isOn: $settings.markReadThreads)
                }
            } header: {
                Text("帖子")
            }

            Section {
                Toggle("打开时只看楼主", isOn: $settings.collectThreadSeeLz)
                Toggle("打开时倒序浏览", isOn: $settings.collectThreadDescSort)
            } header: {
                Text("收藏的帖子")
            }

            Section {
                Toggle("同时显示用户名和昵称", isOn: $settings.showBothUsernameAndNickname)
                Toggle("隐藏 IP 属地", isOn: $settings.hideIpLocation)
            } header: {
                Text("显示")
            }

            Section {
                Picker("加载方式", selection: $settings.imageLoadType) {
                    Text("智能省流量").tag(0)
                    Text("智能无图").tag(1)
                    Text("始终高质量").tag(2)
                    Text("始终无图").tag(3)
                }
                Toggle("夜间模式下压暗图片", isOn: $settings.imageDarkenWhenNightMode)
                Toggle("离开应用时转为小窗播放", isOn: $settings.videoAutoPip)
                Toggle("在列表中收起图片和视频", isOn: $settings.hideMedia)
                Toggle("大图继续滑到评论区的图", isOn: $settings.viewerLoadsReplyImages)
                Toggle("大图也加载楼中楼的图片", isOn: $settings.viewerLoadsSubReplyImages)
            } header: {
                Text("图片和视频")
            } footer: {
                Text("智能省流量：自动加载；智能无图：只在 Wi-Fi 下自动加载；始终高质量：自动加载；始终无图：点一下才加载。收起图片和视频目前只对帖子详情页生效。")
            }
        }
        .navigationTitle("浏览")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: settings.hideExplore) { hidden in
            if hidden && settings.startTab == "explore" {
                settings.startTab = "home"
            }
        }
        .modifier(PushDepthReporter())
    }
}

// MARK: - 发帖与回帖

/// 发帖与回帖：风险提示、隐藏回帖入口、图片水印。
/// 上游的「使用应用内选图」没有对应的 iOS 实现：iOS 直接用系统照片选择器。
struct PostSettingsView: View {
    @ObservedObject private var settings = SettingsStore.shared

    var body: some View {
        Form {
            Section {
                Toggle("发帖与回帖风险提示", isOn: $settings.postOrReplyWarning)
            } footer: {
                Text("打开时，发帖和回帖的编辑框上方会出现提示：「在本应用回帖，账号可能受到限制」，点「不再提示」后不再出现。")
            }

            Section {
                Toggle("隐藏回帖入口", isOn: $settings.hideReply)
            }

            Section {
                Picker("图片水印", selection: $settings.picWatermarkType) {
                    Text("无水印").tag(0)
                    Text("显示用户名").tag(1)
                    Text("显示吧名").tag(2)
                }
            } footer: {
                Text("发帖和回帖时上传的图片按这里打水印。")
            }
        }
        .navigationTitle("发帖与回帖")
        .navigationBarTitleDisplayMode(.inline)
        .modifier(PushDepthReporter())
    }
}

// MARK: - 屏蔽

/// 屏蔽：视频帖、官方活动帖、低等级用户、防剧透、被屏蔽内容、屏蔽规则。
struct BlockSettingsView: View {
    @ObservedObject private var settings = SettingsStore.shared
    @ObservedObject private var blockRules = BlockRuleStore.shared

    @State private var spoilerText = ""
    @State private var toast: PendingToast?

    /// The level below which a user is filtered, 2...18 like upstream's stepper.
    private var lowLevelBelow: Binding<Int> {
        Binding(
            get: { Int(settings.blockLowLevelBelow) ?? 3 },
            set: { settings.blockLowLevelBelow = String($0) }
        )
    }

    var body: some View {
        Form {
            Section {
                Toggle("不看视频帖", isOn: $settings.blockVideo)
                Toggle("不看官方活动帖", isOn: $settings.blockActivity)
                Toggle("过滤低等级用户", isOn: $settings.blockLowLevel)
                if settings.blockLowLevel {
                    Stepper("低于 Lv.\(lowLevelBelow.wrappedValue) 的用户", value: lowLevelBelow, in: 2...18)
                }
            }

            Section {
                HStack(spacing: 8) {
                    TextField("输入要防剧透的词", text: $spoilerText)
                    Button("屏蔽 7 天") {
                        let word = spoilerText.trimmingCharacters(in: .whitespacesAndNewlines)
                        if let rule = blockRules.addSpoiler(keyword: word) {
                            toast = PendingToast(
                                text: "已屏蔽「\(word)」，7 天后自动解除",
                                buttonTitle: "撤销",
                                action: { blockRules.remove(rule) }
                            )
                        }
                        spoilerText = ""
                    }
                    .disabled(spoilerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            } header: {
                Text("防剧透")
            } footer: {
                Text("屏蔽一个词 7 天，到期自动解除。规则可以在下面的屏蔽规则里看到。")
            }

            Section {
                Picker("被屏蔽的内容", selection: $settings.hideBlockedContent) {
                    Text("折叠为一行").tag(false)
                    Text("完全隐藏").tag(true)
                }
                .pickerStyle(.segmented)
                NavigationLink {
                    BlockRuleListView()
                } label: {
                    HStack {
                        Text("屏蔽规则")
                        Spacer()
                        Text("\(blockRules.rules.count) 条").foregroundStyle(OolongTheme.secondaryText)
                    }
                }
            } footer: {
                Text("视频帖和官方活动帖直接移除；关键词和低等级用户按这里折叠或隐藏，点折叠行可以照常打开帖子。")
            }
        }
        .navigationTitle("屏蔽")
        .navigationBarTitleDisplayMode(.inline)
        .actionToast($toast)
        .modifier(PushDepthReporter())
    }
}

/// The keyword rules: add, edit, enable/disable, delete, export, import. A rule can take
/// several alternative values, any one of which blocks; tapping a rule edits its values.
struct BlockRuleListView: View {
    @ObservedObject private var blockRules = BlockRuleStore.shared

    @State private var addFields = [BlockRuleValueField(text: "")]
    @State private var editingRule: BlockRule?
    @State private var exportURL: URL?
    @State private var showImporter = false
    @State private var importError: String?
    @State private var toast: PendingToast?

    /// Rules whose 防剧透 week is over: they block nothing any more.
    private var staleRules: [BlockRule] {
        blockRules.rules.filter { rule in
            if let expiresAt = rule.expiresAt { return expiresAt <= Date() }
            return false
        }
    }

    var body: some View {
        List {
            Section {
                BlockRuleValuesEditor(fields: $addFields)
                Button("添加") {
                    blockRules.add(values: addFields.map(\.text))
                    addFields = [BlockRuleValueField(text: "")]
                    refreshExportURL()
                }
                .disabled(addFields.allSatisfy { $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
            }

            if !staleRules.isEmpty {
                Section {
                    // Not asked first: expired rules block nothing, and
                    // the deletion can be taken back.
                    Button("清理已过期的规则（\(staleRules.count) 条）", role: .destructive) {
                        let stale = staleRules
                        for rule in stale { blockRules.remove(rule) }
                        refreshExportURL()
                        toast = PendingToast(
                            text: stale.count == 1 ? "已删除 1 条过期规则" : "已删除 \(stale.count) 条过期规则",
                            buttonTitle: "撤销",
                            action: {
                                blockRules.restore(stale)
                                refreshExportURL()
                            }
                        )
                    }
                }
            }

            Section {
                if blockRules.rules.isEmpty {
                    Text("还没有规则").foregroundStyle(OolongTheme.secondaryText)
                }
                ForEach(blockRules.rules) { rule in
                    HStack {
                        Button {
                            editingRule = rule
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(rule.displayText)
                                    .foregroundColor(Color(uiColor: .label))
                                    .multilineTextAlignment(.leading)
                                if let expiresAt = rule.expiresAt {
                                    Text("防剧透，到 \(expiresAt.formatted(date: .numeric, time: .omitted)) 自动解除")
                                        .font(.caption)
                                        .foregroundStyle(OolongTheme.secondaryText)
                                } else if !rule.isActive {
                                    Text("已过期")
                                        .font(.caption)
                                        .foregroundStyle(OolongTheme.secondaryText)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { rule.enabled },
                            set: { _ in blockRules.toggle(rule) }
                        ))
                        .labelsHidden()
                    }
                }
                .onDelete { offsets in
                    for index in offsets {
                        blockRules.remove(blockRules.rules[index])
                    }
                    refreshExportURL()
                }
            } header: {
                Text("屏蔽规则")
            } footer: {
                Text("标题或预览里含有关键词的帖子会被屏蔽。一条规则可以填多个值，满足任一即屏蔽；一个值里用空格分开的词要同时出现。点一条规则可以改它的值，左滑可以删除。")
            }

            Section {
                if !blockRules.rules.isEmpty, let exportURL {
                    ShareLink(item: exportURL) {
                        Label("导出规则", systemImage: "square.and.arrow.up")
                    }
                }
                Button {
                    showImporter = true
                } label: {
                    Label("导入规则", systemImage: "square.and.arrow.down")
                }
            }

            if let importError {
                Section {
                    Text(importError).foregroundStyle(OolongTheme.errorText)
                }
            }
        }
        .navigationTitle("屏蔽规则")
        .navigationBarTitleDisplayMode(.inline)
        .actionToast($toast)
        .sheet(item: $editingRule) { rule in
            BlockRuleEditView(rule: rule)
        }
        .task { refreshExportURL() }
        .onChange(of: blockRules.rules) { _ in refreshExportURL() }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json], allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first, url.startAccessingSecurityScopedResource() else {
                    importError = "打不开这个文件"
                    return
                }
                defer { url.stopAccessingSecurityScopedResource() }
                guard let data = try? Data(contentsOf: url) else {
                    importError = "读不到这个文件"
                    return
                }
                blockRules.importData(data)
                importError = nil
                refreshExportURL()
            case .failure:
                importError = "导入失败"
            }
        }
        .modifier(PushDepthReporter())
    }

    private func refreshExportURL() {
        guard let data = blockRules.exportData() else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("oolong-block-rules.json")
        try? data.write(to: url)
        exportURL = url
    }
}

/// One editable value of a block rule, identified so fields can come and go while editing.
private struct BlockRuleValueField: Identifiable {
    let id = UUID()
    var text: String
}

/// The values of one rule as fields joined by 或, with a way to add another value or drop
/// one: any one value matching blocks the thread, as upstream's condition row takes several
/// values for the same test.
private struct BlockRuleValuesEditor: View {
    @Binding var fields: [BlockRuleValueField]

    var body: some View {
        ForEach(fields) { field in
            HStack(spacing: 8) {
                if field.id != fields.first?.id {
                    Text("或").foregroundStyle(OolongTheme.secondaryText)
                }
                TextField("输入关键词", text: binding(for: field))
                if fields.count > 1 {
                    Button {
                        fields.removeAll { $0.id == field.id }
                    } label: {
                        Image(systemName: "minus.circle.fill")
                            .foregroundStyle(OolongTheme.secondaryText)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        Button {
            fields.append(BlockRuleValueField(text: ""))
        } label: {
            Label("或", systemImage: "plus.circle.fill")
        }
    }

    private func binding(for field: BlockRuleValueField) -> Binding<String> {
        Binding(
            get: { fields.first(where: { $0.id == field.id })?.text ?? "" },
            set: { newValue in
                if let index = fields.firstIndex(where: { $0.id == field.id }) {
                    fields[index].text = newValue
                }
            }
        )
    }
}

/// Editing one rule's values; saving keeps the rule's switch and expiry as they were.
private struct BlockRuleEditView: View {
    let rule: BlockRule

    @ObservedObject private var blockRules = BlockRuleStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var fields: [BlockRuleValueField]

    init(rule: BlockRule) {
        self.rule = rule
        _fields = State(initialValue: rule.values.map { BlockRuleValueField(text: $0) })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    BlockRuleValuesEditor(fields: $fields)
                } footer: {
                    Text("满足任一值即屏蔽；一个值里用空格分开的词要同时出现。")
                }
            }
            .navigationTitle("编辑规则")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        blockRules.update(rule, values: fields.map(\.text))
                        dismiss()
                    }
                    .disabled(fields.allSatisfy { $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
                }
            }
        }
    }
}

// MARK: - 隐私

/// 隐私：黑名单、屏蔽的吧、保存浏览记录、隐身模式。
struct PrivacySettingsView: View {
    @ObservedObject private var settings = SettingsStore.shared
    @EnvironmentObject private var account: AccountModel

    var body: some View {
        Form {
            Section {
                if account.isSignedIn {
                    NavigationLink("黑名单") {
                        BlackListView()
                    }
                }
                NavigationLink("屏蔽的吧") {
                    DislikedForumsView()
                }
            }

            Section {
                Toggle("保存浏览记录", isOn: $settings.recordThreadHistory)
                Toggle("隐身模式", isOn: $settings.incognito)
            } footer: {
                Text("隐身模式下，浏览的帖子不写入浏览记录。")
            }
        }
        .navigationTitle("隐私")
        .navigationBarTitleDisplayMode(.inline)
        .modifier(PushDepthReporter())
    }
}

// MARK: - 一键签到

/// 一键签到：慢速、官方一键、自动签到、上次签到。
/// 上游的「闹钟和提醒」是 Android 的精确闹钟与电池优化，iOS 没有对应项：自动签到
/// 走系统的后台刷新任务，时间只是给系统的建议，真正跑起来由系统决定。
struct SignSettingsView: View {
    @EnvironmentObject private var account: AccountModel
    @ObservedObject private var settings = SettingsStore.shared

    @State private var signing = false
    @State private var signNotice: String?

    /// The auto-sign time as a Date for the picker, from the stored "HH:mm".
    private var signTime: Binding<Date> {
        Binding(
            get: {
                let parts = settings.autoSignTime.split(separator: ":").compactMap { Int($0) }
                var comps = DateComponents()
                comps.hour = parts.count > 0 ? parts[0] : 9
                comps.minute = parts.count > 1 ? parts[1] : 0
                return Calendar.current.date(from: comps) ?? Date()
            },
            set: { date in
                let comps = Calendar.current.dateComponents([.hour, .minute], from: date)
                settings.autoSignTime = String(format: "%02d:%02d", comps.hour ?? 9, comps.minute ?? 0)
            }
        )
    }

    private var lastSignText: String? {
        guard settings.lastSignDate > 0, settings.lastSignTotal > 0 else { return nil }
        let date = Date(timeIntervalSince1970: settings.lastSignDate)
        let formatter = DateFormatter()
        formatter.dateFormat = "M月d日 HH:mm"
        return "\(formatter.string(from: date)) · \(settings.lastSignSigned)/\(settings.lastSignTotal)"
    }

    var body: some View {
        Form {
            Section {
                Toggle("慢速签到", isOn: $settings.oksignSlowMode)
                Toggle("优先使用官方一键签到", isOn: $settings.oksignUseOfficialOksign)
            } footer: {
                Text("慢速签到把每个吧之间的间隔延长到 3.5–8 秒；关掉是 2 秒。官方一键签到先批量签，能签的都签了，剩下的再一个一个签；关掉就全部一个一个签。")
            }

            Section {
                Toggle("自动签到", isOn: $settings.autoSign)
                if settings.autoSign {
                    DatePicker("自动签到时间", selection: signTime, displayedComponents: .hourAndMinute)
                }
                if settings.autoSign, let lastSignText {
                    LabeledContent("上次签到", value: lastSignText)
                }
                if account.isSignedIn {
                Button {
                    Task { await signNow() }
                } label: {
                    HStack {
                        Text("立即签到一次")
                        Spacer()
                        if signing { ProgressView() }
                    }
                }
                .disabled(signing)
                }
            } footer: {
                Text(signNotice ?? "iOS 不允许应用在后台随意定时运行；这里的时间只是给系统的建议，真正跑起来由系统决定。")
            }
        }
        .navigationTitle("一键签到")
        .navigationBarTitleDisplayMode(.inline)
        .modifier(PushDepthReporter())
    }

    private func signNow() async {
        guard account.isSignedIn else {
            signNotice = "先登录再签到"
            return
        }
        signing = true
        signNotice = "正在签到…"
        defer { signing = false }
        do {
            let report = try await SignAll.run { text in
                signNotice = text
            }
            signNotice = report.summary
        } catch {
            signNotice = error.localizedDescription
        }
    }
}

// MARK: - 通用

/// 通用：剪贴板链接、存储空间、诊断。
/// 上游还有外部链接打开方式、使用 Oolong 打开贴吧链接、桌面小部件、发送使用统计、
/// 发送崩溃日志：帖子正文里的链接目前不可点，所以没有打开方式可设；用 Oolong 打开
/// 贴吧链接要服务端配合（Associated Domains），桌面小部件是单独的扩展目标，使用统计
/// 和崩溃上报在 iOS 端没有上传通道——崩溃会记进诊断日志。
struct GeneralSettingsView: View {
    @ObservedObject private var settings = SettingsStore.shared

    var body: some View {
        Form {
            Section {
                Toggle("识别剪贴板中的链接", isOn: $settings.clipboardLinks)
            } footer: {
                Text("复制了贴吧链接后回到首页，会问要不要打开它。第一次读取剪贴板时，系统会问是否允许粘贴。")
            }

            Section {
                NavigationLink("存储空间") {
                    StorageSettingsView()
                }
            }

            Section {
                NavigationLink("协议自检") {
                    ProtocolCheckView()
                }
                NavigationLink("诊断日志") {
                    DiagnosticsView()
                }
            } header: {
                Text("诊断")
            } footer: {
                Text("自检会用公开接口问一遍服务器，帖子列表空的时候先看它。诊断日志只记网络失败、登录失效、验证码和签到结果，最近 200 条；崩溃会在下次启动时记进来，出了问题可以从里面导出。")
            }
        }
        .navigationTitle("通用")
        .navigationBarTitleDisplayMode(.inline)
        .modifier(PushDepthReporter())
    }
}

/// The storage page: how much the caches hold, and clearing them.
struct StorageSettingsView: View {
    @ObservedObject private var settings = SettingsStore.shared
    @State private var cacheSize: String = "计算中…"
    @State private var imageSize: String = "计算中…"
    @State private var offlineSize: String = "计算中…"
    @State private var cacheBytes: Int64?
    @State private var clearing = false
    @State private var cleared = false

    var body: some View {
        Form {
            Section {
                HStack {
                    Text("缓存")
                    Spacer()
                    Text(cacheSize)
                        .foregroundStyle(OolongTheme.secondaryText)
                        .contentTransition(.numericText())
                        .animation(OolongMotion.settle, value: cacheSize)
                }
                HStack {
                    Text("其中图片")
                    Spacer()
                    Text(imageSize)
                        .foregroundStyle(OolongTheme.secondaryText)
                        .contentTransition(.numericText())
                        .animation(OolongMotion.settle, value: imageSize)
                }
                // Not asked first: what goes is loaded again when it is
                // needed, and the size above says what was freed.
                if clearing || (cacheBytes ?? 0) > 0 {
                    Button(clearing ? "清理中…" : "清理缓存", role: .destructive) {
                        Task { await clearCache() }
                    }
                    .disabled(clearing)
                }
                if cleared {
                    Text("已清理").font(.footnote).foregroundStyle(OolongTheme.emphasis)
                }
            } footer: {
                Text("缓存里是下载过的图片和帖子列表；清掉之后会重新下载。账号、设置和离线帖子都不受影响。")
            }
            Section {
                NavigationLink {
                    OfflineThreadsPage()
                } label: {
                    HStack {
                        Text("离线帖子")
                        Spacer()
                        Text(offlineSize)
                            .foregroundStyle(OolongTheme.secondaryText)
                            .contentTransition(.numericText())
                            .animation(OolongMotion.settle, value: offlineSize)
                    }
                }
            } footer: {
                Text("离线保存的帖子存在这里，不会被清理缓存清掉。")
            }
        }
        .navigationTitle("存储空间")
        .navigationBarTitleDisplayMode(.inline)
        .task { await measureCache() }
        .modifier(PushDepthReporter())
    }

    private func measureCache() async {
        // CacheCleaner walks the whole Caches folder, which already holds the picture cache
        // (memory and disk) and the SQLite thread cache; adding CacheStore's size again
        // counted that file twice.
        let size = await CacheCleaner.size()
        cacheBytes = size
        cacheSize = ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
        let images = ImageDiskCache.shared.totalBytes()
        imageSize = ByteCountFormatter.string(fromByteCount: images, countStyle: .file)
        offlineSize = ByteCountFormatter.string(fromByteCount: OfflineStore.shared.totalBytes(), countStyle: .file)
    }

    private func clearCache() async {
        guard !clearing else { return }
        clearing = true
        defer { clearing = false }
        CacheStore.shared.removeAll()
        ImageDiskCache.shared.removeAll()
        await CacheCleaner.clear()
        RemoteImageCache.shared.removeAll()
        cleared = true
        await measureCache()
    }
}

/// The on-disk cache the settings can measure and clear.
enum CacheCleaner {
    static func size() async -> Int64 {
        await Task.detached(priority: .utility) {
            let manager = FileManager.default
            let folders = [
                manager.urls(for: .cachesDirectory, in: .userDomainMask).first,
                manager.temporaryDirectory,
            ].compactMap { $0 }

            var total: Int64 = 0
            for folder in folders {
                guard let enumerator = manager.enumerator(
                    at: folder,
                    includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
                    options: [.skipsHiddenFiles]
                ) else { continue }
                for case let url as URL in enumerator {
                    let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                    if values?.isRegularFile == true {
                        total += Int64(values?.fileSize ?? 0)
                    }
                }
            }
            return total
        }.value
    }

    static func clear() async {
        await Task.detached(priority: .utility) {
            let manager = FileManager.default
            for folder in [manager.urls(for: .cachesDirectory, in: .userDomainMask).first, manager.temporaryDirectory].compactMap({ $0 }) {
                guard let contents = try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { continue }
                for url in contents {
                    try? manager.removeItem(at: url)
                }
            }
            URLCache.shared.removeAllCachedResponses()
        }.value
    }
}

// MARK: - 账号

/// The accounts on this device: switch between them, add one, or sign one out.
struct AccountManageView: View {
    @ObservedObject private var settings = SettingsStore.shared
    @EnvironmentObject private var account: AccountModel
    @Environment(\.dismiss) private var dismiss
    @Namespace private var accountMark

    @State private var showLogin = false
    @State private var showSignOutConfirm = false
    @State private var signOutTarget: Session?

    var body: some View {
        List {
            if account.accounts.isEmpty {
                Section {
                    Text("还没有登录过账号").foregroundStyle(OolongTheme.secondaryText)
                }
            } else {
                Section {
                    ForEach(account.accounts) { session in
                        Button {
                            if session.id != account.session?.id {
                                withAnimation(OolongMotion.glide) {
                                    account.switchTo(session.id)
                                }
                            }
                        } label: {
                            HStack(spacing: 12) {
                                AvatarView(url: session.portraitURL, name: session.displayName, size: 44, ring: false)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(session.displayName).font(.headline)
                                    if session.id == account.session?.id {
                                        Text("当前账号").font(.caption).foregroundStyle(OolongTheme.emphasis)
                                    }
                                }
                                Spacer()
                                if session.id == account.session?.id {
                                    // The mark moves from the account left
                                    // to the one come to.
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(OolongTheme.emphasis)
                                        .matchedGeometryEffect(id: "currentAccount", in: accountMark)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                signOutTarget = session
                                showSignOutConfirm = true
                            } label: {
                                Label("退出", systemImage: "trash")
                            }
                        }
                    }
                } header: {
                    Text("已登录账号")
                }
            }
            Section {
                Button("添加账号") {
                    showLogin = true
                }
            }
        }
        .navigationTitle("账号")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showLogin) {
            WebLoginView().environmentObject(account)
        }
        .confirmationDialog(
            "退出\(signOutTarget?.displayName ?? "这个账号")？",
            isPresented: $showSignOutConfirm
        ) {
            Button("退出登录", role: .destructive) {
                if let target = signOutTarget {
                    account.signOut(target.id)
                    // With no account left there is nothing here to manage
                    if account.accounts.isEmpty {
                        dismiss()
                    }
                }
            }
            Button("取消", role: .cancel) {}
        }
        .modifier(PushDepthReporter())
    }
}
