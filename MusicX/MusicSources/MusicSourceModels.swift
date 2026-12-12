import Foundation

enum MusicSource: String, Codable, CaseIterable, Identifiable, Sendable {
    case netease = "wy"
    case qq = "tx"
    case kuwo = "kw"
    case kugou = "kg"
    case migu = "mg"
    case qishui = "qs"
    case youtubeMusic = "ytm"
    case youtube = "yt"
    case spotify = "sp"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .netease: "网易云音乐"
        case .qq: "QQ音乐"
        case .kuwo: "酷我音乐"
        case .kugou: "酷狗音乐"
        case .migu: "咪咕音乐"
        case .qishui: "汽水音乐"
        case .youtubeMusic: "YouTube Music"
        case .youtube: "YouTube"
        case .spotify: "Spotify"
        }
    }
}

enum MusicQuality: String, CaseIterable, Identifiable, Sendable {
    case standard = "128k"
    case high = "320k"
    case lossless = "flac"
    case hires = "flac24bit"

    var id: String { rawValue }

    /// Automatic quality ceiling: never invent an advertised high-quality tier.
    func automaticCandidates(advertised: Set<String>) -> [MusicQuality] {
        let tiers: [MusicQuality]
        switch self {
        case .hires, .lossless: tiers = [.lossless, .high]
        case .high: tiers = [.high]
        case .standard: tiers = []
        }
        return tiers.filter { advertised.contains($0.rawValue) } + [.standard]
    }

    var neteaseLevel: String {
        switch self {
        case .standard: "standard"
        case .high: "exhigh"
        case .lossless: "lossless"
        case .hires: "hires"
        }
    }

    var gdstudioBitrate: String {
        switch self {
        case .standard: "128"
        case .high: "320"
        case .lossless: "740"
        case .hires: "999"
        }
    }

    /// Prefer the user's choice when the JS script advertises it, then
    /// gracefully fall back to a format that the script actually supports.
    /// Scripts with no quality metadata retain the previous 320k default.
    func lxQuality(supported: [String]) -> String {
        guard !supported.isEmpty else { return "320k" }
        let priority: [String]
        switch self {
        case .standard:
            priority = ["128k", "320k", "flac", "flac24bit"]
        case .high:
            priority = ["320k", "128k", "flac", "flac24bit"]
        case .lossless:
            priority = ["flac", "flac24bit", "320k", "128k"]
        case .hires:
            priority = ["flac24bit", "flac", "320k", "128k"]
        }
        return priority.first(where: { supported.contains($0) }) ?? supported[0]
    }
}

/// Describes why a collection appeared in a platform catalog. Search results are
/// deliberately distinct from editorial or platform-recommended collections.
enum MusicPlaylistProvenance: String, Codable, Hashable, Sendable {
    case officialEditorial
    case platformRecommended
    case categoryFeatured
    case searchResult
}

/// A playlist returned by a provider. Playlist IDs are provider-specific.
struct MusicPlaylist: Identifiable, Codable, Hashable, Sendable {
    let source: MusicSource
    let sourceID: String
    let name: String
    let creator: String?
    let description: String?
    let artworkURL: URL?
    let trackCount: Int?
    var provenance: MusicPlaylistProvenance? = nil

    var id: String { "\(source.rawValue):playlist:\(sourceID)" }
}

/// Saved imported playlist data, including its original track ordering.
/// Local renaming is independent of the original platform title.
struct ImportedPlaylistSnapshot: Codable, Identifiable {
    let playlist: MusicPlaylist
    let songs: [MusicSong]
    var customName: String? = nil

    var id: String { playlist.id }
    var displayName: String { customName ?? playlist.name }
    var displayPlaylist: MusicPlaylist {
        MusicPlaylist(source: playlist.source, sourceID: playlist.sourceID,
                      name: displayName, creator: playlist.creator,
                      description: playlist.description, artworkURL: playlist.artworkURL,
                      trackCount: playlist.trackCount, provenance: playlist.provenance)
    }
}

/// Versioned portable metadata backup (no audio files).
struct MusicXBackup: Codable {
    let format: String
    let version: Int
    let createdAt: Date
    let favoriteSongs: [MusicSong]
    let importedPlaylists: [ImportedPlaylistSnapshot]
}

/// Keep only the availability marker; sizes and format-specific hashes are not
/// needed by the player. Unknown nested fields are safely ignored by Codable.
struct MusicQualityMarker: Codable, Hashable, Sendable {}

/// IDs are source-specific. Never pass a QQ mid to a NetEase resolver.
struct MusicSong: Identifiable, Codable, Hashable, Sendable {
    var id: String { "\(source.rawValue):\(sourceID)" }

    let source: MusicSource
    let sourceID: String
    var title: String
    var artist: String
    var album: String?
    var artworkURL: URL?
    var duration: TimeInterval?
    var hash: String?
    var albumID: String?
    var pictureID: String?
    var lyricID: String?
    var copyrightID: String? = nil
    var songId: Int? = nil
    var strMediaMid: String? = nil
    var albumMid: String? = nil
    var qualitys: [String: MusicQualityMarker]? = nil

    var advertisedQualities: Set<String> { Set(qualitys?.keys.map { $0 } ?? []) }
}

enum MusicSourceError: LocalizedError {
    case unsupportedSource(MusicSource)
    case invalidResponse(String)
    case noPlayableURL(source: MusicSource, details: String)

    var errorDescription: String? {
        switch self {
        case .unsupportedSource(let source):
            return "暂不支持 \(source.displayName) 的播放解析"
        case .invalidResponse(let message):
            return "音源返回数据格式错误：\(message)"
        case .noPlayableURL(let source, let details):
            return "\(source.displayName) 暂时无法获取播放地址。\(details)"
        }
    }
}

protocol MusicURLResolving {
    func resolve(song: MusicSong, quality: MusicQuality) async throws -> URL
}


// Deterministic chart fusion: preserve each provider's rank, skip duplicates,
// and alternate accepted songs rather than alternating rejected candidates.
enum MusicChartFusion {
    static func merge(netease: [MusicSong], qq: [MusicSong], limit: Int) -> [MusicSong] {
        guard limit > 0 else { return [] }
        let groups = [netease.filter { $0.source == .netease }, qq.filter { $0.source == .qq }]
        var positions = [0, 0]
        var output: [MusicSong] = []
        var seen = Set<String>()
        func normalize(_ value: String) -> String {
            value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
                .filter { $0.isLetter || $0.isNumber }
        }
        while output.count < limit {
            var added = false
            for provider in groups.indices {
                while positions[provider] < groups[provider].count {
                    let song = groups[provider][positions[provider]]
                    positions[provider] += 1
                    let title = normalize(song.title)
                    guard !title.isEmpty, seen.insert(title + "|" + normalize(song.artist)).inserted else { continue }
                    output.append(song)
                    added = true
                    break
                }
                if output.count == limit { break }
            }
            if !added { break }
        }
        return output
    }
}

enum TimedLyrics {
    struct Line: Equatable {
        let time: TimeInterval
        let text: String
    }

    static func seekTarget(_ timestamp: TimeInterval, duration: TimeInterval) -> TimeInterval? {
        guard timestamp.isFinite, duration.isFinite, timestamp >= 0, timestamp < duration else { return nil }
        return timestamp
    }

    static func parse(_ raw: String) -> [Line] {
        let rows = raw.components(separatedBy: .newlines)
        var offset: Double = 0
        for row in rows {
            let tag = row.trimmingCharacters(in: .whitespacesAndNewlines)
            guard tag.lowercased().hasPrefix("[offset:"), tag.hasSuffix("]"),
                  let milliseconds = Double(tag.dropFirst(8).dropLast()), milliseconds.isFinite,
                  abs(milliseconds) <= 86_400_000 else { continue }
            offset = milliseconds / 1000
        }
        var result: [Line] = []
        for row in rows {
            var rest = row.trimmingCharacters(in: .whitespaces)[...]
            var times: [Double] = []
            while rest.first == "[", let end = rest.firstIndex(of: "]") {
                let tag = rest[rest.index(after: rest.startIndex)..<end]
                let parts = tag.split(separator: ":", omittingEmptySubsequences: false)
                guard parts.count == 2, let minutes = Double(parts[0]), let seconds = Double(parts[1]),
                      minutes.isFinite, seconds.isFinite, minutes >= 0, minutes <= 1440,
                      seconds >= 0, seconds < 60 else { break }
                times.append(max(0, minutes * 60 + seconds - offset))
                rest = rest[rest.index(after: end)...]
            }
            let text = rest.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            for time in times { result.append(Line(time: time, text: text)) }
        }
        return result.enumerated().sorted {
            $0.element.time == $1.element.time ? $0.offset < $1.offset : $0.element.time < $1.element.time
        }.map(\.element)
    }
}
