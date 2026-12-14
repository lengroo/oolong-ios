import Foundation

/// A forum the search found.
struct SearchedForum: Identifiable, Hashable {
    let id: Int64
    let name: String
    let nameShow: String
    let avatar: String
    let slogan: String
    let intro: String
    let postNum: String
    let concernNum: String

    var avatarURL: URL? { avatar.isEmpty ? nil : URL(string: avatar) }
    var displayName: String { (nameShow.isEmpty ? name : nameShow).bidiIsolated }
}

/// A user the search found.
struct SearchedUser: Identifiable, Hashable {
    let id: Int64
    let name: String
    let nameShow: String
    let portrait: String
    let intro: String

    var portraitURL: URL? { portrait.isEmpty ? nil : URL(string: portrait) }
    var displayName: String { (nameShow.isEmpty ? name : nameShow).bidiIsolated }
}

/// A thread, or a reply in one, that the search found.
struct SearchedThread: Identifiable, Hashable {
    /// Tid and pid together, because the same thread can match on several replies.
    var id: String { "\(threadId)_\(postId)" }

    let threadId: Int64
    let postId: Int64
    let title: String
    let content: String
    let time: Int
    let authorName: String
    let authorPortrait: String
    let authorId: Int64
    let forumId: Int64
    let forumName: String
    let replyNum: Int
    /// The thread's pictures, from the search response's media list (big_pic,
    /// else small_pic, else water_pic). Search used to carry no pictures at
    /// all, so a result was text only.
    let pictures: [RichContent]

    var authorPortraitURL: URL? { authorPortrait.isEmpty ? nil : URL(string: authorPortrait) }
    var timeText: String {
        guard time > 0 else { return "" }
        let date = Date(timeIntervalSince1970: TimeInterval(time))
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}

/// One page of search results.
struct SearchThreadPage {
    let threads: [SearchedThread]
    let hasMore: Bool
    let page: Int
}
