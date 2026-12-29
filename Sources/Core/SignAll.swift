import Foundation

/// Signing in to every forum the account follows, the way OKSigner does it on Android.
///
/// The flow is not "send every id to msign": the server only covers forums at or above a level it
/// names, and only while it allows one-click sign-in at all. Anything outside those limits is
/// signed one by one with c/c/forum/sign, and a forum already signed today is skipped. A forum
/// the batch call did not sign is also signed one by one afterwards, so the count only grows
/// for forums the server actually signed.
enum SignAll {
    struct Report {
        var signed = 0
        var skipped = 0
        var failed = 0

        var summary: String {
            if signed == 0 && failed == 0 && skipped > 0 { return "今天已经签过 \(skipped) 个吧" }
            var parts = ["已签到 \(signed) 个吧"]
            if skipped > 0 { parts.append("跳过已签 \(skipped)") }
            if failed > 0 { parts.append("无法签到 \(failed) 个") }
            return parts.joined(separator: "，")
        }
    }

    private static let maxPerRequest = 50

    /// Signs every followed forum. Reports as it goes so a caller can show progress.
    static func run(progress: ((String) -> Void)? = nil) async throws -> Report {
        var report = Report()

        // 1. What one-click sign-in covers. When the server will not say, every forum is fair
        // game and the batch limit carries it — a failed lookup should not stop the sign-in.
        let limits = try? await FormAPI.shared.signForumList()
        let lowestLevel = limits?.minLevel ?? 0
        let stepNumber = limits?.stepNumber ?? maxPerRequest

        // 2. The forums, a page at a time.
        var forums: [ForumSummary] = []
        var page = 1
        while page <= 10 {
            // Only the first page has to arrive: losing page three does not undo pages one and two.
            guard let result = try? await FormAPI.shared.followedForums(page: page, pageSize: 50) else {
                if page == 1 { throw TiebaClientError.unreadable("拿不到关注的吧") }
                break
            }
            forums.append(contentsOf: result.forums)
            if !result.hasMore || result.forums.isEmpty { break }
            page += 1
        }

        if forums.isEmpty { return report }

        // 3. Forums already signed today are not asked about again.
        let pending = forums.filter { !$0.isSigned }
        report.skipped = forums.count - pending.count
        if pending.isEmpty { return report }

        // 4. One-click sign-in covers the eligible ones, 50 per request. The step number is
        // a gate, not a budget: upstream signs every forum at or above the level this way
        // once the server allows one-click sign-in at all (a step number of 0 means none).
        // 优先使用官方一键签到 off skips the batch entirely: every forum is signed one by one.
        let useMSign = stepNumber > 0 && SettingsStore.shared.oksignUseOfficialOksign
        var eligible: [Int64] = []
        if useMSign {
            for forum in pending where forum.level >= lowestLevel {
                eligible.append(forum.id)
            }
        }

        var signedViaMSign: Set<Int64> = []
        var index = 0
        while index < eligible.count {
            let batch = Array(eligible[index..<min(index + maxPerRequest, eligible.count)])
            progress?("签到中 \(min(index + batch.count, pending.count))/\(pending.count)")
            if let result = try? await FormAPI.shared.multiSign(forumIds: batch) {
                signedViaMSign.formUnion(result.signedForumIds)
            }
            // A failed batch is not counted here: its forums fall through to one-by-one below.
            index += maxPerRequest
        }
        report.signed += signedViaMSign.count

        // 5. Whatever one-click signing did not sign, goes one forum at a time — including
        // forums the batch call attempted but did not sign, so a refused batch still gets signed.
        // Slow mode paces the forums 3.5–8s apart; fast mode waits 2s between them.
        let remaining = pending.filter { !signedViaMSign.contains($0.id) }
        for (offset, forum) in remaining.enumerated() {
            if offset > 0 {
                try? await Task.sleep(nanoseconds: UInt64(SettingsStore.shared.signDelaySeconds * 1_000_000_000))
            }
            progress?("签到中 \(signedViaMSign.count + offset + 1)/\(pending.count)")
            do {
                let result = try await FormAPI.shared.signForum(forumId: forum.id, forumName: forum.name)
                if result.isSigned { report.signed += 1 } else { report.failed += 1 }
            } catch {
                report.failed += 1
            }
        }

        // The last run, for 一键签到 → 上次签到.
        SettingsStore.shared.lastSignDate = Date().timeIntervalSince1970
        SettingsStore.shared.lastSignSigned = report.signed
        SettingsStore.shared.lastSignTotal = pending.count

        DiagnosticsStore.shared.record(.signin, message: report.summary)
        return report
    }
}
