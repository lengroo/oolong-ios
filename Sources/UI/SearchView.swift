import SwiftUI

/// Search: suggestions from c/s/searchSug, then the search pages (mo/q/search/thread, forum,
/// user) as JSON, drawn natively.
/// `onClose` is set when the page is opened from the floating search button instead of a
/// tab: it adds a close button, since there is no tab to go back to.
struct SearchView: View {
    @ObservedObject private var settings = SettingsStore.shared
    @ObservedObject private var readThreads = ReadThreadsStore.shared
    @ObservedObject private var router = Router.shared
    @Environment(\.heroNamespace) private var heroNamespace
    var onClose: (() -> Void)? = nil
    enum Kind: String, CaseIterable {
        case thread = "帖子"
        case forum = "吧"
        case user = "用户"
    }

    @State private var keyword = ""
    @State private var suggestions: [String] = []
    @State private var submitted: String?
    @State private var errorMessage: String?
    @State private var kind: Kind = .thread

    @State private var threads: [SearchedThread] = []
    @State private var forums: [SearchedForum] = []
    @State private var users: [SearchedUser] = []
    @State private var page = 0
    @State private var hasMore = false
    @State private var isLoading = false
    /// Read with the page, not after it opens, so the history is there
    /// with it instead of flashing in.
    @State private var history: [String] = SearchHistory.shared.words
    @State private var undoOffer: UndoOffer?
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @FocusState private var fieldFocused: Bool
    /// The kind the results on screen belong to, to go back to when a
    /// switch to another kind cannot be loaded.
    @State private var shownKind: Kind = .thread
    /// A kind put back after a failed switch, whose reload is not wanted:
    /// its results are already on screen.
    @State private var suppressKindReload = false
    @State private var suggestionTask: Task<Void, Never>?
    @State private var viewerRequest: ViewerRequest?

    var body: some View {
        NavigationStack {
            List {
                if let errorMessage {
                    ErrorBanner(message: errorMessage) { Task { await search(reset: true) } }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .transition(.opacity)
                }

                Section {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(OolongTheme.secondaryText)
                        TextField("搜帖子、吧、用户", text: $keyword)
                            .focused($fieldFocused)
                            .submitLabel(.search)
                            .onSubmit { submit(keyword) }
                        if !keyword.isEmpty {
                            Button {
                                withAnimation(OolongMotion.fadeIn) {
                                    keyword = ""
                                    suggestions = []
                                }
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(OolongTheme.secondaryText)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("清空搜索框")
                            Button("搜索") { submit(keyword) }
                                .font(.footnote.weight(.semibold))
                                .buttonStyle(.borderless)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .listRowBackground(OolongTheme.card)

                if !showingResults && !history.isEmpty {
                    Section {
                        ForEach(history, id: \.self) { word in
                            HStack(spacing: 10) {
                                Image(systemName: "clock")
                                    .font(.caption)
                                    .foregroundStyle(OolongTheme.secondaryText)
                                Button(word) { submit(word) }
                                    .buttonStyle(.plain)
                                Spacer()
                                Button {
                                    let place = SearchHistory.shared.remove(word)
                                    withAnimation(OolongMotion.dismiss) { history = SearchHistory.shared.words }
                                    if let place {
                                        undoOffer = UndoOffer(text: "已删除搜索记录") {
                                            SearchHistory.shared.restore(word, at: place)
                                            withAnimation(OolongMotion.settle) { history = SearchHistory.shared.words }
                                        }
                                    }
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.caption2)
                                        .foregroundStyle(OolongTheme.secondaryText)
                                        // The glyph alone is about 11 pt to hit: pad
                                        // it out to the 44 pt default control size.
                                        .frame(minWidth: 44, minHeight: 44)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("删除搜索记录 \(word)")
                            }
                        }
                    } header: {
                        HStack {
                            Text("最近搜过")
                            Spacer()
                            Button("清空") {
                                let deleted = SearchHistory.shared.clear()
                                withAnimation(OolongMotion.dismiss) { history = [] }
                                undoOffer = UndoOffer(text: "已清空搜索记录") {
                                    SearchHistory.shared.restoreAll(deleted)
                                    withAnimation(OolongMotion.settle) { history = SearchHistory.shared.words }
                                }
                            }
                            .font(.caption)
                            .buttonStyle(.borderless)
                        }
                    }
                }

                if !suggestions.isEmpty && !showingResults {
                    Section("联想") {
                        ForEach(suggestions, id: \.self) { word in
                            Button {
                                submit(word)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "magnifyingglass")
                                        .font(.caption)
                                        .foregroundStyle(OolongTheme.secondaryText)
                                    Text(word)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if showingResults {
                    Section {
                        Picker("范围", selection: $kind) {
                            ForEach(Kind.allCases, id: \.self) { item in
                                Text(item.rawValue).tag(item)
                            }
                        }
                        .pickerStyle(.segmented)
                        .onChange(of: kind) { _ in
                            if suppressKindReload {
                                suppressKindReload = false
                            } else {
                                Task { await search(reset: true) }
                            }
                        }
                        .disabled(isLoading)
                    }
                    .listRowInsets(EdgeInsets(top: 6, leading: OolongTheme.padding, bottom: 6, trailing: OolongTheme.padding))

                    results
                        .opacity(isLoading ? 0.55 : 1)
                }
            }
            .listStyle(.plain)
            .animation(OolongMotion.fadeIn, value: suggestions.isEmpty)
            .animation(OolongMotion.settle, value: submitted)
            .navigationTitle("搜索")
            .undoToast($undoOffer, voiceOverEnabled: voiceOverEnabled)
            .onAppear {
                // Opened with nothing searched for yet, the user is here to type.
                if keyword.isEmpty && submitted == nil { fieldFocused = true }
            }
            .toolbar {
                if let onClose {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("关闭", action: onClose)
                    }
                }
                if submitted != nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("回到历史") {
                            withAnimation(OolongMotion.settle) {
                                submitted = nil
                                keyword = ""
                                threads = []
                                forums = []
                                users = []
                                errorMessage = nil
                            }
                        }
                    }
                }
            }
            .onChange(of: keyword) { value in
                // One request per pause in typing, not one per keystroke; the older
                // request is dropped so its late answer can't overwrite the newer one.
                suggestionTask?.cancel()
                suggestionTask = Task {
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    guard !Task.isCancelled else { return }
                    await loadSuggestions(value)
                }
            }
            .fullScreenCover(item: $viewerRequest) { request in
                PhotoViewer(images: request.images, startIndex: request.startIndex, threadId: request.threadId, forumId: request.forumId, loadReplies: request.loadReplies, loadSubReplies: request.loadSubReplies)
            }
        }
    }

    /// Whether the results are what is shown: a search was submitted and
    /// the words still say it. Typing another keyword over what was found
    /// turns the page back to suggestions and history, going on from
    /// what was typed; the results stay underneath until then.
    private var showingResults: Bool {
        guard let submitted else { return false }
        return keyword.trimmingCharacters(in: .whitespacesAndNewlines) == submitted
    }

    @ViewBuilder
    private var results: some View {
        // The kind on screen, held dimmed while another is on its way.
        switch shownKind {
        case .thread:
            if threads.isEmpty && isLoading {
                ForEach(0..<5, id: \.self) { _ in
                    SearchThreadSkeletonRow()
                }
            } else if threads.isEmpty && errorMessage == nil {
                EmptyHint(title: "没有找到相关帖子", systemImage: "text.bubble", detail: nil)
                    .listRowSeparator(.hidden)
            }
            ForEach(threads) { item in
                NavigationLink {
                    // Found by a reply, the thread opens at that floor.
                    ThreadDetailView(
                        thread: summary(of: item), forumName: item.forumName,
                        targetPostId: item.postId != 0 ? item.postId : nil
                    )
                } label: {
                    searchThreadRow(item)
                }
            }
            moreRow

        case .forum:
            if forums.isEmpty && isLoading {
                ForEach(0..<5, id: \.self) { _ in
                    SearchForumSkeletonRow()
                }
            } else if forums.isEmpty && errorMessage == nil {
                EmptyHint(title: "没有找到这个吧", systemImage: "square.grid.2x2", detail: nil)
                    .listRowSeparator(.hidden)
            }
            ForEach(forums) { forum in
                NavigationLink {
                    ForumThreadListView(forumName: forum.name)
                } label: {
                    HStack(spacing: 12) {
                        AvatarView(url: forum.avatarURL, name: forum.displayName, size: 44, ring: true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(forum.displayName).font(.subheadline.weight(.semibold))
                            if !forum.slogan.isEmpty {
                                Text(forum.slogan)
                                    .font(.caption2)
                                    .foregroundStyle(OolongTheme.secondaryText)
                                    .lineLimit(1)
                            }
                            if !forum.concernNum.isEmpty {
                                Text("\(forum.concernNum) 人关注")
                                    .font(.caption2)
                                    .foregroundStyle(OolongTheme.secondaryText)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

        case .user:
            if users.isEmpty && isLoading {
                ForEach(0..<5, id: \.self) { _ in
                    SearchUserSkeletonRow()
                }
            } else if users.isEmpty && errorMessage == nil {
                EmptyHint(title: "没有找到这个用户", systemImage: "person", detail: nil)
                    .listRowSeparator(.hidden)
            }
            ForEach(users) { user in
                NavigationLink {
                    UserProfileView(uid: user.id)
                } label: {
                    HStack(spacing: 12) {
                        AvatarView(url: user.portraitURL, name: user.displayName, size: 44, ring: true)
                            .modifier(PageHeroAvatar(userId: user.id, namespace: heroNamespace, isSource: true, heroUid: router.heroProfileUid))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(user.displayName).font(.subheadline.weight(.semibold))
                            if !user.intro.isEmpty {
                                Text(user.intro)
                                    .font(.caption2)
                                    .foregroundStyle(OolongTheme.secondaryText)
                                    .lineLimit(2)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private func searchThreadRow(_ item: SearchedThread) -> some View {
        let newReplies = readThreads.mark(threadId: item.threadId, replyCount: item.replyNum)
        return VStack(alignment: .leading, spacing: 5) {
            Text(item.title.isEmpty ? "（无标题）" : item.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(newReplies != nil ? OolongTheme.secondaryText : Color.primary)
                .lineLimit(2)
            if !item.content.isEmpty {
                Text(item.content)
                    .font(.footnote)
                    .foregroundStyle(OolongTheme.secondaryText)
                    .lineLimit(2)
            }
            if !item.pictures.isEmpty {
                PreviewImageGrid(images: item.pictures) { index in
                    viewerRequest = ViewerRequest(
                        images: item.pictures,
                        startIndex: index,
                        threadId: item.threadId,
                        forumId: item.forumId,
                        loadReplies: settings.viewerLoadsReplyImages,
                        loadSubReplies: settings.viewerLoadsSubReplyImages
                    )
                }
            }
            HStack(spacing: 8) {
                if !item.forumName.isEmpty {
                    ForumChip(name: item.forumName)
                }
                Text(item.authorName)
                if item.replyNum > 0 {
                    Text("\(item.replyNum) 回复")
                }
                Spacer()
                (Text(item.timeText)
                    + (newReplies.flatMap { $0 > 0 ? Text(" · 新增 \($0.abbreviated) 条").foregroundColor(OolongTheme.accentText).fontWeight(.medium) : nil } ?? Text("")))
            }
            .font(.caption2)
            .foregroundStyle(OolongTheme.secondaryText)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var moreRow: some View {
        if hasMore {
            if isLoading {
                LoadingRow()
            } else {
                LoadMoreButton { Task { await search(reset: false) } }
            }
        }
    }

    /// Turns a search hit into the summary the thread page takes.
    private func summary(of item: SearchedThread) -> ThreadSummary {
        ThreadSummary(
            id: item.threadId,
            title: item.title,
            replyNum: item.replyNum,
            viewNum: 0,
            agreeNum: 0,
            commentNum: 0,
            createTime: item.time,
            isTop: false,
            isGood: false,
            author: TiebaUser(
                id: item.authorId,
                name: item.authorName,
                nameShow: item.authorName,
                portrait: item.authorPortrait,
                level: 0
            ),
            abstracts: [],
            forumId: item.forumId,
            forumName: item.forumName
        )
    }

    private func loadSuggestions(_ value: String) async {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 1 else { suggestions = []; return }
        do {
            let words = try await ProtobufAPI.shared.searchSuggestions(keyword: trimmed)
            // The user may have typed more while this was in flight; only the
            // answer for what is on screen now gets shown.
            guard keyword.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed else { return }
            suggestions = Array(words.prefix(8))
            errorMessage = nil
        } catch {
            guard keyword.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed else { return }
            errorMessage = error.localizedDescription
        }
    }

    private func submit(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        // What was typed is asked for now; suggestions for it, also those
        // on their way, are late. Searched for once more, it is found anew.
        suggestionTask?.cancel()
        fieldFocused = false
        withAnimation(OolongMotion.settle) {
            keyword = trimmed
            submitted = trimmed
            suggestions = []
        }
        SearchHistory.shared.add(trimmed)
        history = SearchHistory.shared.words
        Task { await search(reset: true) }
    }

    private func search(reset: Bool) async {
        guard let word = submitted, !word.isEmpty else { return }
        guard !isLoading else { return }
        if reset {
            page = 0
            hasMore = false
        }
        // What was found stays, dimmed, until the new search or kind
        // comes and takes its place; if it cannot be loaded, the kind
        // goes back to the one shown, so the label never tells what the
        // list is not.
        let askedKind = kind
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            switch askedKind {
            case .thread:
                let next = page + 1
                let result = try await SearchAPI.shared.threads(keyword: word, page: next)
                if reset {
                    withAnimation(OolongMotion.settle) { threads = result.threads }
                    hasMore = result.hasMore && !result.threads.isEmpty
                } else {
                    let fresh = result.threads.filter { item in !threads.contains { $0.id == item.id } }
                    withAnimation(OolongMotion.settle) { threads.append(contentsOf: fresh) }
                    hasMore = result.hasMore && !fresh.isEmpty
                }
                page = next
            case .forum:
                let found = try await SearchAPI.shared.forums(keyword: word)
                withAnimation(OolongMotion.settle) { forums = found }
            case .user:
                let found = try await SearchAPI.shared.users(keyword: word)
                withAnimation(OolongMotion.settle) { users = found }
            }
            shownKind = askedKind
        } catch {
            errorMessage = error.localizedDescription
            if reset, askedKind != shownKind {
                suppressKindReload = true
                kind = shownKind
            }
        }
    }
}
