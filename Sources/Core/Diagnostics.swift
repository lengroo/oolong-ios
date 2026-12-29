import Foundation

/// The diagnostics log: the last 200 failures and key events (network refusals, an expired
/// login, a captcha demand, a sign-in run), kept on disk so a bug on the device can be
/// read back instead of described from memory. Normal requests are not recorded.
///
/// Only NSExceptions are caught by the crash handler — a Swift trap (a force unwrap, an
/// out-of-range index) kills the process before any handler runs, so those never land here.
final class DiagnosticsStore: ObservableObject {
    static let shared = DiagnosticsStore()

    enum Kind: String, Codable {
        case network
        case session
        case captcha
        case signin
        case crash

        var label: String {
            switch self {
            case .network: return "网络"
            case .session: return "登录"
            case .captcha: return "验证码"
            case .signin: return "签到"
            case .crash: return "崩溃"
            }
        }
    }

    struct Event: Codable, Identifiable {
        let id: UUID
        let date: Date
        let kind: Kind
        let message: String
        let detail: String

        init(kind: Kind, message: String, detail: String) {
            self.id = UUID()
            self.date = Date()
            self.kind = kind
            self.message = message
            self.detail = detail
        }
    }

    static let maxEntries = 200

    @Published private(set) var entries: [Event] = []
    /// The previous launch crashed and its note was just picked up: said
    /// once, as a toast the user can ignore, not on every launch after —
    /// the entry itself stays in the log either way.
    private(set) var crashedLastLaunch = false

    private static var fileURL: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("oolong-diagnostics.json")
    }

    private static var crashFileURL: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("oolong-crash.txt")
    }

    private static let textDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm:ss"
        return formatter
    }()

    init() {
        if let url = Self.fileURL,
           let data = try? Data(contentsOf: url),
           let saved = try? JSONDecoder().decode([Event].self, from: data) {
            entries = saved
        }
        // A crash leaves its note in a side file; it becomes one entry on the next launch.
        if let url = Self.crashFileURL,
           let text = try? String(contentsOf: url, encoding: .utf8), !text.isEmpty {
            crashedLastLaunch = true
            entries.insert(Event(kind: .crash, message: "上次启动崩溃", detail: text), at: 0)
            entries = Array(entries.prefix(Self.maxEntries))
            try? FileManager.default.removeItem(at: url)
            save()
        }
    }

    /// Records one event from any thread; the store itself is only touched on the main thread.
    func record(_ kind: Kind, message: String, detail: String = "") {
        let event = Event(kind: kind, message: message, detail: detail)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.entries.insert(event, at: 0)
            self.entries = Array(self.entries.prefix(Self.maxEntries))
            self.save()
        }
    }

    /// Records a failed request: a captcha demand as a captcha event, anything else as network.
    func record(error: Error, path: String) {
        if error is CaptchaRequired {
            record(.captcha, message: path, detail: error.localizedDescription)
        } else {
            record(.network, message: path, detail: error.localizedDescription)
        }
    }

    func clear() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.entries = []
            if let url = Self.fileURL {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    /// The whole log as plain text, newest first, for sharing out of the app.
    func exportText() -> String {
        entries.map { event in
            let time = Self.textDateFormatter.string(from: event.date)
            let detail = event.detail.isEmpty ? "" : " — \(event.detail)"
            return "\(time) [\(event.kind.label)] \(event.message)\(detail)"
        }.joined(separator: "\n")
    }

    private func save() {
        guard let url = Self.fileURL,
              let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: url, options: .atomic)
    }

    /// Catches uncaught Objective-C exceptions and leaves a note for the next launch.
    /// The handler runs on the dying thread and captures nothing: it only writes a file.
    static func installUncaughtExceptionHandler() {
        NSSetUncaughtExceptionHandler { exception in
            let lines = [
                "name: \(exception.name.rawValue)",
                "reason: \(exception.reason ?? "")",
                exception.callStackSymbols.joined(separator: "\n"),
            ].joined(separator: "\n")
            guard let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return }
            let url = folder.appendingPathComponent("oolong-crash.txt")
            try? lines.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}
