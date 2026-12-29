import SwiftUI

/// The threads opened on this device, newest first — the iOS side of the Android app's
/// ThreadHistory. Tapping one opens it again; swiping deletes it, and the
/// deletion can be undone. Clearing offers only the ranges that hold
/// visits: the last hour, today, or all of them.
struct ThreadHistoryView: View {
    @State private var entries: [ThreadHistoryEntry] = ThreadHistory.load()
    @State private var clearing: ClearRange?
    @State private var undoOffer: UndoOffer?
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled

    /// How much of the history a clear takes.
    private enum ClearRange: Identifiable {
        case lastHour
        case today
        case all

        var id: String {
            switch self {
            case .lastHour: return "lastHour"
            case .today: return "today"
            case .all: return "all"
            }
        }

        var label: String {
            switch self {
            case .lastHour: return "清空最近一小时"
            case .today: return "清空今天"
            case .all: return "清空全部"
            }
        }

        /// The earliest visit this range takes; nil takes every visit.
        var since: Date? {
            switch self {
            case .lastHour: return Date().addingTimeInterval(-3_600)
            case .today: return Calendar.current.startOfDay(for: Date())
            case .all: return nil
            }
        }
    }

    /// The ranges with visits in them: a range with nothing in it has
    /// nothing to clear, so it is not offered.
    private var clearRanges: [ClearRange] {
        [ClearRange.lastHour, .today, .all].filter { range in
            guard let since = range.since else { return !entries.isEmpty }
            return entries.contains { $0.visitedAt >= since }
        }
    }

    var body: some View {
        List {
            if entries.isEmpty {
                EmptyHint(
                    title: "还没有浏览记录",
                    systemImage: "clock",
                    detail: "打开过的帖子会出现在这里"
                )
                .listRowSeparator(.hidden)
                .transition(.opacity)
            }
            ForEach(entries) { entry in
                NavigationLink {
                    ThreadDetailView(thread: entry.threadSummary, forumName: entry.forumName)
                } label: {
                    HStack(spacing: 12) {
                        AvatarView(url: TiebaUser.portraitURL(entry.authorPortrait), name: entry.authorName.isEmpty ? "?" : entry.authorName, size: 40, ring: true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(entry.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                            HStack(spacing: 8) {
                                ForumChip(name: entry.forumName)
                                if !entry.authorName.isEmpty {
                                    Text(entry.authorName).font(.caption2)
                                }
                                Text(entry.visitedAt.relativeDescription).font(.caption2)
                            }
                            .foregroundStyle(OolongTheme.secondaryText)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            .onDelete { offsets in
                let deleted = ThreadHistory.delete(threadIds: offsets.map { entries[$0].threadId })
                withAnimation(OolongMotion.dismiss) { entries = ThreadHistory.load() }
                offerBack(deleted, text: "已删除浏览记录")
            }
        }
        .navigationTitle("最近浏览")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !entries.isEmpty {
                ToolbarItem(placement: .confirmationAction) {
                    Menu {
                        ForEach(clearRanges) { range in
                            Button(range.label, role: .destructive) { clearing = range }
                        }
                    } label: {
                        Text("清空")
                    }
                }
            }
        }
        .confirmationDialog(
            clearing.map { "\($0.label)？" } ?? "",
            isPresented: Binding(get: { clearing != nil }, set: { if !$0 { clearing = nil } }),
            titleVisibility: .visible
        ) {
            if let range = clearing {
                Button(range.label, role: .destructive) {
                    let deleted = ThreadHistory.clear(since: range.since)
                    withAnimation(OolongMotion.dismiss) { entries = ThreadHistory.load() }
                    offerBack(deleted, text: "已清空浏览记录")
                    clearing = nil
                }
            }
            Button("取消", role: .cancel) { clearing = nil }
        }
        .undoToast($undoOffer, voiceOverEnabled: voiceOverEnabled)
        .modifier(PushDepthReporter())
    }

    /// Says the visits were deleted, with the way to put them back as
    /// they were — but for threads visited again since, which keep the
    /// newer visit.
    private func offerBack(_ deleted: [ThreadHistoryEntry], text: String) {
        guard !deleted.isEmpty else { return }
        undoOffer = UndoOffer(text: text) {
            ThreadHistory.restore(deleted)
            withAnimation(OolongMotion.settle) { entries = ThreadHistory.load() }
        }
    }
}
