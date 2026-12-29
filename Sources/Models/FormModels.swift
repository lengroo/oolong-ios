import Foundation

/// Reads a JSON body into a dictionary without throwing, since these endpoints answer with
/// loose JSON whose numeric fields are sometimes strings.
enum JSONBody {
    static func object(_ data: Data) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    static func string(_ raw: Any?) -> String {
        switch raw {
        case let value as String: return value
        case let value as NSNumber: return value.stringValue
        case let value as Double: return String(Int(value))
        default: return ""
        }
    }

    static func int(_ raw: Any?) -> Int {
        switch raw {
        case let value as String: return Int(value) ?? 0
        case let value as NSNumber: return value.intValue
        case let value as Double: return Int(value)
        default: return 0
        }
    }

    static func int64(_ raw: Any?) -> Int64 {
        switch raw {
        case let value as String: return Int64(value) ?? 0
        case let value as NSNumber: return value.int64Value
        case let value as Double: return Int64(value)
        default: return 0
        }
    }

    static func bool(_ raw: Any?) -> Bool {
        int(raw) != 0
    }

    static func array(_ raw: Any?) -> [[String: Any]] {
        (raw as? [[String: Any]]) ?? []
    }
}

/// c/c/forum/sign
struct SignResult {
    let isSigned: Bool
    let continuousDays: Int
    let rank: Int
    let bonusPoint: Int
    let levelName: String
    let allLevels: [(id: String, name: String, score: String)]

    init(json data: Data) {
        let object = JSONBody.object(data)
        let info = object["user_info"] as? [String: Any] ?? [:]
        isSigned = JSONBody.int(info["is_sign_in"]) != 0
        continuousDays = JSONBody.int(info["cont_sign_num"])
        rank = JSONBody.int(info["user_sign_rank"])
        bonusPoint = JSONBody.int(info["sign_bonus_point"])
        levelName = JSONBody.string(info["level_name"])
        allLevels = JSONBody.array(info["all_level_info"]).map {
            (JSONBody.string($0["id"]), JSONBody.string($0["name"]), JSONBody.string($0["score"]))
        }
    }
}

/// c/c/forum/msign
struct MultiSignResult {
    /// The forums the server actually signed in this call: the entries of `info` whose
    /// `signed` is "1". `info` is the per-forum result list — when the server refuses the
    /// call as a whole it arrives as a string instead and decodes to nothing, so a refusal
    /// leaves this empty and the caller signs those forums one by one.
    let signedForumIds: Set<Int64>
    /// Why the server refused the whole call, if it said anything.
    let refusal: String?

    init(json data: Data) {
        let object = JSONBody.object(data)
        var signed: Set<Int64> = []
        for entry in JSONBody.array(object["info"]) {
            guard JSONBody.string(entry["signed"]) == "1" else { continue }
            let id = JSONBody.int64(entry["forum_id"])
            if id != 0 { signed.insert(id) }
        }
        signedForumIds = signed
        let error = object["error"] as? [String: Any] ?? [:]
        let candidates = [
            JSONBody.string(error["usermsg"]),
            JSONBody.string(object["sign_notice"]),
            JSONBody.string(error["errmsg"]),
        ]
        refusal = candidates.first { !$0.isEmpty }
    }
}

/// c/f/forum/getforumlist — how many forums one-click sign-in covers.
struct SignForumListResult {
    let minLevel: Int
    let stepNumber: Int

    init(json data: Data) {
        let object = JSONBody.object(data)
        minLevel = JSONBody.int(object["level"])
        stepNumber = JSONBody.int(object["msign_step_num"])
    }
}

/// c/f/forum/forumGuide — the forums the account follows.
struct FollowedForumsResult {
    let forums: [ForumSummary]
    let hasMore: Bool

    init(json data: Data) {
        let object = JSONBody.object(data)
        // The server answers with like_forum, not forum_list, and spells the flag out as a string.
        forums = JSONBody.array(object["like_forum"]).compactMap { item in
            let id = JSONBody.int64(item["forum_id"])
            let name = JSONBody.string(item["forum_name"])
            guard id != 0 || !name.isEmpty else { return nil }
            return ForumSummary(
                id: id,
                name: name,
                avatar: JSONBody.string(item["avatar"]),
                memberNum: JSONBody.int(item["member_num"]),
                postNum: JSONBody.int(item["post_num"]),
                level: JSONBody.int(item["level_id"]),
                isSigned: JSONBody.string(item["is_sign"]) == "1"
            )
        }
        let more = object["like_forum_has_more"]
        hasMore = JSONBody.bool(more) || JSONBody.string(more) == "true" || JSONBody.string(more) == "1"
    }
}

/// c/u/follow/followList, c/u/fans/page — one user in a follow/fan list.
struct ListedUser {
    /// The user's uid, sent as a string in the response.
    let id: Int64
    let name: String
    /// The display name when set, otherwise the login name.
    let nameShow: String
    let portrait: String
    let intro: String
    /// "1" in has_concerned when the viewer follows this user.
    let followed: Bool

    var displayName: String { (nameShow.isEmpty ? name : nameShow).bidiIsolated }
    var portraitURL: URL? { TiebaUser.portraitURL(portrait) }

    init(dict: [String: Any]) {
        id = JSONBody.int64(dict["id"])
        name = JSONBody.string(dict["name"])
        nameShow = JSONBody.string(dict["name_show"])
        portrait = JSONBody.string(dict["portrait"])
        intro = JSONBody.string(dict["intro"])
        followed = JSONBody.string(dict["has_concerned"]) == "1"
    }
}

/// One page of a follow list （关注） or a fan list （粉丝）. The two endpoints
/// spell the same page differently: followList answers has_more + follow_list,
/// fans/page answers page.has_more + user_list.
struct FollowListPage {
    let users: [ListedUser]
    let hasMore: Bool

    init(json data: Data, fans: Bool) {
        let object = JSONBody.object(data)
        if fans {
            let page = object["page"] as? [String: Any] ?? [:]
            hasMore = JSONBody.string(page["has_more"]) == "1"
            users = JSONBody.array(object["user_list"]).compactMap { item in
                let user = ListedUser(dict: item)
                return user.id == 0 ? nil : user
            }
        } else {
            hasMore = JSONBody.string(object["has_more"]) == "1"
            users = JSONBody.array(object["follow_list"]).compactMap { item in
                let user = ListedUser(dict: item)
                return user.id == 0 ? nil : user
            }
        }
    }
}

/// One page of the forums a user follows, from c/f/forum/like (form): has_more
/// plus forum_list.non-gconforum, each with id, name, level_id, avatar, slogan.
/// Upstream reads the same JSON; the protobuf version of this endpoint has no
/// slogan field, which is why the profile's 关注吧 tab uses this call.
struct LikedForumsPage {
    let forums: [ForumSummary]
    let hasMore: Bool

    init(json data: Data) {
        let object = JSONBody.object(data)
        hasMore = JSONBody.string(object["has_more"]) == "1"
        let list = (object["forum_list"] as? [String: Any])?["non-gconforum"]
        forums = JSONBody.array(list).compactMap { item in
            let forum = ForumSummary(
                id: JSONBody.int64(item["id"]),
                name: JSONBody.string(item["name"]),
                avatar: JSONBody.string(item["avatar"]),
                memberNum: 0,
                postNum: 0,
                slogan: JSONBody.string(item["slogan"])
            )
            return forum.id == 0 ? nil : forum
        }
    }
}

/// c/c/agree/opAgree
struct AgreeResult {
    let agreeCount: Int
    let hasAgreed: Bool

    init(json data: Data) {
        let object = JSONBody.object(data)
        agreeCount = JSONBody.int(object["agree_num"])
        hasAgreed = JSONBody.int(object["has_agree"]) != 0 || JSONBody.bool(object["has_agree"])
    }
}

/// c/f/post/threadstore
struct ThreadStoreResult {
    let threads: [ThreadSummary]

    init(json data: Data) {
        let object = JSONBody.object(data)
        threads = JSONBody.array(object["thread_list"]).compactMap { item in
            let id = JSONBody.int64(item["thread_id"])
            guard id != 0 else { return nil }
            var thread = ThreadSummary(
                id: id,
                title: JSONBody.string(item["title"]),
                replyNum: JSONBody.int(item["reply_num"]),
                viewNum: JSONBody.int(item["view_num"]),
                agreeNum: JSONBody.int(item["agree_num"]),
                commentNum: 0,
                createTime: JSONBody.int(item["create_time"]),
                isTop: false,
                isGood: JSONBody.bool(item["is_good"]),
                author: nil,
                abstracts: [],
                forumId: JSONBody.int64(item["forum_id"]),
                forumName: JSONBody.string(item["forum_name"])
            )
            // The mark the thread was stored read up to, and what came
            // after it — the same fields upstream's StoredThread reads.
            thread.storeMarkPostId = JSONBody.int64(item["mark_pid"])
            thread.storeMaxPostId = JSONBody.int64(item["max_pid"])
            thread.storeNewPostCount = JSONBody.int(item["count"])
            if thread.firstPostId == 0 {
                thread.firstPostId = JSONBody.int64(item["first_post_id"])
            }
            return thread
        }
    }
}

/// c/u/user/getDislikeList
struct DislikedForumsResult {
    let forums: [DislikedForum]
    let hasMore: Bool

    init(json data: Data) {
        let object = JSONBody.object(data)
        forums = JSONBody.array(object["forum_list"]).compactMap { item in
            let id = JSONBody.int64(item["forum_id"])
            guard id != 0 else { return nil }
            return DislikedForum(
                id: id,
                name: JSONBody.string(item["forum_name"]),
                avatar: JSONBody.string(item["avatar"]),
                slogan: JSONBody.string(item["slogan"])
            )
        }
        hasMore = JSONBody.string(object["has_more"]) == "1"
    }
}

/// One forum the account keeps out of its recommendations.
struct DislikedForum: Identifiable, Hashable {
    let id: Int64
    let name: String
    let avatar: String
    let slogan: String
}

/// A ranking of forums by one measure over the last day, from
/// c/f/material/forumbang: the first tab that carries forums, with what the
/// ranking goes by in a sentence.
struct ForumRanking {
    let rule: String
    let forums: [RankedForum]

    init(json data: Data) {
        let object = JSONBody.object(data)
        let inner = object["data"] as? [String: Any] ?? [:]
        let tabs = JSONBody.array(inner["tab_list"])
        let tab = tabs.first { item in
            let dict = item as? [String: Any] ?? [:]
            return !JSONBody.array(dict["forum_list"]).isEmpty
        } as? [String: Any] ?? [:]
        // Upstream reads "24h内" as "近一天" in the rule line.
        rule = JSONBody.string(tab["sort_rule"]).replacingOccurrences(of: "24h内", with: "近一天")
        forums = JSONBody.array(tab["forum_list"]).compactMap { item in
            let id = JSONBody.int64(item["forum_id"])
            guard id != 0 else { return nil }
            return RankedForum(
                id: id,
                name: JSONBody.string(item["forum_name"]),
                avatar: JSONBody.string(item["avatar"]),
                members: JSONBody.int(item["member_count"]),
                liked: JSONBody.int(item["is_like"]) != 0,
                score: JSONBody.string(item["score_desc"])
            )
        }
    }
}

/// One forum on a ranking: why it is there, in the server's own words.
struct RankedForum: Identifiable, Hashable {
    let id: Int64
    let name: String
    let avatar: String
    let members: Int
    let liked: Bool
    let score: String
}

/// c/u/user/userBlackPage
struct BlackListResult {
    let users: [BlackedUser]
    let hasMore: Bool

    init(json data: Data) {
        let object = JSONBody.object(data)
        users = JSONBody.array(object["user_perm_list"]).compactMap { item in
            let id = JSONBody.int64(item["uid"])
            guard id != 0 else { return nil }
            let shown = JSONBody.string(item["name_show"])
            return BlackedUser(
                id: id,
                name: shown.isEmpty ? JSONBody.string(item["user_name"]) : shown,
                portrait: JSONBody.string(item["portrait"]).components(separatedBy: "?").first ?? ""
            )
        }
        hasMore = JSONBody.string(object["is_has_more"]) == "1"
    }
}

/// One user the account barred.
struct BlackedUser: Identifiable, Hashable {
    let id: Int64
    let name: String
    let portrait: String
}

/// A thread as the web pages get it (WebThread), in the same fields as the client's own lists.
func webThreadSummary(of item: [String: Any]) -> ThreadSummary? {
    let id = JSONBody.int64(item["id"]) != 0 ? JSONBody.int64(item["id"]) : JSONBody.int64(item["tid"])
    guard id != 0 else { return nil }
    let authorItem = item["author"] as? [String: Any]
    let author: TiebaUser? = authorItem.map {
        TiebaUser(
            id: JSONBody.int64($0["id"]),
            name: JSONBody.string($0["name"]),
            nameShow: JSONBody.string($0["name_show"]),
            portrait: JSONBody.string($0["portrait"]),
            level: 0
        )
    }
    let abstracts = JSONBody.array(item["rich_abstract"]).map { content in
        RichContent(
            type: JSONBody.int(content["type"]),
            text: JSONBody.string(content["text"]),
            link: JSONBody.string(content["link"]),
            src: JSONBody.string(content["src"]),
            bigSrc: "",
            width: 0,
            height: 0,
            cdnSrc: JSONBody.string(content["cdn_src"]),
            bigCdnSrc: JSONBody.string(content["big_cdn_src"]),
            originSrc: JSONBody.string(content["origin_src"])
        )
    }
    return ThreadSummary(
        id: id,
        title: JSONBody.string(item["title"]),
        replyNum: JSONBody.int(item["reply_num"]),
        viewNum: 0,
        agreeNum: JSONBody.int(item["agree_num"]),
        commentNum: 0,
        createTime: JSONBody.int(item["create_time"]),
        isTop: JSONBody.int(item["is_top"]) != 0,
        isGood: JSONBody.int(item["is_good"]) != 0,
        author: author,
        abstracts: abstracts,
        forumId: JSONBody.int64(item["fid"]),
        forumName: JSONBody.string(item["fname"])
    )
}

/// c/f/hottopic/topicDetail
struct TopicDetailResult {
    let topic: HotTopic?
    let threads: [ThreadSummary]
    let forums: [ForumSummary]
    let hasMore: Bool

    init(json data: Data) {
        let object = JSONBody.object(data)
        if let info = object["topic_info"] as? [String: Any] {
            topic = HotTopic(
                id: JSONBody.int64(info["topic_id"]),
                name: JSONBody.string(info["topic_name"]),
                discussCount: JSONBody.int(info["discuss_num"]),
                description: JSONBody.string(info["topic_desc"]),
                picture: JSONBody.string(info["topic_pic"])
            )
        } else {
            topic = nil
        }
        var threads: [ThreadSummary] = []
        var forums: [ForumSummary] = []
        for area in JSONBody.array(object["area_card_list"]) {
            for card in JSONBody.array(area["card_data"]) {
                guard let data = card["data"] as? [String: Any] else { continue }
                if let thread = data["thread_info"] as? [String: Any],
                   let summary = webThreadSummary(of: thread) {
                    threads.append(summary)
                }
                for forum in JSONBody.array(data["forum_list"]) {
                    let id = JSONBody.int64(forum["id"])
                    guard id != 0, !forums.contains(where: { $0.id == id }) else { continue }
                    forums.append(ForumSummary(
                        id: id,
                        name: JSONBody.string(forum["name"]),
                        avatar: JSONBody.string(forum["avatar"]),
                        memberNum: JSONBody.int(forum["member_num"]),
                        postNum: 0
                    ))
                }
            }
        }
        self.threads = threads
        self.forums = forums
        hasMore = JSONBody.int(object["has_more"]) != 0
    }
}

/// c/u/feed/userAgree: the threads, or the threads liked replies were made in.
struct LikedResult {
    let threads: [ThreadSummary]
    let replies: [LikedReply]
    let hasMore: Bool

    init(json data: Data) {
        let object = JSONBody.object(data)
        let payload = object["data"] as? [String: Any] ?? [:]
        var threads: [ThreadSummary] = []
        var replies: [LikedReply] = []
        for item in JSONBody.array(payload["thread_list"]) {
            guard let summary = webThreadSummary(of: item) else { continue }
            threads.append(summary)
            if let post = item["top_agree_post"] as? [String: Any] {
                let authorItem = post["author"] as? [String: Any]
                let nameShow = authorItem.map { JSONBody.string($0["name_show"]) } ?? ""
                replies.append(LikedReply(
                    id: JSONBody.int64(post["id"]),
                    thread: summary,
                    time: JSONBody.int(post["time"]),
                    content: JSONBody.array(post["content"]).map { JSONBody.string($0["text"]) }.joined(),
                    authorName: nameShow.isEmpty ? JSONBody.string(authorItem?["name"] ?? "") : nameShow,
                    authorPortrait: JSONBody.string(authorItem?["portrait"] ?? "")
                ))
            }
        }
        self.threads = threads
        self.replies = replies
        hasMore = JSONBody.int(payload["has_more"]) != 0
    }
}

/// One reply the user liked, under the thread it was made in.
struct LikedReply: Identifiable, Hashable {
    let id: Int64
    let thread: ThreadSummary
    let time: Int
    let content: String
    let authorName: String
    let authorPortrait: String

    var createdDate: Date { Date(timeIntervalSince1970: TimeInterval(time)) }
}


/// c/u/user/getUserBlackInfo
struct BlackInfo {
    let follow: Bool
    let interact: Bool
    let chat: Bool

    init(json data: Data) {
        let object = JSONBody.object(data)
        let perms = object["permissions"] as? [String: Any] ?? [:]
        follow = JSONBody.bool(perms["follow"])
        interact = JSONBody.bool(perms["interact"])
        chat = JSONBody.bool(perms["chat"])
    }
}

/// c/f/ueg/checkjubao
struct ReportCheckResult {
    struct Reason {
        let id: Int
        let text: String
    }

    let reasons: [Reason]
    let canReport: Bool
    /// The page that takes the report, when the server offers one.
    let url: String?

    init(json data: Data) {
        let object = JSONBody.object(data)
        let info = object["info"] as? [String: Any] ?? object
        reasons = JSONBody.array(info["jubao_reason"] ?? info["reason_list"]).map {
            Reason(id: JSONBody.int($0["id"]), text: JSONBody.string($0["text"]))
        }
        // This endpoint reports errors as errno, not error_code.
        canReport = JSONBody.int(object["errno"]) == 0
            && (object["error_code"] == nil || JSONBody.int(object["error_code"]) == 0)
        let rawURL = JSONBody.string((object["data"] as? [String: Any])?["url"])
        url = rawURL.isEmpty ? nil : rawURL
    }
}

/// c/s/msg
struct ReminderResult {
    let replyMe: Int
    let atMe: Int
    let agreeMe: Int
    let fans: Int

    init(json data: Data) {
        let object = JSONBody.object(data)
        let counts = object["message_count"] as? [String: Any] ?? object
        replyMe = JSONBody.int(counts["replyme"] ?? counts["reply"])
        atMe = JSONBody.int(counts["atme"] ?? counts["at"])
        agreeMe = JSONBody.int(counts["agreeme"] ?? counts["agree"])
        fans = JSONBody.int(counts["fans"])
    }
}

/// c/u/feed/replyme and c/u/feed/atme: a page of the messages, each naming a post.
struct FeedResult {
    struct Item {
        let id: Int64
        let threadId: Int64
        let postId: Int64
        let forumId: Int64
        let forumName: String
        let threadTitle: String
        let content: String
        let userName: String
        let portrait: String
        let time: Int
        let isFloor: Bool
    }

    let items: [Item]
    let hasMore: Bool

    init(json data: Data) {
        let object = JSONBody.object(data)
        let list = JSONBody.array(object["data"] ?? object["list"] ?? object["post_list"])
        items = list.compactMap { item in
            let threadId = JSONBody.int64(item["thread_id"])
            guard threadId != 0 else { return nil }
            let user = item["user"] as? [String: Any] ?? [:]
            return Item(
                id: JSONBody.int64(item["id"]),
                threadId: threadId,
                postId: JSONBody.int64(item["post_id"]),
                forumId: JSONBody.int64(item["forum_id"]),
                forumName: JSONBody.string(item["forum_name"]),
                threadTitle: JSONBody.string(item["title"]),
                content: JSONBody.string(item["content"]),
                userName: JSONBody.string(user["user_name"] ?? item["user_name"]),
                portrait: JSONBody.string(user["portrait"] ?? item["user_portrait"]),
                time: JSONBody.int(item["time"]),
                isFloor: JSONBody.int(item["is_floor"]) == 1
            )
        }
        hasMore = JSONBody.bool(object["has_more"])
    }
}

/// c/f/forum/getUserForumLevelInfo: data.user_forum_info, how a user stands
/// in one forum. Nil when the answer carries no member (upstream's
/// checkNotNull), so the sheet can say it could not load instead of
/// showing zeroes as if they were the standing.
struct ForumMemberResult {
    let member: ForumMember?

    init(json data: Data) {
        let object = JSONBody.object(data)
        let info = (object["data"] as? [String: Any])?["user_forum_info"] as? [String: Any]
        guard let info else {
            member = nil
            return
        }
        member = ForumMember(
            level: JSONBody.int(info["level_id"]),
            levelName: JSONBody.string(info["level_name"]),
            score: JSONBody.int(info["cur_score"]),
            levelUpScore: JSONBody.int(info["levelup_score"]),
            followedDays: JSONBody.int(info["is_follow"]) == 1 ? JSONBody.int(info["follow_days"]) : nil,
            signedDays: JSONBody.int(info["sign_days"]),
            threadCount: JSONBody.int(info["thread_num"])
        )
    }
}
