import SwiftUI
import WebKit

/// The server's captcha page, as CaptchaPage shows it on Android: a web view carrying the
/// account's cookies, watching the page's verification requests from inside it — the answers
/// only exist there. When the page reports a pass, the answer goes back to the caller, who
/// sends the post again with it. The caller owns dismissal: onPassed and onCancel both run
/// in the parent, which clears the state that presented this view.
struct CaptchaView: View {
    @ObservedObject private var settings = SettingsStore.shared
    let challenge: CaptchaChallenge
    let onPassed: (String) -> Void
    let onCancel: () -> Void

    /// Whether the captcha page is still loading: the sheet opens on a blank
    /// web view otherwise, with nothing to show until the page arrives.
    @State private var pageLoading = true

    var body: some View {
        NavigationStack {
            ZStack {
                if let url = URL(string: challenge.picUrl) {
                    CaptchaWebView(url: url, onPassed: onPassed, onLoading: { loading in withAnimation(OolongMotion.fadeIn) { pageLoading = loading } })
                        .ignoresSafeArea(edges: .bottom)
                } else {
                    Text("验证码地址打不开")
                        .font(.footnote)
                        .foregroundStyle(OolongTheme.secondaryText)
                }
                if pageLoading, URL(string: challenge.picUrl) != nil {
                    ProgressView()
                        .controlSize(.large)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(OolongTheme.background)
                        .transition(.opacity)
                }
            }
        }
        .navigationTitle("验证码")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消") { onCancel() }
            }
        }
    }
}

/// A WKWebView on the captcha page, with a script that wraps the page's requests and hands
/// every answer's address and body to the app — the Android CaptchaClient's script, ported.
private struct CaptchaWebView: UIViewRepresentable {
    let url: URL
    let onPassed: (String) -> Void
    /// Whether the page is still loading, so the caller can show a spinner
    /// instead of a blank web view.
    var onLoading: (Bool) -> Void = { _ in }

    func makeUIView(context: Context) -> WKWebView {
        let content = WKUserContentController()
        content.add(context.coordinator, name: "OolongCaptcha")
        content.addUserScript(WKUserScript(source: Self.script, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        let configuration = WKWebViewConfiguration()
        // In-memory only, like TiebaWebView: the captcha page gets the account cookies for as
        // long as it is open, and WebKit's cookie database never sees them.
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController = content
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        load(url, into: webView)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onPassed: onPassed, onLoading: onLoading) }

    /// Cookies are written asynchronously, so the first request waits for them — the same
    /// wait TiebaWebView does, or the page opens signed out.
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

    /// Wraps the page's XMLHttpRequest and fetch, once, to pass every answer's address and
    /// body on to the app.
    static let script = """
        (function () {
          if (window.__oolongCaptcha || !window.webkit || !window.webkit.messageHandlers || !window.webkit.messageHandlers.OolongCaptcha) return;
          window.__oolongCaptcha = true;
          var open = XMLHttpRequest.prototype.open;
          XMLHttpRequest.prototype.open = function (method, url) {
            this.__oolongUrl = String(url);
            return open.apply(this, arguments);
          };
          var send = XMLHttpRequest.prototype.send;
          XMLHttpRequest.prototype.send = function () {
            var xhr = this;
            xhr.addEventListener('load', function () {
              try { window.webkit.messageHandlers.OolongCaptcha.postMessage({ url: xhr.responseURL || xhr.__oolongUrl || '', body: String(xhr.responseText) }); } catch (e) {}
            });
            return send.apply(this, arguments);
          };
          if (window.fetch) {
            var fetch0 = window.fetch;
            window.fetch = function () {
              return fetch0.apply(this, arguments).then(function (response) {
                try {
                  response.clone().text().then(function (text) { window.webkit.messageHandlers.OolongCaptcha.postMessage({ url: response.url, body: text }); });
                } catch (e) {}
                return response;
              });
            };
          }
        })();
        """

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        private let onPassed: (String) -> Void
        private let onLoading: (Bool) -> Void
        private var done = false

        init(onPassed: @escaping (String) -> Void, onLoading: @escaping (Bool) -> Void) {
            self.onPassed = onPassed
            self.onLoading = onLoading
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            onLoading(true)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            onLoading(false)
            // The user script runs on every navigation already; evaluating again covers a
            // page that replaced the document without a navigation the script saw.
            webView.evaluateJavaScript(CaptchaWebView.script, completionHandler: nil)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            onLoading(false)
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            // The verification page is the only trusted sender. The script is injected into
            // every frame, so a foreign frame — or a page that merely names the verification
            // address — must not be able to hand the app a vcode to send with the post.
            guard !done,
                  message.frameInfo.securityOrigin.host == "seccaptcha.baidu.com",
                  let body = message.body as? [String: Any],
                  let url = body["url"] as? String,
                  url.hasPrefix("https://seccaptcha.baidu.com/v1/webapi/verint/verify"),
                  let text = body["body"] as? String,
                  let vcode = Self.vcode(from: text) else { return }
            done = true
            onPassed(vcode)
        }

        /// The answer to send with the post again, from the verification's answer: its
        /// `data`, as JSON, when it says the captcha was passed; null otherwise.
        private static func vcode(from body: String) -> String? {
            guard let data = body.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let code = (json["code"] as? NSNumber)?.intValue, code == 0,
                  let inner = json["data"] as? [String: Any] else { return nil }
            let pass = inner["pass"]
            let passed = (pass as? Bool) == true || (pass as? NSNumber)?.intValue == 1
            guard passed,
                  let dataBytes = try? JSONSerialization.data(withJSONObject: inner),
                  let text = String(data: dataBytes, encoding: .utf8) else { return nil }
            return text
        }
    }
}
