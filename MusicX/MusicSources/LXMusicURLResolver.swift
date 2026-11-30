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
        let task: Task<Void, Never>
        var waiters: [UUID: CheckedContinuation<URL, Error>]
    }
    private var leases: [String: Lease] = [:]
    private var flights: [String: Flight] = [:]
    private func key(_ song: MusicSong, _ quality: MusicQuality) -> String {
        let host = UserDefaults.standard.string(forKey: "studioServer") ?? StudioServer.defaultAddress
        return [host,song.source.rawValue,song.sourceID,quality.rawValue].joined(separator: "|")
    }

    func address(song: MusicSong, quality: MusicQuality, fresh: Bool, session: URLSession) async throws -> URL {
        try Task.checkCancellation()
        let key = key(song, quality)
        leases = leases.filter { $0.value.usableUntil > Date() }
        if fresh {
            leases[key] = nil
            if let old = flights.removeValue(forKey: key) {
                old.task.cancel()
                for waiter in old.waiters.values { waiter.resume(throwing: CancellationError()) }
            }
        } else if let lease = leases[key] { return lease.url }

        let waiterID = UUID()
        let url: URL = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                if var flight = flights[key] {
                    flight.waiters[waiterID] = continuation
                    flights[key] = flight
                    return
                }
                let id = UUID()
                let task = Task {
                    do {
                        let resource = try await MusicResourceEngine(session: session).resolveResource(song: song, quality: quality)
                        complete(key: key, id: id, result: .success(resource))
                    } catch {
                        complete(key: key, id: id, result: .failure(error))
                    }
                }
                flights[key] = Flight(id: id, task: task, waiters: [waiterID: continuation])
            }
        } onCancel: {
            Task { await self.cancelWaiter(key: key, waiterID: waiterID) }
        }
        try Task.checkCancellation()
        return url
    }

    private func cancelWaiter(key: String, waiterID: UUID) {
        guard var flight = flights[key], let waiter = flight.waiters.removeValue(forKey: waiterID) else { return }
        if flight.waiters.isEmpty {
            flights[key] = nil
            flight.task.cancel()
        } else {
            flights[key] = flight
        }
        waiter.resume(throwing: CancellationError())
    }

    private func complete(key: String, id: UUID, result: Result<ResolvedMusicResource, Error>) {
        guard let flight = flights[key], flight.id == id else { return }
        flights[key] = nil
        switch result {
        case .success(let resource):
            let seconds = resource.expiresIn ?? 0
            let lifetime = seconds > 0 ? max(0, seconds - 5) : 15
            if lifetime > 0 { leases[key] = Lease(url: resource.url, usableUntil: Date().addingTimeInterval(Double(lifetime))) }
            for waiter in flight.waiters.values { waiter.resume(returning: resource.url) }
        case .failure(let error):
            for waiter in flight.waiters.values { waiter.resume(throwing: error) }
        }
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
