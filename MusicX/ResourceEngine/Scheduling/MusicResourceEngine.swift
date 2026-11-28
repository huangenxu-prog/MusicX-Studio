import Foundation

private final class ResourceProviderPerformance {
    static let shared = ResourceProviderPerformance()

    private struct Attempt: Codable {
        let succeeded: Bool
        let durationMilliseconds: Int
        let timestamp: Date
    }

    private let lock = NSLock()
    private let storageKey = "musicx.resource-provider-performance.v1"
    private var attempts: [String: [Attempt]]

    private init() {
        if let data = UserDefaults.standard.data(forKey: storageKey),
           let saved = try? JSONDecoder().decode([String: [Attempt]].self, from: data) {
            attempts = saved
        } else {
            attempts = [:]
        }
    }

    func record(identifier: String, succeeded: Bool, duration: TimeInterval) {
        lock.lock()
        defer { lock.unlock() }

        let cutoff = Date().addingTimeInterval(-30 * 24 * 60 * 60)
        var recent = (attempts[identifier] ?? []).filter { $0.timestamp > cutoff }
        recent.append(Attempt(
            succeeded: succeeded,
            durationMilliseconds: max(0, Int(duration * 1_000)),
            timestamp: Date()
        ))
        attempts[identifier] = Array(recent.suffix(30))
        if let data = try? JSONEncoder().encode(attempts) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }

    func score(identifier: String, baseline: Int) -> Int {
        lock.lock()
        defer { lock.unlock() }

        let cutoff = Date().addingTimeInterval(-30 * 24 * 60 * 60)
        let recent = (attempts[identifier] ?? []).filter { $0.timestamp > cutoff }
        guard !recent.isEmpty else { return baseline }

        let successRate = Double(recent.filter(\.succeeded).count) / Double(recent.count)
        let averageLatency = Double(recent.map(\.durationMilliseconds).reduce(0, +)) / Double(recent.count)
        return Int(successRate * 100 - min(averageLatency / 150, 30) + Double(baseline))
    }
}

/// Per-provider circuit breaker. A no-match response is healthy: it means the
/// supplier answered successfully but did not have this track.
private final class ResourceProviderCircuitBreaker {
    static let shared = ResourceProviderCircuitBreaker()

    private struct State {
        var consecutiveFailures = 0
        var openedUntil: Date?
        var halfOpenProbeInFlight = false
    }

    private let lock = NSLock()
    private var states: [String: State] = [:]
    private let failureThreshold = 3
    private let cooldown: TimeInterval = 60

    private init() {}

    func shouldAttempt(_ identifier: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        guard var state = states[identifier] else { return true }
        guard let openedUntil = state.openedUntil else { return true }
        guard Date() >= openedUntil else { return false }
        guard !state.halfOpenProbeInFlight else { return false }

        state.halfOpenProbeInFlight = true
        states[identifier] = state
        return true
    }

    func recordHealthy(_ identifier: String) {
        lock.lock()
        states[identifier] = State()
        lock.unlock()
    }

    func recordFailure(_ identifier: String) {
        lock.lock()
        defer { lock.unlock() }

        var state = states[identifier] ?? State()
        if state.openedUntil != nil && state.halfOpenProbeInFlight {
            state.consecutiveFailures = failureThreshold
        } else {
            state.consecutiveFailures += 1
        }
        state.halfOpenProbeInFlight = false
        if state.consecutiveFailures >= failureThreshold {
            state.openedUntil = Date().addingTimeInterval(cooldown)
        }
        states[identifier] = state
    }

    /// A single song's URL may be expired, region-blocked, or unavailable even
    /// while the provider itself is healthy. Release a half-open probe slot
    /// without counting that resource-specific failure against the provider.
    func recordResourceFailure(_ identifier: String) {
        lock.lock()
        defer { lock.unlock() }
        guard var state = states[identifier], state.halfOpenProbeInFlight else { return }
        state.halfOpenProbeInFlight = false
        states[identifier] = state
    }
}

/// Cross-platform fallback is isolated from the source-native providers.
/// It searches by title and artist and resolves using the matched platform's own ID.
private struct CrossPlatformFallbackProvider: MusicResourceProvider {
    let identifier = "cross-platform-matched-fallback"
    let displayName = "跨平台匹配备用音源"
    let session: URLSession
    let excludedURLIDs: Set<String>

    func resolve(song: MusicSong, quality: MusicQuality) async throws -> ResolvedMusicResource? {
        guard let url = try await LXMusicURLResolver(session: session)
            .resolveCrossPlatformFallback(song: song, quality: quality, excludedURLIDs: excludedURLIDs) else {
            return nil
        }
        return ResolvedMusicResource(url: url, providerID: LXMusicURLResolver.fallbackURLID(url), providerName: displayName)
    }
}

/// Resolve a track through every imported LX script that advertises its platform.
/// The script library remains user-managed; importing or removing scripts requires no rebuild.
private struct ImportedLXSourceProvider: MusicResourceProvider {
    let identifier = "imported-lx-scripts"
    let displayName = "已导入洛雪音源"
    let excludedScriptIDs: Set<String>
    let excludedURLIDs: Set<String>

    func resolve(song: MusicSong, quality: MusicQuality) async throws -> ResolvedMusicResource? {
        let platform: String
        switch song.source {
        case .qq: platform = "tx"
        case .netease: platform = "wy"
        case .kuwo: platform = "kw"
        case .kugou: platform = "kg"
        default: return nil
        }

        let scripts = await MainActor.run { () -> [(String, String)] in
            var scripts: [(String, String)] = []
            let library = try? LXSourceLibrary()
            if let url = Bundle.main.url(forResource: "BundledLXSources", withExtension: "json"),
               let data = try? Data(contentsOf: url),
               let bundled = try? JSONDecoder().decode([BundledLXScript].self, from: data) {
                for source in bundled {
                    if library?.enabledPlatforms(id: source.id).contains(platform) ?? true {
                        scripts.append((source.id, source.contents))
                    }
                }
            }
            // Re-read approval and per-platform checkboxes each time; changing
            // a checkbox takes effect on the next resolution, without rebuilding.
            if let library {
                for id in library.approvedIDs.sorted() {
                    guard library.enabledPlatforms(id: id).contains(platform) else { continue }
                    if let script = try? library.load(id: id) {
                        scripts.append((id, script))
                    }
                }
            }
            return scripts
        }
        guard !scripts.isEmpty else {
            MusicSourceDiagnostics.shared.record(
                event: "lx-imported-inventory", source: song.source.rawValue,
                provider: identifier, duration: 0, result: "empty",
                detail: "No imported JS files in this app's ApplicationSupport/LXCustomSources"
            )
            return nil
        }
        MusicSourceDiagnostics.shared.record(
            event: "lx-imported-inventory", source: song.source.rawValue,
            provider: identifier, duration: 0, result: "loaded",
            detail: "scripts=\(scripts.count); platform=\(platform); track_id_present=\(!song.sourceID.isEmpty)"
        )

        // Each JSContext is confined to the main actor. Network callbacks can
        // complete independently; the first valid URL wins and remaining tasks
        // are cancelled. Script failures never disable other imported sources.
        return try await withThrowingTaskGroup(of: ResolvedMusicResource?.self) { group in
            for (id, script) in scripts {
                guard !excludedScriptIDs.contains("lx:\(id):\(platform)") else { continue }
                group.addTask { @MainActor in
                    do {
                        try Task.checkCancellation()
                        let host = try LXSourceScriptHost(script: script)
                        let ready = await host.awaitRegistration(timeout: 8)
                        guard ready else {
                            MusicSourceDiagnostics.shared.record(
                                event: "lx-imported-registration", source: song.source.rawValue,
                                provider: "lx:\(id):\(platform)", duration: 0,
                                result: "not_ready",
                                detail: "js_error=\(host.lastError ?? "none")"
                            )
                            return nil
                        }
                        guard let metadata = host.registeredSources[platform] as? [String: Any] else {
                            MusicSourceDiagnostics.shared.record(
                                event: "lx-imported-registration", source: song.source.rawValue,
                                provider: "lx:\(id):\(platform)", duration: 0,
                                result: "unsupported_platform",
                                detail: "registered=\(host.registeredSources.keys.sorted().joined(separator: ","))"
                            )
                            return nil
                        }
                        MusicSourceDiagnostics.shared.record(
                            event: "lx-imported-registration", source: song.source.rawValue,
                            provider: "lx:\(id):\(platform)", duration: 0,
                            result: "supported",
                            detail: "qualities=\((metadata["qualitys"] as? [String] ?? []).joined(separator: ","))"
                        )
                        let qualities = metadata["qualitys"] as? [String] ?? []
                        let requested = quality.lxQuality(supported: qualities)
                        let info: [String: Any] = [
                            "songmid": song.sourceID,
                            "id": song.sourceID,
                            "name": song.title,
                            "singer": song.artist,
                            "albumName": song.album ?? "",
                            "interval": Int(song.duration ?? 0),
                            "hash": song.hash ?? song.sourceID,
                            "albumId": song.albumID ?? ""
                        ]
                        let url = try await host.resolve(
                            source: platform, musicInfo: info, quality: requested, timeout: 15
                        )
                        try Task.checkCancellation()
                        guard !excludedURLIDs.contains(LXMusicURLResolver.fallbackURLID(url)) else {
                            return nil
                        }
                        return ResolvedMusicResource(
                            url: url, providerID: "lx:\(id):\(platform)",
                            providerName: "洛雪导入音源"
                        )
                    } catch {
                        if Task.isCancelled || error is CancellationError { return nil }
                        MusicSourceDiagnostics.shared.record(
                            event: "lx-imported-resolve", source: song.source.rawValue,
                            provider: "lx:\(id):\(platform)", duration: 0,
                            result: "failed", detail: error.localizedDescription
                        )
                        return nil
                    }
                }
            }
            while let candidate = try await group.next() {
                if let candidate {
                    group.cancelAll()
                    return candidate
                }
            }
            return nil
        }
    }
}

private struct BundledLXScript: Decodable {
    let id: String
    let contents: String
}

/// Optional Studio server resolver. Existing native NetEase contract remains
/// standard quality; other platforms require a server-authorized exact quality.
private struct StudioNativeAudioProvider: MusicResourceProvider {
    let identifier = "studio-server"
    let displayName = "Studio 服务端解析"
    let session: URLSession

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
        if song.source != .netease {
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
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 22)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard http.statusCode == 200 else {
            throw MusicSourceError.invalidResponse("Studio 服务端 HTTP \(http.statusCode)")
        }
        let reply = try JSONDecoder().decode(Reply.self, from: data)
        guard reply.track_id == song.sourceID, reply.resolved_source == song.source.rawValue,
              reply.expires_in >= 0, reply.expires_in <= 300,
              let components = URLComponents(url: reply.url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "https",
              components.user == nil, components.password == nil,
              components.port == nil || components.port == 443,
              let host = components.host?.lowercased(), host != server.base.host?.lowercased(),
              components.fragment == nil, host.contains("."),
              !host.hasSuffix(".local"), !host.hasSuffix(".internal"), !host.hasSuffix(".localhost"),
              host.range(of: "^[0-9.]+$", options: .regularExpression) == nil
        else { return nil }
        if song.source == .netease {
            guard let bitrate = reply.bitrate, (120000...140000).contains(bitrate),
                  host.hasSuffix(".music.126.net") || host.hasSuffix(".music.163.com") else { return nil }
        } else {
            guard reply.quality == quality.rawValue else { return nil }
        }
        return ResolvedMusicResource(url: reply.url, providerID: identifier, providerName: displayName)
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

    /// Local playback helpers disabled in the Studio app.
    func resolveImportedLX(song: MusicSong, quality: MusicQuality, excludedURLIDs: Set<String> = []) async throws -> URL? { nil }

    func resolveMatchedNetEase(song: MusicSong, quality: MusicQuality, excludedURLIDs: Set<String> = []) async -> URL? { nil }

    func resolve(song: MusicSong, quality: MusicQuality) async throws -> URL {
        let resource = try await resolveResource(song: song, quality: quality)
        return resource.url
    }

    /// Resolve a resource while excluding providers whose last returned stream
    /// was rejected by AVPlayer for this same track.
    func resolveResource(
        song: MusicSong,
        quality: MusicQuality,
        excludingProviderIDs: Set<String> = []
    ) async throws -> ResolvedMusicResource {
        // No local playback fallback. Retry uses the same Studio server.
        let provider = StudioNativeAudioProvider(session: session)
        let started = Date()
        do {
            let requestedQuality: MusicQuality = song.source == .netease ? .standard : quality
            guard let resource = try await provider.resolve(song: song, quality: requestedQuality),
                  Self.isValidStreamURL(resource.url) else {
                throw MusicSourceError.noPlayableURL(source: song.source, details: "Studio 服务端未返回可用地址")
            }
            try Task.checkCancellation()
            MusicSourceDiagnostics.shared.record(
                event: "resource-provider", source: song.source.rawValue,
                provider: resource.providerID, duration: Date().timeIntervalSince(started),
                result: "server_selected", detail: "track_id=\(song.sourceID); quality=\(requestedQuality.rawValue)"
            )
            return resource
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

    /// HTTP 4xx responses from a stream URL are usually song-, region-, or
    /// entitlement-specific. They should trigger fallback for this track, but
    /// must not disable the whole provider for unrelated tracks.
    private static func shouldTripCircuitBreaker(for error: Error) -> Bool {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .cancelled:
                return false
            case .timedOut, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed,
                 .networkConnectionLost, .notConnectedToInternet, .secureConnectionFailed,
                 .cannotLoadFromNetwork:
                return true
            default:
                break
            }
        }

        let message = error.localizedDescription.lowercased()
        if let marker = message.range(of: "http ") {
            let statusText = message[marker.upperBound...].prefix(3)
            if let status = Int(statusText), (400..<500).contains(status), status != 429 {
                return false
            }
        }
        if message.contains("播放地址返回了 html/json")
            || message.contains("播放地址返回了非音频内容")
            || message.contains("播放流响应为空") {
            return false
        }
        return true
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
