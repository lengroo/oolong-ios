import Foundation

extension PbDecode {
    // MARK: - 吧详情 c/f/forum/getforumdetail

    /// GetForumDetailResponse: error 1, data 2; data.forum_info 1 is a tieba.RecommendForumInfo,
    /// whose field numbers differ from frsPage.ForumInfo: avatar 1, forum_id 2, forum_name 3,
    /// is_like 4, member_count 5, thread_count 6, slogan 7.
    static func forumDetailResponse(_ bytes: [UInt8]) -> ForumDetail? {
        var reader = ProtoReader(bytes)
        var result: ForumDetail?
        while let tag = reader.nextTag() {
            if tag.field == 2, tag.wire == .lengthDelimited {
                var inner = ProtoReader(reader.readBytes())
                while let nested = inner.nextTag() {
                    if nested.field == 1, nested.wire == .lengthDelimited {
                        result = recommendForumInfo(inner.readBytes())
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

    /// tieba.RecommendForumInfo.
    static func recommendForumInfo(_ bytes: [UInt8]) -> ForumDetail {
        var reader = ProtoReader(bytes)
        var avatar = ""
        var id: Int64 = 0
        var name = ""
        var isLike = false
        var memberCount = 0
        var threadCount = 0
        var slogan = ""
        while let tag = reader.nextTag() {
            switch (tag.field, tag.wire) {
            case (1, .lengthDelimited): avatar = reader.readString()
            case (2, .varint): id = Int64(reader.readUInt64())
            case (3, .lengthDelimited): name = reader.readString()
            case (4, .varint): isLike = reader.readUInt32() != 0
            case (5, .varint): memberCount = Int(reader.readUInt32())
            case (6, .varint): threadCount = Int(reader.readUInt32())
            case (7, .lengthDelimited): slogan = reader.readString()
            default: reader.skip(tag.wire)
            }
        }
        return ForumDetail(
            id: id, name: name, userLevel: 0, levelName: "",
            memberNum: memberCount, postNum: threadCount, threadNum: threadCount,
            avatar: avatar, slogan: slogan, isLike: isLike
        )
    }

    /// ForumRuleDetailResponseData: title 3, preface 4, rules 5 (old shape,
    /// title 1 + repeated PbContent 2), publish_time 10, sections 14 (new
    /// shape: title 1 + paragraphs 2, each paragraph repeated PbContent 1).
    /// Sections replace rules entirely when present — the site's own rules
    /// come first — and rules are only the fallback for older responses.
    static func forumRuleText(_ bytes: [UInt8]) -> String {
        var reader = ProtoReader(bytes)
        var title = ""
        var preface = ""
        var publishTime = ""
        var sections: [(title: String, paragraphs: [String])] = []
        var rules: [(title: String, body: String)] = []
        while let tag = reader.nextTag() {
            guard tag.field == 2, tag.wire == .lengthDelimited else {
                reader.skip(tag.wire)
                continue
            }
            var inner = ProtoReader(reader.readBytes())
            while let nested = inner.nextTag() {
                switch (nested.field, nested.wire) {
                case (3, .lengthDelimited): title = inner.readString()
                case (4, .lengthDelimited): preface = inner.readString()
                case (10, .lengthDelimited): publishTime = inner.readString()
                case (5, .lengthDelimited):
                    var rule = ProtoReader(inner.readBytes())
                    var ruleTitle = ""
                    var pieces: [String] = []
                    while let leaf = rule.nextTag() {
                        switch (leaf.field, leaf.wire) {
                        case (1, .lengthDelimited): ruleTitle = rule.readString()
                        case (2, .lengthDelimited): pieces.append(richContent(rule.readBytes()).text)
                        default: rule.skip(leaf.wire)
                        }
                    }
                    rules.append((ruleTitle, pieces.joined()))
                case (14, .lengthDelimited):
                    var section = ProtoReader(inner.readBytes())
                    var sectionTitle = ""
                    var paragraphs: [String] = []
                    while let leaf = section.nextTag() {
                        switch (leaf.field, leaf.wire) {
                        case (1, .lengthDelimited): sectionTitle = section.readString()
                        case (2, .lengthDelimited):
                            var paragraph = ProtoReader(section.readBytes())
                            var pieces: [String] = []
                            while let piece = paragraph.nextTag() {
                                if piece.field == 1, piece.wire == .lengthDelimited {
                                    pieces.append(richContent(paragraph.readBytes()).text)
                                } else {
                                    paragraph.skip(piece.wire)
                                }
                            }
                            paragraphs.append(pieces.joined())
                        default: section.skip(leaf.wire)
                        }
                    }
                    sections.append((sectionTitle, paragraphs))
                default: inner.skip(nested.wire)
                }
            }
        }
        var blocks: [String] = []
        if !title.isEmpty { blocks.append(title) }
        if !publishTime.isEmpty { blocks.append(publishTime) }
        if !preface.isEmpty { blocks.append(preface) }
        if !sections.isEmpty {
            for section in sections {
                if !section.title.isEmpty { blocks.append(section.title) }
                blocks.append(contentsOf: section.paragraphs.filter { !$0.isEmpty })
            }
        } else {
            for rule in rules {
                if !rule.title.isEmpty { blocks.append(rule.title) }
                if !rule.body.isEmpty { blocks.append(rule.body) }
            }
        }
        return blocks.joined(separator: "\n\n")
    }

    // MARK: - 用户主页 c/u/user/profile

    /// ProfileResponseData: user 1, tainfo 3, post_list 4.
    static func userProfile(_ bytes: [UInt8]) -> UserProfile {
        var reader = ProtoReader(bytes)
        var user: TiebaUser?
        var isFriend = false
        var posts: [UserPostItem] = []
        while let tag = reader.nextTag() {
            if tag.field == 2, tag.wire == .lengthDelimited {
                var inner = ProtoReader(reader.readBytes())
                while let nested = inner.nextTag() {
                    switch (nested.field, nested.wire) {
                    case (1, .lengthDelimited): user = self.user(inner.readBytes())
                    case (3, .lengthDelimited):
                        var ta = ProtoReader(inner.readBytes())
                        while let leaf = ta.nextTag() {
                            if leaf.field == 7, leaf.wire == .varint { isFriend = ta.readInt32() != 0 } else { ta.skip(leaf.wire) }
                        }
                    case (4, .lengthDelimited): posts.append(userPostItem(inner.readBytes()))
                    default: inner.skip(nested.wire)
                    }
                }
            } else {
                reader.skip(tag.wire)
            }
        }
        return UserProfile(user: user, isFriend: isFriend, posts: posts)
    }

    /// tieba.PostInfoList — one thread or reply on a user page.
    static func userPostItem(_ bytes: [UInt8]) -> UserPostItem {
        var reader = ProtoReader(bytes)
        var forumId: Int64 = 0
        var threadId: Int64 = 0
        var postId: Int64 = 0
        var isThread = false
        var createTime = 0
        var forumName = ""
        var title = ""
        var contents: [RichContent] = []
        var contentTimes: [Int] = []
        var replyNum = 0
        var agreeNum = 0
        var media: [RichContent] = []
        var hasAgree = false
        while let tag = reader.nextTag() {
            switch (tag.field, tag.wire) {
            case (1, .varint): forumId = Int64(reader.readUInt64())
            case (2, .varint): threadId = Int64(reader.readUInt64())
            case (3, .varint): postId = Int64(reader.readUInt64())
            case (4, .varint): isThread = reader.readUInt32() != 0
            case (5, .varint): createTime = Int(reader.readUInt32())
            case (6, .lengthDelimited): forumName = reader.readString()
            case (7, .lengthDelimited): title = reader.readString()
            case (8, .lengthDelimited):
                let decoded = userPostContent(reader.readBytes())
                contents.append(decoded.content)
                contentTimes.append(decoded.createTime)
            case (17, .varint): replyNum = Int(reader.readUInt32())
            case (37, .varint): agreeNum = Int(reader.readInt32())
            // PostInfoList.media 16: the thread's pictures, decoded the same way
            // the thread list decodes ThreadInfo.media 22. Agree 40 carries the
            // like state (agreeNum 1, hasAgree 2); the count itself comes from
            // field 37 above.
            case (16, .lengthDelimited): media.append(PbDecode.media(reader.readBytes()))
            case (40, .lengthDelimited):
                var agree = ProtoReader(reader.readBytes())
                while let atag = agree.nextTag() {
                    if atag.field == 2, atag.wire == .varint { hasAgree = agree.readUInt32() != 0 }
                    else { agree.skip(atag.wire) }
                }
            default: reader.skip(tag.wire)
            }
        }
        // A reply item's date is its reply's time, not the thread's: upstream
        // shows each reply's create_time, and the list's field 5 is the thread's.
        let replyTime = contentTimes.max() ?? 0
        return UserPostItem(
            forumId: forumId, threadId: threadId, postId: postId, isThread: isThread,
            createTime: !isThread && replyTime > 0 ? replyTime : createTime, forumName: forumName, title: title,
            contents: contents, replyNum: replyNum, agreeNum: agreeNum,
            media: media, hasAgree: hasAgree
        )
    }

    /// tieba.PostInfoContent — one of a user's replies in a thread. The reply's
    /// own text lives one level down, in post_content (field 1, repeated
    /// Abstract); the old decoder read this message as if it were PbContent, so
    /// field 1 (a nested message, not a varint type) and field 2 (create_time,
    /// not text) both missed, every reply decoded to empty text, and the profile
    /// reply tab showed the thread title with no reply under it. Upstream reads
    /// the same field through List<Abstract>.abstractText: text runs (types 0
    /// and 4), spaces collapsed. The reply's own create_time (field 2) comes
    /// back too: a reply item's date is its reply's time, not the thread's.
    static func userPostContent(_ bytes: [UInt8]) -> (content: RichContent, createTime: Int) {
        var reader = ProtoReader(bytes)
        var text = ""
        var createTime = 0
        while let tag = reader.nextTag() {
            switch (tag.field, tag.wire) {
            case (1, .lengthDelimited):
                let run = abstract(reader.readBytes())
                if run.type == 0 || run.type == 4 {
                    text += run.text.replacingOccurrences(of: " {2,}", with: " ", options: .regularExpression)
                }
            case (2, .varint): createTime = Int(reader.readUInt32())
            default: reader.skip(tag.wire)
            }
        }
        return (
            RichContent(type: 0, text: text, link: "", src: "", bigSrc: "", width: 0, height: 0, cdnSrc: "", bigCdnSrc: ""),
            createTime
        )
    }

    /// UserPostResponseData: post_list 1, hide_post 2.
    static func userPostPage(_ bytes: [UInt8]) -> UserPostPage {
        var reader = ProtoReader(bytes)
        var items: [UserPostItem] = []
        var hidePost = false
        while let tag = reader.nextTag() {
            if tag.field == 2, tag.wire == .lengthDelimited {
                var inner = ProtoReader(reader.readBytes())
                while let nested = inner.nextTag() {
                    switch (nested.field, nested.wire) {
                    case (1, .lengthDelimited): items.append(userPostItem(inner.readBytes()))
                    case (2, .varint): hidePost = inner.readUInt32() != 0
                    default: inner.skip(nested.wire)
                    }
                }
            } else {
                reader.skip(tag.wire)
            }
        }
        return UserPostPage(items: items, hidePost: hidePost)
    }

    // MARK: - 关注吧 c/f/forum/like

    /// LikedForumsResponse: data 2 (forum_list 1).
    static func likedForums(_ bytes: [UInt8]) -> [ForumSummary] {
        var reader = ProtoReader(bytes)
        var forums: [ForumSummary] = []
        while let tag = reader.nextTag() {
            if tag.field == 2, tag.wire == .lengthDelimited {
                var inner = ProtoReader(reader.readBytes())
                while let nested = inner.nextTag() {
                    if nested.field == 1, nested.wire == .lengthDelimited {
                        forums.append(simpleForum(inner.readBytes()))
                    } else {
                        inner.skip(nested.wire)
                    }
                }
            } else {
                reader.skip(tag.wire)
            }
        }
        return forums
    }

    // MARK: - 赞我 c/u/feed/agreeme

    /// AgreeMeResponseData: has_more 1, agree_list 2 (thread_info 1, time 4, type 6, agreeer 8).
    static func agreeMe(_ bytes: [UInt8]) -> AgreeMePage {
        var reader = ProtoReader(bytes)
        var hasMore = false
        var items: [AgreeMeItem] = []
        while let tag = reader.nextTag() {
            if tag.field == 2, tag.wire == .lengthDelimited {
                var inner = ProtoReader(reader.readBytes())
                while let nested = inner.nextTag() {
                    if nested.field == 2, nested.wire == .lengthDelimited {
                        var item = ProtoReader(inner.readBytes())
                        var thread: ThreadSummary?
                        var time = 0
                        var type = 0
                        var agreeer: TiebaUser?
                        while let leaf = item.nextTag() {
                            switch (leaf.field, leaf.wire) {
                            case (1, .lengthDelimited): thread = self.thread(item.readBytes())
                            case (4, .varint): time = Int(item.readUInt32())
                            case (6, .varint): type = Int(item.readInt32())
                            case (8, .lengthDelimited): agreeer = user(item.readBytes())
                            default: item.skip(leaf.wire)
                            }
                        }
                        items.append(AgreeMeItem(thread: thread, time: time, type: type, agreeer: agreeer))
                    } else if nested.field == 1, nested.wire == .varint {
                        hasMore = inner.readInt32() != 0
                    } else {
                        inner.skip(nested.wire)
                    }
                }
            } else {
                reader.skip(tag.wire)
            }
        }
        return AgreeMePage(items: items, hasMore: hasMore)
    }

    // MARK: - 搜索联想 c/s/searchSug

    /// SearchSugResponseData: list 2.
    static func searchSuggestions(_ bytes: [UInt8]) -> [String] {
        var reader = ProtoReader(bytes)
        var list: [String] = []
        while let tag = reader.nextTag() {
            if tag.field == 2, tag.wire == .lengthDelimited {
                var inner = ProtoReader(reader.readBytes())
                while let nested = inner.nextTag() {
                    if nested.field == 2, nested.wire == .lengthDelimited {
                        list.append(inner.readString())
                    } else {
                        inner.skip(nested.wire)
                    }
                }
            } else {
                reader.skip(tag.wire)
            }
        }
        return list
    }

    // MARK: - 关注的人发帖 c/f/concern/userlike

    /// UserLikeResponseData: threadInfo 1 (threadList 1), pageTag 2, hasMore 4.
    static func userLike(_ bytes: [UInt8]) -> (threads: [ThreadSummary], pageTag: String, hasMore: Bool) {
        var reader = ProtoReader(bytes)
        var threads: [ThreadSummary] = []
        var pageTag = ""
        var hasMore = false
        while let tag = reader.nextTag() {
            if tag.field == 2, tag.wire == .lengthDelimited {
                var inner = ProtoReader(reader.readBytes())
                while let nested = inner.nextTag() {
                    switch (nested.field, nested.wire) {
                    case (1, .lengthDelimited):
                        var concern = ProtoReader(inner.readBytes())
                        while let leaf = concern.nextTag() {
                            if leaf.field == 1, leaf.wire == .lengthDelimited {
                                threads.append(thread(concern.readBytes()))
                            } else {
                                concern.skip(leaf.wire)
                            }
                        }
                    case (2, .lengthDelimited): pageTag = inner.readString()
                    case (4, .varint): hasMore = inner.readInt32() != 0
                    default: inner.skip(nested.wire)
                    }
                }
            } else {
                reader.skip(tag.wire)
            }
        }
        return (threads, pageTag, hasMore)
    }

    // MARK: - 热帖 c/f/forum/hotThreadList

    /// HotThreadListResponseData: topicList 1, threadInfo 2.
    static func hotThreads(_ bytes: [UInt8]) -> (threads: [ThreadSummary], topics: [HotTopic]) {
        var reader = ProtoReader(bytes)
        var threads: [ThreadSummary] = []
        var topics: [HotTopic] = []
        while let tag = reader.nextTag() {
            if tag.field == 2, tag.wire == .lengthDelimited {
                var inner = ProtoReader(reader.readBytes())
                while let nested = inner.nextTag() {
                    switch (nested.field, nested.wire) {
                    case (1, .lengthDelimited): topics.append(hotTopic(inner.readBytes()))
                    case (2, .lengthDelimited): threads.append(thread(inner.readBytes()))
                    default: inner.skip(nested.wire)
                    }
                }
            } else {
                reader.skip(tag.wire)
            }
        }
        return (threads, topics)
    }

    /// tieba.RecommendTopicList.
    static func hotTopic(_ bytes: [UInt8]) -> HotTopic {
        var reader = ProtoReader(bytes)
        var id: Int64 = 0
        var name = ""
        var discuss = 0
        var description = ""
        var picture = ""
        while let tag = reader.nextTag() {
            switch (tag.field, tag.wire) {
            case (1, .varint): id = Int64(reader.readUInt64())
            case (2, .lengthDelimited): name = reader.readString()
            // RecommendTopicList: 3 is `type`, 4 is discussNum, 5 is `tag`,
            // 6 is topicDesc, 7 is topicPic. The old code read the count from
            // field 3 (the type, usually 0), so every hot topic showed 0 讨论.
            case (4, .varint): discuss = Int(reader.readUInt64())
            case (6, .lengthDelimited): description = reader.readString()
            case (7, .lengthDelimited): picture = reader.readString()
            default: reader.skip(tag.wire)
            }
        }
        return HotTopic(id: id, name: name, discussCount: discuss, description: description, picture: picture)
    }

    // MARK: - 话题榜 c/f/recommend/topicList

    /// TopicListResponseData: topic_bang 1 (topic_list 2), topic_manual 2, topic_list 8.
    static func topicList(_ bytes: [UInt8]) -> [HotTopic] {
        var reader = ProtoReader(bytes)
        var topics: [HotTopic] = []
        while let tag = reader.nextTag() {
            if tag.field == 2, tag.wire == .lengthDelimited {
                var inner = ProtoReader(reader.readBytes())
                while let nested = inner.nextTag() {
                    if (nested.field == 1 || nested.field == 2), nested.wire == .lengthDelimited {
                        var module = ProtoReader(inner.readBytes())
                        while let leaf = module.nextTag() {
                            if leaf.field == 2, leaf.wire == .lengthDelimited {
                                topics.append(hotTopic(module.readBytes()))
                            } else {
                                module.skip(leaf.wire)
                            }
                        }
                    } else if nested.field == 8, nested.wire == .lengthDelimited {
                        var newTopic = ProtoReader(inner.readBytes())
                        var id: Int64 = 0
                        var name = ""
                        var discuss = 0
                        var description = ""
                        var picture = ""
                        while let leaf = newTopic.nextTag() {
                            switch (leaf.field, leaf.wire) {
                            case (1, .varint): id = newTopic.readInt64()
                            case (2, .lengthDelimited): name = newTopic.readString()
                            case (3, .lengthDelimited): description = newTopic.readString()
                            case (4, .varint): discuss = Int(newTopic.readInt64())
                            case (5, .lengthDelimited): picture = newTopic.readString()
                            default: newTopic.skip(leaf.wire)
                            }
                        }
                        topics.append(HotTopic(id: id, name: name, discussCount: discuss, description: description, picture: picture))
                    } else {
                        inner.skip(nested.wire)
                    }
                }
            } else {
                reader.skip(tag.wire)
            }
        }
        return topics
    }
    // MARK: - 推荐流 c/f/excellent/personalized
    /// PersonalizedResponseData: thread_list 2, thread_personalized 7.
    /// It carries NO page field, so the returned page is always PageInfo.first:
    /// callers must not read hasMore from it (the recommend feed ends only when
    /// a page adds no new threads, the way upstream's pager works).
    static func recommendPage(_ bytes: [UInt8]) -> (threads: [ThreadSummary], page: PageInfo) {
        var reader = ProtoReader(bytes)
        var threads: [ThreadSummary] = []
        let page = PageInfo.first
        var options: [Int64: [DislikeOption]] = [:]
        while let tag = reader.nextTag() {
            if tag.field == 2, tag.wire == .lengthDelimited {
                var inner = ProtoReader(reader.readBytes())
                while let nested = inner.nextTag() {
                    switch (nested.field, nested.wire) {
                    case (2, .lengthDelimited): threads.append(thread(inner.readBytes()))
                    case (7, .lengthDelimited):
                        // ThreadPersonalized: tid 1, dislikeResource 5.
                        var personalized = ProtoReader(inner.readBytes())
                        var tid: Int64 = 0
                        var reasons: [DislikeOption] = []
                        while let field = personalized.nextTag() {
                            switch (field.field, field.wire) {
                            case (1, .varint): tid = personalized.readInt64()
                            case (5, .lengthDelimited):
                                var reason = ProtoReader(personalized.readBytes())
                                var text = ""
                                var reasonId = 0
                                var extra = ""
                                var schema = ""
                                while let reasonField = reason.nextTag() {
                                    switch (reasonField.field, reasonField.wire) {
                                    case (1, .lengthDelimited): text = reason.readString()
                                    case (2, .varint): reasonId = Int(reason.readUInt32())
                                    case (3, .lengthDelimited): extra = reason.readString()
                                    case (4, .lengthDelimited): schema = reason.readString()
                                    default: reason.skip(reasonField.wire)
                                    }
                                }
                                if reasonId != 0 {
                                    reasons.append(DislikeOption(id: reasonId, reason: text, extra: extra, schema: schema))
                                }
                            default: personalized.skip(field.wire)
                            }
                        }
                        if tid != 0, !reasons.isEmpty {
                            options[tid] = reasons
                        }
                    default: inner.skip(nested.wire)
                    }
                }
            } else {
                reader.skip(tag.wire)
            }
        }
        for index in threads.indices where options[threads[index].id] != nil {
            threads[index].dislikeOptions = options[threads[index].id] ?? []
        }
        return (threads, page)
    }
}
