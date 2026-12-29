import Foundation
import Combine

/// One thread the user opened, remembered the way the Android app's ThreadHistory does —
/// the thread, the forum it is in, who wrote it, and when it was last opened.
/// Stored in UserDefaults as JSON, newest first, at most 50 entries.
struct ThreadHistoryEntry: Codable, Identifiable, Hashable {
    let threadId: Int64
    let title: String
    let forumId: Int64
    let forumName: String
    let authorId: Int64
    let authorName: String
    let authorPortrait: String
    let createTime: Int
    let visitedAt: Date
    /// Where reading last stopped, oldest first: the post, its floor, and
    /// whether it was among the author's floors alone. Nil on entries saved
    /// before the place was kept, and until a visit reads past the first
    /// floors in order.
    var readPostId: Int64? = nil
    var readFloor: Int? = nil
    var readSeeLz: Bool? = nil
    var readInOrder: Bool? = nil
    /// How many replies the thread had when last read, for marking it in
    /// lists; nil on entries saved before it was kept.
    var replies: Int? = nil

    var id: Int64 { threadId }

    /// Enough of the thread to open it again from the history list.
    var threadSummary: ThreadSummary {
        ThreadSummary(
            id: threadId, title: title, replyNum: 0, viewNum: 0, agreeNum: 0, commentNum: 0,
            createTime: createTime, isTop: false, isGood: false,
            author: authorId == 0 ? nil : TiebaUser(id: authorId, name: authorName, nameShow: authorName, portrait: authorPortrait, level: 0),
            abstracts: [], forumId: forumId, forumName: forumName
        )
    }
}

/// The browsing history of threads, on this device only.
enum ThreadHistory {
    private static let key = "history.threads"
    private static let limit = 50

    static func load() -> [ThreadHistoryEntry] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let entries = try? JSONDecoder().decode([ThreadHistoryEntry].self, from: data) else { return [] }
        return entries
    }

    /// How many floors in a thread is only just begun, and has no place
    /// worth going back to.
    static let firstFloors = 10

    /// Remembers a visit, moving the thread to the top when it was already there.
    /// A visit that read in order past the first floors moves the place
    /// reading stopped at; any other visit — a glance at the top, another
    /// order — leaves the place an earlier visit kept.
    static func record(
        thread: ThreadSummary, forumName: String,
        readPostId: Int64? = nil, readFloor: Int? = nil,
        readSeeLz: Bool? = nil, readInOrder: Bool? = nil,
        replies: Int? = nil
    ) {
        guard thread.id != 0, !thread.title.isEmpty else { return }
        guard SettingsStore.shared.recordThreadHistory else { return }
        // Incognito mode (the mask switch) records nothing while it is on.
        guard !SettingsStore.shared.incognito else { return }
        let kept = load().first { $0.threadId == thread.id }
        var entries = load().filter { $0.threadId != thread.id }
        let author = thread.author
        let movesPlace = readInOrder == true && (readFloor ?? 0) > firstFloors && readPostId != nil
        entries.insert(ThreadHistoryEntry(
            threadId: thread.id,
            title: thread.title,
            forumId: thread.forumId,
            forumName: forumName.isEmpty ? thread.forumName : forumName,
            authorId: author?.id ?? 0,
            authorName: author?.displayName ?? "",
            authorPortrait: author?.portrait ?? "",
            createTime: thread.createTime,
            visitedAt: Date(),
            readPostId: movesPlace ? readPostId : kept?.readPostId,
            readFloor: movesPlace ? readFloor : kept?.readFloor,
            readSeeLz: movesPlace ? (readSeeLz ?? false) : kept?.readSeeLz,
            readInOrder: movesPlace ? true : kept?.readInOrder,
            // The most replies known of, so a later visit that knows fewer
            // does not make the ones between look new again.
            replies: [kept?.replies, replies].compactMap { $0 }.max()
        ), at: 0)
        save(Array(entries.prefix(limit)))
        ReadThreadsStore.shared.refresh()
    }

    /// Where reading this thread in order last stopped, when it got past the
    /// first floors and history is being kept now; nil while incognito or
    /// with history turned off, as no place is kept then.
    static func place(threadId: Int64) -> (postId: Int64, floor: Int, seeLz: Bool)? {
        guard SettingsStore.shared.recordThreadHistory, !SettingsStore.shared.incognito,
              let entry = load().first(where: { $0.threadId == threadId }),
              entry.readInOrder == true,
              let postId = entry.readPostId, postId != 0,
              let floor = entry.readFloor, floor > firstFloors else { return nil }
        return (postId, floor, entry.readSeeLz ?? false)
    }

    static func remove(_ entry: ThreadHistoryEntry) {
        save(load().filter { $0.threadId != entry.threadId })
        ReadThreadsStore.shared.refresh()
    }

    /// Deletes the entries for [threadIds], returning them as they were
    /// so 撤销 can put them back.
    @discardableResult
    static func delete(threadIds: [Int64]) -> [ThreadHistoryEntry] {
        let entries = load()
        let deleted = entries.filter { threadIds.contains($0.threadId) }
        save(entries.filter { !threadIds.contains($0.threadId) })
        ReadThreadsStore.shared.refresh()
        return deleted
    }

    /// Deletes the visits from [since] on, or all of them when it is nil,
    /// returning them so 撤销 can put them back.
    @discardableResult
    static func clear(since: Date? = nil) -> [ThreadHistoryEntry] {
        let entries = load()
        let deleted = since.map { cutoff in entries.filter { $0.visitedAt >= cutoff } } ?? entries
        save(entries.filter { entry in !deleted.contains { $0.threadId == entry.threadId } })
        ReadThreadsStore.shared.refresh()
        return deleted
    }

    /// Puts deleted visits back as they were, but for threads visited
    /// again since — those keep the newer visit.
    static func restore(_ deleted: [ThreadHistoryEntry]) {
        var entries = load()
        for entry in deleted where !entries.contains(where: { $0.threadId == entry.threadId }) {
            entries.append(entry)
        }
        entries.sort { $0.visitedAt > $1.visitedAt }
        save(Array(entries.prefix(limit)))
        ReadThreadsStore.shared.refresh()
    }

    private static func save(_ entries: [ThreadHistoryEntry]) {
        if let data = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

/// The threads read before, by the browsing history, for lists to mark:
/// how many replies each had then, -1 when unknown. Rows gate it on the
/// 标记看过的帖子 and 保存浏览记录 settings themselves.
final class ReadThreadsStore: ObservableObject {
    static let shared = ReadThreadsStore()

    @Published private(set) var replies: [Int64: Int] = [:]

    private init() { refresh() }

    func refresh() {
        let loaded = Dictionary(
            ThreadHistory.load().map { ($0.threadId, $0.replies ?? -1) },
            uniquingKeysWith: { first, _ in first }
        )
        if Thread.isMainThread {
            replies = loaded
        } else {
            DispatchQueue.main.async { [weak self] in self?.replies = loaded }
        }
    }

    /// That a thread in a list was read before, and how many replies it
    /// got since; nil while it wasn't read or marking is off.
    func mark(threadId: Int64, replyCount: Int) -> Int? {
        let settings = SettingsStore.shared
        guard settings.markReadThreads, settings.recordThreadHistory,
              let known = replies[threadId] else { return nil }
        return known < 0 ? 0 : max(0, replyCount - known)
    }
}
