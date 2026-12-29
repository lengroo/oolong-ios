import Foundation

/// A user, from tieba.User.
struct TiebaUser: Identifiable, Hashable {
    let id: Int64
    let name: String
    var nameShow: String
    var portrait: String
    let level: Int
    /// Counts from the User message, when the response carried them (the profile
    /// and getuserinfo calls do): users followed, fans, replies, threads, forums
    /// followed. Zero when the response did not send them — authors in lists
    /// never carry them, so a zero here means "not sent", not "none".
    var concernNum: Int = 0
    var fansNum: Int = 0
    var postNum: Int = 0
    var threadNum: Int = 0
    var myLikeNum: Int = 0
    /// The user's signature, from User.intro 34. Empty when the response did not
    /// send it.
    var intro: String = ""
    /// The sex, from User.sex 32: 1 male, 2 female, anything else unset.
    var sex: Int = 0
    /// The account age as the server words it, from User.tb_age 38: the facts
    /// row shows "吧龄 \(tbAge) 年", so this holds only the number ("6.9").
    var tbAge: String = ""
    /// The Tieba id, from User.tieba_uid 120: the number the facts row shows
    /// after "ID:". Empty when the response did not send it.
    var tiebaUid: String = ""
    /// The IP location, from User.ip_address 127 ("山东"). Empty when absent.
    var ipLocation: String = ""
    /// Total likes received, from User.total_agree_num 118: the 获赞 count.
    var agreeCount: Int = 0
    /// The birthday the edit page round-trips, from User.birthday_info 96:
    /// birthday_time 1 (Unix seconds, 0 unset) and birthday_show_status 2.
    var birthdayTime: Int64 = 0
    var birthdayShown: Bool = false
    /// The verified badges, when the server sends them: bazhu_grade.desc 105
    /// and new_god_data.field_name 101 (only when its status is not 0).
    var bazhuTitle: String = ""
    var godField: String = ""

    /// The signature as shown: upstream treats its own default line
    /// ("签名是一种态度，我想我可以更酷") as no signature at all.
    var displayIntro: String {
        intro == "签名是一种态度，我想我可以更酷" ? "" : intro
    }

    /// The name as shown: the nickname, or the username when there is no nickname.
    /// With 同时显示用户名和昵称 on, both when they differ: "昵称（用户名）", upstream's
    /// StringUtil.userNameAndNickName — the username part in the secondary colour
    /// upstream uses cannot be expressed in a plain string, so it rides along here.
    var displayName: String {
        let shown = nameShow.isEmpty ? name : nameShow
        if SettingsStore.shared.showBothUsernameAndNickname,
           !nameShow.isEmpty, !name.isEmpty, nameShow != name {
            return "\(nameShow.bidiIsolated)（\(name.bidiIsolated)）"
        }
        return shown.bidiIsolated
    }

    static func portraitURL(_ portrait: String) -> URL? {
        if portrait.isEmpty { return nil }
        if portrait.hasPrefix("http") { return URL(string: portrait) }
        return URL(string: "https://himg.bdimg.com/sys/portrait/item/" + portrait)
    }

    var portraitURL: URL? { TiebaUser.portraitURL(portrait) }

    /// The large avatar, upstream's StringUtil.getBigAvatarUrl: the same
    /// portrait on the /sys/portraith/item/ path, for the 80pt header avatar.
    /// The host answers the path over https (verified with curl, 2026-12-06).
    var portraitBigURL: URL? { TiebaUser.portraitBigURL(portrait) }

    static func portraitBigURL(_ portrait: String) -> URL? {
        if portrait.isEmpty { return nil }
        if portrait.hasPrefix("http") { return URL(string: portrait) }
        return URL(string: "https://himg.bdimg.com/sys/portraith/item/" + portrait)
    }
}

/// One run of a rich text block, from tieba.PbContent.
struct RichContent: Identifiable, Hashable {
    let id = UUID()
    let type: Int
    let text: String
    let link: String
    let src: String
    let bigSrc: String
    let width: Int
    let height: Int
    /// Newer servers put the picture on their CDN and leave src/bigSrc empty: cdnSrc is the small
    /// copy, bigCdnSrc the large one, originSrc the untouched upload.
    var cdnSrc: String = ""
    var bigCdnSrc: String = ""
    var originSrc: String = ""
    /// The server's own long-picture flag (PbContent 34 / Media 19): a picture
    /// the server already knows is far taller than wide.
    var isLongPic: Bool = false

    /// Types the client renders as an image rather than text.
    var isImage: Bool { imageURL != nil }

    /// The best copy of the picture the response offered, widest first.
    var imageURL: URL? {
        for raw in [bigCdnSrc, cdnSrc, bigSrc, src, originSrc] where !raw.isEmpty {
            if let url = URL(string: raw) { return url }
        }
        return nil
    }

    /// The copy the full-screen viewer loads: the untouched upload first,
    /// then the large copies, then the small ones. imageURL prefers the large
    /// CDN copy and falls to the small one when it is missing, which leaves a
    /// long picture stretched full-width from a small copy — blurry, and the
    /// text unreadable. The viewer shows one picture at a time and can zoom
    /// it, so it takes the original when the server sent one. Thumbnails
    /// keep imageURL: they are small, and the small copy is enough there.
    var fullImageURL: URL? {
        for raw in [originSrc, bigCdnSrc, bigSrc, cdnSrc, src] where !raw.isEmpty {
            if let url = URL(string: raw) { return url }
        }
        return nil
    }
}

/// A forum as a list shows it, from LoginForumInfo / SimpleForum.
struct ForumSummary: Identifiable, Hashable {
    let id: Int64
    let name: String
    let avatar: String
    let memberNum: Int
    let postNum: Int
    /// The account's level in the forum, and whether today's sign-in is already done; forumGuide
    /// sends both and one-click sign-in needs them.
    var level: Int = 0
    var isSigned: Bool = false
    /// The forum's slogan, from the liked-forums JSON entry: the second line of
    /// the 关注吧 row. Empty when the server did not send one.
    var slogan: String = ""

    var avatarURL: URL? { avatar.isEmpty ? nil : URL(string: avatar) }
}

/// A forum's own header, from frsPage.ForumInfo.
struct ForumDetail: Identifiable, Hashable {
    let id: Int64
    let name: String
    let userLevel: Int
    let levelName: String
    let memberNum: Int
    let postNum: Int
    let threadNum: Int
    let avatar: String
    let slogan: String
    let isLike: Bool
    /// The picture the forum has set for the top of its page, from the
    /// response's activity_head; nil when it has set none (adverts and
    /// stock gradients in its place are left out at decode time).
    var headImage: String? = nil

    var avatarURL: URL? { avatar.isEmpty ? nil : URL(string: avatar) }
}

/// How a user stands in one forum, from c/f/forum/getUserForumLevelInfo.
struct ForumMember: Hashable {
    let level: Int
    /// The forum's own name for the level.
    let levelName: String
    let score: Int
    /// The score the next level takes.
    let levelUpScore: Int
    /// How long they have followed the forum, or nil when they don't.
    let followedDays: Int?
    /// Days signed in to the forum in a row.
    let signedDays: Int
    let threadCount: Int
}

/// Which page a list is on, from tieba.Page.
struct PageInfo: Hashable {
    let currentPage: Int
    let totalPage: Int
    let hasMore: Bool
    let totalCount: Int

    static let first = PageInfo(currentPage: 1, totalPage: 1, hasMore: false, totalCount: 0)
}

/// One thread in a forum list, from tieba.ThreadInfo.
struct ThreadSummary: Identifiable, Hashable {
    let id: Int64
    let title: String
    /// Mutable on purpose: the thread page's count takes in the first
    /// floor, which lists leave out, so the decoder takes one off it.
    var replyNum: Int
    let viewNum: Int
    let agreeNum: Int
    let commentNum: Int
    let createTime: Int
    let isTop: Bool
    let isGood: Bool
    let author: TiebaUser?
    let abstracts: [RichContent]
    /// Mutable on purpose: the thread page's own ThreadInfo carries no forum
    /// (the forum rides beside it in the response), so the decoder fills these
    /// in from the response's forum when the thread's own are empty.
    var forumId: Int64
    var forumName: String
    /// The forum's avatar, from the feed card's forum_avatar or the thread
    /// page's forum; empty when the server did not send one, and the feed
    /// chip stays text-only.
    var forumAvatar: String = ""
    /// The last reply time the feed card gives (extra_data type 3), 0 when it
    /// does not: the recommend/follow rows show it when it is later than the
    /// post time.
    var lastReplyTime: Int = 0
    /// The thread's video, when it has one.
    var video: TiebaVideo? = nil
    /// The pictures the thread carries, from ThreadInfo.media 22 — the list previews these.
    var media: [RichContent] = []
    /// The thread's vote, from ThreadInfo.poll_info 74; nil when the thread has none.
    /// Decoded only for now — no view shows it yet.
    var poll: Poll? = nil
    /// The reasons the recommendation itself offers for not wanting this thread,
    /// from ThreadPersonalized.dislikeResource; empty when it carries none.
    var dislikeOptions: [DislikeOption] = []
    /// The first floor's post id, from ThreadInfo.firstPostId 40; the agree call for
    /// the thread itself needs it, and it is 0 when the server did not send it.
    var firstPostId: Int64 = 0
    /// Whether this account already liked the thread, from ThreadInfo.agree 126
    /// (Agree.hasAgree 2); false when the server did not say.
    var hasAgree: Bool = false
    /// Whether the thread is an official activity post: ThreadInfo.thread_type 26
    /// in {41, 76} — 41 in forums, 76 put into the recommendations — upstream's
    /// ActivityThreadTypes. The 屏蔽 page filters these.
    var isActivity: Bool = false
    /// The store's read-up-to mark, from threadstore's mark_pid; 0 outside
    /// the store list or when the server did not send one. Undoing a
    /// removal stores the thread again read up to here.
    var storeMarkPostId: Int64 = 0
    /// The newest post the store list knew of (max_pid) and how many posts
    /// came after the mark (count), for following what a thread page
    /// changes about its mark.
    var storeMaxPostId: Int64 = 0
    var storeNewPostCount: Int = 0

    var createdDate: Date { Date(timeIntervalSince1970: TimeInterval(createTime)) }
    /// The time the feed row shows: the last reply when the feed says the thread
    /// was replied to after it was posted, else the post time. Upstream writes
    /// "X回复", with a space when X ends in a digit.
    var displayTimeText: String {
        let replied = lastReplyTime > createTime
        let date = Date(timeIntervalSince1970: TimeInterval(replied ? lastReplyTime : createTime))
        let relative = date.relativeDescription
        guard replied else { return relative }
        return relative.last?.isNumber == true ? relative + " 回复" : relative + "回复"
    }
    /// Whether the preview has anything to show: text, or an emoticon on its
    /// own (an emoticon-only post has empty previewText, but still renders).
    var hasPreview: Bool {
        !previewText.isEmpty || abstracts.contains { $0.type == 2 }
    }
    /// The thread's preview text: the abstracts' text and pictures, in order.
    /// An emoticon run contributes nothing here — it is not text, and the
    /// literal token must never leak into a plain-text preview or a keyword
    /// match; the rows render it as a picture instead.
    var previewText: String {
        abstracts.map { content in
            if content.type == 2 { return "" }
            return content.isImage ? "[图片]" : content.text
        }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
    }
    var previewImages: [RichContent] {
        // Upstream's feed card shows the thread's medias, not the abstract
        // snippets: media carries the large and original copies plus real
        // dimensions, while an abstract only carries the small src and no
        // dimensions (Abstract.proto has no cdn/big/origin or width/height
        // fields), so it renders small and blurry when stretched large.
        // Fall back to the abstracts when the thread sent no media.
        if !media.isEmpty { return media.filter { $0.isImage } }
        return abstracts.filter { $0.isImage }
    }
}

/// A vote on a thread, from tieba.PollInfo (ThreadInfo.poll_info 74): the title 12,
/// whether several choices can be picked 2, the people count 3, whether this account
/// already voted 5 and what it picked 6, the deadline 8, the choices 9, the state 10.
struct Poll: Hashable {
    let title: String
    let isMulti: Bool
    /// How many people have voted (PollInfo total_num, field 3) — the "N 人参与" count.
    let voters: Int64
    /// The shares' denominator, as upstream computes it: the options' votes added up.
    var totalOptionVotes: Int64 { options.reduce(0) { $0 + $1.votes } }
    let isPolled: Bool
    let polledValue: String
    let endTime: Int
    let options: [PollOption]
    let status: Int
}

/// One choice in a vote, from tieba.PollOption: id 1, vote count 2, text 3, image 4.
struct PollOption: Identifiable, Hashable {
    let id: Int
    let votes: Int64
    let text: String
    let image: String
}

/// One reason the recommendation offers for not wanting a thread, from DislikeReason:
/// the text 1, the id 2, the extra payload 3, the schema 4. A non-empty schema is
/// where the option leads instead of disliking, such as a report page.
struct DislikeOption: Hashable {
    let id: Int
    let reason: String
    let extra: String
    var schema: String = ""
}

/// One reply in a thread, from tieba.Post.
struct PostModel: Identifiable, Hashable {
    let id: Int64
    let floor: Int
    let time: Int
    let contents: [RichContent]
    let author: TiebaUser?
    /// Mutable on purpose: deleting a reply inside the floor takes it out
    /// of the preview and the count where it sits, without a reload.
    var subPostNumber: Int
    var subPosts: [SubPostModel]
    /// Whether this account already liked the post, from Post.agree 37 (hasAgree 2).
    var hasAgree: Bool = false
    let threadId: Int64
    /// The video in this post, when it has one.
    var video: TiebaVideo? = nil
    /// The IP location, from Post.lbs_info 7 (Lbs.name 3); empty when the
    /// response did not send it.
    var location: String = ""

    var text: String {
        contents.map { $0.isImage ? "" : $0.text }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// The text as copied: a link brings the address it leads to with it.
    var copiedText: String { contents.copiedText }
    var images: [RichContent] { contents.filter { $0.isImage } }
    var createdDate: Date { Date(timeIntervalSince1970: TimeInterval(time)) }
    var floorLabel: String { floor > 0 ? "\(floor)楼" : "" }
}

/// One reply inside a post (楼中楼), from tieba.SubPostList.
struct SubPostModel: Identifiable, Hashable {
    let id: Int64
    let floor: Int
    let time: Int
    let contents: [RichContent]
    let author: TiebaUser?
    /// The likes on this reply, from SubPostList.agree 9 (Agree: agreeNum 1,
    /// hasAgree 2); zero when the response did not send them.
    var agreeNum: Int = 0
    var hasAgree: Bool = false
    /// The IP location, from SubPostList.location 10 (Lbs.name 3); empty when
    /// the response did not send it.
    var location: String = ""

    var text: String {
        contents.map { $0.isImage ? "" : $0.text }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// The text as copied: a link brings the address it leads to with it.
    var copiedText: String { contents.copiedText }
    var images: [RichContent] { contents.filter { $0.isImage } }
    var createdDate: Date { Date(timeIntervalSince1970: TimeInterval(time)) }
}

/// The web address of a floor of a thread, or of the reply `subPostId` in it,
/// which DeepLink reads back to the same floor or reply.
func postUrl(threadId: Int64, postId: Int64, subPostId: Int64 = 0) -> String {
    "https://tieba.baidu.com/p/\(threadId)?pid=\(postId)&cid=\(subPostId)#\(subPostId != 0 ? subPostId : postId)"
}

/// The address `url` leads to: links out of Tieba pass through its check page
/// (/mo/q/checkurl), which names the real address in its `url` parameter.
func realAddress(_ url: String) -> String {
    guard let components = URLComponents(string: url), components.path == "/mo/q/checkurl",
          let target = components.queryItems?.first(where: { $0.name == "url" })?.value else {
        return url
    }
    let fixed = target.replacingOccurrences(of: "http://https://", with: "https://")
    guard let parsed = URLComponents(string: fixed),
          parsed.scheme == "http" || parsed.scheme == "https", parsed.host != nil else {
        return url
    }
    return fixed
}

/// Whether `text` reads as a web address rather than as the name of one.
func isAddressLike(_ text: String) -> Bool {
    addressLikeHost(text) != nil
}

/// The host `text` names when it reads as a web address, lowercased.
private func addressLikeHost(_ text: String) -> String? {
    let pattern = #"(?i)(?:https?://)?((?:[a-z0-9-]+\.)+[a-z]{2,})(?::\d+)?(?:[/?#]\S*)?"#
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let regex = try? NSRegularExpression(pattern: pattern),
          let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
          match.range == NSRange(trimmed.startIndex..., in: trimmed),
          let hostRange = Range(match.range(at: 1), in: trimmed) else {
        return nil
    }
    return trimmed[hostRange].lowercased()
}

/// Where `url` really goes when `text` reads as an address on another site, or nil.
private func misleadingLinkHost(text: String, url: String) -> String? {
    guard let shown = addressLikeHost(text),
          let host = URLComponents(string: realAddress(url))?.host?.lowercased() else {
        return nil
    }
    return sameSite(host, shown) ? nil : host
}

private func sameSite(_ a: String, _ b: String) -> Bool { siteOf(a) == siteOf(b) }

/// The registered domain: the last two labels, three under a country's
/// second level as com.cn.
private func siteOf(_ host: String) -> String {
    let labels = host.split(separator: ".").map(String.init)
    let secondLevels: Set<String> = ["com", "net", "org", "gov", "edu", "co", "ac"]
    let count = labels.count >= 3 && labels[labels.count - 1].count == 2
        && secondLevels.contains(labels[labels.count - 2]) ? 3 : 2
    return labels.suffix(count).joined(separator: ".")
}

extension Array where Element == RichContent {
    /// The contents as copied: a link is copied with the address it leads to —
    /// the address whole when the link shows an address (which can be cut
    /// short), after its name when it shows a name instead. Pictures copy as
    /// nothing, the way `text` leaves them out.
    var copiedText: String {
        map { content in
            guard !content.isImage else { return "" }
            // PbContent type 1 is a link; the rest copy as they read.
            guard content.type == 1, !content.link.isEmpty else { return content.text }
            let address = realAddress(content.link)
            guard address.hasPrefix("http://") || address.hasPrefix("https://") else {
                return content.text
            }
            if misleadingLinkHost(text: content.text, url: content.link) == nil,
               isAddressLike(content.text) {
                return address
            }
            // Set off by spaces, so what follows doesn't read as part of the address.
            return "\(content.text) \(address) "
        }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// A thread's page: the thread, its posts and where the list is.
struct ThreadPage {
    let thread: ThreadSummary?
    let forum: ForumSummary?
    let posts: [PostModel]
    let page: PageInfo
    /// Whether the server has a pick （推荐） of this thread's replies;
    /// without one, asking for it gives them oldest first.
    var hasPick: Bool = true
}

/// A forum's page: its header, the threads and where the list is.
struct ForumPage {
    let forum: ForumDetail?
    let threads: [ThreadSummary]
    let page: PageInfo
    /// The tabs the forum's moderators set up, from nav_tab_info.
    var tabs: [ForumTab] = []
}

/// One of the tabs a forum's moderators set up, from FrsTabInfo: only the general tabs
/// (isGeneralTab 1, tabType 15) are shown.
struct ForumTab: Identifiable, Hashable {
    let tabId: Int
    let tabName: String
    let tabType: Int

    var id: Int { tabId }
}


/// What a user profile page shows, from c/u/user/profile.
struct UserProfile {
    let user: TiebaUser?
    let isFriend: Bool
    let posts: [UserPostItem]
}

/// One thread or reply on a user page, from tieba.PostInfoList.
struct UserPostItem: Identifiable {
    let forumId: Int64
    let threadId: Int64
    let postId: Int64
    let isThread: Bool
    let createTime: Int
    let forumName: String
    let title: String
    let contents: [RichContent]
    let replyNum: Int
    let agreeNum: Int
    /// The thread's pictures, from PostInfoList.media 16: the 帖子 tab's grid
    /// shows these, the way upstream's feed card shows the thread's medias.
    /// Empty for replies and for threads the server sent no media for.
    var media: [RichContent] = []
    /// Whether this account already liked the thread, from PostInfoList.agree 40
    /// (Agree.hasAgree 2): the like button's base state.
    var hasAgree: Bool = false

    var id: Int64 { postId != 0 ? postId : threadId }
    var createdDate: Date { Date(timeIntervalSince1970: TimeInterval(createTime)) }
    var text: String {
        contents.map { $0.isImage ? "[图片]" : $0.text }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// A page of what a user posted, from c/u/feed/userpost.
struct UserPostPage {
    let items: [UserPostItem]
    let hidePost: Bool
}

/// One like on one of the account posts, from AgreeMeResponseData.
struct AgreeMeItem: Identifiable {
    let thread: ThreadSummary?
    let time: Int
    let type: Int
    let agreeer: TiebaUser?

    var id: String { "\(thread?.id ?? 0)-\(agreeer?.id ?? 0)-\(time)" }
    var createdDate: Date { Date(timeIntervalSince1970: TimeInterval(time)) }
}

struct AgreeMePage {
    let items: [AgreeMeItem]
    let hasMore: Bool
}

/// A hot topic, from tieba.RecommendTopicList or TopicList.
struct HotTopic: Identifiable, Hashable {
    let id: Int64
    let name: String
    let discussCount: Int
    let description: String
    let picture: String

    var pictureURL: URL? { picture.isEmpty ? nil : URL(string: picture) }
}


/// A video attached to a thread or a post, from tieba.VideoInfo.
struct TiebaVideo: Hashable, Identifiable {
    var id: String { url }
    let url: String
    let duration: Int
    let width: Int
    let height: Int
    let thumbnail: String
    let thumbnailWidth: Int
    let thumbnailHeight: Int

    var thumbnailURL: URL? { thumbnail.isEmpty ? nil : URL(string: thumbnail) }
    var playURL: URL? { url.isEmpty ? nil : URL(string: url) }
    var aspect: Double {
        guard width > 0, height > 0 else { return 16.0 / 9.0 }
        return Double(width) / Double(height)
    }
    var durationText: String {
        guard duration > 0 else { return "" }
        let minutes = duration / 60
        let seconds = duration % 60
        return String(format: "%d:%02d", minutes, seconds)
    }
}

/// What came back from posting a reply.
struct AddPostResult {
    let postId: Int64
    let threadId: Int64
    let message: String
    /// Set when the server asked for a captcha without failing the call outright.
    let captcha: CaptchaChallenge?
}
