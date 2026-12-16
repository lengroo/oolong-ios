import CryptoKit
import Foundation

/// The pictures already downloaded, kept on disk.
///
/// The memory cache (RemoteImageCache) dies with the process, so before this every cold
/// start fetched each avatar and thumbnail again — on a picture-heavy app that is most of
/// the first screen's traffic. Bytes are stored as the server sent them (PNG, JPEG or
/// WebP), not re-encoded, and decoding still happens at load time.
///
/// The folder sits under Caches: the system may reclaim it, 设置 → 存储空间 measures it,
/// and its 清理缓存 button deletes it.
final class ImageDiskCache {
    static let shared = ImageDiskCache()

    /// 300 MB. Big enough for a few hundred screens of pictures, small enough that the
    /// pruner rarely runs; Caches is still reclaimable by the system beyond it.
    private let limit: Int64 = 300 * 1024 * 1024

    private let folder: URL?

    /// The folder's approximate size, maintained as files come and go so a
    /// store does not enumerate the whole folder just to learn it is still
    /// under the limit. nil until the first store measures the folder once;
    /// after that only the delta of each store is added. Pruning (which
    /// enumerates anyway) and removeAll reset it to an exact value.
    private var estimatedBytes: Int64?
    private let lock = NSLock()

    private init() {
        folder = FileManager.default
            .urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("oolong-images", isDirectory: true)
        if let folder {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
    }

    /// The bytes for a URL, or nil when it was never downloaded (or was reclaimed).
    /// Touches the file so the pruner treats a picture that is still being read as
    /// recent — at most once a day per picture, since every list row reads its
    /// avatar and the touch is a write.
    func data(for url: URL) -> Data? {
        guard let file = fileURL(for: url),
              let data = try? Data(contentsOf: file), !data.isEmpty else { return nil }
        let modified = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
        if modified == nil || Date().timeIntervalSince(modified!) > 24 * 3600 {
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
        }
        return data
    }

    /// Stores one download. Over the limit, the oldest pictures go first.
    func store(_ data: Data, for url: URL) {
        guard !data.isEmpty, let file = fileURL(for: url) else { return }
        // 清理缓存 deletes the whole folder, so a later store has to recreate it.
        if let folder {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let replaced = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int64 ?? 0
        guard (try? data.write(to: file, options: .atomic)) != nil else { return }
        lock.lock()
        defer { lock.unlock() }
        if let estimatedBytes {
            self.estimatedBytes = estimatedBytes + Int64(data.count) - replaced
        } else if let folder {
            // First store of the launch: measure once, then keep the count.
            estimatedBytes = Self.size(of: folder)
        }
        if let estimatedBytes, estimatedBytes > limit {
            pruneLocked()
        }
    }

    func removeAll() {
        lock.lock()
        defer { lock.unlock() }
        estimatedBytes = 0
        guard let folder,
              let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return }
        for file in files {
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// The bytes this cache holds, for the storage page.
    func totalBytes() -> Int64 {
        guard let folder else { return 0 }
        return Self.size(of: folder)
    }

    /// Deletes the oldest files until the folder is back under three quarters of the limit.
    /// The slack keeps the folder from being pruned on every single store once it is full.
    /// Call with the lock held, only when the estimated size is over the limit;
    /// the enumeration here also re-measures, so the estimate cannot drift far.
    private func pruneLocked() {
        guard let folder else { return }
        let target = limit * 3 / 4
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]
        ) else { return }
        let ordered = files.compactMap { url -> (url: URL, date: Date, size: Int64)? in
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true else { return nil }
            return (url, values.contentModificationDate ?? .distantPast, Int64(values.fileSize ?? 0))
        }.sorted { $0.date < $1.date }

        var total = ordered.reduce(Int64(0)) { $0 + $1.size }
        for file in ordered where total > target {
            guard (try? FileManager.default.removeItem(at: file.url)) != nil else { continue }
            total -= file.size
        }
        estimatedBytes = total
    }

    private static func size(of folder: URL) -> Int64 {
        let keys: [URLResourceKey] = [.fileSizeKey, .isRegularFileKey]
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]
        ) else { return 0 }
        var total: Int64 = 0
        for file in files {
            guard let values = try? file.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true else { continue }
            total += Int64(values.fileSize ?? 0)
        }
        return total
    }

    /// One file per URL, named by a hash so a query string cannot become a path.
    private func fileURL(for url: URL) -> URL? {
        guard let folder else { return nil }
        let digest = SHA256.hash(data: Data(url.absoluteString.utf8))
        let name = digest.map { String(format: "%02x", $0) }.joined()
        return folder.appendingPathComponent(name)
    }
}
