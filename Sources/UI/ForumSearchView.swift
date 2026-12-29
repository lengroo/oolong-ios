import SwiftUI

/// Searching inside one forum: mo/q/search/thread with the forum name and ct=2, the page the
/// Android app opens from a forum's search entry.
struct ForumSearchView: View {
    let forumName: String
    let forumId: Int64

    @State private var keyword = ""
    @State private var threads: [SearchedThread] = []
    @State private var page = 0
    @State private var hasMore = false
    @State private var isLoading = false
    @State private var searched = false
    @State private var errorMessage: String?
    @State private var onlyThreads = true
    /// 1 newest first, 2 most relevant, as the search endpoint takes it.
    @State private var sort = 1
    /// The order and scope the results on screen belong to, to go back
    /// to when a switch cannot be loaded.
    @State private var shownSort = 1
    @State private var shownOnlyThreads = true
    @State private var suppressReloads = 0

    var body: some View {
        List {
            if let errorMessage {
                ErrorBanner(message: errorMessage) { Task { await search(reset: true) } }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .transition(.opacity)
            }

            if searched {
                Section {
                    Picker("范围", selection: $onlyThreads) {
                        Text("只看主题").tag(true)
                        Text("含回复").tag(false)
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: onlyThreads) { _ in reloadUnlessSuppressed() }
                    Picker("排序", selection: $sort) {
                        Text("最新").tag(1)
                        Text("相关").tag(2)
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: sort) { _ in reloadUnlessSuppressed() }
                }
                .disabled(isLoading)
                .listRowInsets(EdgeInsets(top: 6, leading: OolongTheme.padding, bottom: 6, trailing: OolongTheme.padding))
            }

            if threads.isEmpty && isLoading {
                LoadingRow()
            } else if threads.isEmpty && searched && errorMessage == nil {
                EmptyHint(
                    title: "这个吧里没搜到",
                    systemImage: "magnifyingglass",
                    detail: "换个词试试"
                )
                .listRowSeparator(.hidden)
                .transition(.opacity)
            }

            ForEach(threads) { item in
                NavigationLink {
                    // Found by a reply, the thread opens at that floor.
                    ThreadDetailView(
                        thread: summary(of: item), forumName: forumName,
                        targetPostId: item.postId != 0 ? item.postId : nil
                    )
                } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(item.title.isEmpty ? "（无标题）" : item.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(2)
                        if !item.content.isEmpty {
                            Text(item.content)
                                .font(.footnote)
                                .foregroundStyle(OolongTheme.secondaryText)
                                .lineLimit(2)
                        }
                        HStack(spacing: 8) {
                            Text(item.authorName)
                            if item.replyNum > 0 { Text("\(item.replyNum) 回复") }
                            Spacer()
                            Text(item.timeText)
                        }
                        .font(.caption2)
                        .foregroundStyle(OolongTheme.secondaryText)
                    }
                    .padding(.vertical, 4)
                }
            }

            if hasMore {
                if isLoading {
                    LoadingRow()
                } else {
                    LoadMoreButton { Task { await search(reset: false) } }
                }
            }
        }
        .listStyle(.plain)
        .opacity(isLoading && searched && !threads.isEmpty ? 0.55 : 1)
        .animation(OolongMotion.settle, value: isLoading)
        .animation(OolongMotion.fadeIn, value: threads.isEmpty)
        .navigationTitle("在「\(forumName)」里搜")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $keyword, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜这个吧里的帖子")
        .onSubmit(of: .search) {
            Task { await search(reset: true) }
        }
        .onChange(of: keyword) { value in
            // Cleared, the page goes back to before the search.
            if value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                withAnimation(OolongMotion.fadeOut) {
                    threads = []
                    searched = false
                    errorMessage = nil
                }
            }
        }
    }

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
            forumId: forumId != 0 ? forumId : item.forumId,
            forumName: forumName
        )
    }

    private func reloadUnlessSuppressed() {
        if suppressReloads > 0 {
            suppressReloads -= 1
        } else {
            Task { await search(reset: true) }
        }
    }

    private func search(reset: Bool) async {
        let word = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty else { return }
        guard !isLoading else { return }
        if reset {
            page = 0
            hasMore = false
        }
        // What was found stays, dimmed, until the new order or scope
        // comes; if it cannot be loaded, the choice goes back to the one
        // shown, so the label never tells what the list is not.
        let askedSort = sort
        let askedOnlyThreads = onlyThreads
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let next = page + 1
            let result = try await SearchAPI.shared.threadsInForum(
                keyword: word,
                forumName: forumName,
                forumId: forumId,
                page: next,
                sort: askedSort,
                onlyThreads: askedOnlyThreads
            )
            if reset {
                withAnimation(OolongMotion.settle) { threads = result.threads }
                hasMore = result.hasMore && !result.threads.isEmpty
            } else {
                let fresh = result.threads.filter { item in !threads.contains { $0.id == item.id } }
                withAnimation(OolongMotion.settle) { threads.append(contentsOf: fresh) }
                hasMore = result.hasMore && !fresh.isEmpty
            }
            page = next
            searched = true
            shownSort = askedSort
            shownOnlyThreads = askedOnlyThreads
        } catch {
            errorMessage = error.localizedDescription
            searched = true
            if reset, askedSort != shownSort || askedOnlyThreads != shownOnlyThreads {
                // Each choice put back fires its own change; none of them
                // reloads, as those results are already on screen.
                suppressReloads = (askedSort != shownSort ? 1 : 0) + (askedOnlyThreads != shownOnlyThreads ? 1 : 0)
                sort = shownSort
                onlyThreads = shownOnlyThreads
            }
        }
    }
}
