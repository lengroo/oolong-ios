import SwiftUI

/// @-mentions in a composer: typing @ (or the toolbar button) opens the
/// candidate list — the thread's participants first, then the people the
/// account follows, then a server search by the word after the @. Picking
/// one replaces "@word" with the #(at, portrait, name) code the server
/// reads; there is no separate mention field in the request.
enum MentionCode {
    /// The code for a user, or nil when the name or portrait cannot ride in
    /// one (empty, or holding a comma, parenthesis or newline).
    static func code(for user: TiebaUser) -> String? {
        let portrait = String(user.portrait.split(separator: "?", maxSplits: 1).first ?? "")
        let name = user.nameShow.isEmpty ? user.name : user.nameShow
        let forbidden: Set<Character> = [",", "(", ")", "\n"]
        guard !portrait.isEmpty, !name.isEmpty,
              !portrait.contains(where: forbidden.contains),
              !name.contains(where: forbidden.contains) else { return nil }
        return "#(at, \(portrait), \(name)) "
    }

    /// The mention query at the end of the text: the word after a trailing
    /// @, when that @ starts a mention (not part of an address like a@b).
    /// The composer has no cursor API, so the query is read from the end —
    /// where typing puts it.
    static func query(in text: String) -> String? {
        var scanned = 0
        var index = text.endIndex
        while index > text.startIndex, scanned <= 24 {
            let previous = text.index(before: index)
            let character = text[previous]
            if character == "@" {
                if previous > text.startIndex {
                    let before = text[text.index(before: previous)]
                    if before.isLetter || before.isNumber { return nil }
                }
                return String(text[text.index(after: previous)...])
            }
            if character.isWhitespace || character == ")" || character == "#" {
                return nil
            }
            index = previous
            scanned += 1
        }
        return nil
    }

    /// Replaces the trailing "@word" with the user's code.
    static func insert(_ user: TiebaUser, into text: String) -> String? {
        guard let code = code(for: user), let word = query(in: text) else { return nil }
        return String(text.dropLast(word.count + 1)) + code
    }

    /// Drafts and lists show mentions as @name, not the wire code.
    static func displayText(_ text: String) -> String {
        text.replacingOccurrences(
            of: #"#\(at, [^,()\n]+, ([^,()\n]+)\)"#,
            with: "@$1",
            options: .regularExpression
        )
    }
}

/// The candidate list under a composer's text. Owns the followed-people
/// cache and the debounced search; the composer owns the text.
struct MentionCandidates: View {
    let text: String
    /// The thread's participants (reply composer only), with their roles.
    let participants: [(user: TiebaUser, role: String)]
    let onPick: (TiebaUser) -> Void

    @EnvironmentObject private var account: AccountModel
    @State private var followed: [TiebaUser] = []
    @State private var searched: [TiebaUser] = []
    @State private var loadedFollowed = false

    private var query: String? { MentionCode.query(in: text) }

    private var candidates: [(user: TiebaUser, role: String)] {
        guard let query else { return [] }
        var seen: Set<Int64> = []
        var result: [(user: TiebaUser, role: String)] = []
        let mine = account.session?.uidValue ?? 0
        for entry in participants + followed.map({ (user: $0, role: "") }) + searched.map({ (user: $0, role: "") }) {
            let user = entry.user
            guard user.id != 0, user.id != mine, !seen.contains(user.id),
                  MentionCode.code(for: user) != nil else { continue }
            if !query.isEmpty,
               !user.displayName.localizedCaseInsensitiveContains(query),
               !user.name.localizedCaseInsensitiveContains(query) { continue }
            seen.insert(user.id)
            result.append(entry)
            if result.count >= 30 { break }
        }
        return result
    }

    var body: some View {
        Group {
            if query != nil, !candidates.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(candidates.enumerated()), id: \.offset) { _, entry in
                            Button {
                                onPick(entry.user)
                            } label: {
                                HStack(spacing: 10) {
                                    AvatarView(url: entry.user.portraitURL, name: entry.user.displayName, size: 28)
                                    Text(entry.user.displayName)
                                        .font(.subheadline)
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Spacer()
                                    if !entry.role.isEmpty {
                                        Text(entry.role)
                                            .font(.caption)
                                            .foregroundStyle(OolongTheme.secondaryText)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 172)
                .background(OolongTheme.card, in: RoundedRectangle(cornerRadius: OolongTheme.corner, style: .continuous))
                .padding(.horizontal)
            }
        }
        .task(id: query) {
            guard let query else { return }
            if !loadedFollowed {
                loadedFollowed = true
                followed = (try? await OolongAPI.shared.mentionable(word: "")) ?? []
            }
            guard !query.isEmpty else {
                searched = []
                return
            }
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            searched = (try? await OolongAPI.shared.mentionable(word: query)) ?? []
        }
    }
}
