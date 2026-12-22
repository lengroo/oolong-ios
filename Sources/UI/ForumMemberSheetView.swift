import SwiftUI

/// How a user stands in one forum, opened from the level beside their
/// name in a thread: their title and level in the forum's colour, the
/// way to the next level, days followed and signed in, and the threads
/// they started in this forum — which their profile lists among those
/// of every other. It opens part-way, so the thread still shows, and
/// goes to full height when dragged up.
///
/// The header opens the user's profile and a thread row opens the
/// thread, both pushed inside the sheet. The presenting view's
/// environment carries through, so the account the destinations need
/// comes from wherever the sheet is presented.
struct ForumMemberSheetView: View {
    let author: TiebaUser
    let forumId: Int64
    let forumName: String

    init(author: TiebaUser, forumId: Int64, forumName: String) {
        self.author = author
        self.forumId = forumId
        self.forumName = forumName
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @State private var member: ForumMember?
    @State private var memberError: String?
    @State private var loadingMember = false

    @State private var threads: [UserPostItem] = []
    @State private var threadsPage = 0
    @State private var threadsHasMore = true
    @State private var loadingThreads = false
    @State private var threadsError: String?
    @State private var threadsHidden = false

    /// The level shown: the member answer's, or the badge's own until
    /// the answer lands (and if it never does).
    private var level: Int {
        if let member, member.level > 0 { return member.level }
        return author.level
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                header
                List {
                    Section {
                        standing
                            .listRowInsets(EdgeInsets(top: 4, leading: 20, bottom: 8, trailing: 20))
                            .listRowSeparator(.hidden)
                    }
                    Section {
                        threadRows
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .background(OolongTheme.background)
            }
            .background(OolongTheme.background)
            .toolbar(.hidden, for: .navigationBar)
        }
        .presentationDetents([.fraction(0.64), .large])
        .presentationDragIndicator(.visible)
        .task {
            async let memberLoad: Void = loadMember()
            async let threadsLoad: Void = loadThreads()
            _ = await (memberLoad, threadsLoad)
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 12) {
            if author.id != 0 {
                NavigationLink {
                    UserProfileView(uid: author.id)
                } label: {
                    headerIdentity
                }
                .buttonStyle(PressButtonStyle(scale: 0.98))
                .accessibilityLabel("\(author.displayName)，查看主页")
            } else {
                headerIdentity
            }
            Spacer(minLength: 8)
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(OolongTheme.secondaryText)
                    .frame(width: 32, height: 32)
                    .background(OolongTheme.inset, in: Circle())
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(PressButtonStyle(scale: 0.92))
            .accessibilityLabel("关闭")
        }
        .padding(.leading, 20)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
    }

    private var headerIdentity: some View {
        HStack(spacing: 12) {
            AvatarView(url: author.portraitURL, name: author.displayName, size: 48, ring: true)
            VStack(alignment: .leading, spacing: 2) {
                Text(author.displayName)
                    .font(.system(size: 18, weight: .bold))
                    .lineLimit(1)
                Text("在\(forumName)吧")
                    .font(.caption)
                    .foregroundStyle(OolongTheme.secondaryText)
                    .lineLimit(1)
            }
        }
        .contentShape(Rectangle())
    }

    // MARK: - Standing

    private var standing: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(member?.levelName ?? "")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(levelColor)
                    .lineLimit(1)
                Spacer(minLength: 12)
                Text("LV")
                    .font(.system(size: 16))
                    .foregroundStyle(levelColor)
                Text("\(level)")
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(levelColor)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(member.map { "\($0.levelName)，等级 \($0.level)" } ?? "等级 \(level)")

            levelProgress
                .padding(.top, 4)
            Text(member.map { "经验 \($0.score) / \($0.levelUpScore)" } ?? "")
                .font(.footnote)
                .foregroundStyle(OolongTheme.secondaryText)
                .padding(.top, 6)

            if let memberError {
                HStack(spacing: 8) {
                    Text(memberError)
                        .font(.footnote)
                        .foregroundStyle(OolongTheme.errorText)
                    Button("重试") { Task { await loadMember() } }
                        .font(.footnote.weight(.semibold))
                }
                .padding(.top, 8)
            }

            figures
                .padding(.top, 16)

            Text("帖子")
                .font(.headline)
                .padding(.top, 20)
        }
    }

    /// How far the score has come to the next level's.
    private var levelProgress: some View {
        let share = member.map { min(1, max(0, Double($0.score) / Double(max(1, $0.levelUpScore)))) } ?? 0
        return GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(levelColor.opacity(0.2))
                Capsule().fill(levelColor)
                    .frame(width: proxy.size.width * share)
            }
        }
        .frame(height: 4)
        .animation(OolongMotion.settle, value: share)
        .accessibilityHidden(true)
    }

    private var figures: some View {
        HStack(alignment: .top, spacing: 0) {
            if let member, member.followedDays == nil {
                figure(value: "未关注", label: "本吧")
            } else {
                figure(value: member?.followedDays.map { "\($0) 天" }, label: "已关注")
            }
            figure(value: member.map { "\($0.signedDays) 天" }, label: "连续签到")
            figure(
                value: member.flatMap { threadsHidden ? nil : $0.threadCount.abbreviated },
                label: "帖子"
            )
        }
    }

    /// One figure over its label; a dash stands for one not known yet.
    private func figure(value: String?, label: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(value ?? (loadingMember ? "…" : "—"))
                .font(.system(size: 18, weight: .bold))
                .lineLimit(1)
            Text(label)
                .font(.footnote)
                .foregroundStyle(OolongTheme.secondaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label) \(value ?? "未知")")
    }

    /// The colour of a level's badge, a little deeper on a light sheet,
    /// where it colours thin text. The base colours are upstream's
    /// getIconColorByLevel, greyed the same way (saturation down 0.2,
    /// brightness down a third of that).
    private var levelColor: Color {
        let base: (r: CGFloat, g: CGFloat, b: CGFloat)
        switch level {
        case 1...3: base = (0x2F, 0xBE, 0xAB)
        case 4...9: base = (0x3A, 0xA7, 0xE9)
        case 10...15: base = (0xFF, 0xA1, 0x26)
        case 16...18: base = (0xFF, 0x9C, 0x19)
        default: base = (0xB7, 0xBC, 0xB6)
        }
        let ui = UIColor(red: base.r / 255, green: base.g / 255, blue: base.b / 255, alpha: 1)
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        ui.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        let deeper: CGFloat = colorScheme == .dark ? 1 : 0.9
        return Color(UIColor(
            hue: hue,
            saturation: max(0, saturation - 0.2),
            brightness: max(0, brightness - 0.2 / 3) * deeper,
            alpha: 1
        ))
    }

    // MARK: - Threads in this forum

    @ViewBuilder
    private var threadRows: some View {
        ForEach(threads) { item in
            NavigationLink {
                ThreadDetailView(thread: summary(for: item), forumName: forumName)
            } label: {
                threadRow(item)
            }
            .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))
            .task {
                if item.id == threads.last?.id { await loadThreads() }
            }
        }
        if loadingThreads {
            LoadMoreFooter(isLoading: true)
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
        } else if let threadsError {
            LoadMoreFooter(errorMessage: threadsError) {
                Task { await loadThreads() }
            }
            .listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
        } else if threads.isEmpty {
            Text(emptyThreadsText)
                .font(.subheadline)
                .foregroundStyle(OolongTheme.secondaryText)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 36)
                .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))
                .listRowSeparator(.hidden)
        } else if !threadsHasMore {
            LoadMoreFooter()
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
        }
    }

    private var emptyThreadsText: String {
        if threadsHidden { return "该用户已隐藏动态" }
        // Counted, yet not listed.
        if (member?.threadCount ?? 0) > 0 { return "暂无内容" }
        return "没有在本吧发过帖子"
    }

    /// A thread without its author or forum, which the sheet names.
    private func threadRow(_ item: UserPostItem) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                if item.title.isEmpty {
                    EmoticonText(contents: item.contents, font: .system(size: 16, weight: .semibold), selectable: false)
                        .lineLimit(2)
                } else {
                    Text(item.title)
                        .font(.system(size: 16, weight: .semibold))
                        .lineLimit(2)
                    if !item.text.isEmpty {
                        EmoticonText(contents: item.contents, font: .subheadline, selectable: false)
                            .foregroundStyle(OolongTheme.secondaryText)
                            .lineLimit(1)
                    }
                }
                Text(threadMeta(item))
                    .font(.footnote)
                    .foregroundStyle(OolongTheme.secondaryText)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if let picture = item.media.first(where: { $0.isImage }) {
                PhotoImage(url: picture.imageURL)
                    .frame(width: 64, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: OolongTheme.smallRadius, style: .continuous))
            }
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    private func threadMeta(_ item: UserPostItem) -> String {
        var parts = [item.createdDate.relativeDescription]
        if item.replyNum > 0 { parts.append("\(item.replyNum.abbreviated) 回复") }
        if item.agreeNum > 0 { parts.append("\(item.agreeNum.abbreviated) 赞") }
        return parts.joined(separator: " · ")
    }

    /// The thread as the detail page takes it, from the member list's
    /// thinner copy: what the list did not send stays at its default.
    private func summary(for item: UserPostItem) -> ThreadSummary {
        ThreadSummary(
            id: item.threadId, title: item.title, replyNum: item.replyNum,
            viewNum: 0, agreeNum: item.agreeNum, commentNum: item.replyNum,
            createTime: item.createTime, isTop: false, isGood: false,
            author: author, abstracts: item.contents,
            forumId: forumId, forumName: forumName, media: item.media,
            hasAgree: item.hasAgree
        )
    }

    // MARK: - Loading

    private func loadMember() async {
        guard !loadingMember else { return }
        loadingMember = true
        memberError = nil
        defer { loadingMember = false }
        do {
            member = try await FormAPI.shared.forumMember(portrait: author.portrait, forumId: forumId)
        } catch {
            memberError = error.localizedDescription
        }
    }

    /// The next page of the threads they started in this forum.
    private func loadThreads() async {
        guard author.id != 0, !loadingThreads, threadsHasMore else {
            if author.id == 0 { threadsHasMore = false }
            return
        }
        loadingThreads = true
        threadsError = nil
        defer { loadingThreads = false }
        do {
            let next = threadsPage + 1
            let result = try await ProtobufAPI.shared.userPosts(
                uid: author.id, page: next, threads: true, forumId: forumId
            )
            threadsHidden = result.hidePost
            let fresh = result.items.filter { item in
                !threads.contains { $0.id == item.id }
            }
            threads.append(contentsOf: fresh)
            threadsPage = next
            threadsHasMore = !result.items.isEmpty
        } catch {
            threadsError = error.localizedDescription
        }
    }
}
