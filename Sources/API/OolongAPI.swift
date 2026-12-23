import Foundation

/// The endpoints the app uses, mirroring the Android app's RemoteDataSources: the same paths, the
/// same message fields, the same values. This façade keeps the forum and thread pages plus
/// posting, and hands everything else to FormAPI, ProtobufAPI and AccountAPI.
final class OolongAPI {
    static let shared = OolongAPI()

    let client: TiebaClient
    private let params: CommonParams
    /// forumPage runs concurrently from several lists; the counter it stamps
    /// into each request is guarded the way TiebaClient guards its log id.
    private let counterLock = NSLock()
    private var pageRequests = 0

    /// The threads the server was found to have no pick （推荐） of replies
    /// for: asking for it there gives the first page oldest first and the
    /// pages after it empty, so they are read oldest first throughout.
    private var withoutPick: Set<Int64> = []

    /// The order a thread is read in: oldest first in place of a pick the
    /// server doesn't have for it.
    private func orderOf(threadId: Int64, sortType: Int) -> Int {
        counterLock.lock()
        defer { counterLock.unlock() }
        return sortType == 2 && withoutPick.contains(threadId) ? 0 : sortType
    }

    private func notePick(threadId: Int64, hasPick: Bool) {
        counterLock.lock()
        defer { counterLock.unlock() }
        if hasPick { withoutPick.remove(threadId) } else { withoutPick.insert(threadId) }
    }

    private func nextPageRequest() -> Int {
        counterLock.lock()
        defer { counterLock.unlock() }
        pageRequests += 1
        return pageRequests
    }

    /// The signed-in account's cache-key tag, so cached pages never cross accounts.
    private var accountTag: String {
        let session = params.session
        return CacheKey.accountTag(uid: session?.uid ?? "", bduss: session?.bduss)
    }

    init(client: TiebaClient = .shared) {
        self.client = client
        self.params = client.params
    }

    // MARK: - Forum page

    /// c/f/frs/page?cmd=301001&format=protobuf — a forum's threads.
    ///
    /// @param sortType 0 reply time, 1 newest, 2 hottest
    /// @param loadType 1 for the first page, 2 for a refresh, 3 for loading more
    func forumPage(
        forumName: String,
        page: Int,
        sortType: Int = 0,
        loadType: Int = 1,
        refresh: Bool = false,
        tabId: Int = 0,
        tabName: String = "",
        tabType: Int = 0,
        forumId: Int64 = 0
    ) async throws -> ForumPage {
        let cacheKey = CacheKey.threads(forum: forumName, page: page, sort: sortType, onlyAuthor: false,
                                        tabId: tabId, tabType: tabType, account: accountTag)
        // A pull to refresh asks for what is on the server now, so the stored page is only used
        // when nothing asked for a fresh one.
        if !refresh, let cached = CacheStore.shared.loadFresh(cacheKey) {
            let page = PbDecode.forumPage([UInt8](cached))
            if !page.threads.isEmpty { return page }
        }

        let pageRequest = nextPageRequest()
        let encodedName = KwEncoder.encode(forumName)
        let device = params.deviceIdentity
        var request = ProtoWriter()
        var data = ProtoWriter()
        data.string(1, encodedName)
        data.int32(2, 90)
        data.int32(3, 30)
        // The tab this page is for: upstream's frs/page carries it on
        // is_good (4, on for 精华, whose type is 12), tab_id (84), tab_name
        // (86), tab_type (88), and forum_id (80, the forum's id when a tab is
        // named). Without them the server answers its default tab, so 精华
        // and 热门 cannot be asked for at all — they used to go through
        // generalTabList instead, which upstream reserves for a forum's own
        // custom tabs and answers empty for these fixed ids.
        data.int32(4, tabType == 12 ? 1 : 0)
        data.int32(8, 1)
        data.int32(11, Int32(device.screenWidth))
        data.int32(12, Int32(device.screenHeight))
        data.double(13, device.screenDensity)
        data.int32(14, 2)
        data.int32(15, Int32(page))
        data.string(16, TiebaConstants.frsStType)
        data.int32(17, 0)
        data.int32(18, 0)
        data.int32(19, 0)
        data.int32(23, 0)
        data.int32(27, 0)
        data.message(39, params.commonRequest(.proto))
        data.string(40, "")
        data.int32(44, 0)
        data.string(45, "")
        data.int32(47, Int32(sortType))
        data.int64(48, 0)
        data.int32(49, Int32(loadType))
        data.message(50, params.appPos())
        data.message(51, adParam(loadCount: 0, refreshCount: 1))
        data.string(52, "2")
        data.string(53, "-2")
        data.int32(55, 0)
        data.int32(56, Int32(TiebaConstants.frsCallFrom))
        data.int64(58, 0)
        data.int32(59, 1)
        data.string(60, "")
        data.string(61, "")
        data.string(62, params.frsAdExtParams(preThreads: 0, requestType: page > 1 ? 1 : 0))
        data.int32(63, 0)
        data.message(64, params.appTransmitData())
        data.string(65, "")
        data.int32(66, 0)
        data.string(67, params.frsBearSid())
        data.double(68, 0)
        data.int32(69, Int32(pageRequest))
        data.int64(70, 0)
        data.string(72, "")
        data.int32(73, 0) // is_newfrs: 0 keeps the classic thread_list, which the list decodes
        data.string(74, "")
        data.string(75, "")
        data.string(76, TiebaConstants.frsLogParam)
        data.string(78, "")
        data.int64(80, forumId)
        data.string(82, "")
        data.int32(84, Int32(tabId))
        data.string(86, tabName)
        data.int32(87, 0)
        data.int32(88, Int32(tabType))
        data.int32(89, 0)
        data.int32(90, 0)
        data.int32(91, 0)
        data.int32(92, 0)
        request.message(1, data.data)

        let bytes = try await client.postProtobuf(.proto, path: "c/f/frs/page?cmd=301001&format=protobuf", message: request.data, fields: params.stokenField())
        let page = PbDecode.forumPage(bytes)
        // Only a page with threads is worth keeping; an empty or refused answer would be shown
        // again on the next launch otherwise.
        if !page.threads.isEmpty {
            CacheStore.shared.store(Data(bytes), for: cacheKey)
        }
        return page
    }

    private func adParam(loadCount: Int32, refreshCount: Int32) -> [UInt8] {
        var w = ProtoWriter()
        w.int32(1, loadCount)
        w.int32(2, refreshCount)
        w.string(3, "")
        return w.data
    }

    // MARK: - Thread page

    /// c/f/pb/page?cmd=302001&format=protobuf — a thread's posts.
    ///
    /// @param sortType 0 oldest first, 1 newest first, 2 recommended first
    /// @param postId the floor the page is anchored at (pid, with page 0), or
    ///   0 to page by number; `back` asks for the floors before it instead
    func threadPage(
        threadId: Int64,
        forumId: Int64,
        page: Int,
        seeLz: Bool = false,
        sortType: Int = 0,
        lastPostId: Int64 = 0,
        refresh: Bool = false,
        postId: Int64 = 0,
        back: Bool = false
    ) async throws -> ThreadPage {
        let sort = orderOf(threadId: threadId, sortType: sortType)
        // Left to the server, the first page would come oldest first in
        // place of its pick, so 推荐 asks for it by number.
        let pageNumber = sort == 2 && postId == 0 ? max(1, page) : page
        let cacheKey = CacheKey.posts(thread: threadId, page: pageNumber, sort: sort, onlyAuthor: seeLz,
                                      account: accountTag)
        // An anchored page is not the numbered page the cache key names, so it
        // neither reads nor writes the page cache.
        if postId == 0, !refresh, let cached = CacheStore.shared.loadFresh(cacheKey) {
            let page = PbDecode.threadPage([UInt8](cached), sortType: sort)
            if !page.posts.isEmpty {
                if page.thread != nil { notePick(threadId: threadId, hasPick: page.hasPick) }
                return page
            }
        }

        let bytes = try await client.postProtobuf(.proto, path: "c/f/pb/page?cmd=302001&format=protobuf", message: threadPageMessage(threadId: threadId, forumId: forumId, page: pageNumber, seeLz: seeLz, sortType: sort, lastPostId: lastPostId, postId: postId, back: back), fields: params.stokenField())
        let page = PbDecode.threadPage(bytes, sortType: sort)
        if page.thread != nil { notePick(threadId: threadId, hasPick: page.hasPick) }
        if postId == 0, !page.posts.isEmpty {
            CacheStore.shared.store(Data(bytes), for: cacheKey)
        }
        return page
    }

    /// The raw bytes of one thread page, for offline saving: the same request
    /// threadPage sends, without the cache — the saver files the bytes itself.
    func threadPageBytes(
        threadId: Int64,
        forumId: Int64,
        page: Int,
        seeLz: Bool = false,
        sortType: Int = 0
    ) async throws -> (bytes: Data, page: ThreadPage) {
        let bytes = try await client.postProtobuf(.proto, path: "c/f/pb/page?cmd=302001&format=protobuf", message: threadPageMessage(threadId: threadId, forumId: forumId, page: page, seeLz: seeLz, sortType: sortType, lastPostId: 0), fields: params.stokenField())
        return (Data(bytes), PbDecode.threadPage(bytes, sortType: sortType))
    }

    /// The protobuf request for one thread page, shared by threadPage and
    /// threadPageBytes so the two never drift apart.
    private func threadPageMessage(
        threadId: Int64,
        forumId: Int64,
        page: Int,
        seeLz: Bool,
        sortType: Int,
        lastPostId: Int64,
        postId: Int64 = 0,
        back: Bool = false
    ) -> [UInt8] {
        let device = params.deviceIdentity
        var request = ProtoWriter()
        var data = ProtoWriter()
        data.int32(1, 0)
        data.int32(2, 0)
        data.int32(3, back ? 1 : 0)
        data.int64(4, threadId)
        data.int32(5, seeLz ? 1 : 0)
        data.int32(6, Int32(sortType))
        data.int64(7, postId)
        data.int32(8, 1)
        data.int32(9, 4)
        data.int32(10, 0)
        data.int32(13, 15)
        data.int32(14, Int32(device.screenWidth))
        data.int32(15, Int32(device.screenHeight))
        data.double(16, device.screenDensity)
        data.int32(17, 2)
        data.int32(18, Int32(page))
        data.int32(20, 0)
        data.int32(21, 0)
        data.int32(23, 0)
        data.message(25, params.commonRequest(.proto))
        data.int32(33, 0)
        data.int32(34, 0)
        data.int32(35, 0)
        data.string(50, "")
        data.string(51, "")
        data.string(52, "10")
        data.message(53, params.appPos())
        data.int32(54, 0)
        data.int64(56, forumId)
        data.int32(57, 0)
        var ad = ProtoWriter()
        ad.int32(1, 0)
        ad.int32(2, 1)
        ad.int32(4, 1)
        data.message(58, ad.data)
        data.int32(65, 0)
        data.int32(71, 0)
        data.int64(73, 0)
        data.int32(74, 1)
        data.int32(75, 2)
        data.int32(76, 0)
        data.int32(78, 0)
        data.int32(80, 0)
        data.int64(81, lastPostId)
        data.int32(82, 0)
        request.message(1, data.data)
        return request.data
    }

    /// c/f/pb/floor?cmd=302002&format=protobuf — the replies inside one post.
    func floorPage(
        threadId: Int64,
        postId: Int64,
        forumId: Int64,
        page: Int,
        subPostId: Int64 = 0,
        byTime: Bool = false,
        previewIds: [Int64] = []
    ) async throws -> (posts: [SubPostModel], page: PageInfo) {
        let device = params.deviceIdentity
        var request = ProtoWriter()
        var data = ProtoWriter()
        data.int64(1, threadId)
        data.int64(2, postId)
        data.int64(3, subPostId)
        data.int32(4, Int32(page))
        data.int32(5, Int32(device.screenWidth))
        data.int32(6, Int32(device.screenHeight))
        data.double(7, device.screenDensity)
        data.string(8, "")
        data.message(9, params.commonRequest(.proto))
        data.int32(10, 0)
        data.int64(11, forumId)
        data.int32(15, 0)
        data.int32(19, byTime ? 0 : 2)
        data.string(20, byTime ? "" : previewIds.map { String($0) }.joined(separator: ","))
        request.message(1, data.data)

        let bytes = try await client.postProtobuf(.proto, path: "c/f/pb/floor?cmd=302002&format=protobuf", message: request.data, fields: params.stokenField())
        return PbDecode.floorPage(bytes)
    }

    // MARK: - Posting

    /// c/c/post/add?cmd=309731&format=protobuf — a reply, or a thread's first post.
    func addPost(
        threadId: Int64,
        forumId: Int64,
        forumName: String,
        content: String,
        replyToPostId: Int64? = nil,
        replyToUserId: Int64? = nil,
        subPostId: Int64? = nil,
        posterName: String = "",
        tbs: String? = nil,
        vcode: String? = nil,
        vcodeMd5: String? = nil,
        vcodeType: String? = nil
    ) async throws -> AddPostResult {
        guard let session = params.session else { throw TiebaClientError.notLoggedIn }
        let postId = replyToPostId.map { String($0) }
        let subId = subPostId.map { String($0) }

        var data = ProtoWriter()
        data.message(1, params.commonRequest(.proto, includeTbs: true))
        data.string(3, "")
        data.string(4, tbs ?? session.tbs ?? "")
        data.string(6, "1")
        data.string(7, "0")
        data.string(8, "0")
        data.string(9, "0")
        data.string(10, "0")
        data.string(18, "1")
        data.string(19, content)
        if let replyToUserId, postId != nil { data.string(20, String(replyToUserId)) }
        data.string(26, String(forumId))
        data.string(28, "")
        data.string(30, forumName)
        data.string(31, "0")
        data.string(45, String(threadId))
        if let postId { data.string(46, postId) }
        data.string(47, "0")
        data.string(48, "0")
        if let postId { data.string(49, postId) }
        if let subId { data.string(50, subId) }
        data.string(51, "0")
        data.string(52, "0")
        data.string(53, "0")
        data.string(55, postId == nil && subId == nil ? "13" : (subId == nil ? "0" : ""))
        data.string(58, posterName)
        data.string(60, "0")
        // The answer to a captcha the server asked for: vcode 13, vcode_md5 14,
        // vcode_type 15, sent back with the retried request.
        if let vcode { data.string(13, vcode) }
        if let vcodeMd5 { data.string(14, vcodeMd5) }
        if let vcodeType { data.string(15, vcodeType) }
        data.int32(64, 0)
        data.int32(67, 0)
        data.string(16, "12")

        var request = ProtoWriter()
        request.message(1, data.data)

        let fields = FormSignature.signedParams(params.form(.proto), withSig: false)
        let bytes = try await client.postProtobuf(.proto, path: "c/c/post/add?cmd=309731&format=protobuf", message: request.data, fields: fields)
        let result = PbDecode.addPost(bytes)
        if let captcha = result.captcha {
            throw CaptchaRequired(challenge: captcha)
        }
        return result
    }

    /// A new thread: c/c/thread/add?cmd=309730, the protobuf call upstream
    /// sends (AddThreadRequestData), with the ext JSON carrying need_image,
    /// is_hide and the optional content declaration. Returns the new tid.
    /// The vcode fields (13/14/15) are the answer to a captcha the server
    /// asked for, sent back with the retried request.
    func addThread(
        forumId: Int64,
        forumName: String,
        title: String,
        content: String,
        hiddenFromProfile: Bool = false,
        statement: ThreadStatement? = nil,
        tab: ForumTab? = nil,
        nameShow: String = "",
        vcode: String? = nil,
        vcodeMd5: String? = nil,
        vcodeType: String? = nil
    ) async throws -> Int64 {
        guard params.session != nil else { throw TiebaClientError.notLoggedIn }
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        var ext = "{\"need_image\":\(content.contains("#(pic,") ? 1 : 0),\"is_hide\":\(hiddenFromProfile ? 1 : 0),\"need_follow_forum\":0"
        if let statement { ext += ",\"content_statement\":\"\(statement.rawValue)\"" }
        ext += "}"

        var data = ProtoWriter()
        data.message(1, params.commonRequest(.proto, includeTbs: true))
        data.string(3, "")
        data.string(4, "")
        data.string(6, "1")
        data.string(7, "0")
        data.string(9, "0")
        data.string(10, "0")
        data.string(13, vcode ?? "")
        data.string(14, vcodeMd5 ?? "")
        data.string(15, vcodeType ?? "")
        data.string(16, "12")
        data.string(18, "1")
        data.string(19, content)
        data.string(26, String(forumId))
        data.string(27, forumName)
        data.string(29, hiddenFromProfile ? "1" : "0")
        data.string(38, trimmedTitle)
        data.string(41, trimmedTitle.isEmpty ? "1" : "0")
        data.string(60, tab?.tabName ?? "")
        data.string(61, tab.map { String($0.tabId) } ?? "")
        data.string(62, tab == nil ? "" : "1")
        data.string(75, nameShow)
        data.string(77, "0")
        data.int32(80, 0)
        data.int32(87, 0)
        data.string(96, ext)

        var request = ProtoWriter()
        request.message(1, data.data)

        let fields = FormSignature.signedParams(params.form(.proto), withSig: false)
        let bytes = try await client.postProtobuf(.proto, path: "c/c/thread/add?cmd=309730&format=protobuf", message: request.data, fields: fields)
        let result = PbDecode.addPost(bytes)
        if let captcha = result.captcha {
            throw CaptchaRequired(challenge: captcha)
        }
        guard result.threadId != 0 else {
            throw TiebaClientError.unreadable("发帖成功了，但没拿到新帖的编号")
        }
        return result.threadId
    }

    /// Whom the account can mention: c/u/follow/atSearchUserList. An empty
    /// word lists the people the account follows; a word searches by name.
    func mentionable(word: String) async throws -> [TiebaUser] {
        var business: [(String, String)] = [("rn", "100")]
        if !word.isEmpty { business.append(("word", word)) }
        let data = try await client.postForm(.form, path: "c/u/follow/atSearchUserList", params: business, withSig: false)
        let object = JSONBody.object(data)
        let list = object["user_list"] as? [[String: Any]] ?? []
        return list.compactMap { entry in
            let id = JSONBody.int64(entry["id"])
            guard id != 0 else { return nil }
            let name = JSONBody.string(entry["name"])
            var nameShow = JSONBody.string(entry["name_show"])
            if nameShow == name { nameShow = "" }
            return TiebaUser(
                id: id, name: name, nameShow: nameShow,
                portrait: JSONBody.string(entry["portrait"]), level: 0
            )
        }
    }

    // MARK: - 图片上传 c/s/uploadPicture

    /// One chunk of a picture upload; the fields are signed, the file part is not.
    func uploadPictureChunk(
        resourceId: String,
        chunkNo: Int,
        isFinish: Bool,
        size: Int,
        width: Int,
        height: Int,
        saveOrigin: Bool,
        watermark: Int,
        forumName: String,
        preferBigPic: Bool = false,
        bytes: [UInt8]
    ) async throws -> (picId: String, url: String, width: Int, height: Int) {
        var fields: [(String, String)] = [
            ("alt", "json"),
            ("resourceId", resourceId),
            ("chunkNo", String(chunkNo)),
            ("isFinish", isFinish ? "1" : "0"),
            ("is_bjh", "0"),
            ("size", String(size)),
            ("width", String(width)),
            ("height", String(height)),
            ("groupId", "1"),
            ("saveOrigin", saveOrigin ? "1" : "0"),
            // None is said outright as 3: left as 0, the server puts
            // the user's name on the picture anyway.
            ("pic_water_type", watermark == 0 ? "3" : String(watermark)),
        ]
        if watermark == 1, let name = params.session?.userName { fields.append(("user_name", name)) }
        if watermark == 2, !forumName.isEmpty { fields.append(("forum_name", forumName)) }
        if !forumName.isEmpty { fields.append(("small_flow_fname", forumName)) }

        let data = try await client.postMultipart(.form, path: "c/s/uploadPicture", fields: fields, fileField: "chunk", file: bytes)
        // The answer is alt=json: picId at the top, and the picture's own size under
        // picInfo.originPic. Older shapes put it under info, so both are read.
        let object = JSONBody.object(data)
        let info = object["info"] as? [String: Any] ?? [:]
        let picInfo = object["picInfo"] as? [String: Any] ?? [:]
        let origin = (preferBigPic ? picInfo["bigPic"] as? [String: Any] : nil) ?? picInfo["originPic"] as? [String: Any] ?? info
        let picId = JSONBody.string(object["picId"]).isEmpty
            ? JSONBody.string(info["pic_id"] ?? object["pic_id"])
            : JSONBody.string(object["picId"])
        let url = JSONBody.string(origin["picUrl"]).isEmpty
            ? JSONBody.string(info["pic_url"] ?? object["pic_url"])
            : JSONBody.string(origin["picUrl"])
        return (
            picId,
            url,
            JSONBody.int(origin["width"]),
            JSONBody.int(origin["height"])
        )
    }
}

/// The forum name goes into kw percent-encoded, as java.net.URLEncoder encodes it: everything but
/// the unreserved characters, with a space as "+".
enum KwEncoder {
    static func encode(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: ".-*_")
        return (value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value)
            .replacingOccurrences(of: "%20", with: "+")
    }
}
