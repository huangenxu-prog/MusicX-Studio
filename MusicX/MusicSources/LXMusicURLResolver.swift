import Foundation

private final class PlaybackProviderFallbackState {
    static let shared = PlaybackProviderFallbackState()

    private let lock = NSLock()
    private var failedProviders: [String: Set<String>] = [:]

    private init() {}

    private func key(for song: MusicSong, quality: MusicQuality) -> String {
        "\(song.source.rawValue)|\(song.sourceID)|\(quality.rawValue)"
    }

    func recordFailure(providerID: String, song: MusicSong, quality: MusicQuality) {
        lock.lock()
        failedProviders[key(for: song, quality: quality), default: []].insert(providerID)
        lock.unlock()
    }

    /// Returns true when a previous failed-provider session was cleared.
    func reset(song: MusicSong, quality: MusicQuality) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return failedProviders.removeValue(forKey: key(for: song, quality: quality)) != nil
    }
}

/// Cloud URL cache and fresh-resolution adapter; never runs local suppliers.
struct LXMusicURLResolver: MusicURLResolving, @unchecked Sendable {
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func resolve(song: MusicSong, quality: MusicQuality = .high) async throws -> URL {
        try await resolve(song: song, quality: quality, useCache: true)
    }

    private func resourceCacheKey(for song: MusicSong, quality: MusicQuality) -> String {
        "studio-playback-resource-v1|\(song.source.rawValue)|\(song.sourceID)|\(quality.rawValue)"
    }

    private func resolve(song: MusicSong, quality: MusicQuality, useCache: Bool) async throws -> URL {
        let cacheKey = resourceCacheKey(for: song, quality: quality)
        if useCache,
           let cached: ResolvedMusicResource = await MusicCache.shared.value(
                for: cacheKey, as: ResolvedMusicResource.self
           ), cached.providerID == "studio-server" {
            MusicSourceDiagnostics.shared.record(
                event: "resolve", source: song.source.rawValue,
                provider: cached.providerID, duration: 0, result: "cache_hit"
            )
            return cached.url
        }

        let resource = try await MusicResourceEngine(session: session)
            .resolveResource(song: song, quality: quality)
        await MusicCache.shared.insert(resource, for: cacheKey, ttl: 20)
        return resource.url
    }

    /// Clear per-track provider exclusions when the user explicitly starts
    /// that track again. Keep a valid prefetch cache when no failure was recorded.
    func resetPlaybackFallbackState(for song: MusicSong, quality: MusicQuality = .high) async {
        if PlaybackProviderFallbackState.shared.reset(song: song, quality: quality) {
            await MusicCache.shared.removeValue(for: resourceCacheKey(for: song, quality: quality))
        }
    }

    /// Discard the failed URL and request a fresh address from Studio.
    func resolveFresh(song: MusicSong, quality: MusicQuality = .high) async throws -> URL {
        let cacheKey = resourceCacheKey(for: song, quality: quality)
        let previousResource: ResolvedMusicResource? = await MusicCache.shared.value(
            for: cacheKey, as: ResolvedMusicResource.self
        )
        await MusicCache.shared.removeValue(for: cacheKey)

        if let previousResource {
            PlaybackProviderFallbackState.shared.recordFailure(
                providerID: previousResource.providerID,
                song: song,
                quality: quality
            )
        }
        let resource = try await MusicResourceEngine(session: session).resolveResource(
            song: song,
            quality: quality
        )
        await MusicCache.shared.insert(resource, for: cacheKey, ttl: 20)
        MusicSourceDiagnostics.shared.record(
            event: "playback-url-refresh",
            source: song.source.rawValue,
            provider: resource.providerID,
            duration: 0,
            result: "server_refreshed",
            detail: previousResource.map { "previous_provider=\($0.providerID)" }
        )
        return resource.url
    }

}
