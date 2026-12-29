import Foundation

/// The words this account searched, newest first, kept on the device only — the same idea as the
/// app's search history table.
final class SearchHistory {
    static let shared = SearchHistory()

    private let key = "oolong.search.history"
    private let limit = 20

    private init() {}

    var words: [String] {
        UserDefaults.standard.stringArray(forKey: key) ?? []
    }

    func add(_ word: String) {
        let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var list = words.filter { $0 != trimmed }
        list.insert(trimmed, at: 0)
        if list.count > limit { list = Array(list.prefix(limit)) }
        UserDefaults.standard.set(list, forKey: key)
    }

    /// Deletes one word, returning where it sat so 撤销 can put it back
    /// there; nil when it was not there.
    @discardableResult
    func remove(_ word: String) -> Int? {
        let list = words
        guard let index = list.firstIndex(of: word) else { return nil }
        UserDefaults.standard.set(list.filter { $0 != word }, forKey: key)
        return index
    }

    /// Puts a deleted word back where it was, unless it was searched for
    /// again since — then it already sits at the top, as the newest.
    func restore(_ word: String, at index: Int) {
        var list = words
        guard !list.contains(word) else { return }
        list.insert(word, at: min(max(index, 0), list.count))
        UserDefaults.standard.set(Array(list.prefix(limit)), forKey: key)
    }

    /// Clears every word, returning them so 撤销 can put them back.
    @discardableResult
    func clear() -> [String] {
        let deleted = words
        UserDefaults.standard.removeObject(forKey: key)
        return deleted
    }

    /// Puts cleared words back as they were, but for any searched for
    /// again since, which stay at the top as the newest.
    func restoreAll(_ deleted: [String]) {
        let current = words
        let back = deleted.filter { !current.contains($0) }
        UserDefaults.standard.set(Array((current + back).prefix(limit)), forKey: key)
    }
}
