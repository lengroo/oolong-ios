import SwiftUI

/// The threads saved for offline reading, newest saved first. Tapping one
/// opens it in offline mode; long-pressing offers to update or delete it.
struct OfflineThreadsPage: View {
    @State private var records: [OfflineRecord] = []
    @State private var toast: String?

    var body: some View {
        List {
            if records.isEmpty {
                EmptyHint(title: "没有离线帖子", systemImage: "arrow.down.circle", detail: "在帖子详情页的菜单里点「离线保存」")
            }
            ForEach(records) { record in
                NavigationLink {
                    ThreadDetailView(thread: summary(of: record), forumName: record.forumName, offline: true)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(record.title.isEmpty ? "（无标题）" : record.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text("\(record.forumName.bidiIsolated)吧 · \(record.posts)楼 · \(ByteCountFormatter.string(fromByteCount: record.bytes, countStyle: .file))")
                            .font(.caption2)
                            .foregroundStyle(OolongTheme.secondaryText)
                        Text("\(record.updatedAt.relativeDescription) · \(record.state.label)")
                            .font(.caption2)
                            .foregroundStyle(OolongTheme.secondaryText)
                    }
                    .padding(.vertical, 4)
                }
                .contextMenu {
                    Button {
                        Task { await update(record) }
                    } label: {
                        Label("更新离线版本", systemImage: "arrow.clockwise.circle")
                    }
                    Button(role: .destructive) {
                        OfflineSaver.delete(threadId: record.threadId)
                        records = OfflineStore.shared.allRecords()
                        toast = "已删除离线版本"
                    } label: {
                        Label("删除离线版本", systemImage: "trash")
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(OolongTheme.background)
        .navigationTitle("离线帖子")
        .navigationBarTitleDisplayMode(.inline)
        .task { records = OfflineStore.shared.allRecords() }
        .onAppear { records = OfflineStore.shared.allRecords() }
        .overlay(alignment: .center) {
            if let toast {
                Text(toast)
                    .font(.footnote)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.black.opacity(0.7), in: Capsule())
            }
        }
        .modifier(PushDepthReporter())
    }

    /// Re-saves the thread, then reloads the list so the new state shows.
    private func update(_ record: OfflineRecord) async {
        do {
            try await OfflineSaver.save(thread: summary(of: record), onlyAuthor: record.onlyAuthor) { _, _ in }
            records = OfflineStore.shared.allRecords()
            toast = "已更新离线版本"
        } catch {
            records = OfflineStore.shared.allRecords()
            toast = error.localizedDescription
        }
        Task {
            let shown = toast
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if toast == shown { toast = nil }
        }
    }

    /// The detail view needs a ThreadSummary to open from; the saved pages
    /// carry the real thread, so this one only has to name it.
    private func summary(of record: OfflineRecord) -> ThreadSummary {
        ThreadSummary(
            id: record.threadId,
            title: record.title,
            replyNum: 0,
            viewNum: 0,
            agreeNum: 0,
            commentNum: 0,
            createTime: 0,
            isTop: false,
            isGood: false,
            author: nil,
            abstracts: [],
            forumId: record.forumId,
            forumName: record.forumName
        )
    }
}
