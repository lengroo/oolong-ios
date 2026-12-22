import Foundation
import SwiftUI

/// A link into the app, from tieba:// or a https link copied out of the app or a browser.
///
/// The Android app answers the same two shapes: a thread by tid or by the /p/<tid> path, and a
/// forum by name or by the /f?kw=<name> query.
enum DeepLink: Equatable {
    /// A thread, at the floor `postId` when the link names one, and at the
    /// reply `subPostId` inside that floor when it names that too.
    case thread(tid: Int64, postId: Int64?, subPostId: Int64?)
    case forum(name: String)
    case user(uid: Int64)

    /// Tieba's hosts, matched whole: a look-alike such as
    /// tieba.baidu.com.example.com, or faketieba.baidu.com, is not Tieba's.
    static let tiebaHosts: Set<String> = ["tieba.baidu.com", "wapp.baidu.com", "tiebac.baidu.com"]

    /// Parses a URL, or nothing when it isn't a link the app knows.
    static func parse(_ url: URL) -> DeepLink? {
        let scheme = url.scheme?.lowercased()
        let host = url.host?.lowercased()

        // tieba://thread/123  tieba://forum/孙笑川  tieba://user/456
        if scheme == "tieba" || scheme == "oolong" {
            let parts = ([host] + url.pathComponents).compactMap { $0 }.filter { $0 != "/" && !$0.isEmpty }
            guard parts.count >= 2 else { return nil }
            let head = parts[0].lowercased()
            let value = parts[1].removingPercentEncoding ?? parts[1]
            switch head {
            case "thread", "p":
                guard let tid = Int64(value) else { return nil }
                return .thread(tid: tid, postId: nil, subPostId: nil)
            case "forum", "f":
                return .forum(name: value)
            case "user", "u", "home":
                guard let uid = Int64(value) else { return nil }
                return .user(uid: uid)
            default:
                return nil
            }
        }

        // https://tieba.baidu.com/p/123?pid=456&cid=789#789  /f?kw=孙笑川  /home/main?un=名字
        guard let host, tiebaHosts.contains(host) else { return nil }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let query = Dictionary(
            (components?.queryItems ?? []).map { ($0.name, $0.value ?? "") },
            uniquingKeysWith: { first, _ in first }
        )
        let path = url.path

        if path.hasPrefix("/p/") {
            let digits = path.dropFirst(3).drop(while: { $0 == "/" })
            let trimmed = digits.hasSuffix("/") ? digits.dropLast() : digits[...]
            guard !trimmed.isEmpty, trimmed.allSatisfy({ $0.isNumber }),
                  let tid = Int64(trimmed) else { return nil }
            // The floor (pid) or the reply in it (cid) the address names; a
            // cid without a pid names nothing the thread can open at.
            func id(_ name: String) -> Int64? {
                query[name].flatMap { Int64($0) }.flatMap { $0 > 0 ? $0 : nil }
            }
            guard let postId = id("pid") else {
                return .thread(tid: tid, postId: nil, subPostId: nil)
            }
            return .thread(tid: tid, postId: postId, subPostId: id("cid"))
        }
        if path.hasPrefix("/f") {
            if let name = query["kw"], !name.isEmpty { return .forum(name: name) }
            return nil
        }
        if path.hasPrefix("/home/main") || path.hasPrefix("/home") {
            if let uid = query["id"].flatMap({ Int64($0) }) { return .user(uid: uid) }
            if let un = query["un"], !un.isEmpty { return .user(uid: 0) }
            return nil
        }
        if let tid = query["tid"].flatMap({ Int64($0) }) {
            return .thread(tid: tid, postId: nil, subPostId: nil)
        }
        return nil
    }
}

/// What a deep link asked the tabs to open; the root view reads it and clears it.
@MainActor
final class Router: ObservableObject {
    static let shared = Router()

    @Published var pending: DeepLink?
    @Published var selectedTab = 0
    /// How many pages each tab has pushed (0 = the tab page itself), so the
    /// floating bar can hide once a tab leaves its root page.
    @Published var tabDepths: [Int: Int] = [:]
    /// Pages pushed without going through a bound path
    /// (navigationDestination(isPresented:) and old-style NavigationLinks never
    /// change the path): each such page reports itself here on appear and
    /// leaves on disappear, so the floating bar hides while any page is open.
    /// A set, not a count, so a page that appears twice cannot unbalance it.
    @Published var openPushes: Set<UUID> = []

    func pushOpened(_ id: UUID) { openPushes.insert(id) }
    func pushClosed(_ id: UUID) { openPushes.remove(id) }
    /// Tapping the tab that is already selected: the tab that was tapped and a
    /// counter that ticks each time, so the current feed can reload on it.
    @Published var reselectCount = 0
    @Published var reselectedTab = 0
    /// The forum the 逛吧 tab should open, and the thread it should push after it.
    @Published var forumToOpen: String?
    @Published var threadToOpen: Int64?
    /// The floor, and the reply inside it, the thread above should open at,
    /// when the link named them.
    @Published var threadPostToOpen: Int64?
    @Published var threadSubPostToOpen: Int64?
    /// The uid whose profile is open, for the avatar hero (upstream's pageHero):
    /// the row avatar with this uid drops its shared-geometry effect and fades
    /// out, so the same avatar in the profile header flies in from the row
    /// instead of the two showing at once. Nil when no profile is open.
    @Published var heroProfileUid: Int64?

    private init() {}

    func open(_ link: DeepLink) {
        pending = link
        switch link {
        case .forum(let name):
            forumToOpen = name
            threadToOpen = nil
            threadPostToOpen = nil
            threadSubPostToOpen = nil
            selectedTab = 0
        case .thread(let tid, let postId, let subPostId):
            threadPostToOpen = postId
            threadSubPostToOpen = subPostId
            threadToOpen = tid
            selectedTab = 0
        case .user:
            selectedTab = 3
        }
    }
}

/// Reports a pushed page to the router: attach to a pushed page's root, and
/// the floating bar hides while the page is open. Pages pushed through a bound
/// path are already counted in tabDepths; this covers the ones pushed through
/// navigationDestination(isPresented:) or an old-style NavigationLink, which
/// never change the path.
struct PushDepthReporter: ViewModifier {
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .onAppear { Router.shared.pushOpened(id) }
            .onDisappear { Router.shared.pushClosed(id) }
    }
}
