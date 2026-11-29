import Foundation
import CryptoKit

actor StudioPersistentStore {
    static let shared = StudioPersistentStore()
    private let directory: URL
    private init() {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        directory = root.appendingPathComponent("StudioPersistent", isDirectory: true)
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
        guard let bytes = try? JSONEncoder().encode(value) else { return }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var dir = directory
            var flags = URLResourceValues()
            flags.isExcludedFromBackup = true
            try? dir.setResourceValues(flags)
            try bytes.write(to: file(key), options: .atomic)
        } catch { /* Disk failure never blocks playback. */ }
    }
    func clear() { try? FileManager.default.removeItem(at: directory) }
}
