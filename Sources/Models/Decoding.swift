import Foundation

/// Decodes the protobuf responses Oolong's network module decodes with Wire. Field numbers come
/// straight from core/network/src/main/proto; unknown fields are skipped.
enum PbDecode {
    // MARK: - Users

    static func user(_ bytes: [UInt8]) -> TiebaUser? {
        var reader = ProtoReader(bytes)
        var id: Int64 = 0
        var name = ""
        var nameShow = ""
        var portrait = ""
        var level = 0
        var concernNum = 0
        var fansNum = 0
        var postNum = 0
        var threadNum = 0
        var myLikeNum = 0
        var intro = ""
        var sex = 0
        var tbAge = ""
        var tiebaUid = ""
        var ipLocation = ""
        var agreeCount = 0
        var birthdayTime: Int64 = 0
        var birthdayShown = false
        var bazhuTitle = ""
        var godField = ""
        while let tag = reader.nextTag() {
            switch (tag.field, tag.wire) {
            case (2, .varint): id = reader.readInt64()
            case (3, .lengthDelimited): name = reader.readString()
            case (4, .lengthDelimited): nameShow = reader.readString()
            case (5, .lengthDelimited): portrait = reader.readString()
            case (23, .varint): level = Int(reader.readInt32())
            // User.proto: fans_num 30, concern_num 31, my_like_num 33,
            // post_num 37, thread_num 87, intro 34. Only the profile and getuserinfo
            // responses send them; list authors leave them at zero.
            case (30, .varint): fansNum = Int(reader.readInt32())
            case (31, .varint): concernNum = Int(reader.readInt32())
            case (33, .varint): myLikeNum = Int(reader.readInt32())
            case (34, .lengthDelimited): intro = reader.readString()
            case (37, .varint): postNum = Int(reader.readInt32())
            case (87, .varint): threadNum = Int(reader.readInt32())
            // User.proto: sex 32, tb_age 38, birthday_info 96, new_god_data 101,
            // bazhu_grade 105, total_agree_num 118, tieba_uid 120, ip_address 127.
            // has_concerned 35 is not stored: the profile response's tainfo
            // already carries the follow state as isFriend.
            case (32, .varint): sex = Int(reader.readInt32())
            case (38, .lengthDelimited): tbAge = reader.readString()
            case (96, .lengthDelimited):
                let info = birthdayInfo(reader.readBytes())
                birthdayTime = info.time
                birthdayShown = info.shown
            case (101, .lengthDelimited): godField = PbDecode.godField(reader.readBytes())
            case (105, .lengthDelimited): bazhuTitle = bazhuDesc(reader.readBytes())
            case (118, .varint): agreeCount = Int(reader.readUInt32())
            case (120, .lengthDelimited): tiebaUid = reader.readString()
            case (127, .lengthDelimited): ipLocation = reader.readString()
            default: reader.skip(tag.wire)
            }
        }
        if id == 0 && name.isEmpty { return nil }
        return TiebaUser(id: id, name: name, nameShow: nameShow, portrait: portrait, level: level, concernNum: concernNum, fansNum: fansNum, postNum: postNum, threadNum: threadNum, myLikeNum: myLikeNum, intro: intro, sex: sex, tbAge: tbAge, tiebaUid: tiebaUid, ipLocation: ipLocation, agreeCount: agreeCount, birthdayTime: birthdayTime, birthdayShown: birthdayShown, bazhuTitle: bazhuTitle, godField: godField)
    }

    /// tieba.BirthdayInfo: birthday_time 1, birthday_show_status 2.
    static func birthdayInfo(_ bytes: [UInt8]) -> (time: Int64, shown: Bool) {
        var reader = ProtoReader(bytes)
        var time: Int64 = 0
        var shown = false
        while let tag = reader.nextTag() {
            switch (tag.field, tag.wire) {
            case (1, .varint): time = reader.readInt64()
            case (2, .varint): shown = reader.readUInt32() != 0
            default: reader.skip(tag.wire)
            }
        }
        return (time, shown)
    }

    /// tieba.BazhuSign: desc 1.
    static func bazhuDesc(_ bytes: [UInt8]) -> String {
        var reader = ProtoReader(bytes)
        while let tag = reader.nextTag() {
            if tag.field == 1, tag.wire == .lengthDelimited { return reader.readString() }
            reader.skip(tag.wire)
        }
        return ""
    }

    /// tieba.NewGodInfo: status 1, field_name 3. Only a set status carries a name.
    static func godField(_ bytes: [UInt8]) -> String {
        var reader = ProtoReader(bytes)
        var status = 0
        var name = ""
        while let tag = reader.nextTag() {
            switch (tag.field, tag.wire) {
            case (1, .varint): status = Int(reader.readInt32())
            case (3, .lengthDelimited): name = reader.readString()
            default: reader.skip(tag.wire)
            }
        }
        return status != 0 ? name : ""
    }

    // MARK: - Content

    static func contents(_ reader: inout ProtoReader, of tag: (field: Int, wire: WireType), field: Int) -> [RichContent] {
        guard tag.field == field, tag.wire == .lengthDelimited else { return [] }
        return [richContent(reader.readBytes())]
    }

    static func richContent(_ bytes: [UInt8]) -> RichContent {
        var reader = ProtoReader(bytes)
        var type = 0
        var text = ""
        var link = ""
        var src = ""
        var bigSrc = ""
        var width = 0
        var height = 0
        var cdnSrc = ""
        var bigCdnSrc = ""
        var originSrc = ""
        var isLongPic = false
        while let tag = reader.nextTag() {
            switch (tag.field, tag.wire) {
            case (1, .varint): type = Int(reader.readInt32())
            case (2, .lengthDelimited): text = reader.readString()
            case (3, .lengthDelimited): link = reader.readString()
            case (4, .lengthDelimited): src = reader.readString()
            case (6, .lengthDelimited): bigSrc = reader.readString()
            case (8, .lengthDelimited): cdnSrc = reader.readString()
            case (9, .lengthDelimited): bigCdnSrc = reader.readString()
            case (18, .varint): width = Int(reader.readUInt32())
            case (19, .varint): height = Int(reader.readUInt32())
            case (25, .lengthDelimited): originSrc = reader.readString()
            case (34, .varint): isLongPic = reader.readUInt32() == 1
            default: reader.skip(tag.wire)
            }
        }
        return RichContent(
            type: type, text: text, link: link, src: src, bigSrc: bigSrc,
            width: width, height: height,
            cdnSrc: cdnSrc, bigCdnSrc: bigCdnSrc, originSrc: originSrc, isLongPic: isLongPic
        )
    }

    /// tieba.Media: smallPic 2, bigPic 3, srcPic 8, width 10, height 11, originPic 15.
    static func media(_ bytes: [UInt8]) -> RichContent {
        var reader = ProtoReader(bytes)
        var type = 0
        var small = ""
        var big = ""
        var src = ""
        var origin = ""
        var isLongPic = false
        var width = 0
        var height = 0
        while let tag = reader.nextTag() {
            switch (tag.field, tag.wire) {
            case (1, .varint): type = Int(reader.readInt32())
            case (2, .lengthDelimited): small = reader.readString()
            case (3, .lengthDelimited): big = reader.readString()
            case (8, .lengthDelimited): src = reader.readString()
            case (10, .varint): width = Int(reader.readUInt32())
            case (11, .varint): height = Int(reader.readUInt32())
            case (15, .lengthDelimited): origin = reader.readString()
            case (19, .varint): isLongPic = reader.readUInt32() == 1
            default: reader.skip(tag.wire)
            }
        }
        return RichContent(
            type: type, text: "", link: "",
            src: src.isEmpty ? small : src,
            bigSrc: big, width: width, height: height,
            originSrc: origin, isLongPic: isLongPic
        )
    }

    /// tieba.Abstract, the thread list's preview runs.
    static func abstract(_ bytes: [UInt8]) -> RichContent {
        var reader = ProtoReader(bytes)
        var type = 0
        var text = ""
        var link = ""
        var src = ""
        var cdnSrc = ""
        var bigCdnSrc = ""
        while let tag = reader.nextTag() {
            switch (tag.field, tag.wire) {
            case (1, .varint): type = Int(reader.readInt32())
            case (2, .lengthDelimited): text = reader.readString()
            case (3, .lengthDelimited): link = reader.readString()
            case (4, .lengthDelimited): src = reader.readString()
            case (8, .lengthDelimited): cdnSrc = reader.readString()
            case (9, .lengthDelimited): bigCdnSrc = reader.readString()
            default: reader.skip(tag.wire)
            }
        }
        return RichContent(
            type: type, text: text, link: link, src: src, bigSrc: "",
            width: 0, height: 0, cdnSrc: cdnSrc, bigCdnSrc: bigCdnSrc
        )
    }

    /// tieba.VideoInfo: videoUrl 2, videoDuration 3, videoWidth 4, videoHeight 5,
    /// thumbnailUrl 6, thumbnailWidth 7, thumbnailHeight 8.
    static func video(_ bytes: [UInt8]) -> TiebaVideo {
        var reader = ProtoReader(bytes)
        var url = ""
        var duration = 0
        var width = 0
        var height = 0
        var thumbnail = ""
        var thumbnailWidth = 0
        var thumbnailHeight = 0
        while let tag = reader.nextTag() {
            switch (tag.field, tag.wire) {
            case (2, .lengthDelimited): url = reader.readString()
            case (3, .varint): duration = Int(reader.readUInt32())
            case (4, .varint): width = Int(reader.readUInt32())
            case (5, .varint): height = Int(reader.readUInt32())
            case (6, .lengthDelimited): thumbnail = reader.readString()
            case (7, .varint): thumbnailWidth = Int(reader.readUInt32())
            case (8, .varint): thumbnailHeight = Int(reader.readUInt32())
            default: reader.skip(tag.wire)
            }
        }
        return TiebaVideo(
            url: url, duration: duration, width: width, height: height,
            thumbnail: thumbnail, thumbnailWidth: thumbnailWidth, thumbnailHeight: thumbnailHeight
        )
    }

    // MARK: - Page

    /// The people a page mentions. Recent servers leave the author out of a post and send it once
    /// in user_list instead, keyed by author_id, so a page is scanned for that table first.
    private static func userTable(_ data: [UInt8], listField: Int) -> [Int64: TiebaUser] {
        var users: [Int64: TiebaUser] = [:]
        var scan = ProtoReader(data)
        while let tag = scan.nextTag() {
            if (tag.field == listField || tag.field == 1), tag.wire == .lengthDelimited {
                if let person = user(scan.readBytes()) {
                    users[person.id] = person
                }
            } else {
                scan.skip(tag.wire)
            }
        }
        return users
    }

    static func page(_ bytes: [UInt8]) -> PageInfo {
        var reader = ProtoReader(bytes)
        var hasMore = false
        var currentPage = 0
        var totalPage = 0
        var totalCount = 0
        while let tag = reader.nextTag() {
            switch (tag.field, tag.wire) {
            case (3, .varint): currentPage = Int(reader.readInt32())
            case (4, .varint): totalCount = Int(reader.readInt32())
            case (5, .varint): totalPage = Int(reader.readInt32())
            case (6, .varint): hasMore = reader.readInt32() != 0
            default: reader.skip(tag.wire)
            }
        }
        return PageInfo(currentPage: currentPage, totalPage: totalPage, hasMore: hasMore, totalCount: totalCount)
    }

    // MARK: - Forums

    static func simpleForum(_ bytes: [UInt8]) -> ForumSummary {
        var reader = ProtoReader(bytes)
        var id: Int64 = 0
        var name = ""
        var avatar = ""
        var memberNum = 0
        var postNum = 0
        while let tag = reader.nextTag() {
            switch (tag.field, tag.wire) {
            case (1, .varint): id = reader.readInt64()
            case (2, .lengthDelimited): name = reader.readString()
            case (4, .lengthDelimited): avatar = reader.readString()
            case (12, .varint): memberNum = Int(reader.readInt32())
            case (13, .varint): postNum = Int(reader.readInt32())
            default: reader.skip(tag.wire)
            }
        }
        return ForumSummary(id: id, name: name, avatar: avatar, memberNum: memberNum, postNum: postNum)
    }

    static func forumDetail(_ bytes: [UInt8]) -> ForumDetail {
        var reader = ProtoReader(bytes)
        var id: Int64 = 0
        var name = ""
        var userLevel = 0
        var levelName = ""
        var memberNum = 0
        var postNum = 0
        var threadNum = 0
        var avatar = ""
        var slogan = ""
        var isLike = false
        while let tag = reader.nextTag() {
            switch (tag.field, tag.wire) {
            case (1, .varint): id = reader.readInt64()
            case (2, .lengthDelimited): name = reader.readString()
            case (6, .varint): isLike = reader.readInt32() != 0
            case (7, .varint): userLevel = Int(reader.readInt32())
            case (8, .lengthDelimited): levelName = reader.readString()
            case (9, .varint): memberNum = Int(reader.readInt32())
            case (10, .varint): threadNum = Int(reader.readInt32())
            case (11, .varint): postNum = Int(reader.readInt32())
            case (24, .lengthDelimited): avatar = reader.readString()
            case (25, .lengthDelimited): slogan = reader.readString()
            default: reader.skip(tag.wire)
            }
        }
        return ForumDetail(
            id: id, name: name, userLevel: userLevel, levelName: levelName,
            memberNum: memberNum, postNum: postNum, threadNum: threadNum,
            avatar: avatar, slogan: slogan, isLike: isLike
        )
    }

    // MARK: - Threads

    static func thread(_ bytes: [UInt8], users: [Int64: TiebaUser] = [:]) -> ThreadSummary {
        var reader = ProtoReader(bytes)
        var id: Int64 = 0
        var authorId: Int64 = 0
        var title = ""
        var replyNum = 0
        var viewNum = 0
        var agreeNum = 0
        var commentNum = 0
        var createTime = 0
        var isTop = false
        var isGood = false
        var author: TiebaUser?
        var abstracts: [RichContent] = []
        /// The OP's own runs (ThreadInfo field 112), text plus emoticons.
        var richAbstracts: [RichContent] = []
        var forumId: Int64 = 0
        var forumName = ""
        var video: TiebaVideo?
        var media: [RichContent] = []
        var poll: Poll?
        var firstPostId: Int64 = 0
        var hasAgree = false
        var isActivity = false
        while let tag = reader.nextTag() {
            switch (tag.field, tag.wire) {
            case (1, .varint): id = reader.readInt64()
            case (3, .lengthDelimited): title = reader.readString()
            case (4, .varint): replyNum = Int(reader.readInt32())
            case (5, .varint): viewNum = Int(reader.readInt32())
            case (9, .varint): isTop = reader.readInt32() != 0
            case (10, .varint): isGood = reader.readInt32() != 0
            case (18, .lengthDelimited): author = user(reader.readBytes())
            case (20, .varint): commentNum = Int(reader.readInt32())
            case (21, .lengthDelimited): abstracts.append(abstract(reader.readBytes()))
            case (22, .lengthDelimited): media.append(self.media(reader.readBytes()))
            case (26, .varint): isActivity = [41, 76].contains(reader.readInt32())
            case (27, .varint): forumId = reader.readInt64()
            case (28, .lengthDelimited): forumName = reader.readString()
            case (40, .varint): firstPostId = reader.readInt64()
            case (45, .varint): createTime = Int(reader.readInt32())
            case (56, .varint): authorId = reader.readInt64()
            case (74, .lengthDelimited): poll = pollInfo(reader.readBytes())
            case (112, .lengthDelimited): richAbstracts.append(richContent(reader.readBytes()))
            case (124, .varint): agreeNum = Int(reader.readInt32())
            case (126, .lengthDelimited): hasAgree = agreeHasAgree(reader.readBytes())
            case (79, .lengthDelimited): video = self.video(reader.readBytes())
            default: reader.skip(tag.wire)
            }
        }
        // The rich abstract (field 112) is the OP's own runs — text plus the
        // type-2 emoticons — where the plain abstract list (field 21) is a
        // flattened string with the emoticons dropped. Upstream builds its feed
        // preview from the rich runs, so this does too; field 21 stays as the
        // fallback for threads whose server answer carries no rich runs.
        let rich = richAbstracts.filter { $0.type == 2 || [0, 18, 40].contains($0.type) }
        if !rich.isEmpty { abstracts = rich }
        return ThreadSummary(
            id: id, title: title, replyNum: replyNum, viewNum: viewNum, agreeNum: agreeNum,
            commentNum: commentNum, createTime: createTime, isTop: isTop, isGood: isGood,
            author: author ?? users[authorId], abstracts: abstracts,
            forumId: forumId, forumName: forumName, video: video, media: media, poll: poll,
            firstPostId: firstPostId, hasAgree: hasAgree, isActivity: isActivity
        )
    }

    /// Agree, field 126 of ThreadInfo: hasAgree 2 says whether this account liked it.
    private static func agreeHasAgree(_ bytes: [UInt8]) -> Bool {
        var reader = ProtoReader(bytes)
        while let tag = reader.nextTag() {
            switch (tag.field, tag.wire) {
            case (2, .varint): return reader.readInt32() != 0
            default: reader.skip(tag.wire)
            }
        }
        return false
    }

    /// PollInfo, field 74 of ThreadInfo.
    private static func pollInfo(_ bytes: [UInt8]) -> Poll? {
        var reader = ProtoReader(bytes)
        var title = ""
        var isMulti = false
        var voters: Int64 = 0
        var isPolled = false
        var polledValue = ""
        var endTime = 0
        var options: [PollOption] = []
        var status = 0
        while let tag = reader.nextTag() {
            switch (tag.field, tag.wire) {
            case (2, .varint): isMulti = reader.readInt32() != 0
            case (5, .varint): isPolled = reader.readInt32() != 0
            case (6, .lengthDelimited): polledValue = reader.readString()
            case (8, .varint): endTime = Int(reader.readInt32())
            case (9, .lengthDelimited):
                var option = ProtoReader(reader.readBytes())
                var id = 0
                var votes: Int64 = 0
                var text = ""
                var image = ""
                while let field = option.nextTag() {
                    switch (field.field, field.wire) {
                    case (1, .varint): id = Int(option.readInt32())
                    case (2, .varint): votes = option.readInt64()
                    case (3, .lengthDelimited): text = option.readString()
                    case (4, .lengthDelimited): image = option.readString()
                    default: option.skip(field.wire)
                    }
                }
                if id != 0 {
                    options.append(PollOption(id: id, votes: votes, text: text, image: image))
                }
            case (10, .varint): status = Int(reader.readInt32())
            case (3, .varint): voters = reader.readInt64()
            case (12, .lengthDelimited): title = reader.readString()
            default: reader.skip(tag.wire)
            }
        }
        guard !options.isEmpty else { return nil }
        return Poll(
            title: title, isMulti: isMulti, voters: voters, isPolled: isPolled,
            polledValue: polledValue, endTime: endTime, options: options, status: status
        )
    }

    // MARK: - Posts

    static func subPost(_ bytes: [UInt8], users: [Int64: TiebaUser] = [:]) -> SubPostModel {
        var reader = ProtoReader(bytes)
        var id: UInt64 = 0
        var contents: [RichContent] = []
        var time = 0
        var floor = 0
        var author: TiebaUser?
        var authorId: Int64 = 0
        var agreeNum = 0
        var hasAgree = false
        var location = ""
        while let tag = reader.nextTag() {
            switch (tag.field, tag.wire) {
            case (1, .varint): id = reader.readUInt64()
            case (2, .lengthDelimited): contents.append(richContent(reader.readBytes()))
            case (3, .varint): time = Int(reader.readUInt32())
            case (4, .varint): authorId = reader.readInt64()
            case (6, .varint): floor = Int(reader.readUInt32())
            case (7, .lengthDelimited): author = user(reader.readBytes())
            case (9, .lengthDelimited): (agreeNum, hasAgree) = agreeInfo(reader.readBytes())
            case (10, .lengthDelimited): location = lbsName(reader.readBytes())
            default: reader.skip(tag.wire)
            }
        }
        return SubPostModel(
            id: Int64(bitPattern: id), floor: floor, time: time, contents: contents,
            author: author ?? users[authorId], agreeNum: agreeNum,
            hasAgree: hasAgree, location: location
        )
    }

    /// tieba.SubPost: the few replies shown under one post.
    static func subPosts(_ bytes: [UInt8], users: [Int64: TiebaUser] = [:]) -> [SubPostModel] {
        var reader = ProtoReader(bytes)
        var out: [SubPostModel] = []
        while let tag = reader.nextTag() {
            if tag.field == 2, tag.wire == .lengthDelimited {
                out.append(subPost(reader.readBytes(), users: users))
            } else {
                reader.skip(tag.wire)
            }
        }
        return out
    }

    /// tieba.Agree: agreeNum 1, hasAgree 2.
    private static func agreeInfo(_ bytes: [UInt8]) -> (num: Int, agreed: Bool) {
        var reader = ProtoReader(bytes)
        var num = 0
        var agreed = false
        while let tag = reader.nextTag() {
            switch (tag.field, tag.wire) {
            case (1, .varint): num = Int(reader.readUInt32())
            case (2, .varint): agreed = reader.readUInt32() != 0
            default: reader.skip(tag.wire)
            }
        }
        return (num, agreed)
    }

    /// tieba.Lbs: the displayed IP location is name 3.
    private static func lbsName(_ bytes: [UInt8]) -> String {
        var reader = ProtoReader(bytes)
        var name = ""
        while let tag = reader.nextTag() {
            if tag.field == 3, tag.wire == .lengthDelimited {
                name = reader.readString()
            } else {
                reader.skip(tag.wire)
            }
        }
        return name
    }

    /// tieba.Agree: agreeNum 1, hasAgree 2.
    private static func agreeState(_ bytes: [UInt8]) -> Bool {
        var reader = ProtoReader(bytes)
        var agreed = false
        while let tag = reader.nextTag() {
            if tag.field == 2, tag.wire == .varint {
                agreed = reader.readUInt32() != 0
            } else {
                reader.skip(tag.wire)
            }
        }
        return agreed
    }

    static func post(_ bytes: [UInt8], users: [Int64: TiebaUser] = [:]) -> PostModel {
        var reader = ProtoReader(bytes)
        var id: UInt64 = 0
        var authorId: Int64 = 0
        var floor = 0
        var time = 0
        var contents: [RichContent] = []
        var subPostNumber = 0
        var subs: [SubPostModel] = []
        var author: TiebaUser?
        var threadId: Int64 = 0
        var video: TiebaVideo?
        var hasAgree = false
        var location = ""
        while let tag = reader.nextTag() {
            switch (tag.field, tag.wire) {
            case (1, .varint): id = reader.readUInt64()
            case (3, .varint): floor = Int(reader.readUInt32())
            case (4, .varint): time = Int(reader.readUInt32())
            case (5, .lengthDelimited): contents.append(richContent(reader.readBytes()))
            case (7, .lengthDelimited): location = lbsName(reader.readBytes())
            case (13, .varint): subPostNumber = Int(reader.readUInt32())
            case (15, .lengthDelimited): subs = subPosts(reader.readBytes(), users: users)
            case (19, .varint): authorId = reader.readInt64()
            case (23, .lengthDelimited): author = user(reader.readBytes())
            case (46, .varint): threadId = reader.readInt64()
            case (29, .lengthDelimited): video = self.video(reader.readBytes())
            case (37, .lengthDelimited): hasAgree = agreeState(reader.readBytes())
            default: reader.skip(tag.wire)
            }
        }
        return PostModel(
            id: Int64(bitPattern: id), floor: floor, time: time, contents: contents,
            author: author ?? users[authorId], subPostNumber: subPostNumber, subPosts: subs,
            hasAgree: hasAgree, threadId: threadId, video: video, location: location
        )
    }

    /// GeneralTabListResponseData: general_list 1, has_more 2, user_list 3, page_data 14.
    /// The threads ride in page_data first — the classic general_list is the
    /// fallback when page_data yields nothing, the way upstream reads it — so a
    /// tab whose server answer is all page_data no longer comes back empty.
    static func generalTabPage(_ bytes: [UInt8]) -> ForumPage {
        var reader = ProtoReader(bytes)
        var classic: [ThreadSummary] = []
        var laidOut: [ThreadSummary] = []
        var hasMore = false
        while let tag = reader.nextTag() {
            if tag.field == 2, tag.wire == .lengthDelimited {
                let data = reader.readBytes()
                let users = userTable(data, listField: 3)
                var inner = ProtoReader(data)
                while let nested = inner.nextTag() {
                    switch (nested.field, nested.wire) {
                    case (1, .lengthDelimited): classic.append(thread(inner.readBytes(), users: users))
                    case (2, .varint): hasMore = inner.readInt32() != 0
                    case (14, .lengthDelimited): laidOut.append(contentsOf: feedListThreads(inner.readBytes(), listField: 1))
                    default: inner.skip(nested.wire)
                    }
                }
            } else {
                reader.skip(tag.wire)
            }
        }
        return ForumPage(
            forum: nil,
            threads: laidOut.isEmpty ? classic : laidOut,
            page: PageInfo(currentPage: 0, totalPage: 0, hasMore: hasMore, totalCount: 0)
        )
    }

    // MARK: - Feed layout lists (page_data)

    /// One piece of a card's title or abstract: a text run (type 1), an
    /// emoticon (type 3, name is the image id, e.g. image_emoticon6), or a tag
    /// (type 6, e.g. 精华). From tieba.feed.FeedContentResource.
    private struct FeedPiece {
        let type: Int
        let text: String
        let emojiName: String
    }

    /// The counts a card gives: agrees, replies, and the first floor's post id
    /// (feed_social has one; feed_author_social does not).
    private struct FeedCounts {
        let agreeNum: Int
        let hasAgree: Bool
        let replyNum: Int
        let firstPostId: Int64
    }

    /// One card component (tieba.feed.ComponentFactory), parsed into the pieces
    /// the thread builder needs. Only the fields a thread list uses are read.
    private struct FeedComponent {
        var titlePieces: [FeedPiece] = []
        var abstractPieces: [FeedPiece] = []
        var portrait = ""
        var nameShow = ""
        var lastReplyTime: Int64 = 0
        var pictures: [RichContent] = []
        var video: TiebaVideo?
        var social: FeedCounts?
        var authorSocial: FeedCounts?
    }

    /// A thread card laid out by the server (tieba.feed.FeedLayout), from a
    /// FeedPage (generalTabList page_data 14, feed_list 1) or a PageData (frs/page
    /// page_data 126, feed_list 2). Upstream reads these first and only falls
    /// back to the classic thread_list/general_list when they yield nothing:
    /// with is_newfrs=1 the server puts the threads here, and the classic
    /// lists come back short (page 1: 12 of 30) or empty (page 2+: 0) — which
    /// is why 精华/热门 showed nothing and 最新 stopped after the first page.
    static func feedListThreads(_ bytes: [UInt8], listField: Int) -> [ThreadSummary] {
        var reader = ProtoReader(bytes)
        var threads: [ThreadSummary] = []
        while let tag = reader.nextTag() {
            guard tag.field == listField, tag.wire == .lengthDelimited else {
                reader.skip(tag.wire)
                continue
            }
            threads.append(contentsOf: layoutFactoryThreads(reader.readBytes()))
        }
        return threads
    }

    /// One LayoutFactory: a "feed" card is a thread; a "frs_top_thread_card"
    /// holds the forum's pinned threads; every other layout (a recommended
    /// forum, a card of another kind) is left out, as upstream leaves it out.
    private static func layoutFactoryThreads(_ bytes: [UInt8]) -> [ThreadSummary] {
        var reader = ProtoReader(bytes)
        var layout = ""
        var feed: [UInt8]?
        var topCard: [UInt8]?
        while let tag = reader.nextTag() {
            switch (tag.field, tag.wire) {
            case (1, .lengthDelimited): layout = reader.readString()
            case (2, .lengthDelimited): feed = reader.readBytes()
            case (5, .lengthDelimited): topCard = reader.readBytes()
            default: reader.skip(tag.wire)
            }
        }
        if layout == "feed", let feed, let thread = feedLayoutThread(feed) {
            return [thread]
        }
        if layout == "frs_top_thread_card", let topCard {
            return topCardThreads(topCard)
        }
        return []
    }

    /// The pinned threads, under a "frs_top_thread_card" layout: each of the
    /// card's components carries one pinned thread in its frs_top_thread field.
    private static func topCardThreads(_ bytes: [UInt8]) -> [ThreadSummary] {
        var reader = ProtoReader(bytes)
        var threads: [ThreadSummary] = []
        while let tag = reader.nextTag() {
            guard tag.field == 1, tag.wire == .lengthDelimited else {
                reader.skip(tag.wire)
                continue
            }
            var component = ProtoReader(reader.readBytes())
            while let inner = component.nextTag() {
                if inner.field == 24, inner.wire == .lengthDelimited,
                   let thread = topThread(component.readBytes()) {
                    threads.append(thread)
                } else {
                    component.skip(inner.wire)
                }
            }
        }
        return threads
    }

    /// A thread's card: its components, and the facts the card gives as text
    /// under business_info. Mirrors upstream's FeedThreadMapping.toThreadSummary.
    /// A card with nothing to show but its author is left out, as upstream
    /// leaves it out; so is an advert card (card_type afd/bear/*Ad/*Adx, or a
    /// promoted thread_type 76/79/80).
    private static func feedLayoutThread(_ bytes: [UInt8]) -> ThreadSummary? {
        var reader = ProtoReader(bytes)
        var facts: [String: String] = [:]
        var cardType = ""
        var components: [FeedComponent] = []
        while let tag = reader.nextTag() {
            switch (tag.field, tag.wire) {
            case (1, .lengthDelimited): components.append(feedComponent(reader.readBytes()))
            case (5, .lengthDelimited):
                let kv = feedKV(reader.readBytes())
                facts[kv.key] = kv.value
            case (7, .lengthDelimited):
                let kv = feedKV(reader.readBytes())
                if kv.key == "card_type" { cardType = kv.value }
            default: reader.skip(tag.wire)
            }
        }
        guard let id = Int64(facts["thread_id"] ?? "") else { return nil }
        let threadType = Int(facts["thread_type"] ?? "") ?? 0
        if cardType == "afd" || cardType == "bear"
            || cardType.hasSuffix("Ad") || cardType.hasSuffix("Adx")
            || [76, 79, 80].contains(threadType) {
            return nil
        }
        let titlePieces = components.flatMap { $0.titlePieces }
        let serverTitle = facts["title"] ?? ""
        let title = serverTitle.isEmpty
            ? titlePieces.filter { $0.type != 6 }.map { $0.type == 1 ? $0.text : "" }.joined()
            : serverTitle
        let abstracts = components.flatMap { $0.abstractPieces }.compactMap { piece -> RichContent? in
            switch piece.type {
            case 1:
                return piece.text.isEmpty ? nil : RichContent(
                    type: 0, text: piece.text, link: "", src: "", bigSrc: "", width: 0, height: 0)
            case 3:
                return piece.emojiName.isEmpty ? nil : RichContent(
                    type: 2, text: piece.emojiName, link: "", src: "", bigSrc: "", width: 0, height: 0)
            default: return nil
            }
        }
        let pictures = components.flatMap { $0.pictures }
        let video = components.compactMap { $0.video }.first
        // A card with nothing to show but its author is left out.
        if title.isEmpty && abstracts.isEmpty && pictures.isEmpty && video == nil { return nil }
        let counts = components.compactMap { $0.social }.first
            ?? components.compactMap { $0.authorSocial }.first
        let portrait = components.map { $0.portrait }.first { !$0.isEmpty } ?? ""
        let nameShow = components.map { $0.nameShow }.first { !$0.isEmpty } ?? ""
        let userId = Int64(facts["user_id"] ?? "") ?? 0
        let author: TiebaUser? = (userId == 0 && nameShow.isEmpty && portrait.isEmpty) ? nil
            : TiebaUser(id: userId, name: "", nameShow: nameShow, portrait: portrait, level: 0)
        let lastReplyTime = components.map { $0.lastReplyTime }.max() ?? 0
        let createTime = Int(facts["create_time"] ?? "") ?? Int(lastReplyTime)
        return ThreadSummary(
            id: id, title: title, replyNum: counts?.replyNum ?? 0, viewNum: 0,
            agreeNum: counts?.agreeNum ?? 0, commentNum: counts?.replyNum ?? 0,
            createTime: createTime, isTop: false,
            isGood: titlePieces.contains { $0.type == 6 && $0.text == "精华" },
            author: author, abstracts: abstracts,
            forumId: Int64(facts["forum_id"] ?? "") ?? 0,
            forumName: facts["forum_name"] ?? "",
            forumAvatar: facts["forum_avatar"] ?? "",
            lastReplyTime: Int(lastReplyTime),
            video: video, media: pictures, poll: nil,
            firstPostId: counts?.firstPostId ?? 0,
            hasAgree: counts?.hasAgree ?? false,
            isActivity: [41, 76].contains(threadType)
        )
    }

    /// A pinned thread, as the card of the forum's pinned threads lists it.
    /// Mirrors upstream's FeedThreadMapping.toTopThreadSummary.
    private static func topThread(_ bytes: [UInt8]) -> ThreadSummary? {
        var reader = ProtoReader(bytes)
        var facts: [String: String] = [:]
        var titlePieces: [FeedPiece] = []
        var abstractPieces: [FeedPiece] = []
        var pictures: [RichContent] = []
        var portrait = ""
        var nameShow = ""
        var counts: FeedCounts?
        var tid: Int64 = 0
        while let tag = reader.nextTag() {
            switch (tag.field, tag.wire) {
            case (1, .lengthDelimited): titlePieces.append(feedPiece(reader.readBytes()))
            case (2, .lengthDelimited):
                var picAbstract = ProtoReader(reader.readBytes())
                while let inner = picAbstract.nextTag() {
                    switch (inner.field, inner.wire) {
                    case (1, .lengthDelimited): pictures.append(picContent(picAbstract.readBytes()))
                    case (3, .lengthDelimited): abstractPieces.append(feedPiece(picAbstract.readBytes()))
                    default: picAbstract.skip(inner.wire)
                    }
                }
            case (3, .lengthDelimited):
                let social = feedAuthorSocial(reader.readBytes())
                portrait = social.portrait
                nameShow = social.nameShow
                counts = social.counts
                tid = social.tid
            case (4, .lengthDelimited):
                let kv = feedKV(reader.readBytes())
                facts[kv.key] = kv.value
            default: reader.skip(tag.wire)
            }
        }
        guard let id = Int64(facts["thread_id"] ?? "") ?? (tid == 0 ? nil : tid) else { return nil }
        let serverTitle = facts["title"] ?? ""
        let title = serverTitle.isEmpty
            ? titlePieces.filter { $0.type != 6 }.map { $0.type == 1 ? $0.text : "" }.joined()
            : serverTitle
        let abstracts = abstractPieces.compactMap { piece -> RichContent? in
            switch piece.type {
            case 1:
                return piece.text.isEmpty ? nil : RichContent(
                    type: 0, text: piece.text, link: "", src: "", bigSrc: "", width: 0, height: 0)
            case 3:
                return piece.emojiName.isEmpty ? nil : RichContent(
                    type: 2, text: piece.emojiName, link: "", src: "", bigSrc: "", width: 0, height: 0)
            default: return nil
            }
        }
        if title.isEmpty && abstracts.isEmpty && pictures.isEmpty { return nil }
        let userId = Int64(facts["user_id"] ?? "") ?? 0
        let author: TiebaUser? = (userId == 0 && nameShow.isEmpty && portrait.isEmpty) ? nil
            : TiebaUser(id: userId, name: "", nameShow: nameShow, portrait: portrait, level: 0)
        return ThreadSummary(
            id: id, title: title, replyNum: counts?.replyNum ?? 0, viewNum: 0,
            agreeNum: counts?.agreeNum ?? 0, commentNum: counts?.replyNum ?? 0,
            createTime: Int(facts["create_time"] ?? "") ?? 0, isTop: true,
            isGood: titlePieces.contains { $0.type == 6 && $0.text == "精华" },
            author: author, abstracts: abstracts,
            forumId: Int64(facts["forum_id"] ?? "") ?? 0,
            forumName: facts["forum_name"] ?? "",
            video: nil, media: pictures, poll: nil,
            firstPostId: 0,
            hasAgree: counts?.hasAgree ?? false,
            isActivity: false
        )
    }

    /// One card component (tieba.feed.ComponentFactory): the title and abstract
    /// lines, the head, the pictures, the video, and the counts — from the
    /// feed_social field when it has them, else from feed_author_social.
    private static func feedComponent(_ bytes: [UInt8]) -> FeedComponent {
        var component = FeedComponent()
        var reader = ProtoReader(bytes)
        while let tag = reader.nextTag() {
            switch (tag.field, tag.wire) {
            case (3, .lengthDelimited): component.titlePieces = contentPieces(reader.readBytes())
            case (4, .lengthDelimited): component.abstractPieces = contentPieces(reader.readBytes())
            case (5, .lengthDelimited):
                let head = feedHead(reader.readBytes())
                component.portrait = head.portrait
                component.nameShow = head.nameShow
                component.lastReplyTime = head.lastReplyTime
            case (7, .lengthDelimited): component.pictures = feedPics(reader.readBytes())
            case (8, .lengthDelimited): component.social = feedSocial(reader.readBytes())
            case (9, .lengthDelimited): component.video = feedVideo(reader.readBytes())
            case (25, .lengthDelimited): component.authorSocial = feedAuthorSocial(reader.readBytes()).counts
            default: reader.skip(tag.wire)
            }
        }
        return component
    }

    /// One key/value pair (tieba.feed.FeedKV): key 1, value 2.
    private static func feedKV(_ bytes: [UInt8]) -> (key: String, value: String) {
        var key = ""
        var value = ""
        var reader = ProtoReader(bytes)
        while let tag = reader.nextTag() {
            switch (tag.field, tag.wire) {
            case (1, .lengthDelimited): key = reader.readString()
            case (2, .lengthDelimited): value = reader.readString()
            default: reader.skip(tag.wire)
            }
        }
        return (key, value)
    }

    /// A line of text, pieces after pieces (tieba.feed.ContentComponent):
    /// its data field holds one FeedContentResource per piece.
    private static func contentPieces(_ bytes: [UInt8]) -> [FeedPiece] {
        var reader = ProtoReader(bytes)
        var pieces: [FeedPiece] = []
        while let tag = reader.nextTag() {
            guard tag.field == 1, tag.wire == .lengthDelimited else {
                reader.skip(tag.wire)
                continue
            }
            pieces.append(feedPiece(reader.readBytes()))
        }
        return pieces
    }

    /// One text piece (tieba.feed.FeedContentResource): type 1, text_info 8
    /// (text 1), emoji_info 10 (name 1, the image id).
    private static func feedPiece(_ bytes: [UInt8]) -> FeedPiece {
        var type = 0
        var text = ""
        var emojiName = ""
        var reader = ProtoReader(bytes)
        while let tag = reader.nextTag() {
            switch (tag.field, tag.wire) {
            case (1, .varint): type = Int(reader.readInt32())
            case (8, .lengthDelimited):
                var textReader = ProtoReader(reader.readBytes())
                while let inner = textReader.nextTag() {
                    if inner.field == 1, inner.wire == .lengthDelimited {
                        text = textReader.readString()
                    } else {
                        textReader.skip(inner.wire)
                    }
                }
            case (10, .lengthDelimited):
                var emojiReader = ProtoReader(reader.readBytes())
                while let inner = emojiReader.nextTag() {
                    if inner.field == 1, inner.wire == .lengthDelimited {
                        emojiName = emojiReader.readString()
                    } else {
                        emojiReader.skip(inner.wire)
                    }
                }
            default: reader.skip(tag.wire)
            }
        }
        return FeedPiece(type: type, text: text, emojiName: emojiName)
    }

    /// A card's head (tieba.feed.FeedHeadComponent): the author's picture
    /// (image_data img_url), the display name (the main_data symbol named
    /// name_show), and the time the card shows (the extra_data symbol whose
    /// text is a time, type 3).
    private static func feedHead(_ bytes: [UInt8]) -> (portrait: String, nameShow: String, lastReplyTime: Int64) {
        var portrait = ""
        var nameShow = ""
        var lastReplyTime: Int64 = 0
        var reader = ProtoReader(bytes)
        while let tag = reader.nextTag() {
            switch (tag.field, tag.wire) {
            case (1, .lengthDelimited):
                var img = ProtoReader(reader.readBytes())
                while let inner = img.nextTag() {
                    if inner.field == 1, inner.wire == .lengthDelimited {
                        portrait = img.readString()
                    } else {
                        img.skip(inner.wire)
                    }
                }
            case (2, .lengthDelimited), (3, .lengthDelimited):
                let symbol = feedHeadSymbol(reader.readBytes())
                if symbol.iconType == "name_show" { nameShow = symbol.text }
                if tag.field == 3, symbol.textType == 3, let time = Int64(symbol.text) {
                    lastReplyTime = time
                }
            default: reader.skip(tag.wire)
            }
        }
        return (portrait, nameShow, lastReplyTime)
    }

    /// One head symbol (tieba.feed.FeedHeadSymbol): type 2, text 3 (text 1,
    /// type 7), business_info 8 — what the symbol stands for, under icon_type.
    private static func feedHeadSymbol(_ bytes: [UInt8]) -> (text: String, textType: Int, iconType: String) {
        var text = ""
        var textType = 0
        var iconType = ""
        var reader = ProtoReader(bytes)
        while let tag = reader.nextTag() {
            switch (tag.field, tag.wire) {
            case (3, .lengthDelimited):
                var textReader = ProtoReader(reader.readBytes())
                while let inner = textReader.nextTag() {
                    switch (inner.field, inner.wire) {
                    case (1, .lengthDelimited): text = textReader.readString()
                    case (7, .varint): textType = Int(textReader.readInt32())
                    default: textReader.skip(inner.wire)
                    }
                }
            case (8, .lengthDelimited):
                let kv = feedKV(reader.readBytes())
                if kv.key == "icon_type" { iconType = kv.value }
            default: reader.skip(tag.wire)
            }
        }
        return (text, textType, iconType)
    }

    /// A card's pictures (tieba.feed.FeedPicComponent): PicInfo small 1, big 2,
    /// origin 3, width 4, height 5, is_long_pic 6.
    private static func feedPics(_ bytes: [UInt8]) -> [RichContent] {
        var reader = ProtoReader(bytes)
        var pictures: [RichContent] = []
        while let tag = reader.nextTag() {
            guard tag.field == 1, tag.wire == .lengthDelimited else {
                reader.skip(tag.wire)
                continue
            }
            pictures.append(picContent(reader.readBytes()))
        }
        return pictures
    }

    /// One picture (tieba.feed.PicInfo), as a RichContent the rows render:
    /// small on src, big on bigSrc, the upload itself on originSrc.
    private static func picContent(_ bytes: [UInt8]) -> RichContent {
        var small = ""
        var big = ""
        var origin = ""
        var width = 0
        var height = 0
        var isLongPic = false
        var reader = ProtoReader(bytes)
        while let tag = reader.nextTag() {
            switch (tag.field, tag.wire) {
            case (1, .lengthDelimited): small = reader.readString()
            case (2, .lengthDelimited): big = reader.readString()
            case (3, .lengthDelimited): origin = reader.readString()
            case (4, .varint): width = Int(reader.readUInt32())
            case (5, .varint): height = Int(reader.readUInt32())
            case (6, .varint): isLongPic = reader.readUInt32() == 1
            default: reader.skip(tag.wire)
            }
        }
        return RichContent(
            type: 3, text: "", link: "", src: small, bigSrc: big,
            width: width, height: height, originSrc: origin, isLongPic: isLongPic
        )
    }

    /// The counts a card gives (tieba.feed.FeedSocialComponent): agree 1,
    /// comment_num 2, first_post_id 10.
    private static func feedSocial(_ bytes: [UInt8]) -> FeedCounts {
        var agreeNum = 0
        var hasAgree = false
        var replyNum = 0
        var firstPostId: Int64 = 0
        var reader = ProtoReader(bytes)
        while let tag = reader.nextTag() {
            switch (tag.field, tag.wire) {
            case (1, .lengthDelimited):
                let agree = feedAgree(reader.readBytes())
                agreeNum = agree.agreeNum
                hasAgree = agree.hasAgree
            case (2, .varint): replyNum = Int(reader.readInt32())
            case (10, .varint): firstPostId = reader.readInt64()
            default: reader.skip(tag.wire)
            }
        }
        return FeedCounts(agreeNum: agreeNum, hasAgree: hasAgree, replyNum: replyNum, firstPostId: firstPostId)
    }

    /// The same counts on cards that give them under feed_author_social
    /// instead (tieba.feed.FeedAuthorSocial): image_data 1, main_data 2,
    /// agree 3, comment_num 4, tid 6. It carries no first_post_id.
    private static func feedAuthorSocial(_ bytes: [UInt8]) -> (portrait: String, nameShow: String, counts: FeedCounts, tid: Int64) {
        var portrait = ""
        var nameShow = ""
        var agreeNum = 0
        var hasAgree = false
        var replyNum = 0
        var tid: Int64 = 0
        var reader = ProtoReader(bytes)
        while let tag = reader.nextTag() {
            switch (tag.field, tag.wire) {
            case (1, .lengthDelimited):
                var img = ProtoReader(reader.readBytes())
                while let inner = img.nextTag() {
                    if inner.field == 1, inner.wire == .lengthDelimited {
                        portrait = img.readString()
                    } else {
                        img.skip(inner.wire)
                    }
                }
            case (2, .lengthDelimited):
                let symbol = feedHeadSymbol(reader.readBytes())
                if symbol.iconType == "name_show" { nameShow = symbol.text }
            case (3, .lengthDelimited):
                let agree = feedAgree(reader.readBytes())
                agreeNum = agree.agreeNum
                hasAgree = agree.hasAgree
            case (4, .varint): replyNum = Int(reader.readInt32())
            case (6, .varint): tid = reader.readInt64()
            default: reader.skip(tag.wire)
            }
        }
        return (portrait, nameShow, FeedCounts(agreeNum: agreeNum, hasAgree: hasAgree, replyNum: replyNum, firstPostId: 0), tid)
    }

    /// tieba.Agree: agreeNum 1, hasAgree 2.
    private static func feedAgree(_ bytes: [UInt8]) -> (agreeNum: Int, hasAgree: Bool) {
        var agreeNum: Int64 = 0
        var hasAgree = false
        var reader = ProtoReader(bytes)
        while let tag = reader.nextTag() {
            switch (tag.field, tag.wire) {
            case (1, .varint): agreeNum = reader.readInt64()
            case (2, .varint): hasAgree = reader.readInt32() != 0
            default: reader.skip(tag.wire)
            }
        }
        return (Int(agreeNum), hasAgree)
    }

    /// A card's video (tieba.feed.FeedVideoComponent): video_info 1, with
    /// url 1, duration 2, width 3, height 4, thumbnail 6 (url 1, width 2, height 3).
    private static func feedVideo(_ bytes: [UInt8]) -> TiebaVideo? {
        var reader = ProtoReader(bytes)
        while let tag = reader.nextTag() {
            guard tag.field == 1, tag.wire == .lengthDelimited else {
                reader.skip(tag.wire)
                continue
            }
            var field = ProtoReader(reader.readBytes())
            var url = ""
            var duration = 0
            var width = 0
            var height = 0
            var thumbnail = ""
            var thumbnailWidth = 0
            var thumbnailHeight = 0
            while let inner = field.nextTag() {
                switch (inner.field, inner.wire) {
                case (1, .lengthDelimited): url = field.readString()
                case (2, .varint): duration = Int(field.readUInt32())
                case (3, .varint): width = Int(field.readUInt32())
                case (4, .varint): height = Int(field.readUInt32())
                case (6, .lengthDelimited):
                    var thumb = ProtoReader(field.readBytes())
                    while let thumbTag = thumb.nextTag() {
                        switch (thumbTag.field, thumbTag.wire) {
                        case (1, .lengthDelimited): thumbnail = thumb.readString()
                        case (2, .varint): thumbnailWidth = Int(thumb.readUInt32())
                        case (3, .varint): thumbnailHeight = Int(thumb.readUInt32())
                        default: thumb.skip(thumbTag.wire)
                        }
                    }
                default: field.skip(inner.wire)
                }
            }
            return TiebaVideo(
                url: url, duration: duration, width: width, height: height,
                thumbnail: thumbnail, thumbnailWidth: thumbnailWidth, thumbnailHeight: thumbnailHeight
            )
        }
        return nil
    }

    // MARK: - Responses

    /// FrsPageResponse: error = 1, data = 2 (user 1, forum 2, page 4, thread_list 7,
    /// page_data 126). The threads ride in page_data first — the classic
    /// thread_list is the fallback when page_data yields nothing, the way
    /// upstream reads it — so pages after the first no longer come back empty.
    /// Pinned threads the laid-out list missed are kept from the classic list.
    static func forumPage(_ bytes: [UInt8]) -> ForumPage {
        var reader = ProtoReader(bytes)
        var forum: ForumDetail?
        var headImage: String?
        var classic: [ThreadSummary] = []
        var laidOut: [ThreadSummary] = []
        var page = PageInfo.first
        var tabs: [ForumTab] = []
        while let tag = reader.nextTag() {
            if tag.field == 2, tag.wire == .lengthDelimited {
                let data = reader.readBytes()
                // FrsPageResponseData keeps its people in user_list 17.
                let users = userTable(data, listField: 17)
                var inner = ProtoReader(data)
                while let nested = inner.nextTag() {
                    switch (nested.field, nested.wire) {
                    case (2, .lengthDelimited): forum = forumDetail(inner.readBytes())
                    case (4, .lengthDelimited): page = self.page(inner.readBytes())
                    case (7, .lengthDelimited): classic.append(thread(inner.readBytes(), users: users))
                    case (23, .lengthDelimited): headImage = activityHeadImage(inner.readBytes())
                    case (37, .lengthDelimited): tabs = navTabs(inner.readBytes())
                    case (126, .lengthDelimited): laidOut.append(contentsOf: feedListThreads(inner.readBytes(), listField: 2))
                    default: inner.skip(nested.wire)
                    }
                }
            } else {
                reader.skip(tag.wire)
            }
        }
        var threads = laidOut.isEmpty ? classic : laidOut
        // Pinned threads the laid-out list missed stay at the front.
        let missingPinned = classic.filter { classicThread in
            classicThread.isTop && !threads.contains { $0.id == classicThread.id }
        }
        if !missingPinned.isEmpty { threads = missingPinned + threads }
        // The head picture rides beside the forum in the response
        // (activity_head 23), not inside ForumInfo, so it lands here.
        if forum != nil { forum?.headImage = headImage }
        return ForumPage(forum: forum, threads: threads, page: page, tabs: tabs)
    }

    /// The picture the forum has set for the top of its page, from
    /// ActivityHead (head_imgs 3, is_ad 13): the first head image of type
    /// 28 == 1 (the forum's own picture; 2 is a stock gradient, 3 an
    /// advert) with an img_url 1 and no play_url 25. An advert head
    /// (is_ad) has no picture of the forum's at all.
    private static func activityHeadImage(_ bytes: [UInt8]) -> String? {
        var reader = ProtoReader(bytes)
        var isAd = false
        var picture: String?
        while let tag = reader.nextTag() {
            switch (tag.field, tag.wire) {
            case (3, .lengthDelimited):
                var img = ProtoReader(reader.readBytes())
                var url = ""
                var playUrl = ""
                var type = 0
                while let field = img.nextTag() {
                    switch (field.field, field.wire) {
                    case (1, .lengthDelimited): url = img.readString()
                    case (25, .lengthDelimited): playUrl = img.readString()
                    case (28, .varint): type = Int(img.readInt32())
                    default: img.skip(field.wire)
                    }
                }
                if picture == nil, type == 1, !url.isEmpty, playUrl.isEmpty {
                    picture = url
                }
            case (13, .varint): isAd = reader.readInt32() != 0
            default: reader.skip(tag.wire)
            }
        }
        return isAd ? nil : picture
    }

    /// NavTabInfo, field 1, as FrsTabInfo: tabId 1, tabType 2, tabName 3, isGeneralTab 7.
    /// Only the general tabs the moderators set up are kept (tabType 15).
    private static func navTabs(_ bytes: [UInt8]) -> [ForumTab] {
        var reader = ProtoReader(bytes)
        var tabs: [ForumTab] = []
        while let tag = reader.nextTag() {
            guard tag.field == 1, tag.wire == .lengthDelimited else {
                reader.skip(tag.wire)
                continue
            }
            var tab = ProtoReader(reader.readBytes())
            var tabId = 0
            var tabType = 0
            var tabName = ""
            var isGeneral = 0
            while let field = tab.nextTag() {
                switch (field.field, field.wire) {
                case (1, .varint): tabId = Int(tab.readInt32())
                case (2, .varint): tabType = Int(tab.readInt32())
                case (3, .lengthDelimited): tabName = tab.readString()
                case (7, .varint): isGeneral = Int(tab.readInt32())
                default: tab.skip(field.wire)
                }
            }
            if isGeneral == 1 && tabType == 15 && tabId != 0 {
                tabs.append(ForumTab(tabId: tabId, tabName: tabName, tabType: tabType))
            }
        }
        return tabs
    }

    /// ThreadListResponse: data 1 thread_list, and the same thread shape as frs/page.
    static func threadList(_ bytes: [UInt8]) -> (threads: [ThreadSummary], page: PageInfo) {
        var reader = ProtoReader(bytes)
        var threads: [ThreadSummary] = []
        while let tag = reader.nextTag() {
            if tag.field == 2, tag.wire == .lengthDelimited {
                let data = reader.readBytes()
                let users = userTable(data, listField: 17)
                var inner = ProtoReader(data)
                while let nested = inner.nextTag() {
                    if nested.field == 1, nested.wire == .lengthDelimited {
                        threads.append(thread(inner.readBytes(), users: users))
                    } else {
                        inner.skip(nested.wire)
                    }
                }
            } else {
                reader.skip(tag.wire)
            }
        }
        return (threads, .first)
    }

    /// PbSortType: sort_type 1.
    private static func sortTypeOf(_ bytes: [UInt8]) -> Int {
        var reader = ProtoReader(bytes)
        while let tag = reader.nextTag() {
            if tag.field == 1, tag.wire == .varint {
                return Int(reader.readInt32())
            }
            reader.skip(tag.wire)
        }
        return 0
    }

    /// PbPageResponse: data 3 page, 6 post_list, 8 thread, 2 forum, 49 pb_sort_info.
    /// `sortType` is the order the page was asked in (0 正序 / 1 倒序 / 2 推荐）:
    /// floor 0 holds adverts dressed as replies and is dropped, except in
    /// 推荐， whose replies past its first page all come without their floors.
    /// The first floor stays: it is the opening post the header renders.
    static func threadPage(_ bytes: [UInt8], sortType: Int = 0) -> ThreadPage {
        var reader = ProtoReader(bytes)
        var thread: ThreadSummary?
        var forum: ForumSummary?
        var posts: [PostModel] = []
        var page = PageInfo.first
        var sortTypes: [Int] = []
        while let tag = reader.nextTag() {
            if tag.field == 2, tag.wire == .lengthDelimited {
                let data = reader.readBytes()
                // PbPageResponseData sends the people once in user_list 13 and leaves an author_id in
                // each post, so the table is read before the posts are.
                let users = userTable(data, listField: 13)
                var inner = ProtoReader(data)
                while let nested = inner.nextTag() {
                    switch (nested.field, nested.wire) {
                    case (2, .lengthDelimited): forum = simpleForum(inner.readBytes())
                    case (3, .lengthDelimited): page = self.page(inner.readBytes())
                    case (6, .lengthDelimited): posts.append(post(inner.readBytes(), users: users))
                    case (8, .lengthDelimited): thread = self.thread(inner.readBytes(), users: users)
                    case (49, .lengthDelimited): sortTypes.append(sortTypeOf(inner.readBytes()))
                    default: inner.skip(nested.wire)
                    }
                }
            } else {
                reader.skip(tag.wire)
            }
        }
        // The thread page's own ThreadInfo carries no forum (field 27/28 are
        // absent — the forum rides beside it in the response's field 2), so a
        // thread that arrives without one takes the response's forum. Without
        // this, the detail page's threadInfo shadows the list entry's correct
        // forum with id 0 and an empty name, and every write from the page sends
        // the wrong forum: the reply fails with 230271 and the vote with 300000.
        if thread?.forumId == 0, let forum {
            thread?.forumId = forum.id
            thread?.forumName = forum.name
        }
        if let forum, thread?.forumAvatar.isEmpty ?? true {
            thread?.forumAvatar = forum.avatar
        }
        // The page counts the first floor too, which lists don't.
        if var updated = thread {
            updated.replyNum = max(0, updated.replyNum - 1)
            thread = updated
        }
        // A page of only adverts is not the end of the thread: has_more stands
        // while the page carried anything past the opening post, even when
        // every such floor was an advert and got dropped above.
        let hasReplies = posts.contains { $0.floor != 1 }
        let kept = posts.filter { $0.floor > 1 || $0.floor == 1 || (sortType == 2 && $0.floor == 0) }
        let info = PageInfo(
            currentPage: page.currentPage, totalPage: page.totalPage,
            hasMore: page.hasMore && hasReplies, totalCount: page.totalCount
        )
        // The orders the server tells it has for the replies: no list at
        // all, or one holding 推荐 (2), means it has its pick.
        let hasPick = sortTypes.isEmpty || sortTypes.contains(2)
        return ThreadPage(thread: thread, forum: forum, posts: kept, page: info, hasPick: hasPick)
    }

    /// PbFloorResponseData: page 1, subpost_list 4.
    static func floorPage(_ bytes: [UInt8]) -> (posts: [SubPostModel], page: PageInfo) {
        var reader = ProtoReader(bytes)
        var posts: [SubPostModel] = []
        var page = PageInfo.first
        while let tag = reader.nextTag() {
            if tag.field == 2, tag.wire == .lengthDelimited {
                var inner = ProtoReader(reader.readBytes())
                while let nested = inner.nextTag() {
                    switch (nested.field, nested.wire) {
                    case (1, .lengthDelimited): page = self.page(inner.readBytes())
                    case (4, .lengthDelimited): posts.append(subPost(inner.readBytes()))
                    default: inner.skip(nested.wire)
                    }
                }
            } else {
                reader.skip(tag.wire)
            }
        }
        return (posts, page)
    }

    /// AddPostResponseData: tid 2, pid 3, msg 5.
    static func addPost(_ bytes: [UInt8]) -> AddPostResult {
        var reader = ProtoReader(bytes)
        var tid: Int64 = 0
        var pid: Int64 = 0
        var message = ""
        var dataBytes: [UInt8]?
        while let tag = reader.nextTag() {
            if tag.field == 2, tag.wire == .lengthDelimited {
                let body = reader.readBytes()
                dataBytes = body
                var inner = ProtoReader(body)
                while let nested = inner.nextTag() {
                    switch (nested.field, nested.wire) {
                    case (2, .lengthDelimited): tid = Int64(inner.readString()) ?? 0
                    case (3, .lengthDelimited): pid = Int64(inner.readString()) ?? 0
                    case (5, .lengthDelimited): message = inner.readString()
                    default: inner.skip(nested.wire)
                    }
                }
            } else {
                reader.skip(tag.wire)
            }
        }
        // need_vcode with a zero error code still asks for a captcha; the code 5/6 case
        // never reaches here, as the error check throws first.
        let captcha = dataBytes.flatMap { CaptchaChallenge.parse(data: $0) }.flatMap { $0.needVcode ? $0 : nil }
        return AddPostResult(postId: pid, threadId: tid, message: message, captcha: captcha)
    }

    /// GetUserInfoResponseData: user = 1.
    static func userInfo(_ bytes: [UInt8]) -> TiebaUser? {
        var reader = ProtoReader(bytes)
        var result: TiebaUser?
        while let tag = reader.nextTag() {
            if tag.field == 2, tag.wire == .lengthDelimited {
                var inner = ProtoReader(reader.readBytes())
                while let nested = inner.nextTag() {
                    if nested.field == 1, nested.wire == .lengthDelimited {
                        result = user(inner.readBytes())
                    } else {
                        inner.skip(nested.wire)
                    }
                }
            } else {
                reader.skip(tag.wire)
            }
        }
        return result
    }
}
