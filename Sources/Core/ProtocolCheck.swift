import Foundation

/// The protocol self-check: a handful of anonymous, read-only calls that say whether the
/// server still accepts this client's identity and parameters.
///
/// It mirrors `tools/verify_protocol.py`, which answers the same question from a laptop.
/// An empty or refused answer here means the client string or the request shape went
/// stale — not that the phone or the network is broken. Every call goes through the same
/// stack the app uses, so a pass is the app's own path working.
@MainActor
final class ProtocolCheck: ObservableObject {
    enum State: Equatable {
        case idle
        case running
        case passed
        case failed
    }

    struct Result: Identifiable {
        let id: String
        let title: String
        let request: String
        var state: State = .idle
        var note = ""
    }

    /// A large forum that exists in any season and needs no account, so the check does not
    /// depend on what the user follows. Any big forum would do; the name only has to keep
    /// existing.
    static let probeForum = "fate"

    @Published private(set) var results: [Result] = [
        Result(id: "frs", title: "吧页面", request: "c/f/frs/page"),
        Result(id: "thread", title: "帖子页", request: "c/f/pb/page"),
        Result(id: "feed", title: "推荐流", request: "c/f/excellent/personalized"),
        Result(id: "sug", title: "联想词", request: "c/s/searchSug"),
    ]
    @Published private(set) var running = false

    /// A check that answered but answered empty: the server took the request and had
    /// nothing to give, which is a different failure from a network error.
    private struct EmptyAnswer: LocalizedError {
        let text: String
        var errorDescription: String? { text }
    }

    /// Runs every check in order. The thread check reuses the forum the first check found,
    /// so the four calls together touch one forum and one thread instead of scanning.
    func run() async {
        guard !running else { return }
        running = true
        for index in results.indices {
            results[index].state = .idle
            results[index].note = ""
        }

        var forumId: Int64 = 0
        var threadId: Int64 = 0

        // 1. A forum's first page: the basic protobuf call every list depends on.
        results[0].state = .running
        do {
            let page = try await OolongAPI.shared.forumPage(forumName: Self.probeForum, page: 1, refresh: true)
            forumId = page.forum?.id ?? page.threads.first?.forumId ?? 0
            threadId = page.threads.first?.id ?? 0
            guard !page.threads.isEmpty else {
                throw EmptyAnswer(text: "服务器返回 0 个帖子")
            }
            results[0].state = .passed
            results[0].note = "\(page.threads.count) 个帖子"
        } catch {
            results[0].state = .failed
            results[0].note = Self.describe(error)
        }

        // 2. One thread page: the reply list and floor numbers ride on this one.
        results[1].state = .running
        if threadId == 0 || forumId == 0 {
            results[1].state = .failed
            results[1].note = "上一个检查没拿到帖子，跳过"
        } else {
            do {
                let page = try await OolongAPI.shared.threadPage(
                    threadId: threadId, forumId: forumId, page: 1, refresh: true
                )
                guard !page.posts.isEmpty else {
                    throw EmptyAnswer(text: "服务器返回 0 个楼层")
                }
                results[1].state = .passed
                results[1].note = "\(page.posts.count) 个楼层"
            } catch {
                results[1].state = .failed
                results[1].note = Self.describe(error)
            }
        }

        // 3. The recommendation feed: a different message shape and a different host path,
        // so it catches the case where the forum calls still work and the feed does not.
        results[2].state = .running
        do {
            let feed = try await ProtobufAPI.shared.personalized(refresh: true, page: 1)
            guard !feed.threads.isEmpty else {
                throw EmptyAnswer(text: "服务器返回 0 个推荐帖子")
            }
            results[2].state = .passed
            results[2].note = "\(feed.threads.count) 个帖子"
        } catch {
            results[2].state = .failed
            results[2].note = Self.describe(error)
        }

        // 4. Search suggestions: the cheapest form request, and the one the search page
        // waits for before it can show anything.
        results[3].state = .running
        do {
            let words = try await ProtobufAPI.shared.searchSuggestions(keyword: "贴吧")
            guard !words.isEmpty else {
                throw EmptyAnswer(text: "服务器返回 0 个联想词")
            }
            results[3].state = .passed
            results[3].note = "\(words.count) 个联想词"
        } catch {
            results[3].state = .failed
            results[3].note = Self.describe(error)
        }

        running = false
    }

    private static func describe(_ error: Error) -> String {
        if let localized = error as? LocalizedError,
           let text = localized.errorDescription, !text.isEmpty {
            return text
        }
        let text = error.localizedDescription
        return text.isEmpty ? "调用失败" : text
    }
}
