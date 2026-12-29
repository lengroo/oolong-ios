import SwiftUI

/// The threads saved for offline reading, newest saved first. Tapping one
/// opens it in offline mode; long-pressing offers to update or delete it.
struct OfflineThreadsPage: View {
    @State private var records: [OfflineRecord] = []
    @State private var toast: String?
    @State private var confirmDelete: OfflineRecord?

    var body: some View {
        List {
            if records.isEmpty {
                EmptyHint(title: "没有离线帖子", systemImage: "arrow.down.circle", detail: "在帖子详情页的菜单里点「离线保存」")
            }
            ForEach(records) { record in
                // Tapping what didn't get anywhere tries it again; a
                // readable copy opens, as before.
                if record.state == .failed {
                    Button {
                        Task { await update(record) }
                    } label: {
                        row(record)
                    }
                    .buttonStyle(.plain)
                    .contextMenu { menu(record) }
                } else {
                NavigationLink {
                    ThreadDetailView(thread: summary(of: record), forumName: record.forumName, offline: true)
                } label: {
                    row(record)
                }
                .contextMenu { menu(record) }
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
        .animation(OolongMotion.settle, value: records.isEmpty)
        .confirmationDialog(
            "删除离线版本？",
            isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                if let record = confirmDelete {
                    OfflineSaver.delete(threadId: record.threadId)
                    withAnimation(OolongMotion.dismiss) { records = OfflineStore.shared.allRecords() }
                    showToast("已删除离线版本")
                }
                confirmDelete = nil
            }
            Button("取消", role: .cancel) { confirmDelete = nil }
        } message: {
            Text(confirmDelete?.state == .gone
                ? "原帖已经不在了，这可能是仅剩的一份。"
                : "删掉之后要重新保存才能离线看。")
        }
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

    private func row(_ record: OfflineRecord) -> some View {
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

    /// Long-press actions. Nothing is lost by stopping a save — what
    /// there is to save is still on the server — so while saving, the
    /// menu only cancels. Deleting a finished copy asks first: it may
    /// be the only copy left.
    @ViewBuilder
    private func menu(_ record: OfflineRecord) -> some View {
        if record.state == .saving {
            Button(role: .destructive) {
                OfflineSaver.delete(threadId: record.threadId)
                records = OfflineStore.shared.allRecords()
                showToast("已取消保存")
            } label: {
                Label("取消保存", systemImage: "xmark.circle")
            }
        } else {
            Button {
                Task { await update(record) }
            } label: {
                Label("更新离线版本", systemImage: "arrow.clockwise.circle")
            }
            Button(role: .destructive) {
                confirmDelete = record
            } label: {
                Label("删除离线版本", systemImage: "trash")
            }
        }
    }

    private func showToast(_ text: String) {
        toast = text
        Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if toast == text { toast = nil }
        }
    }

    /// Re-saves the thread, then reloads the list so the new state shows.
    private func update(_ record: OfflineRecord) async {
        do {
            try await OfflineSaver.save(thread: summary(of: record), onlyAuthor: record.onlyAuthor) { _, _ in }
            records = OfflineStore.shared.allRecords()
            showToast("已更新离线版本")
        } catch {
            records = OfflineStore.shared.allRecords()
            showToast(error.localizedDescription)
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
