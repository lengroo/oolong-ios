import SwiftUI

/// The accounts the app knows, and which one is in use — data/account on Android.
@MainActor
final class AccountModel: ObservableObject {
    @Published private(set) var session: Session?
    @Published private(set) var accounts: [Session] = []
    @Published private(set) var user: TiebaUser?
    @Published private(set) var reminder: ReminderResult?
    @Published var errorMessage: String?
    @Published var isBusy = false
    /// The stored credential was refused by the server, so the account looks signed in
    /// while nothing signed in works. RootView shows the login page for this.
    @Published var sessionInvalid = false
    /// Which session the expiry prompt already showed for. Dismissed once, it stays
    /// dismissed for that session: a validation call that keeps failing for another
    /// reason must not pop the sheet on every tab switch.
    private var promptedInvalidSessionId: String?

    init() {
        reload()
    }

    func reload() {
        session = SessionStore.shared.session
        accounts = SessionStore.shared.accounts
    }

    var isSignedIn: Bool { session != nil }

    func completeLogin(cookies: LoginCookies) async throws -> Session {
        isBusy = true
        defer { isBusy = false }
        let session = try await AccountAPI.shared.completeLogin(
            bduss: cookies.bduss,
            stoken: cookies.stoken,
            baiduId: cookies.baiduId,
            cookie: cookies.cookie
        )
        reload()
        sessionInvalid = false
        promptedInvalidSessionId = nil
        if !SessionStore.shared.lastPersistSucceeded {
            errorMessage = "登录成功，但账号没能保存，重启后需要重新登录"
        }
        await refreshUser()
        return session
    }

    func refreshUser() async {
        guard let session else { return }
        do {
            // The identity call needs the account's uid: upstream always sends it, and
            // the request carries no uid anywhere else, so without it the server refuses
            // every check — which this prompt used to report as an expired login.
            user = try await AccountAPI.shared.userInfo(uid: session.uidValue)
            sessionInvalid = false
            promptedInvalidSessionId = nil
            // A failed refresh must not wipe the last good badge: the counts stay until a
            // refresh actually arrives, instead of flashing to zero on a blip.
            if let fresh = try? await FormAPI.shared.reminder() {
                reminder = fresh
            }
        } catch {
            // A server refusal on the identity call means the credential was rejected — a
            // transport failure would have thrown before the server answered. Only the
            // refusal prompts a re-login; anything else is shown as an error.
            if error is TiebaServerError, promptedInvalidSessionId != session.id {
                promptedInvalidSessionId = session.id
                sessionInvalid = true
                DiagnosticsStore.shared.record(.session, message: "登录已失效", detail: error.localizedDescription)
            } else if !(error is TiebaServerError) {
                errorMessage = error.localizedDescription
            }
        }
    }

    /// The user's own profile as just edited, shown at once on the pages
    /// that carry it (我, 设置, the tab avatar) instead of waiting for the
    /// next identity call to notice — upstream's OwnProfileCache.store.
    func applyOwnProfileEdits(nickName: String, sex: Int, intro: String) {
        guard var edited = user else { return }
        edited.nameShow = nickName
        edited.sex = sex
        edited.intro = intro
        user = edited
    }

    /// The new portrait, likewise: the account's copy and the stored
    /// session's, so the tab avatar follows before any refresh.
    func applyOwnPortrait(_ portrait: String) {
        if var edited = user {
            edited.portrait = portrait
            user = edited
        }
        if var current = session, current.portrait != portrait {
            current.portrait = portrait
            SessionStore.shared.save(current)
            reload()
        }
    }

    func switchTo(_ id: String) {
        if !SessionStore.shared.switchTo(id) {
            errorMessage = "账号切换没能保存，重启后可能恢复为之前的账号"
        }
        reload()
        sessionInvalid = false
        promptedInvalidSessionId = nil
        Task { await refreshUser() }
    }

    func signOut(_ id: String? = nil) {
        let saved = id.map { SessionStore.shared.remove($0) } ?? SessionStore.shared.clear()
        if !saved {
            errorMessage = "退出没能保存，重启后账号可能还在"
        }
        reload()
        user = nil
        reminder = nil
        sessionInvalid = false
        promptedInvalidSessionId = nil
    }
}
