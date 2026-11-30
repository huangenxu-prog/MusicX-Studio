import Foundation

private struct StudioQualityUnavailable: Error {
    let detail: String
}

private struct StudioNativeAudioProvider: MusicResourceProvider {
    let identifier = "studio-server"
    let displayName = "Studio 服务端解析"
    let session: URLSession

    private struct StudioPlaybackFailure: Decodable { let detail: String }
    private struct Reply: Decodable {
        let url: URL
        let track_id: String
        let resolved_source: String
        let bitrate: Int?
        let quality: String?
        let expires_in: Int
    }

    func resolve(song: MusicSong, quality: MusicQuality) async throws -> ResolvedMusicResource? {
        let supported: [MusicSource] = [.netease, .qq, .kuwo, .kugou]
        let raw = UserDefaults.standard.string(forKey: "studioServer") ?? StudioServer.defaultAddress
        let configuredAddress = raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? StudioServer.defaultAddress : raw
        guard supported.contains(song.source),
              let server = StudioServer(configuredAddress, session: session),
              song.sourceID.range(of: song.source == .netease ? "^[1-9][0-9]{0,18}$" : "^[A-Za-z0-9_-]{1,128}$", options: .regularExpression) != nil
        else { return nil }

        let endpoint = server.base.appendingPathComponent("api/v1/playback").appendingPathComponent(song.source.rawValue).appendingPathComponent(song.sourceID)
        guard var target = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else { return nil }
        do {
            target.queryItems = [
                URLQueryItem(name: "quality", value: quality.rawValue),
                URLQueryItem(name: "title", value: song.title),
                URLQueryItem(name: "artist", value: song.artist)
            ]
            target.queryItems?.append(contentsOf: [
                URLQueryItem(name: "album", value: song.album ?? ""),
                URLQueryItem(name: "album_id", value: song.albumID ?? ""),
                URLQueryItem(name: "duration", value: String(song.duration ?? 0))
            ])
            if song.source == .qq {
                if let number = song.songId { target.queryItems?.append(URLQueryItem(name: "song_number", value: String(number))) }
                if let mid = song.strMediaMid { target.queryItems?.append(URLQueryItem(name: "media_mid", value: mid)) }
                if let mid = song.albumMid { target.queryItems?.append(URLQueryItem(name: "album_mid", value: mid)) }
            }
            if song.source == .kugou, let hash = song.hash {
                target.queryItems?.append(URLQueryItem(name: "track_hash", value: hash))
            }
        }
        guard let url = target.url else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard http.statusCode == 200 else {
            let failure = try? JSONDecoder().decode(StudioPlaybackFailure.self, from: data)
            let detail = failure?.detail ?? "Studio 服务端 HTTP \(http.statusCode)"
            // Only a missing address for this particular tier allows a lower
            // tier on the same track. Never retry explicit authorization errors.
            if http.statusCode == 404 && failure?.detail == "当前没有授权播放地址" {
                throw StudioQualityUnavailable(detail: detail)
            }
            throw MusicSourceError.noPlayableURL(source: song.source, details: detail)
        }
        let reply = try JSONDecoder().decode(Reply.self, from: data)
        guard reply.track_id == song.sourceID, reply.resolved_source == song.source.rawValue,
              reply.expires_in >= 0, reply.expires_in <= 300,
              let components = URLComponents(url: reply.url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              components.user == nil, components.password == nil,
              components.port == nil || components.port == (scheme == "http" ? 80 : 443),
              let host = components.host?.lowercased(), host != server.base.host?.lowercased(),
              components.fragment == nil, host.contains("."),
              !host.hasSuffix(".local"), !host.hasSuffix(".internal"), !host.hasSuffix(".localhost"),
              host.range(of: "^[0-9.]+$", options: .regularExpression) == nil
        else { return nil }
        guard let actualQuality = reply.quality, MusicQuality(rawValue: actualQuality) != nil else { return nil }
        return ResolvedMusicResource(url: reply.url, providerID: identifier, providerName: displayName, expiresIn: reply.expires_in, actualQuality: actualQuality)
    }
}

/// The middle layer between the player-facing resolver and external supplier libraries.
/// It intentionally does not own playback URL caching; MusicCache remains in the
/// existing LXMusicURLResolver compatibility boundary.
struct MusicResourceEngine {
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func resolve(song: MusicSong, quality: MusicQuality) async throws -> URL {
        let resource = try await resolveResource(song: song, quality: quality)
        return resource.url
    }

    /// Resolve a resource while excluding providers whose last returned stream
    /// was rejected by AVPlayer for this same track.
    func resolveResource(
        song: MusicSong,
        quality: MusicQuality
    ) async throws -> ResolvedMusicResource {
        // Bound the complete operation, including every permitted quality tier.
        // URLRequest's timeout alone is not a total resolution deadline.
        try await withThrowingTaskGroup(of: ResolvedMusicResource.self) { group in
            group.addTask {
                try await self.resolveWithinBudget(song: song, quality: quality)
            }
            group.addTask {
                try await Task.sleep(for: .seconds(20))
                throw URLError(.timedOut)
            }
            defer { group.cancelAll() }
            guard let result = try await group.next() else { throw CancellationError() }
            return result
        }
    }

    private func resolveWithinBudget(song: MusicSong, quality: MusicQuality) async throws -> ResolvedMusicResource {
        // No local playback fallback. Retry uses the same Studio server.
        let provider = StudioNativeAudioProvider(session: session)
        let started = Date()
        do {
            let candidates = quality.automaticCandidates(advertised: song.advertisedQualities)
            var unavailable = "Studio 服务端未返回可用地址"
            for requestedQuality in candidates {
                try Task.checkCancellation()
                do {
                    guard let resource = try await provider.resolve(song: song, quality: requestedQuality),
                          Self.isValidStreamURL(resource.url) else {
                        throw MusicSourceError.invalidResponse("Studio 播放地址无效")
                    }
                    try Task.checkCancellation()
                    MusicSourceDiagnostics.shared.record(
                        event: "resource-provider", source: song.source.rawValue,
                        provider: resource.providerID, duration: Date().timeIntervalSince(started),
                        result: "server_selected", detail: "track_id=\(song.sourceID); requested=\(requestedQuality.rawValue); actual=\(resource.actualQuality ?? "unknown")"
                    )
                    return resource
                } catch let failure as StudioQualityUnavailable {
                    unavailable = failure.detail
                    // Lower advertised tier only; no provider substitution.
                    continue
                }
            }
            throw MusicSourceError.noPlayableURL(source: song.source, details: unavailable)
        } catch {
            MusicSourceDiagnostics.shared.record(
                event: "resource-provider", source: song.source.rawValue,
                provider: provider.identifier, duration: Date().timeIntervalSince(started),
                result: Task.isCancelled ? "cancelled" : "server_failed",
                detail: "track_id=\(song.sourceID); \(error.localizedDescription)"
            )
            throw error
        }
    }

    private static func isValidStreamURL(_ url: URL) -> Bool {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host,
              !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              components.user == nil,
              components.password == nil,
              !url.absoluteString.contains(where: { $0.isWhitespace }) else {
            return false
        }
        return true
    }
}
