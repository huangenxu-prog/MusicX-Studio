import Foundation
import CryptoKit

actor StudioPersistentStore {
    static let shared = StudioPersistentStore()
    private struct Entry {
        let size: Int
        let writtenAt: Date
    }
    private let directory: URL
    private let maximumBytes: Int
    private let maximumEntries: Int
    private var entries: [URL: Entry]?
    private var totalBytes = 0

    private init() {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        directory = root.appendingPathComponent("StudioPersistent", isDirectory: true)
        maximumBytes = 256 * 1024 * 1024
        maximumEntries = 4096
    }

    // Isolated fixture directory; never points a test at real user data.
    init(directory: URL, maximumBytes: Int, maximumEntries: Int) {
        self.directory = directory
        self.maximumBytes = max(1, maximumBytes)
        self.maximumEntries = max(1, maximumEntries)
    }

    private func file(_ key: String) -> URL {
        let name = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(name)
    }

    func read<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let bytes = try? Data(contentsOf: file(key)) else { return nil }
        return try? JSONDecoder().decode(type, from: bytes)
    }

    func write<T: Encodable>(_ value: T, key: String) {
        guard let bytes = try? JSONEncoder().encode(value), bytes.count <= maximumBytes else { return }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var dir = directory
            var flags = URLResourceValues()
            flags.isExcludedFromBackup = true
            try? dir.setResourceValues(flags)
            try loadIndexIfNeeded()
            let target = file(key)
            try bytes.write(to: target, options: .atomic)
            totalBytes -= entries?[target]?.size ?? 0
            entries?[target] = Entry(size: bytes.count, writtenAt: Date())
            totalBytes += bytes.count
            prune(protecting: target)
        } catch { /* Disk failure never blocks playback. */ }
    }

    private func loadIndexIfNeeded() throws {
        guard entries == nil else { return }
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
        var index: [URL: Entry] = [:]
        for url in files {
            let name = url.lastPathComponent
            guard name.utf8.count == 64, name.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { continue }
            guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true,
                  values.isSymbolicLink != true, let size = values.fileSize, size >= 0 else { continue }
            index[url] = Entry(size: size, writtenAt: values.contentModificationDate ?? .distantPast)
        }
        entries = index
        totalBytes = index.values.reduce(0) { $0 + $1.size }
    }

    private func prune(protecting target: URL) {
        guard let index = entries, totalBytes > maximumBytes || index.count > maximumEntries else { return }
        let oldestFirst = index.filter { $0.key != target }.sorted {
            if $0.value.writtenAt == $1.value.writtenAt { return $0.key.lastPathComponent < $1.key.lastPathComponent }
            return $0.value.writtenAt < $1.value.writtenAt
        }
        for (url, entry) in oldestFirst {
            guard totalBytes > maximumBytes || (entries?.count ?? 0) > maximumEntries else { break }
            do {
                try FileManager.default.removeItem(at: url)
                entries?.removeValue(forKey: url)
                totalBytes -= entry.size
            } catch { /* Keep failed deletions in the index. */ }
        }
    }

    func clear() {
        do {
            if FileManager.default.fileExists(atPath: directory.path) {
                try FileManager.default.removeItem(at: directory)
            }
            entries = nil
            totalBytes = 0
        } catch { entries = nil; totalBytes = 0 }
    }
}
