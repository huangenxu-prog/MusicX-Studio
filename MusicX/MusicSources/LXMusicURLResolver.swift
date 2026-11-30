import Foundation

/// Only this actor manages temporary playback URL leases. No persistent audio
/// URLs, no local supplier dispatch, no cross-platform track substitution.
actor StudioPlaybackAddresses {
    static let shared = StudioPlaybackAddresses()
    private struct Lease {
        let url: URL
        let usableUntil: Date
    }
    private struct Flight {
        let id: UUID
        let task: Task<ResolvedMusicResource, Error>
    }
    private var leases: [String: Lease] = [:]
    private var flights: [String: Flight] = [:]
    private func key(_ song: MusicSong, _ quality: MusicQuality) -> String {
        let host = UserDefaults.standard.string(forKey: "studioServer") ?? StudioServer.defaultAddress
        return [host,song.source.rawValue,song.sourceID,quality.rawValue].joined(separator: "|")
    }
    func address(song: MusicSong, quality: MusicQuality, fresh: Bool, session: URLSession) async throws -> URL {
        let key = key(song, quality)
        leases = leases.filter { $0.value.usableUntil > Date() }
        if fresh {
            leases[key] = nil
            flights[key]?.task.cancel()
            flights[key] = nil
        } else if let lease = leases[key] { return lease.url }
        if let flight = flights[key] {
            let value = try await flight.task.value
            try Task.checkCancellation()
            return value.url
        }
        let id = UUID()
        let task = Task {
            try await MusicResourceEngine(session: session).resolveResource(song: song, quality: quality)
        }
        flights[key] = Flight(id: id, task: task)
        defer { if flights[key]?.id == id { flights[key] = nil } }
        let resource = try await task.value
        guard flights[key]?.id == id else { throw CancellationError() }
        // Unknown expiry is a short speculative lease, never a claimed CDN TTL.
        let seconds = resource.expiresIn ?? 0
        let lifetime = seconds > 0 ? max(0, seconds - 5) : 15
        if lifetime > 0 { leases[key] = Lease(url: resource.url, usableUntil: Date().addingTimeInterval(Double(lifetime))) }
        try Task.checkCancellation()
        return resource.url
    }
    func invalidate(song: MusicSong, quality: MusicQuality) {
        leases[key(song,quality)] = nil
    }
}

/// Compatibility name for existing UI call sites. Implementation is exclusively
/// Studio cloud URL acquisition; LX runs only on the server.
struct LXMusicURLResolver: MusicURLResolving, @unchecked Sendable {
    private let session: URLSession
    init(session: URLSession = .shared) { self.session = session }
    func resolve(song: MusicSong, quality: MusicQuality = .high) async throws -> URL {
        try await StudioPlaybackAddresses.shared.address(song: song, quality: quality, fresh: false, session: session)
    }
    func resolveFresh(song: MusicSong, quality: MusicQuality = .high) async throws -> URL {
        try await StudioPlaybackAddresses.shared.address(song: song, quality: quality, fresh: true, session: session)
    }
    func resetPlaybackFallbackState(for song: MusicSong, quality: MusicQuality = .high) async {
        // No client-side provider state exists.
    }
}
