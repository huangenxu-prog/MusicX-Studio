import Foundation

struct MusicCatalogSearchResponse: Sendable {
    let source: MusicSource
    let songs: [MusicSong]
    let errorMessage: String?
}

/// Central search coordinator for the resource library. It streams each provider's
/// result as it completes so the existing search screen can keep its progressive UI.
struct MusicCatalogSearchEngine {
    private let provider: any MusicCatalogSearchProvider

    init(provider: any MusicCatalogSearchProvider = StudioCloudCatalogProvider()) {
        self.provider = provider
    }

    func search(
        keyword: String,
        sources: [MusicSource]
    ) -> AsyncStream<MusicCatalogSearchResponse> {
        let query = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        let provider = self.provider

        return AsyncStream { continuation in
            let task = Task {
                await withTaskGroup(of: MusicCatalogSearchResponse.self) { group in
                    for source in sources {
                        group.addTask {
                            do {
                                let count = source == .netease ? 100 : (source == .kugou ? 30 : 50)
                                let songs = try await provider.search(
                                    keyword: query,
                                    source: source,
                                    page: 1,
                                    count: count,
                                    albumOnly: false,
                                    useNativeNetEase: source == .netease
                                )
                                return MusicCatalogSearchResponse(
                                    source: source,
                                    songs: songs,
                                    errorMessage: nil
                                )
                            } catch {
                                MusicSourceDiagnostics.shared.record(
                                    event: "search",
                                    source: source.rawValue,
                                    provider: provider.identifier,
                                    duration: 0,
                                    result: "failed",
                                    detail: error.localizedDescription
                                )
                                return MusicCatalogSearchResponse(
                                    source: source,
                                    songs: [],
                                    errorMessage: error.localizedDescription
                                )
                            }
                        }
                    }

                    for await response in group {
                        guard !Task.isCancelled else { break }
                        continuation.yield(response)
                    }
                }
                continuation.finish()
            }

            continuation.onTermination = { @Sendable _ in
                task.cancel()
            }
        }
    }


    func search(keyword: String, source: MusicSource, page: Int = 1, count: Int = 20, albumOnly: Bool = false, useNativeNetEase: Bool = false) async throws -> [MusicSong] {
        try await provider.search(
            keyword: keyword,
            source: source,
            page: page,
            count: count,
            albumOnly: albumOnly,
            useNativeNetEase: useNativeNetEase
        )
    }

    func categoryTracks(keyword: String, count: Int = 50) async throws -> [MusicSong] {
        try await StudioContentAPI().request([MusicSong].self, operation: "genre", keyword: keyword, limit: count, refresh: true)
    }

    func searchPlaylists(keyword: String, count: Int = 10) async throws -> [MusicPlaylist] {
        try await provider.searchPlaylists(keyword: keyword, count: count)
    }

    func featuredPlaylists(count: Int = 30, forceRefresh: Bool = false) async throws -> [MusicPlaylist] {
        if provider is StudioCloudCatalogProvider { return try await provider.featuredPlaylists(count: count) }
        let key = "catalog-featured-v2|\(count)"
        let cached: MusicCatalogStore.Snapshot<[MusicPlaylist]>? = await MusicCatalogStore.shared.snapshot(for: key)
        if let cached, !cached.needsRefresh, !forceRefresh { return cached.value }
        do {
            let fresh = try await provider.featuredPlaylists(count: count)
            guard !fresh.isEmpty else { return cached?.value ?? [] }
            await MusicCatalogStore.shared.save(fresh, for: key, refreshAfter: 12 * 60 * 60)
            return fresh
        } catch {
            if let cached { return cached.value }
            throw error
        }
    }

    func dailyRecommendedSongs(count: Int = 30) async throws -> [MusicSong] {
        try await provider.dailyRecommendedSongs(count: count)
    }

    func qqDailyRecommendedSongs(count: Int = 30) async throws -> [MusicSong] {
        try await provider.qqDailyRecommendedSongs(count: count)
    }

    func playlistTracks(keyword: String, count: Int = 50, forceRefresh: Bool = false) async throws -> [MusicSong] {
        if provider is StudioCloudCatalogProvider { return try await provider.playlistTracks(keyword: keyword, count: count) }
        let key = "catalog-playlist-keyword-v2|\(keyword)|\(count)"
        let cached: MusicCatalogStore.Snapshot<[MusicSong]>? = await MusicCatalogStore.shared.snapshot(for: key)
        if let cached, !cached.needsRefresh, !forceRefresh { return cached.value }
        do {
            let fresh = try await provider.playlistTracks(keyword: keyword, count: count)
            guard !fresh.isEmpty else { return cached?.value ?? [] }
            await MusicCatalogStore.shared.save(fresh, for: key, refreshAfter: 6 * 60 * 60)
            return fresh
        } catch {
            if let cached { return cached.value }
            throw error
        }
    }

    func playlistTracks(playlistID: String, count: Int = 50) async throws -> [MusicSong] {
        try await provider.playlistTracks(playlistID: playlistID, count: count)
    }

    func playlistTracks(playlistID: String, source: MusicSource, count: Int = 50, forceRefresh: Bool = false) async throws -> [MusicSong] {
        if provider is StudioCloudCatalogProvider { return try await provider.playlistTracks(playlistID: playlistID, source: source, count: count) }
        let key = "catalog-playlist-tracks-v2|\(source.rawValue)|\(playlistID)|\(count)"
        let cached: MusicCatalogStore.Snapshot<[MusicSong]>? = await MusicCatalogStore.shared.snapshot(for: key)
        if let cached, !cached.needsRefresh, !forceRefresh { return cached.value }
        do {
            let fresh = try await provider.playlistTracks(playlistID: playlistID, source: source, count: count)
            guard !fresh.isEmpty else { return cached?.value ?? [] }
            await MusicCatalogStore.shared.save(fresh, for: key, refreshAfter: 6 * 60 * 60)
            return fresh
        } catch {
            if let cached { return cached.value }
            throw error
        }
    }

    // Rankings refresh every two hours. A failed refresh keeps the last valid snapshot.
    func toplist(_ chartName: String, count: Int = 50, forceRefresh: Bool = false) async throws -> [MusicSong] {
        if provider is StudioCloudCatalogProvider { return try await provider.toplist(chartName, count: count) }
        let key = "catalog-chart-v4|\(chartName)|\(count)"
        let cached: MusicCatalogStore.Snapshot<[MusicSong]>? =
            await MusicCatalogStore.shared.snapshot(for: key)
        let started = Date()
        func report(_ result: String, _ detail: String) {
            MusicSourceDiagnostics.shared.record(event: "catalog-refresh", source: "merged", provider: chartName, duration: Date().timeIntervalSince(started), result: result, detail: detail)
        }
        if let cached, !cached.needsRefresh, !forceRefresh {
            report("cache-hit", "count=\(cached.value.count)")
            return cached.value
        }
        report("request-start", "force=\(forceRefresh) oldCount=\(cached?.value.count ?? 0)")
        do {
            let fresh = try await provider.toplist(chartName, count: count)
            guard !fresh.isEmpty else {
                report(cached == nil ? "empty" : "cache-fallback", "reason=empty count=\(cached?.value.count ?? 0)")
                return cached?.value ?? []
            }
            let unchanged = cached?.value.map(\.id) == fresh.map(\.id)
            report(unchanged ? "network-unchanged" : "network-changed", "oldCount=\(cached?.value.count ?? 0) newCount=\(fresh.count)")
            await MusicCatalogStore.shared.save(fresh, for: key, refreshAfter: 2 * 60 * 60)
            return fresh
        } catch {
            report(cached == nil ? "failed" : "cache-fallback", "reason=error count=\(cached?.value.count ?? 0) code=\((error as NSError).code)")
            if let cached { return cached.value }
            throw error
        }
    }

}
