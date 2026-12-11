import Foundation

@main struct CacheRegression {
    static func main() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = StudioPersistentStore(directory: dir, maximumBytes: 40, maximumEntries: 2)
        await store.write("first", key: "first")
        await store.write("second", key: "second")
        await store.write("third", key: "third")
        let third = await store.read(String.self, key: "third")
        precondition(third == "third")
        let initialCount = try FileManager.default.contentsOfDirectory(atPath: dir.path).count
        precondition(initialCount == 2)
        await store.write(String(repeating: "x", count: 100), key: "third")
        let retained = await store.read(String.self, key: "third")
        precondition(retained == "third")
        let reopened = StudioPersistentStore(directory: dir, maximumBytes: 40, maximumEntries: 2)
        await reopened.write(String(repeating: "z", count: 35), key: "large")
        let large = await reopened.read(String.self, key: "large")
        precondition(large?.count == 35)
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey])
        let size = try files.reduce(0) { try $0 + ($1.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) }
        precondition(files.count == 1 && size <= 40)
        await reopened.clear()
        let cleared = await reopened.read(String.self, key: "large")
        precondition(cleared == nil)
        await reopened.write("new", key: "new")
        let new = await reopened.read(String.self, key: "new")
        precondition(new == "new")
        print("PERSISTENT_CACHE_REGRESSION_OK")
    }
}
