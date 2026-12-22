import Foundation

/// The protobuf-stack endpoints beyond the forum and thread pages: profiles, what a user posted,
/// the explore feeds, search suggestions and the likes on one's posts. Each builds the same
/// message the corresponding RemoteDataSource builds on Android, field for field.
final class ProtobufAPI {
    static let shared = ProtobufAPI()

    private let client: TiebaClient
    private let params: CommonParams
    private var personalizedRequests = 0
    private var generalTabRequests = 0
    private var threadListRequests = 0

    init(client: TiebaClient = .shared) {
        self.client = client
        self.params = client.params
    }

    private var device: DeviceIdentity { params.deviceIdentity }

    // MARK: - 吧信息 c/f/forum/getforumdetail

    /// What the forum's info page shows. GetForumDetailRequestData: common 1, forum_id 2.
    func forumDetail(forumId: Int64) async throws -> ForumDetail? {
        var request = ProtoWriter()
        var data = ProtoWriter()
        // GetForumDetailRequestData: forum_id 1, common 2 — the reverse of most messages.
        data.int64(1, forumId)
        data.message(2, params.commonRequest(.proto))
        request.message(1, data.data)
        let bytes = try await client.postProtobuf(.proto, path: "c/f/forum/getforumdetail?cmd=303021&format=protobuf", message: request.data, fields: params.stokenField())
        return PbDecode.forumDetailResponse(bytes)
    }

    // MARK: - 吧规 c/f/forum/forumRuleDetail

    /// ForumRuleDetailRequestData: common 1, forum_id 2.
    func forumRule(forumId: Int64) async throws -> String {
        var request = ProtoWriter()
        var data = ProtoWriter()
        data.message(1, params.commonRequest(.proto))
        data.int64(2, forumId)
        request.message(1, data.data)
        let bytes = try await client.postProtobuf(.proto, path: "c/f/forum/forumRuleDetail?cmd=309690&format=protobuf", message: request.data, fields: params.stokenField())
        return PbDecode.forumRuleText(bytes)
    }

    // MARK: - 论坛分类 tab c/f/frs/generalTabList

    /// A page of a tab the forum's moderators set up, or of its videos.
    func generalTabList(forumId: Int64, forumName: String, tabId: Int, tabName: String, tabType: Int, page: Int, commonInfo: String = "", shownThreads: Int = 0) async throws -> ForumPage {
        generalTabRequests += 1
        // GeneralTabListRequestData, in the fields the official client writes — not the
        // forum page's layout the first draft of this copied, which put the tab id, the
        // tab name and the page number on the wrong fields and the server read none of them.
        var request = ProtoWriter()
        var data = ProtoWriter()
        data.message(1, params.commonRequest(.proto))
        data.int32(2, Int32(tabId))
        data.int64(3, forumId)
        data.int32(4, Int32(page))
        data.int32(5, 30)
        data.int32(6, Int32(device.screenWidth))
        data.int32(7, Int32(device.screenHeight))
        data.int32(8, Int32(device.screenDensity))
        data.int32(10, 0)
        data.string(11, tabName)
        data.int32(12, 1)
        data.int32(13, -1)
        data.int32(14, Int32(tabType))
        data.string(15, "")
        data.int32(17, 0)
        data.string(18, "")
        data.double(19, 0)
        data.int32(20, Int32(generalTabRequests))
        data.string(21, commonInfo)
        data.int32(22, 1)
        data.int32(23, tabType == 100 ? 1 : 0)
        data.string(25, "")
        data.string(26, TiebaConstants.frsLogParam)
        data.string(28, "")
        data.string(29, forumName)
        data.int32(30, 0)
        data.string(35, "")
        request.message(1, data.data)
        let bytes = try await client.postProtobuf(.proto, path: "c/f/frs/generalTabList?cmd=309622&format=protobuf", message: request.data, fields: params.stokenField())
        return PbDecode.generalTabPage(bytes)
    }

    // MARK: - 用户主页 c/u/user/profile

    /// ProfileRequestData: common 9, uid 1, friend_uid 3, is_guest 4, ...
    func userProfile(uid: Int64) async throws -> UserProfile {
        let viewer = params.session?.uidValue
        let isSelf = viewer == uid
        var request = ProtoWriter()
        var data = ProtoWriter()
        data.int64(1, viewer ?? 0)
        data.int32(2, 1)
        if !isSelf { data.int64(3, uid) }
        data.int32(4, isSelf ? 0 : 1)
        data.string(5, "")
        data.int32(6, 1)
        data.int32(7, 20)
        data.int32(8, 1)
        data.message(9, params.commonRequest(.proto))
        data.int32(10, Int32(device.screenWidth))
        data.int32(11, Int32(device.screenHeight))
        data.int32(12, 0)
        data.double(13, device.screenDensity)
        data.int32(14, 1)
        data.int32(15, 1)
        data.string(16, "")
        request.message(1, data.data)
        let bytes = try await client.postProtobuf(.proto, path: "c/u/user/profile?cmd=303012&format=protobuf", message: request.data, fields: params.stokenField())
        return PbDecode.userProfile(bytes)
    }

    // MARK: - 用户发帖 c/u/feed/userpost

    /// UserPostRequestData: uid 1, rn 2, is_thread 4, need_content 5,
    /// forum_id 6, pn 26, common 27, ... With [forumId] only that forum's
    /// threads come back (the member sheet's list); without it, every forum's.
    func userPosts(uid: Int64, page: Int, threads: Bool, forumId: Int64? = nil) async throws -> UserPostPage {
        var request = ProtoWriter()
        var data = ProtoWriter()
        data.int64(1, uid)
        data.int32(2, 20)
        data.int32(4, threads ? 1 : 0)
        data.int32(5, 1)
        if let forumId { data.int64(6, forumId) }
        if !threads { data.int32(9, 0) }
        data.int32(26, Int32(page))
        data.message(27, params.commonRequest(.proto))
        data.int32(29, Int32(device.screenWidth))
        data.int32(30, Int32(device.screenHeight))
        data.double(31, device.screenDensity)
        data.int32(32, 1)
        data.int32(33, threads ? 1 : 0)
        request.message(1, data.data)
        let bytes = try await client.postProtobuf(.proto, path: "c/u/feed/userpost?cmd=303002&format=protobuf", message: request.data, fields: params.stokenField())
        return PbDecode.userPostPage(bytes)
    }

    // MARK: - 关注吧列表 c/f/forum/like（protobuf 版）

    /// The forums a user follows, asked of the protobuf endpoint the profile page uses.
    func likedForums(uid: Int64, page: Int) async throws -> [ForumSummary] {
        var request = ProtoWriter()
        var data = ProtoWriter()
        data.message(1, params.commonRequest(.proto))
        data.int64(2, uid)
        data.int32(3, Int32(page))
        data.int32(4, 50)
        request.message(1, data.data)
        let bytes = try await client.postProtobuf(.proto, path: "c/f/forum/like", message: request.data, fields: params.stokenField())
        return PbDecode.likedForums(bytes)
    }

    // MARK: - 赞我 c/u/feed/agreeme

    /// AgreeMeRequestData: common 1, id 2, rn 3, scr_w 4, scr_h 5, scr_dip 6, q_type 7.
    func agreeMe(after: Int64) async throws -> AgreeMePage {
        var request = ProtoWriter()
        var data = ProtoWriter()
        data.message(1, params.commonRequest(.proto))
        data.uint64(2, UInt64(max(0, after)))
        data.int32(3, 20)
        data.int32(4, Int32(device.screenWidth))
        data.int32(5, Int32(device.screenHeight))
        data.int32(6, Int32(device.screenDensity))
        request.message(1, data.data)
        let bytes = try await client.postProtobuf(.proto, path: "c/u/feed/agreeme?cmd=309593&format=protobuf", message: request.data, fields: params.stokenField())
        return PbDecode.agreeMe(bytes)
    }

    // MARK: - 搜索联想 c/s/searchSug

    /// SearchSugRequestData: common 1, word 2, isforum 3.
    func searchSuggestions(keyword: String) async throws -> [String] {
        var request = ProtoWriter()
        var data = ProtoWriter()
        data.message(1, params.commonRequest(.proto))
        data.string(2, keyword)
        data.string(3, "0")
        request.message(1, data.data)
        let bytes = try await client.postProtobuf(.proto, path: "c/s/searchSug?cmd=309438&format=protobuf", message: request.data, fields: params.stokenField())
        return PbDecode.searchSuggestions(bytes)
    }

    // MARK: - 推荐流 c/f/excellent/personalized

    /// PersonalizedRequestData; load_type 1 for a refresh, 2 for more.
    func personalized(refresh: Bool, page: Int) async throws -> (threads: [ThreadSummary], page: PageInfo) {
        personalizedRequests += 1
        var request = ProtoWriter()
        var data = ProtoWriter()
        // PersonalizedRequestData: common 1, tag_code 2, need_tags 3, load_type 4,
        // page_thread_count 5, pn 6, sug_count 7, scr_w 8, scr_h 9, scr_dip 10, q_type 11,
        // need_forumlist 22, new_net_type 23, pre_ad_thread_count 26, new_install 27,
        // request_times 28, invoke_source 29, ad_context_list 30, app_pos 36,
        // ad_ext_params 37, app_transmit_data 38, is_newfeed 40, is_new_user 44,
        // ad_external_info 45, cache_column_style 46
        data.message(1, params.commonRequest(.proto))
        data.int32(2, 0)
        data.int32(3, 0)
        data.int32(4, refresh ? 1 : 2)
        data.int32(5, refresh ? 0 : 12)
        data.int32(6, Int32(page))
        data.int32(7, 0)
        data.int32(8, Int32(device.screenWidth))
        data.int32(9, Int32(device.screenHeight))
        data.double(10, device.screenDensity)
        data.int32(11, 2)
        data.int32(22, 0)
        data.int32(23, 1)
        data.int32(26, refresh ? 0 : 11)
        data.int32(27, 0)
        data.int32(28, Int32(personalizedRequests))
        data.string(29, "")
        data.string(30, "")
        data.message(36, params.appPos())
        data.string(37, params.frsAdExtParams(preThreads: 0, requestType: 0))
        data.message(38, params.appTransmitData())
        data.int32(40, 1)
        data.int32(44, 0)
        data.string(45, "")
        data.int32(46, 1)
        request.message(1, data.data)
        let bytes = try await client.postProtobuf(.proto, path: "c/f/excellent/personalized?cmd=309264&format=protobuf", message: request.data, fields: params.stokenField())
        return PbDecode.recommendPage(bytes)
    }

    // MARK: - 关注的人发帖 c/f/concern/userlike

    /// UserLikeRequestData: common 1, pageTag 2, lastRequestUnix 3, followType 4, loadType 5.
    func userLike(pageTag: String, lastRequestUnix: Int64) async throws -> (threads: [ThreadSummary], pageTag: String, hasMore: Bool) {
        var request = ProtoWriter()
        var data = ProtoWriter()
        data.message(1, params.commonRequest(.proto))
        data.string(2, pageTag)
        data.uint64(3, UInt64(max(0, lastRequestUnix)))
        data.int32(4, 1)
        data.int32(5, pageTag.isEmpty ? 1 : 2)
        request.message(1, data.data)
        let bytes = try await client.postProtobuf(.proto, path: "c/f/concern/userlike?cmd=309474&format=protobuf", message: request.data, fields: params.stokenField())
        return PbDecode.userLike(bytes)
    }

    // MARK: - 热帖榜 c/f/forum/hotThreadList

    /// HotThreadListRequestData: common 1, tabId 2, tabCode 3.
    func hotThreads(tabCode: String) async throws -> (threads: [ThreadSummary], topics: [HotTopic]) {
        var request = ProtoWriter()
        var data = ProtoWriter()
        data.message(1, params.commonRequest(.proto))
        data.string(2, "1")
        data.string(3, tabCode)
        request.message(1, data.data)
        let bytes = try await client.postProtobuf(.proto, path: "c/f/forum/hotThreadList?cmd=309661&format=protobuf", message: request.data, fields: params.stokenField())
        return PbDecode.hotThreads(bytes)
    }

    // MARK: - 话题榜 c/f/recommend/topicList

    /// TopicListRequestData: common 1, call_from 2, list_type 3, need_tab_list 4, fid 5.
    func topics() async throws -> [HotTopic] {
        var request = ProtoWriter()
        var data = ProtoWriter()
        data.message(1, params.commonRequest(.proto))
        data.string(2, "newbang")
        data.string(3, "all")
        data.string(4, "0")
        data.int64(5, 0)
        request.message(1, data.data)
        let bytes = try await client.postProtobuf(.proto, path: "c/f/recommend/topicList?cmd=309289&format=protobuf", message: request.data, fields: params.stokenField())
        return PbDecode.topicList(bytes)
    }

    // MARK: - 帖子图片翻页 c/f/pb/picpage

    func picPage(forumId: Int64, forumName: String, threadId: Int64, picId: String, picIndex: Int, objType: String, previous: Bool, seeLz: Bool, postId: Int64) async throws -> [String] {
        var business: [(String, String)] = [
            ("forum_id", String(forumId)),
            ("kw", forumName),
            ("tid", String(threadId)),
            ("pic_id", picId),
            ("pic_index", String(picIndex)),
            ("obj_type", objType.isEmpty ? "other" : objType),
            ("prev", previous ? "10" : "0"),
            ("next", previous ? "0" : "10"),
            ("not_see_lz", seeLz ? "0" : "1"),
            ("page_name", "PB"),
            ("scr_h", String(device.screenHeight)),
            ("scr_w", String(device.screenWidth)),
            ("q_type", "2"),
            ("_os_version", device.osVersion),
            ("applist", ""),
        ]
        if postId != 0 { business.append(("post_id", String(postId))) }
        if let session = params.session { business.append(("user_id", session.uid)) }
        let data = try await client.postForm(.form, path: "c/f/pb/picpage", params: business)
        return JSONBody.array(JSONBody.object(data)["pic_list"]).compactMap {
            let url = JSONBody.string($0["pic_url"] ?? $0["src"])
            return url.isEmpty ? nil : url
        }
    }

    // MARK: - 发帖 c/c/post/addPollPost（投票）

    /// AddPollPostRequestData: thread_id 1, options 2, forum_id 4.
    func vote(threadId: Int64, forumId: Int64, optionIds: [Int]) async throws {
        var request = ProtoWriter()
        var data = ProtoWriter()
        data.int64(1, threadId)
        data.string(2, optionIds.map { String($0) }.joined(separator: ","))
        // AddPollPostRequestData: thread_id 1, options 2, forum_id 4 — not 3.
        data.int64(4, forumId)
        request.message(1, data.data)
        let fields = FormSignature.signedParams(params.form(.proto, includeTbs: true), withSig: false)
        let bytes = try await client.postProtobuf(.proto, path: "c/c/post/addPollPost?cmd=309006&format=protobuf", message: request.data, fields: fields)
        // This response carries its error in field 2, not field 1, so check it here;
        // postProtobuf's own check only sees the data's error_code.
        try TiebaErrorReader.checkVote(bytes)
    }
}
