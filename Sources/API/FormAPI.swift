import Foundation
import UIKit

/// Every form-stack endpoint the Android app uses, ported one method at a time from the
/// corresponding RemoteDataSource: the same parameters, the same sign/sig choice, the same
/// literal "null" values where upstream sends them.
extension Notification.Name {
    /// A thread was stored or taken out of the store, from wherever it
    /// happened, for a store list still open underneath to follow. The
    /// userInfo carries `threadId` and, when stored, `markPostId` — the
    /// post it is now read up to; no mark means it left the store.
    static let threadStoreChanged = Notification.Name("oolong.threadStoreChanged")
}

final class FormAPI {
    static let shared = FormAPI()

    private let client: TiebaClient
    private let params: CommonParams

    init(client: TiebaClient = .shared) {
        self.client = client
        self.params = client.params
    }

    private var uid: String { params.session?.uid ?? "" }

    private func requireSession() throws -> Session {
        guard let session = params.session else { throw TiebaClientError.notLoggedIn }
        return session
    }

    // MARK: - 签到 c/c/forum/sign, c/c/forum/msign, c/f/forum/getforumlist

    /// Signs in to one forum. sig is on, as upstream sends it.
    func signForum(forumId: Int64, forumName: String, tbs: String? = nil) async throws -> SignResult {
        var business: [(String, String)] = [
            ("fid", String(forumId)),
            ("kw", forumName),
        ]
        if let tbs { business.append(("tbs", tbs)) }
        let data = try await client.postForm(.form, path: "c/c/forum/sign", params: business, includeTbs: tbs == nil, withSig: true)
        return SignResult(json: data)
    }

    /// One-click sign-in for up to 50 forums; authsid is always the literal "null".
    func multiSign(forumIds: [Int64], tbs: String? = nil) async throws -> MultiSignResult {
        let session = try requireSession()
        guard forumIds.count <= 50 else { throw TiebaClientError.unreadable("一次最多 50 个吧") }
        var business: [(String, String)] = [
            ("user_id", session.uid),
            ("forum_ids", forumIds.map { String($0) }.joined(separator: ",")),
            ("authsid", "null"),
        ]
        if let tbs { business.append(("tbs", tbs)) }
        let data = try await client.postForm(.form, path: "c/c/forum/msign", params: business, includeTbs: tbs == nil, withSig: true)
        return MultiSignResult(json: data)
    }

    /// The limits of one-click sign-in for the account.
    func signForumList() async throws -> SignForumListResult {
        let session = try requireSession()
        let data = try await client.postForm(.form, path: "c/f/forum/getforumlist", params: [("user_id", session.uid)])
        return SignForumListResult(json: data)
    }

    // MARK: - 关注吧 c/c/forum/like, c/c/forum/unfavolike, c/f/forum/forumGuide

    /// Follows a forum. Sent with sig; st_type and authsid are the literal "null".
    func likeForum(forumId: Int64, forumName: String, hasHead: Bool, tbs: String? = nil) async throws {
        let session = try requireSession()
        var business: [(String, String)] = [
            ("kw", forumName),
            ("fid", String(forumId)),
            ("forum_name", forumName),
            ("pagefrom", "FRS"),
            ("st_type", "null"),
            ("user_name", session.userName),
            ("user_id", session.uid),
            ("has_head", hasHead ? "1" : "0"),
            ("authsid", "null"),
        ]
        if let tbs { business.append(("tbs", tbs)) }
        _ = try await client.postForm(.form, path: "c/c/forum/like", params: business, includeTbs: tbs == nil, withSig: true)
    }

    /// Unfollows a forum. Unlike following, this goes without sig.
    func unlikeForum(forumId: Int64, forumName: String, tbs: String? = nil) async throws {
        var business: [(String, String)] = [
            ("fid", String(forumId)),
            ("kw", forumName),
            ("favo_type", "1"),
            ("st_type", "from_frs"),
            ("authsid", "null"),
        ]
        if let tbs { business.append(("tbs", tbs)) }
        _ = try await client.postForm(.form, path: "c/c/forum/unfavolike", params: business, includeTbs: tbs == nil)
    }

    /// A page (from 1) of the forums the account follows.
    func followedForums(page: Int, pageSize: Int = 50) async throws -> FollowedForumsResult {
        let business: [(String, String)] = [
            ("page_no", String(page)),
            ("res_num", String(pageSize)),
            ("sort_type", "3"),
            ("call_from", "3"),
            ("top_forum_num", "0"),
        ]
        let data = try await client.postForm(.form, path: "c/f/forum/forumGuide", params: business, includeTbs: true)
        return FollowedForumsResult(json: data)
    }

    // MARK: - 顶/踩 c/c/agree/opAgree

    /// What an agree applies to; the object type the server expects differs per kind.
    enum AgreeTarget {
        /// The thread itself, identified by its first floor.
        case thread(threadId: Int64, firstPostId: Int64)
        case post(threadId: Int64, postId: Int64)
        case subPost(threadId: Int64, subPostId: Int64)

        var threadId: Int64 {
            switch self {
            case .thread(let id, _), .post(let id, _), .subPost(let id, _): return id
            }
        }

        var objectType: String {
            switch self {
            case .thread: return "3"
            case .post: return "1"
            case .subPost: return "2"
            }
        }

        var objectId: Int64 {
            switch self {
            case .thread(_, let firstPostId): return firstPostId
            case .post(_, let postId): return postId
            case .subPost(_, let subPostId): return subPostId
            }
        }
    }

    /// Agrees, disagrees, or takes it back. Always sent with sig and tbs.
    func opAgree(target: AgreeTarget, forumId: Int64?, undo: Bool = false, disagree: Bool = false) async throws -> AgreeResult {
        var business: [(String, String)] = [
            ("thread_id", String(target.threadId)),
            ("post_id", String(target.objectId)),
            ("op_type", undo ? "1" : "0"),
            ("obj_type", target.objectType),
            ("agree_type", disagree ? "5" : "2"),
        ]
        if let forumId { business.append(("forum_id", String(forumId))) }
        let data = try await client.postForm(.form, path: "c/c/agree/opAgree", params: business, includeTbs: true, withSig: true)
        return AgreeResult(json: data)
    }

    // MARK: - 推荐不感兴趣 c/c/excellent/submitDislike

    /// Tells the server the user doesn't want threads like this one, for the given reasons.
    /// The reasons are the ids the recommendation itself carries (1 不感兴趣, 2 看过了,
    /// 7 屏蔽吧); clickTime is when the user opened the menu, in Unix milliseconds.
    /// Sent without sig, the way the Android app sends it.
    func submitDislike(threadId: Int64, forumId: Int64, reasonIds: [Int], extras: [String], clickTime: Int64) async throws {
        let entry: [String: Any] = [
            "tid": String(threadId),
            "dislike_ids": reasonIds.map(String.init).joined(separator: ","),
            "fid": String(forumId),
            "click_time": clickTime,
            "extra": extras.joined(separator: ","),
        ]
        let json = try JSONSerialization.data(withJSONObject: [entry])
        guard let dislike = String(data: json, encoding: .utf8) else { return }
        _ = try await client.postForm(.form, path: "c/c/excellent/submitDislike", params: [
            ("dislike", dislike),
            ("dislike_from", "homepage"),
        ])
    }

    // MARK: - 屏蔽的吧 c/u/user/getDislikeList, c/c/excellent/submitCancelDislike

    /// The headers the in-app page that lists blocked forums sends.
    private static let dislikePageHeaders: [(String, String)] = [
        ("Accept", "application/json, text/plain, */*"),
        ("X-Requested-With", "XMLHttpRequest"),
        ("Referer", "https://tieba.baidu.com/mo/q/hybrid-main-service/forumBlock/hybrid?nonavigationbar=1&customfullscreen=1&nohead=1&skin=default"),
    ]

    /// A page of the forums the account keeps out of its recommendations.
    func dislikedForums(page: Int) async throws -> DislikedForumsResult {
        let session = try requireSession()
        let query = signedWebQuery([
            ("user_id", session.uid),
            ("pn", String(page)),
            ("rn", "20"),
            ("client_type", "8"),
        ])
        let data = try await client.get(.web, path: "c/u/user/getDislikeList", query: query, extraHeaders: Self.dislikePageHeaders)
        try TiebaErrorReader.checkJson(data)
        return DislikedForumsResult(json: data)
    }

    /// Lets the forum back into the account's recommendations.
    func cancelDislike(forumId: Int64) async throws {
        let session = try requireSession()
        let query = signedWebQuery([
            ("forum_id", String(forumId)),
            ("user_id", session.uid),
            ("client_type", "8"),
        ])
        let data = try await client.get(.web, path: "c/c/excellent/submitCancelDislike", query: query, extraHeaders: Self.dislikePageHeaders)
        try TiebaErrorReader.checkJson(data)
    }

    // MARK: - 吧榜 c/f/material/forumbang

    /// The headers the in-app ranking page sends.
    private static let rankingHeaders: [(String, String)] = [
        ("Accept", "application/json, text/plain, */*"),
        ("X-Requested-With", "XMLHttpRequest"),
        ("Referer", "https://tieba.baidu.com/mo/q/hybrid-usergrow-base/informativeTab"),
    ]

    /// The forums that did best over the last day by the measure [tabCode], such
    /// as `forum_like_num` for most followed. The first tab that carries forums.
    func forumRanking(tabCode: String) async throws -> ForumRanking {
        let query = signedWebQuery([
            ("tab_code", tabCode),
            ("is_need_tab", "0"),
        ], subapp: "tieba")
        let data = try await client.get(.web, path: "c/f/material/forumbang", query: query, extraHeaders: Self.rankingHeaders)
        try TiebaErrorReader.checkJson(data)
        return ForumRanking(json: data)
    }

    // MARK: - 赞过的 c/u/feed/userAgree

    /// The headers the page that lists what the user liked sends.
    private static let likesPageHeaders: [(String, String)] = [
        ("Accept", "application/json, text/plain, */*"),
        ("X-Requested-With", "XMLHttpRequest"),
        ("Subapp-Type", "hybrid"),
        ("Referer", "https://tieba.baidu.com/mo/q/hybrid-main-usercenter/myLike/hybrid?nonavigationbar=1&customfullscreen=1"),
    ]

    /// A page of what the user liked, the latest first: the threads, or with replies
    /// the replies, each under its thread.
    func likes(replies: Bool, page: Int) async throws -> LikedResult {
        _ = try requireSession()
        let business: [(String, String)] = [
            ("tab_id", replies ? "2" : "1"),
            ("pn", String(page)),
            ("rn", "20"),
            ("subapp_type", "hybrid"),
        ]
        let data = try await client.postForm(.web, path: "c/u/feed/userAgree", params: business, includeTbs: true, extraHeaders: Self.likesPageHeaders)
        try TiebaErrorReader.checkJson(data)
        return LikedResult(json: data)
    }

    // MARK: - 拉黑的用户 c/u/user/userBlackPage

    /// The headers the in-app page that lists barred users sends.
    private static let blackListPageHeaders: [(String, String)] = [
        ("Accept", "application/json, text/plain, */*"),
        ("X-Requested-With", "XMLHttpRequest"),
        ("Referer", "https://tieba.baidu.com/mo/q/hybrid-main-service/blackList/hybrid?nonavigationbar=1&customfullscreen=1"),
    ]

    /// A page of the users the account barred.
    func blackList(page: Int) async throws -> BlackListResult {
        _ = try requireSession()
        let query = signedWebQuery([
            ("pn", String(page)),
            ("rn", "30"),
        ])
        let data = try await client.get(.web, path: "c/u/user/userBlackPage", query: query, extraHeaders: Self.blackListPageHeaders)
        try TiebaErrorReader.checkJson(data)
        return BlackListResult(json: data)
    }

    // MARK: - 热门话题 c/f/hottopic/topicDetail

    /// The headers the hot lists and topic pages send.
    private static let hotListPageHeaders: [(String, String)] = [
        ("Accept", "application/json, text/plain, */*"),
        ("X-Requested-With", "XMLHttpRequest"),
        ("Referer", "https://tieba.baidu.com/mo/q/hybrid-usergrow-base/informativeTab"),
    ]

    /// A page of a hot topic, by id, or by name when the id isn't known.
    func topicDetail(topicId: Int64, name: String, page: Int, lastThreadId: Int64) async throws -> TopicDetailResult {
        let query: [(String, String)] = [
            ("topic_id", String(topicId)),
            ("topic_name", name),
            ("is_new", "1"),
            ("is_share", "1"),
            ("pn", String(page)),
            ("rn", "10"),
            ("offset", String((page - 1) * 10)),
            ("last_id", String(lastThreadId)),
            ("_client_type", "2"),
            ("_client_version", TiebaProfile.web.version),
        ]
        let data = try await client.get(.web, path: "c/f/hottopic/topicDetail", query: query, extraHeaders: Self.hotListPageHeaders)
        try TiebaErrorReader.checkJson(data)
        return TopicDetailResult(json: data)
    }

    // MARK: - 收藏 c/c/post/addstore, c/c/post/rmstore, c/f/post/threadstore

    /// Adds the thread to the store, marked read up to postId.
    func addStore(threadId: Int64, postId: Int64) async throws {
        let json = "[{\"pid\":\"" + String(postId) + "\",\"status\":1,\"tid\":\"" + String(threadId) + "\"}]"
        _ = try await client.postForm(.form, path: "c/c/post/addstore", params: [("data", json)])
        NotificationCenter.default.post(
            name: .threadStoreChanged, object: nil,
            userInfo: ["threadId": threadId, "markPostId": postId]
        )
    }

    /// Removes the thread from the store; without a forum the store page sends fid as "null".
    func removeStore(threadId: Int64, forumId: Int64?, tbs: String? = nil) async throws {
        let session = try requireSession()
        var business: [(String, String)] = [
            ("tid", String(threadId)),
            ("fid", forumId.map { String($0) } ?? "null"),
            ("user_id", session.uid),
        ]
        if let tbs { business.append(("tbs", tbs)) }
        _ = try await client.postForm(.form, path: "c/c/post/rmstore", params: business, includeTbs: tbs == nil)
        NotificationCenter.default.post(
            name: .threadStoreChanged, object: nil,
            userInfo: ["threadId": threadId]
        )
    }

    /// A page of the account's stored threads.
    func threadStore(page: Int) async throws -> ThreadStoreResult {
        let session = try requireSession()
        let business: [(String, String)] = [
            ("user_id", session.uid),
            ("pn", String(page)),
            ("rn", "20"),
        ]
        let data = try await client.postForm(.form, path: "c/f/post/threadstore", params: business)
        return ThreadStoreResult(json: data)
    }

    // MARK: - 关注用户 c/c/user/follow, c/c/user/unfollow

    func followUser(portrait: String, tbs: String? = nil) async throws {
        var business: [(String, String)] = [
            ("portrait", portrait),
            ("authsid", "null"),
            ("from_type", "2"),
            ("in_live", "0"),
        ]
        if let tbs { business.append(("tbs", tbs)) }
        _ = try await client.postForm(.form, path: "c/c/user/follow", params: business, includeTbs: tbs == nil, withSig: true)
    }

    func unfollowUser(portrait: String, tbs: String? = nil) async throws {
        var business: [(String, String)] = [
            ("portrait", portrait),
            ("authsid", "null"),
            ("from_type", "2"),
            ("in_live", "0"),
        ]
        if let tbs { business.append(("tbs", tbs)) }
        _ = try await client.postForm(.form, path: "c/c/user/unfollow", params: business, includeTbs: tbs == nil)
    }

    // MARK: - 关注/粉丝列表 c/u/follow/followList, c/u/fans/page

    /// One page (from 1) of the users [uid] follows.
    func follows(uid: Int64, page: Int) async throws -> FollowListPage {
        let data = try await client.postForm(.form, path: "c/u/follow/followList", params: [("uid", String(uid)), ("pn", String(page))])
        try TiebaErrorReader.checkJson(data)
        return FollowListPage(json: data, fans: false)
    }

    /// One page (from 1) of the users who follow [uid].
    func fans(uid: Int64, page: Int) async throws -> FollowListPage {
        let data = try await client.postForm(.form, path: "c/u/fans/page", params: [("uid", String(uid)), ("pn", String(page))])
        try TiebaErrorReader.checkJson(data)
        return FollowListPage(json: data, fans: true)
    }

    // MARK: - 关注的吧 c/f/forum/like (form, JSON)

    /// One page (from 1) of the forums [uid] follows, with slogans: the form
    /// version of the endpoint, the one upstream reads. The protobuf version
    /// has no slogan field, so the profile's 关注吧 tab uses this.
    func likedForums(uid: Int64, page: Int) async throws -> LikedForumsPage {
        // Upstream sends the viewer's uid and, for another user's page,
        // friend_uid plus is_guest. Logged out there is no viewer uid, so the
        // call is just the target with is_guest.
        var business: [(String, String)] = [
            ("page_no", String(page)),
            ("page_size", "50"),
        ]
        let viewerUid = (try? requireSession())?.uidValue ?? 0
        if viewerUid != 0 {
            business.append(("uid", String(viewerUid)))
            if viewerUid != uid {
                business.append(("friend_uid", String(uid)))
                business.append(("is_guest", "1"))
            }
        } else {
            business.append(("friend_uid", String(uid)))
            business.append(("is_guest", "1"))
        }
        let data = try await client.postForm(.form, path: "c/f/forum/like", params: business)
        return LikedForumsPage(json: data)
    }

    // MARK: - 黑名单 c/u/user/getUserBlackInfo, c/c/user/setUserBlack

    func blackInfo(targetUid: Int64) async throws -> BlackInfo {
        let data = try await client.postForm(.form, path: "c/u/user/getUserBlackInfo", params: [("black_uid", String(targetUid))])
        return BlackInfo(json: data)
    }

    func setBlack(targetUid: Int64, follow: Bool, interact: Bool, chat: Bool) async throws {
        func flag(_ barred: Bool) -> Int { barred ? 1 : 0 }
        let perms = "{\"follow\":" + String(flag(follow)) + ",\"interact\":" + String(flag(interact)) + ",\"chat\":" + String(flag(chat)) + "}"
        let business: [(String, String)] = [
            ("black_uid", String(targetUid)),
            ("perm_list", perms),
        ]
        _ = try await client.postForm(.form, path: "c/c/user/setUserBlack", params: business, includeTbs: true)
    }

    // MARK: - 改资料 c/c/profile/modify

    func modifyProfile(nickName: String, sex: Int, intro: String, birthdayShown: Bool, birthdayTime: Int64) async throws {
        let business: [(String, String)] = [
            ("birthday_show_status", birthdayShown ? "1" : "0"),
            ("birthday_time", String(birthdayTime)),
            ("intro", intro),
            ("sex", String(sex)),
            ("nick_name", nickName),
            ("need_keep_nickname_flag", "0"),
        ]
        _ = try await client.postForm(.form, path: "c/c/profile/modify", params: business)
    }

    // MARK: - 换头像 c/c/img/portrait

    /// Uploads [image] as the account's new portrait, the way upstream's
    /// uploadPortrait does: one multipart shot, the signed common params plus
    /// the picture as field "pic", POST c/c/img/portrait. Returns the server's
    /// in-review message when it answers 300003 (the portrait is being
    /// reviewed), nil when the portrait is live at once.
    func uploadPortrait(image: UIImage) async throws -> String? {
        guard let bytes = image.jpegData(compressionQuality: 0.9) else {
            throw TiebaClientError.unreadable("图片读取失败")
        }
        do {
            _ = try await client.postMultipart(
                .form, path: "c/c/img/portrait",
                fields: client.params.form(.form),
                fileField: "pic", file: [UInt8](bytes)
            )
            return nil
        } catch let error as TiebaServerError where error.code == 300003 {
            return error.message.isEmpty ? "头像审核中" : error.message
        }
    }

    // MARK: - 吧务 c/c/bawu/delpost, c/c/bawu/delthread, c/f/ueg/checkjubao

    func deletePost(threadId: Int64, postId: Int64, forumId: Int64, tbs: String? = nil) async throws {
        var business: [(String, String)] = [
            ("tid", String(threadId)),
            ("pid", String(postId)),
            ("fid", String(forumId)),
            ("is_floor", "1"),
        ]
        if let tbs { business.append(("tbs", tbs)) }
        _ = try await client.postForm(.form, path: "c/c/bawu/delpost", params: business, includeTbs: tbs == nil)
    }

    /// Deletes a reply inside a floor, with the parameters upstream
    /// sends for one: isfloor 1, src 3, and delete_my_post for one's own.
    func deleteSubPost(threadId: Int64, postId: Int64, forumId: Int64, forumName: String, ownPost: Bool) async throws {
        var business: [(String, String)] = [
            ("fid", String(forumId)),
            ("word", forumName),
            ("z", String(threadId)),
            ("pid", String(postId)),
            ("isfloor", "1"),
            ("src", "3"),
            ("is_vipdel", ownPost ? "0" : "1"),
        ]
        if ownPost { business.append(("delete_my_post", "1")) }
        _ = try await client.postForm(.form, path: "c/c/bawu/delpost", params: business)
    }

    func deleteThread(threadId: Int64, forumId: Int64, tbs: String? = nil) async throws {
        var business: [(String, String)] = [
            ("tid", String(threadId)),
            ("fid", String(forumId)),
        ]
        if let tbs { business.append(("tbs", tbs)) }
        _ = try await client.postForm(.form, path: "c/c/bawu/delthread", params: business, includeTbs: tbs == nil)
    }

    /// The address of the page for reporting the post, from c/f/ueg/checkjubao.
    /// Upstream sends category and pid, not post_id, and reads the page out of data.url.
    func reportUrl(postId: Int64) async throws -> ReportCheckResult {
        let data = try await client.postForm(.form, path: "c/f/ueg/checkjubao", params: [
            ("category", "1"),
            ("pid", String(postId)),
        ])
        return ReportCheckResult(json: data)
    }

    // MARK: - 消息 c/s/msg, c/u/feed/replyme, c/u/feed/atme

    /// Unread counts; the request carries no parameters of its own.
    func reminder() async throws -> ReminderResult {
        let data = try await client.postForm(.messageForm, path: "c/s/msg", params: [])
        return ReminderResult(json: data)
    }

    func replyMe(page: Int) async throws -> FeedResult {
        try await feed(path: "c/u/feed/replyme", page: page)
    }

    func atMe(page: Int) async throws -> FeedResult {
        try await feed(path: "c/u/feed/atme", page: page)
    }

    private func feed(path: String, page: Int) async throws -> FeedResult {
        let device = params.deviceIdentity
        let business: [(String, String)] = [
            ("pn", String(page)),
            ("uid", uid),
            ("time", "0"),
            ("tid", "0"),
            ("is_first", "0"),
            ("call_from", ""),
            ("scr_dip", String(device.screenDensity)),
            ("scr_h", String(device.screenHeight)),
            ("scr_w", String(device.screenWidth)),
        ]
        let data = try await client.postForm(.messageForm, path: path, params: business)
        return FeedResult(json: data)
    }

    // MARK: - 本吧等级 c/f/forum/getUserForumLevelInfo

    /// How the user with [portrait] stands in forum [forumId]: level, title,
    /// experience, days followed and signed, threads started there. Sent
    /// without sig, the way upstream sends it; the portrait goes without
    /// its "?..." suffix, which the endpoint does not take.
    func forumMember(portrait: String, forumId: Int64) async throws -> ForumMember {
        let bare = portrait.split(separator: "?", maxSplits: 1).first.map(String.init) ?? portrait
        let data = try await client.postForm(.form, path: "c/f/forum/getUserForumLevelInfo", params: [
            ("forum_id", String(forumId)),
            ("friend_portrait", bare),
        ], withSig: false)
        guard let member = ForumMemberResult(json: data).member else {
            throw TiebaClientError.unreadable("没有查到本吧等级")
        }
        return member
    }

    // MARK: - 网页栈的签名查询

    /// Signed query of a data request an in-app web page sends.
    func signedWebQuery(_ extra: [(String, String)], subapp: String = "client_fe") -> [(String, String)] {
        let all = params.form(.web, includeTbs: true) + extra + [("subapp_type", subapp)]
        return FormSignature.signedParams(all, withSig: false)
    }
}
