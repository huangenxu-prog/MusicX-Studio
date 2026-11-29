import Foundation

/// One metadata gateway; no stream resolution or provider scripts.
struct StudioContentAPI: Sendable {
    var address: String {
        let raw = UserDefaults.standard.string(forKey: "studioServer") ?? StudioServer.defaultAddress
        return raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? StudioServer.defaultAddress : raw
    }
    func request<T: Codable & Sendable>(_ type: T.Type, operation: String,
        platform: String = "all", identity: String = "", keyword: String = "",
        page: Int = 1, limit: Int = 50, refresh: Bool = false) async throws -> T {
        guard let server = StudioServer(address) else { throw URLError(.badURL) }
        let key = [server.base.absoluteString, operation, platform, identity, keyword, String(page), String(limit)].joined(separator: "|")
        return try await StudioContentRepository.shared.load(type, key: key, refresh: refresh) {
            guard var components = URLComponents(url: server.base.appendingPathComponent("api/v1/content"), resolvingAgainstBaseURL: false) else { throw URLError(.badURL) }
            components.queryItems = [
                .init(name: "operation", value: operation), .init(name: "platform", value: platform),
                .init(name: "identity", value: identity), .init(name: "keyword", value: keyword),
                .init(name: "page", value: String(page)), .init(name: "limit", value: String(min(max(limit, 1), 100))),
                .init(name: "refresh", value: refresh ? "true" : "false")
            ]
            guard let url = components.url else { throw URLError(.badURL) }
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 65)
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let status = (response as? HTTPURLResponse)?.statusCode, status == 200 else {
                throw MusicSourceError.invalidResponse("Studio 内容服务 HTTP \((response as? HTTPURLResponse)?.statusCode ?? -1)")
            }
            return try JSONDecoder().decode(type, from: data)
        }
    }
}

/// Coalesces concurrent requests for the same snapshot. Persist successful
/// content indefinitely; never replace a last-good response with an error.
actor StudioContentRepository {
    static let shared = StudioContentRepository()
    private var inFlight: [String: Task<Data, Error>] = [:]
    func load<T: Codable & Sendable>(_ type: T.Type, key: String, refresh: Bool,
                                    fetch: @escaping @Sendable () async throws -> T) async throws -> T {
        let disk = StudioPersistentStore.shared
        if !refresh, let saved = await disk.read(type, key: key) { return saved }
        if let task = inFlight[key] { return try JSONDecoder().decode(type, from: await task.value) }
        let task = Task<Data, Error> {
            let value = try await fetch()
            try Task.checkCancellation()
            await disk.write(value, key: key)
            return try JSONEncoder().encode(value)
        }
        inFlight[key] = task
        defer { inFlight[key] = nil }
        do { return try JSONDecoder().decode(type, from: await task.value) }
        catch {
            if let saved = await disk.read(type, key: key) { return saved }
            throw error
        }
    }
}

struct StudioCloudCatalogProvider: MusicCatalogSearchProvider {
    let identifier = "studio-cloud-catalog"
    let displayName = "Studio 内容服务"
    private let api = StudioContentAPI()

    func search(keyword: String, source: MusicSource, page: Int, count: Int, albumOnly: Bool, useNativeNetEase: Bool) async throws -> [MusicSong] {
        try await api.request([MusicSong].self, operation: albumOnly ? "album-search" : "search", platform: source.rawValue, keyword: keyword, page: page, limit: count, refresh: true)
    }
    func searchPlaylists(keyword: String, count: Int) async throws -> [MusicPlaylist] {
        try await api.request([MusicPlaylist].self, operation: "playlists", keyword: keyword, limit: count, refresh: true)
    }
    func featuredPlaylists(count: Int) async throws -> [MusicPlaylist] {
        try await api.request([MusicPlaylist].self, operation: "playlists", limit: count, refresh: true)
    }
    func dailyRecommendedSongs(count: Int) async throws -> [MusicSong] {
        try await api.request([MusicSong].self, operation: "daily", limit: count, refresh: true)
    }
    func qqDailyRecommendedSongs(count: Int) async throws -> [MusicSong] {
        // Daily is a merged service; preserve the QQ-only legacy contract.
        try await dailyRecommendedSongs(count: count).filter { $0.source == .qq }
    }
    func playlistTracks(keyword: String, count: Int) async throws -> [MusicSong] {
        try await api.request([MusicSong].self, operation: "scene", keyword: keyword, limit: count, refresh: true)
    }
    func playlistTracks(playlistID: String, count: Int) async throws -> [MusicSong] {
        try await playlistTracks(playlistID: playlistID, source: .qq, count: count)
    }
    func playlistTracks(playlistID: String, source: MusicSource, count: Int) async throws -> [MusicSong] {
        // Real collection membership is not limited by the display page size.
        try await api.request([MusicSong].self, operation: "playlist", platform: source.rawValue, identity: playlistID, limit: 100, refresh: true)
    }
    func toplist(_ chartName: String, count: Int) async throws -> [MusicSong] {
        try await api.request([MusicSong].self, operation: "chart", keyword: chartName, limit: count, refresh: true)
    }
}
