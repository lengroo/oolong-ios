import Foundation

/// A new thread's content declaration, sent in ext.content_statement.
enum ThreadStatement: String, Codable, CaseIterable {
    case aiGenerated = "贴子含AI内容"
    case original = "贴子原创声明"

    var shortName: String {
        switch self {
        case .aiGenerated: return "含AI内容"
        case .original: return "原创"
        }
    }
}

/// One saved draft: a reply (one per account per target) or a new thread
/// (any number, keyed by a UUID). Pictures the composer had picked but not
/// yet uploaded ride as files beside the metadata, so a draft keeps them.
struct Draft: Identifiable, Codable, Equatable {
    enum Kind: Int, Codable {
        case replyThread = 0
        case replyFloor = 1
        case newThread = 3
    }

    var key: String
    var owner: String
    var kind: Kind
    var forumId: Int64 = 0
    var forumName: String = ""
    var threadId: Int64 = 0
    var postId: Int64 = 0
    var threadTitle: String = ""
    var floor: Int = 0
    var replyToName: String = ""
    var replyToPortrait: String = ""
    var replyUserId: Int64 = 0
    var title: String = ""
    var text: String = ""
    /// File names under the draft's picture directory.
    var pictureFiles: [String] = []
    var hiddenFromProfile: Bool = false
    var statement: ThreadStatement?
    var tabId: Int?
    var tabName: String = ""
    var updatedAt: Date = Date()

    var id: String { key }
    var isEmpty: Bool {
        title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && pictureFiles.isEmpty
    }
}

/// Drafts per account, metadata as JSON in UserDefaults and picked pictures
/// as files in Application Support (never Caches, which clearing the cache
/// would take with it). Reply drafts autosave; new-thread drafts save on
/// leaving; private-message drafts are separate and never listed.
@MainActor
final class DraftStore: ObservableObject {
    static let shared = DraftStore()

    @Published private(set) var drafts: [Draft] = []
    /// Unsent private messages, keyed "owner/peerId".
    private var privateDrafts: [String: String] = [:]

    private let draftsKey = "drafts_v1"
    private let privateKey = "private_drafts_v1"

    private init() {
        if let data = UserDefaults.standard.data(forKey: draftsKey),
           let decoded = try? JSONDecoder().decode([Draft].self, from: data) {
            drafts = decoded
        }
        if let data = UserDefaults.standard.data(forKey: privateKey),
           let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
            privateDrafts = decoded
        }
    }

    private var owner: String { SessionStore.shared.session?.uid ?? "" }

    func draftsForCurrentAccount() -> [Draft] {
        drafts.filter { $0.owner == owner }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    func draft(key: String) -> Draft? {
        drafts.first { $0.key == key }
    }

    static func replyKey(owner: String, threadId: Int64, postId: Int64) -> String {
        "\(owner)/reply/\(threadId)/\(postId)"
    }

    func replyDraft(threadId: Int64, postId: Int64) -> Draft? {
        draft(key: Self.replyKey(owner: owner, threadId: threadId, postId: postId))
    }

    /// Saves, or deletes when the draft has been emptied.
    func save(_ draft: Draft) {
        var draft = draft
        draft.updatedAt = Date()
        if draft.isEmpty {
            delete(key: draft.key)
            return
        }
        if let index = drafts.firstIndex(where: { $0.key == draft.key }) {
            drafts[index] = draft
        } else {
            drafts.append(draft)
        }
        persist()
    }

    func delete(key: String) {
        drafts.removeAll { $0.key == key }
        try? FileManager.default.removeItem(at: pictureDirectory(key: key))
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(drafts) {
            UserDefaults.standard.set(data, forKey: draftsKey)
        }
    }

    // MARK: - Picked pictures

    private func pictureDirectory(key: String) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let hash = key.unicodeScalars.reduce(UInt64(5381)) { ($0 << 5) &+ $0 &+ UInt64($1.value) }
        return base.appendingPathComponent("drafts/\(String(hash, radix: 16))", isDirectory: true)
    }

    /// Writes picture data into the draft's directory, pruning files the
    /// draft no longer references, and returns the file names to store.
    func storePictures(_ pictures: [Data], key: String) -> [String] {
        let directory = pictureDirectory(key: key)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var names: [String] = []
        for (index, data) in pictures.enumerated() {
            let name = "\(index).img"
            try? data.write(to: directory.appendingPathComponent(name), options: .atomic)
            names.append(name)
        }
        let existing = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        for file in existing where !names.contains(file) {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(file))
        }
        return names
    }

    func pictureData(_ draft: Draft) -> [Data] {
        let directory = pictureDirectory(key: draft.key)
        return draft.pictureFiles.compactMap {
            try? Data(contentsOf: directory.appendingPathComponent($0))
        }
    }

    // MARK: - Private-message drafts

    func privateDraft(peerId: Int64) -> String {
        privateDrafts["\(owner)/\(peerId)"] ?? ""
    }

    func savePrivateDraft(peerId: Int64, text: String) {
        let key = "\(owner)/\(peerId)"
        if text.isEmpty {
            privateDrafts.removeValue(forKey: key)
        } else {
            privateDrafts[key] = text
        }
        if let data = try? JSONEncoder().encode(privateDrafts) {
            UserDefaults.standard.set(data, forKey: privateKey)
        }
    }
}
