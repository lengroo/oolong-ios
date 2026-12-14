import SwiftUI
import WebKit

/// A tieba page in a web view, carrying the account's cookies so the page opens as the account
/// rather than as a stranger.
struct TiebaWebView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        // The page only needs the account while it is open. An in-memory store keeps BDUSS out
        // of WebKit's cookie database, which used to keep it for a year and carry it into a
        // device backup — the same leak the Keychain move closed for the app's own requests.
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        load(url, into: webView)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator() }

    /// Only Baidu pages open inside the app. The view has no address bar and carries the
    /// account's cookies, so a server-supplied link (a report page, a redirect) must not turn
    /// into a page the user is asked to trust.
    final class Coordinator: NSObject, WKNavigationDelegate {
        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            let target = navigationAction.request.url
            guard let target,
                  target.scheme == "https",
                  Self.isBaidu(target.host) else {
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        /// `baidu.com` and its subdomains, not any host that happens to end with the name.
        private static func isBaidu(_ host: String?) -> Bool {
            guard let host else { return false }
            return host == "baidu.com" || host.hasSuffix(".baidu.com")
        }
    }

    /// Cookies are written asynchronously, so the first request waits for them. Loading straight
    /// away raced the writes and opened the page signed out.
    private func load(_ url: URL, into webView: WKWebView) {
        guard let session = SessionStore.shared.session else {
            webView.load(URLRequest(url: url))
            return
        }
        let store = webView.configuration.websiteDataStore.httpCookieStore
        let pairs: [(String, String)] = [
            ("BDUSS", session.bduss),
            ("STOKEN", session.stoken ?? ""),
            ("BAIDUID", session.baiduId ?? ""),
        ]
        let group = DispatchGroup()
        for (name, value) in pairs where !value.isEmpty {
            guard let cookie = HTTPCookie(properties: [
                .domain: ".baidu.com",
                .path: "/",
                .name: name,
                .value: value,
                .secure: "TRUE",
                .expires: Date().addingTimeInterval(60 * 60 * 24 * 365),
            ]) else { continue }
            group.enter()
            store.setCookie(cookie) { group.leave() }
        }
        group.notify(queue: .main) {
            webView.load(URLRequest(url: url))
        }
    }
}
