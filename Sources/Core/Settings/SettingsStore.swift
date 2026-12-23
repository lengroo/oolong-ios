import SwiftUI
import Combine

/// The app's settings, each under the key the Android app has always stored it by, so the two can
/// be read side by side. Values live in UserDefaults and the object announces each change, which
/// is what the views observe.
final class SettingsStore: ObservableObject {
    static let shared = SettingsStore()

    private let defaults = UserDefaults.standard

    private init() {
        // The old three-value 加载方式 had 2 = never load; the new four-value one
        // (upstream's ImageLoadType) has 2 = always best and 3 = never load, so a
        // stored 2 moves to 3 once.
        if defaults.object(forKey: Keys.imageLoadTypeMigrated) == nil {
            if defaults.object(forKey: Keys.imageLoadType) as? Int == 2 {
                defaults.set(3, forKey: Keys.imageLoadType)
            }
            defaults.set(true, forKey: Keys.imageLoadTypeMigrated)
        }
        // The accent choices are upstream's six now: the old green/orange/ink
        // map to their nearest upstream colour, and 贴吧蓝 takes upstream's
        // name 海蓝 (the hue itself, #4477E0, does not change).
        if defaults.object(forKey: Keys.accentNameMigrated) == nil {
            let map = ["乌龙绿": "竹青", "晚霞橙": "朱红", "墨色": "墨黑", "贴吧蓝": "海蓝"]
            if let old = defaults.string(forKey: Keys.accentName), let new = map[old] {
                defaults.set(new, forKey: Keys.accentName)
            }
            defaults.set(true, forKey: Keys.accentNameMigrated)
        }
    }

    private func flag(_ key: String, _ fallback: Bool) -> Bool {
        defaults.object(forKey: key) as? Bool ?? fallback
    }

    private func set(_ value: Any, _ key: String) {
        notifyChange()
        defaults.set(value, forKey: key)
    }

    /// Settings are written off the main thread too (the sign-in run stamps
    /// its result from a background task); UserDefaults itself is
    /// thread-safe, but objectWillChange must publish on the main thread or
    /// SwiftUI reads it as a data race.
    private func notifyChange() {
        if Thread.isMainThread {
            objectWillChange.send()
        } else {
            DispatchQueue.main.async { [weak self] in self?.objectWillChange.send() }
        }
    }

    // MARK: - 浏览

    var hideMedia: Bool {
        get { flag(Keys.hideMedia, false) }
        set { set(newValue, Keys.hideMedia) }
    }

    var hideReply: Bool {
        get { flag(Keys.hideReply, false) }
        set { set(newValue, Keys.hideReply) }
    }

    var hideExplore: Bool {
        get { flag(Keys.hideExplore, false) }
        set { set(newValue, Keys.hideExplore) }
    }

    /// The main tab the app starts on, by upstream's id: "home", "explore"
    /// or "notification". Explore chosen and then hidden opens on home.
    var startTab: String {
        get { defaults.string(forKey: Keys.startTab) ?? "home" }
        set { set(newValue, Keys.startTab) }
    }

    var subPostsCollapsed: Bool {
        get { flag(Keys.subPostsCollapsed, false) }
        set { set(newValue, Keys.subPostsCollapsed) }
    }

    var feedAutoRefresh: Bool {
        get { flag(Keys.feedAutoRefresh, false) }
        set { set(newValue, Keys.feedAutoRefresh) }
    }

    /// Whether a horizontal swipe switches main tabs. Off (the default) the
    /// swipe switches a tab's sub-pages instead — 关注/推荐/热门 on 动态,
    /// 回复/提到/赞 on 消息 — and only carries on to the next main tab past
    /// the first or last sub-page. Tabs without sub-pages (首页, 我) still
    /// swipe between main tabs.
    var swipeSwitchesTab: Bool {
        get { flag(Keys.swipeSwitchesTab, false) }
        set { set(newValue, Keys.swipeSwitchesTab) }
    }

    var homePageShowHistoryForum: Bool {
        get { flag(Keys.homePageShowHistoryForum, true) }
        set { set(newValue, Keys.homePageShowHistoryForum) }
    }

    var recordThreadHistory: Bool {
        get { flag(Keys.recordThreadHistory, true) }
        set { set(newValue, Keys.recordThreadHistory) }
    }

    /// Whether lists mark the threads read before (upstream markReadThreads).
    var markReadThreads: Bool {
        get { flag(Keys.markReadThreads, true) }
        set { set(newValue, Keys.markReadThreads) }
    }

    var defaultSortType: Int {
        get { defaults.object(forKey: Keys.defaultSortType) as? Int ?? 0 }
        set { set(newValue, Keys.defaultSortType) }
    }

    // MARK: - 图片与视频

    var imageLoadType: Int {
        get { defaults.object(forKey: Keys.imageLoadType) as? Int ?? 0 }
        set { set(newValue, Keys.imageLoadType) }
    }

    var imageDarkenWhenNightMode: Bool {
        get { flag(Keys.imageDarkenWhenNightMode, true) }
        set { set(newValue, Keys.imageDarkenWhenNightMode) }
    }

    var videoAutoPip: Bool {
        get { flag(Keys.videoAutoPip, true) }
        set { set(newValue, Keys.videoAutoPip) }
    }

    /// Whether the picture viewer keeps swiping past the opening post's pictures into the
    /// replies' pictures.
    var viewerLoadsReplyImages: Bool {
        get { flag(Keys.viewerLoadsReplyImages, true) }
        set { set(newValue, Keys.viewerLoadsReplyImages) }
    }

    /// Whether the viewer also loads the pictures inside sub-replies (楼中楼) while
    /// swiping through a thread. Off by default: those pictures belong to a reply
    /// inside a reply, not to the thread itself.
    var viewerLoadsSubReplyImages: Bool {
        get { flag(Keys.viewerLoadsSubReplyImages, false) }
        set { set(newValue, Keys.viewerLoadsSubReplyImages) }
    }

    // MARK: - 外观

    var accentName: String {
        get { defaults.string(forKey: Keys.accentName) ?? AccentChoice.blue.rawValue }
        set { set(newValue, Keys.accentName) }
    }

    var reduceMotion: Bool {
        get { flag(Keys.reduceMotion, false) }
        set { set(newValue, Keys.reduceMotion) }
    }

    /// Appearance override for the night-mode switch: 0 follows the system,
    /// 1 forces light, 2 forces dark. Upstream puts the switch on the Me page.
    var appearance: Int {
        get { defaults.object(forKey: Keys.appearance) as? Int ?? 0 }
        set { set(newValue, Keys.appearance) }
    }

    /// Which dark background the app draws: blue_dark (静谧蓝）, grey_dark
    /// (深邃灰）, amoled_dark (纯黑）. Upstream's default is amoled_dark.
    var darkTheme: String {
        get { defaults.string(forKey: Keys.darkTheme) ?? "amoled_dark" }
        set { set(newValue, Keys.darkTheme) }
    }

    /// How the light theme uses the accent: plain (素雅， black and white with
    /// the colour only for links and buttons) or bright (明快， the colour
    /// throughout). Upstream's default is plain.
    var colorStyle: String {
        get { defaults.string(forKey: Keys.colorStyle) ?? "plain" }
        set { set(newValue, Keys.colorStyle) }
    }

    /// The custom accent's hex, "#RRGGBB", or nil when none was picked yet.
    var customAccentHex: String? {
        get { defaults.string(forKey: Keys.customAccentHex) }
        set {
            notifyChange()
            if let newValue {
                defaults.set(newValue, forKey: Keys.customAccentHex)
            } else {
                defaults.removeObject(forKey: Keys.customAccentHex)
            }
        }
    }

    /// The display's preferred refresh rate, in Hz: 120 on ProMotion hardware,
    /// 60 to save power. Only a hint to the system — Low Power Mode still caps
    /// at 60, and a display without ProMotion is 60 no matter what.
    var frameRate: Int {
        get { defaults.object(forKey: Keys.frameRate) as? Int ?? 120 }
        set { set(newValue, Keys.frameRate); FrameRateManager.shared.apply() }
    }

    /// Incognito mode (the mask switch on the Me page): while on, threads are
    /// not written to the browsing history.
    var incognito: Bool {
        get { flag(Keys.incognito, false) }
        set { set(newValue, Keys.incognito) }
    }

    /// Whether the home followed list is a two-column grid (upstream) or a single
    /// column, toggled from the home toolbar. 2 is the default.
    var followedGridColumns: Int {
        get { defaults.object(forKey: Keys.followedGridColumns) as? Int ?? 2 }
        set { set(newValue, Keys.followedGridColumns) }
    }

    /// The forums pinned to the top of the home followed list, in pin order.
    var pinnedForumIds: [Int64] {
        get {
            (defaults.string(forKey: Keys.pinnedForumIds) ?? "")
                .split(separator: ",").compactMap { Int64($0) }
        }
        set { set(newValue.map(String.init).joined(separator: ","), Keys.pinnedForumIds) }
    }

    // MARK: - 外观

    /// The search field at the top of 首页 (true) or beside the floating bar (false, upstream default).
    var searchAtTop: Bool {
        get { flag(Keys.searchAtTop, false) }
        set { set(newValue, Keys.searchAtTop) }
    }

    /// How the replies under a floor open: "timeline" (inline, the current behaviour)
    /// or "classic" (a dedicated page, upstream's SubPostsRoute).
    var subPostStyle: String {
        get { defaults.string(forKey: Keys.subPostStyle) ?? "timeline" }
        set { set(newValue, Keys.subPostStyle) }
    }

    /// The text size chosen in 外观， as one of upstream's TextScale steps; 1.0 is the default size.
    var fontScale: Double {
        get { defaults.object(forKey: Keys.fontScale) as? Double ?? 1.0 }
        set { set(newValue, Keys.fontScale) }
    }

    /// Whether the app follows the system's text size instead of fontScale.
    var fontScaleFollowSystem: Bool {
        get { flag(Keys.fontScaleFollowSystem, true) }
        set { set(newValue, Keys.fontScaleFollowSystem) }
    }

    /// The chosen scale as a Dynamic Type category, or nil when the system's size is followed.
    /// Upstream caps chrome (bars, tabs, buttons) at 1.3; iOS has no per-view cap here, so the
    /// largest steps grow everything, chrome included.
    var effectiveSizeCategory: ContentSizeCategory? {
        guard !fontScaleFollowSystem else { return nil }
        return Self.sizeCategory(for: fontScale)
    }

    /// A scale as a Dynamic Type category — the same table the font-size
    /// page's preview uses for its draft.
    static func sizeCategory(for scale: Double) -> ContentSizeCategory {
        switch scale {
        case ..<0.85: return .extraSmall
        case ..<0.95: return .small
        case ..<1.05: return .large
        case ..<1.15: return .extraLarge
        case ..<1.275: return .extraExtraLarge
        case ..<1.425: return .extraExtraExtraLarge
        case ..<1.625: return .accessibilityMedium
        case ..<1.875: return .accessibilityLarge
        default: return .accessibilityExtraLarge
        }
    }

    // MARK: - 浏览

    /// The order of the replies under a floor: "hot" (most liked first, then earliest)
    /// or "earliest" (oldest first, upstream's SubPostSort.Earliest).
    var subPostSort: String {
        get { defaults.string(forKey: Keys.subPostSort) ?? "hot" }
        set { set(newValue, Keys.subPostSort) }
    }

    /// Show "昵称（用户名）" wherever a name is shown, upstream's ShowBothUsernameAndNickname.
    var showBothUsernameAndNickname: Bool {
        get { flag(Keys.showBothUsernameAndNickname, false) }
        set { set(newValue, Keys.showBothUsernameAndNickname) }
    }

    /// Hide the IP location after a post's time.
    var hideIpLocation: Bool {
        get { flag(Keys.hideIpLocation, false) }
        set { set(newValue, Keys.hideIpLocation) }
    }

    /// Opening a collected thread shows only the original poster.
    var collectThreadSeeLz: Bool {
        get { flag(Keys.collectThreadSeeLz, true) }
        set { set(newValue, Keys.collectThreadSeeLz) }
    }

    /// Opening a collected thread sorts newest first.
    var collectThreadDescSort: Bool {
        get { flag(Keys.collectThreadDescSort, false) }
        set { set(newValue, Keys.collectThreadDescSort) }
    }

    /// The order a thread's replies open in, unless it is opened in an order
    /// of its own: 2 推荐 (the server's pick), 0 正序, 1 倒序 (upstream
    /// thread_sort, default 0). The old 打开时倒序浏览 switch
    /// (thread_desc_sort) migrates: on, with no thread_sort saved yet, reads
    /// as 倒序 until the picker writes thread_sort itself.
    var threadSort: Int {
        get {
            if let saved = defaults.object(forKey: Keys.threadSort) as? Int {
                return (0...2).contains(saved) ? saved : 0
            }
            return flag(Keys.threadDescSort, false) ? 1 : 0
        }
        set { set(newValue, Keys.threadSort) }
    }

    /// The pinned section of a forum starts as one collapsed row.
    var forumTopsFolded: Bool {
        get { flag(Keys.forumTopsFolded, false) }
        set { set(newValue, Keys.forumTopsFolded) }
    }

    /// What the floating button on a forum list does: "hide" (upstream default),
    /// "back_to_top" or "refresh".
    var forumFabFunction: String {
        get { defaults.string(forKey: Keys.forumFabFunction) ?? "hide" }
        set { set(newValue, Keys.forumFabFunction) }
    }

    /// Offer a Tieba link found on the clipboard when the app comes forward.
    var clipboardLinks: Bool {
        get { flag(Keys.clipboardLinks, true) }
        set { set(newValue, Keys.clipboardLinks) }
    }

    /// The last clipboard link already offered, so the same link is not offered twice.
    var lastClipboardLink: String {
        get { defaults.string(forKey: Keys.lastClipboardLink) ?? "" }
        set { set(newValue, Keys.lastClipboardLink) }
    }

    /// The sub-posts of one floor, in the order the 楼中楼排序 setting asks for.
    func sortedSubPosts(_ subs: [SubPostModel]) -> [SubPostModel] {
        if subPostSort == "earliest" {
            return subs.sorted { $0.time < $1.time }
        }
        return subs.sorted {
            if $0.agreeNum != $1.agreeNum { return $0.agreeNum > $1.agreeNum }
            return $0.time < $1.time
        }
    }

    // MARK: - 发帖与回帖

    /// The watermark on uploaded pictures: 0 none, 1 username, 2 forum name (upstream default).
    var picWatermarkType: Int {
        get { defaults.object(forKey: Keys.picWatermarkType) as? Int ?? 2 }
        set { set(newValue, Keys.picWatermarkType) }
    }

    /// Show the risk notice in the composers ("在本应用回帖，账号可能受到限制").
    var postOrReplyWarning: Bool {
        get { flag(Keys.postOrReplyWarning, true) }
        set { set(newValue, Keys.postOrReplyWarning) }
    }

    /// Show the risk notice before the first private message.
    var privateMessageWarning: Bool {
        get { flag(Keys.privateMessageWarning, true) }
        set { set(newValue, Keys.privateMessageWarning) }
    }

    // MARK: - 屏蔽

    var blockVideo: Bool {
        get { flag(Keys.blockVideo, false) }
        set { set(newValue, Keys.blockVideo) }
    }

    /// Hide official activity threads (thread_type 41), on by default like upstream.
    var blockActivity: Bool {
        get { flag(Keys.blockActivity, true) }
        set { set(newValue, Keys.blockActivity) }
    }

    var blockLowLevel: Bool {
        get { flag(Keys.blockLowLevel, false) }
        set { set(newValue, Keys.blockLowLevel) }
    }

    /// The level below which a user is filtered, upstream's DefaultLowLevel = 3 (range 2...18).
    var blockLowLevelBelow: String {
        get { defaults.string(forKey: Keys.blockLowLevelBelow) ?? "3" }
        set { set(newValue, Keys.blockLowLevelBelow) }
    }

    /// Whether blocked content vanishes entirely (true) or folds to one row (false, upstream default).
    var hideBlockedContent: Bool {
        get { flag(Keys.hideBlockedContent, false) }
        set { set(newValue, Keys.hideBlockedContent) }
    }

    // MARK: - 一键签到

    /// Slow sign-in: 3.5–8s between forums instead of 2s (upstream OKSigner.getSignDelay).
    var oksignSlowMode: Bool {
        get { flag(Keys.oksignSlowMode, true) }
        set { set(newValue, Keys.oksignSlowMode) }
    }

    /// Try the official one-click sign-in (msign) first, then sign the rest one by one.
    var oksignUseOfficialOksign: Bool {
        get { flag(Keys.oksignUseOfficialOksign, true) }
        set { set(newValue, Keys.oksignUseOfficialOksign) }
    }

    /// The pause between two forums while signing, in seconds.
    var signDelaySeconds: Double {
        oksignSlowMode ? Double.random(in: 3.5...8.0) : 2.0
    }

    /// The last one-click sign-in: when it ran, and how many forums it signed out of how many.
    var lastSignDate: Double {
        get { defaults.object(forKey: Keys.lastSignDate) as? Double ?? 0 }
        set { set(newValue, Keys.lastSignDate) }
    }

    var lastSignSigned: Int {
        get { defaults.object(forKey: Keys.lastSignSigned) as? Int ?? 0 }
        set { set(newValue, Keys.lastSignSigned) }
    }

    var lastSignTotal: Int {
        get { defaults.object(forKey: Keys.lastSignTotal) as? Int ?? 0 }
        set { set(newValue, Keys.lastSignTotal) }
    }

    // MARK: - 签到

    var autoSign: Bool {
        get { flag(Keys.autoSign, false) }
        set { set(newValue, Keys.autoSign) }
    }

    var autoSignTime: String {
        get { defaults.string(forKey: Keys.autoSignTime) ?? "09:00" }
        set { set(newValue, Keys.autoSignTime) }
    }

    /// The keys, matching SettingKeys.kt where the Android app has the same setting.
    private enum Keys {
        static let hideMedia = "hideMedia"
        static let hideReply = "hideReply"
        static let hideExplore = "hideExplore"
        static let startTab = "startTab"
        static let defaultSortType = "default_sort_type"
        static let subPostsCollapsed = "subPostsCollapsed"
        static let imageLoadType = "image_load_type"
        static let imageDarkenWhenNightMode = "imageDarkenWhenNightMode"
        static let videoAutoPip = "videoAutoPip"
        static let viewerLoadsReplyImages = "viewerLoadsReplyImages"
        static let viewerLoadsSubReplyImages = "viewerLoadsSubReplyImages"
        static let feedAutoRefresh = "feedAutoRefresh"
        static let swipeSwitchesTab = "swipeSwitchesTab"
        static let homePageShowHistoryForum = "homePageShowHistoryForum"
        static let recordThreadHistory = "recordThreadHistory"
        static let markReadThreads = "markReadThreads"
        static let autoSign = "auto_sign"
        static let autoSignTime = "auto_sign_time"
        static let reduceMotion = "reduceMotion"
        static let accentName = "accentName"
        static let accentNameMigrated = "accent_name_migrated"
        static let darkTheme = "dark_theme"
        static let colorStyle = "theme_color_style"
        static let customAccentHex = "custom_primary_color"
        static let appearance = "appearance"
        static let frameRate = "frameRate"
        static let incognito = "incognito"
        static let pinnedForumIds = "pinnedForumIds"
        static let followedGridColumns = "followedGridColumns"
        static let searchAtTop = "searchAtTop"
        static let subPostStyle = "subPostStyle"
        static let fontScale = "fontScale"
        static let fontScaleFollowSystem = "fontScaleFollowSystem"
        static let subPostSort = "subPostSort"
        static let showBothUsernameAndNickname = "show_both_username_and_nickname"
        static let hideIpLocation = "hideIpLocation"
        static let collectThreadSeeLz = "collect_thread_see_lz"
        static let collectThreadDescSort = "collect_thread_desc_sort"
        static let threadDescSort = "thread_desc_sort"
        static let threadSort = "thread_sort"
        static let forumTopsFolded = "forum_tops_folded"
        static let forumFabFunction = "forumFabFunction"
        static let clipboardLinks = "clipboard_links"
        static let lastClipboardLink = "last_clipboard_link"
        static let picWatermarkType = "pic_watermark_type"
        static let postOrReplyWarning = "postOrReplyWarning"
        static let privateMessageWarning = "privateMessageWarning"
        static let blockVideo = "blockVideo"
        static let blockActivity = "blockActivity"
        static let blockLowLevel = "blockLowLevel"
        static let blockLowLevelBelow = "blockLowLevelBelow"
        static let hideBlockedContent = "hideBlockedContent"
        static let oksignSlowMode = "oksign_slow_mode"
        static let oksignUseOfficialOksign = "oksign_use_official_oksign"
        static let lastSignDate = "last_sign_date"
        static let lastSignSigned = "last_sign_signed"
        static let lastSignTotal = "last_sign_total"
        static let imageLoadTypeMigrated = "image_load_type_migrated"
    }
}

/// The accent colours the settings offer, upstream's six plus a custom one,
/// named as the Android themes are. The old four accent names
/// are migrated to their nearest upstream colour in init.
enum AccentChoice: String, CaseIterable, Identifiable {
    case blue = "海蓝"
    case black = "墨黑"
    case pink = "樱粉"
    case red = "朱红"
    case green = "竹青"
    case purple = "堇紫"
    case custom = "自定义"

    var id: String { rawValue }

    /// The accent's fixed RGB, the brand hue itself. The six are upstream's
    /// ACCENTS: #4477E0, #000000, #D9577A, #D6362C, #2F8F5B, #6E52C9. The
    /// custom one reads the stored hex (key custom_primary_color), defaulting
    /// to upstream's blue when nothing valid was saved.
    var rgb: (r: Double, g: Double, b: Double) {
        switch self {
        case .blue: return (0x44 / 255, 0x77 / 255, 0xE0 / 255)
        case .black: return (0, 0, 0)
        case .pink: return (0xD9 / 255, 0x57 / 255, 0x7A / 255)
        case .red: return (0xD6 / 255, 0x36 / 255, 0x2C / 255)
        case .green: return (0x2F / 255, 0x8F / 255, 0x5B / 255)
        case .purple: return (0x6E / 255, 0x52 / 255, 0xC9 / 255)
        case .custom: return Self.customRGB ?? (0x44 / 255, 0x77 / 255, 0xE0 / 255)
        }
    }

    /// The stored custom hex as RGB, or nil when nothing valid was saved.
    private static var customRGB: (r: Double, g: Double, b: Double)? {
        guard var text = SettingsStore.shared.customAccentHex?
            .trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = UInt64(text, radix: 16) else { return nil }
        return (Double((value >> 16) & 0xFF) / 255,
                Double((value >> 8) & 0xFF) / 255,
                Double(value & 0xFF) / 255)
    }

    var color: Color {
        Color(red: rgb.r, green: rgb.g, blue: rgb.b)
    }

    /// How far the text variant darkens toward black in light mode (1.0 = unchanged).
    /// Chosen so the text reads at least 4.5:1 on white (verified in Python):
    /// blue 0.95 (4.62:1), black 1.00 (21:1), pink 0.90 (4.52:1),
    /// red 1.00 (4.75:1), green 0.90 (4.83:1), purple 1.00 (5.66:1).
    /// A custom colour has no verified constant, so its scale is searched
    /// at runtime instead of guessed.
    var lightTextScale: Double {
        switch self {
        case .blue: return 0.95
        case .black: return 1.0
        case .pink: return 0.90
        case .red: return 1.0
        case .green: return 0.90
        case .purple: return 1.0
        case .custom: return Self.scaleForWhite(rgb)
        }
    }

    /// How far the text variant lightens toward white in dark mode (0.0 = unchanged).
    /// Chosen so the text reads at least 4.5:1 on the lightest dark card #202B37
    /// (verified in Python; #2A2A2A reads the same, #101010 reads better):
    /// blue 0.20 (4.70:1), black 0.60 (5.04:1), pink 0.15 (4.68:1),
    /// red 0.30 (4.70:1), green 0.20 (4.87:1), purple 0.30 (4.63:1).
    var darkTextLighten: Double {
        switch self {
        case .blue: return 0.20
        case .black: return 0.60
        case .pink: return 0.15
        case .red: return 0.30
        case .green: return 0.20
        case .purple: return 0.30
        case .custom: return Self.lightenForDarkCard(rgb)
        }
    }

    /// WCAG relative luminance of an sRGB colour, for the custom-colour search.
    private static func luminance(_ rgb: (r: Double, g: Double, b: Double)) -> Double {
        func linear(_ c: Double) -> Double {
            c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(rgb.r) + 0.7152 * linear(rgb.g) + 0.0722 * linear(rgb.b)
    }

    private static func contrast(_ a: (r: Double, g: Double, b: Double),
                                 _ b: (r: Double, g: Double, b: Double)) -> Double {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// The least-darkened scale of rgb that still reads 4.5:1 on white, in 0.05 steps.
    private static func scaleForWhite(_ rgb: (r: Double, g: Double, b: Double)) -> Double {
        var scale = 1.0
        while scale > 0.05 {
            let v = (r: rgb.r * scale, g: rgb.g * scale, b: rgb.b * scale)
            if contrast(v, (1, 1, 1)) >= 4.5 { return scale }
            scale -= 0.05
        }
        return 0.05
    }

    /// The smallest lighten toward white that reads 4.5:1 on the lightest dark
    /// card #202B37, in 0.05 steps.
    private static func lightenForDarkCard(_ rgb: (r: Double, g: Double, b: Double)) -> Double {
        var lighten = 0.0
        while lighten < 1.0 {
            let v = (r: rgb.r + (1 - rgb.r) * lighten,
                     g: rgb.g + (1 - rgb.g) * lighten,
                     b: rgb.b + (1 - rgb.b) * lighten)
            if contrast(v, (0x20 / 255, 0x2B / 255, 0x37 / 255)) >= 4.5 { return lighten }
            lighten += 0.05
        }
        return 1.0
    }

    /// The text variant as raw RGB for one appearance, without reading the trait
    /// collection: the preview cards draw light and dark side by side, so they
    /// cannot use the trait-resolved textColor.
    func textRGB(dark: Bool) -> (r: Double, g: Double, b: Double) {
        if dark {
            let l = darkTextLighten
            return (r: rgb.r + (1 - rgb.r) * l,
                    g: rgb.g + (1 - rgb.g) * l,
                    b: rgb.b + (1 - rgb.b) * l)
        }
        let s = lightTextScale
        return (r: rgb.r * s, g: rgb.g * s, b: rgb.b * s)
    }

    /// The accent as text: darkened in light mode, lightened in dark mode where the
    /// fixed hue would vanish, so accent-coloured text reaches 4.5:1 on its
    /// background. The brand hue never changes; only the lightness moves. Resolves
    /// from the trait collection at render time, so it follows the appearance.
    var textColor: Color {
        Color(uiColor: UIColor { traits in
            let c = self.textRGB(dark: traits.userInterfaceStyle == .dark)
            return UIColor(red: c.r, green: c.g, blue: c.b, alpha: 1)
        })
    }

    /// The light-mode text value as a fixed fill: prominent buttons and the active
    /// tab pill put white text on the accent, and white on the brand hue is only
    /// 3.0–4.8:1. This darker fill reads 4.5:1 or better for every accent, in both
    /// appearances, while still reading as the same hue.
    var deepColor: Color {
        let c = textRGB(dark: false)
        return Color(red: c.r, green: c.g, blue: c.b)
    }
}

/// Reads the chosen accent, falling back to upstream's blue. The fallback is the
/// choice itself, not OolongTheme.accent: that one reads this value, so pointing back
/// at it would recurse forever.
enum AccentPalette {
    static var current: Color {
        AccentChoice(rawValue: SettingsStore.shared.accentName)?.color ?? AccentChoice.blue.color
    }
}
