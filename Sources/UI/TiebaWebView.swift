import SwiftUI
import WebKit

/// A tieba page in a web view, carrying the account's cookies so the page opens as the account
/// rather than as a stranger.
struct TiebaWebView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        load(url, into: webView)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}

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
