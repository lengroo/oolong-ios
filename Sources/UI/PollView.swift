import SwiftUI

/// A thread's vote: the choices with their shares, and the voting itself.
struct PollView: View {
    let poll: Poll
    let threadId: Int64
    let forumId: Int64
    let onNeedLogin: () -> Void
    let onVoted: () async -> Void

    @EnvironmentObject private var account: AccountModel
    // Observes the theme: the accent tokens read SettingsStore, and a row
    // that does not observe it keeps the old accent after a theme switch
    // until something else re-renders it.
    @ObservedObject private var settings = SettingsStore.shared
    @State private var selected: Set<Int> = []
    @State private var voting = false
    @State private var justVoted = false
    @State private var errorMessage: String?

    /// The choices this account already picked, from the vote's own record.
    private var picked: Set<Int> {
        Set(poll.polledValue.split(separator: ",").compactMap { Int($0) })
    }

    /// Voting has ended or was closed: upstream marks a poll closed when its status
    /// is not 0, or its deadline has passed. The deadline may be seconds or
    /// milliseconds; a value past 1e11 can only be milliseconds.
    private var isClosed: Bool {
        if poll.status != 0 { return true }
        let end = poll.endTime > 100_000_000_000 ? poll.endTime / 1000 : poll.endTime
        return end >= 1 && end <= Int(Date().timeIntervalSince1970)
    }

    /// A closed poll shows its results and never offers a vote button.
    private var showsResults: Bool { poll.isPolled || justVoted || isClosed }

    private var metaText: String {
        var text = "\(poll.isMulti ? "多选" : "单选") · \(poll.voters) 人参与"
        if isClosed { text += " · 已结束" }
        return text
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(poll.title.isEmpty ? "投票" : poll.title)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(metaText)
                    .font(.caption)
                    .foregroundStyle(OolongTheme.secondaryText)
            }
            ForEach(poll.options) { option in
                optionRow(option)
            }
            if !showsResults {
                Button {
                    Task { await vote() }
                } label: {
                    Text(voting ? "提交中…" : "投票")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(OolongTheme.accentDeep)
                .animation(OolongMotion.fadeIn, value: voting)
                .disabled(selected.isEmpty || voting)
            }
            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(OolongTheme.errorText)
                    .transition(.opacity)
            }
        }
        .padding(12)
        .background(OolongTheme.inset, in: RoundedRectangle(cornerRadius: OolongTheme.cardRadius, style: .continuous))
        .padding(.horizontal, OolongTheme.padding)
        .padding(.vertical, 8)
        .animation(OolongMotion.settle, value: showsResults)
    }

    private func optionRow(_ option: PollOption) -> some View {
        let share = Double(option.votes) / Double(max(poll.totalOptionVotes, 1))
        // The picked option reads from its stronger fill, not from a check mark.
        let isPicked = picked.contains(option.id)
        let isSelected = selected.contains(option.id)
        return Button {
            guard !showsResults else { return }
            withAnimation(OolongMotion.snap) {
                if poll.isMulti {
                    if isSelected {
                        selected.remove(option.id)
                    } else {
                        selected.insert(option.id)
                    }
                } else {
                    selected = [option.id]
                }
            }
        } label: {
            HStack(spacing: 8) {
                Text(option.text)
                    .font(.subheadline)
                    .fontWeight(showsResults && isPicked ? .semibold : .regular)
                    .lineLimit(2)
                Spacer()
                if showsResults {
                    Text("\(Int(share * 100))%")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(OolongTheme.secondaryText)
                        .contentTransition(.numericText())
                } else if !option.image.isEmpty {
                    PhotoImage(url: URL(string: option.image))
                        .frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
            .padding(10)
            .background {
                if showsResults {
                    // The result is a fill behind the row, not a bar below it.
                    GeometryReader { geometry in
                        RoundedRectangle(cornerRadius: OolongTheme.smallRadius, style: .continuous)
                            .fill(OolongTheme.accent.opacity(isPicked ? 0.22 : 0.12))
                            .frame(width: max(8, geometry.size.width * share))
                    }
                } else if isSelected {
                    RoundedRectangle(cornerRadius: OolongTheme.smallRadius, style: .continuous)
                        .fill(OolongTheme.emphasisSoft)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(showsResults)
    }

    private func vote() async {
        guard account.isSignedIn else { onNeedLogin(); return }
        guard !selected.isEmpty, !voting else { return }
        voting = true
        defer { voting = false }
        do {
            try await ProtobufAPI.shared.vote(threadId: threadId, forumId: forumId, optionIds: Array(selected))
            withAnimation(OolongMotion.settle) { justVoted = true }
            errorMessage = nil
            await onVoted()
        } catch {
            errorMessage = "无法投票：\(error.userMessage)"
        }
    }
}
