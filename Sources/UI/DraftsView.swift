import SwiftUI

/// The account's drafts under 「我」: reply drafts open their thread (the
/// composer restores the text there), new-thread drafts reopen the
/// composer filled in. Long-press deletes, after a confirmation.
struct DraftsView: View {
    @EnvironmentObject private var account: AccountModel
    @ObservedObject private var store = DraftStore.shared
    @State private var editingThread: Draft?
    @State private var deleting: Draft?

    private var drafts: [Draft] { store.draftsForCurrentAccount() }

    var body: some View {
        List {
            if drafts.isEmpty {
                Text("暂无草稿")
                    .foregroundStyle(OolongTheme.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .listRowSeparator(.hidden)
            }
            ForEach(drafts) { draft in
                Group {
                    if draft.kind == .newThread {
                        Button {
                            editingThread = draft
                        } label: {
                            row(draft)
                        }
                        .buttonStyle(.plain)
                    } else {
                        NavigationLink {
                            ThreadDetailView(
                                thread: placeholderThread(draft),
                                forumName: draft.forumName
                            )
                            .environmentObject(account)
                        } label: {
                            row(draft)
                        }
                    }
                }
                .contextMenu {
                    Button("删除", role: .destructive) { deleting = draft }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle("草稿箱")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editingThread) { draft in
            NewThreadComposer(
                forumId: draft.forumId,
                forumName: draft.forumName,
                onPosted: { _ in },
                draft: draft
            )
            .environmentObject(account)
        }
        .confirmationDialog("删除这条草稿？", isPresented: Binding(
            get: { deleting != nil },
            set: { if !$0 { deleting = nil } }
        )) {
            Button("删除", role: .destructive) {
                if let deleting { store.delete(key: deleting.key) }
                deleting = nil
            }
            Button("取消", role: .cancel) { deleting = nil }
        }
    }

    private func placeholderThread(_ draft: Draft) -> ThreadSummary {
        ThreadSummary(
            id: draft.threadId,
            title: draft.threadTitle,
            replyNum: 0, viewNum: 0, agreeNum: 0, commentNum: 0,
            createTime: 0, isTop: false, isGood: false,
            author: nil, abstracts: [],
            forumId: draft.forumId, forumName: draft.forumName
        )
    }

    private func location(_ draft: Draft) -> String {
        switch draft.kind {
        case .newThread:
            return "发帖 · \(draft.forumName)吧"
        case .replyFloor:
            let title = draft.threadTitle.isEmpty ? "\(draft.forumName)吧" : draft.threadTitle
            return draft.replyToName.isEmpty
                ? "回复第\(draft.floor)楼 · \(title)"
                : "回复 \(draft.replyToName) · 第\(draft.floor)楼 · \(title)"
        case .replyThread:
            let title = draft.threadTitle.isEmpty ? "\(draft.forumName)吧" : draft.threadTitle
            return "回复帖子 · \(title)"
        }
    }

    @ViewBuilder
    private func row(_ draft: Draft) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(location(draft))
                    .font(.caption)
                    .foregroundStyle(OolongTheme.secondaryText)
                    .lineLimit(1)
                if !draft.title.isEmpty {
                    Text(draft.title)
                        .font(.subheadline.bold())
                        .lineLimit(1)
                }
                let body = MentionCode.displayText(draft.text)
                    .replacingOccurrences(of: "\n", with: " ")
                if !body.isEmpty {
                    Text(body)
                        .font(.subheadline)
                        .foregroundStyle(draft.title.isEmpty ? Color.primary : OolongTheme.secondaryText)
                        .lineLimit(draft.title.isEmpty ? 2 : 1)
                }
                Text(draft.updatedAt, style: .relative)
                    .font(.caption2)
                    .foregroundStyle(OolongTheme.secondaryText)
            }
            Spacer()
            if let data = store.pictureData(draft).first,
               let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 64, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(alignment: .bottomTrailing) {
                        if draft.pictureFiles.count > 1 {
                            Text("\(draft.pictureFiles.count)")
                                .font(.caption2.bold())
                                .foregroundStyle(.white)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(.black.opacity(0.55), in: Capsule())
                                .padding(4)
                        }
                    }
            }
        }
        .padding(.vertical, 4)
    }
}
