import Foundation
import CryptoKit

struct StudioItem: Decodable, Identifiable {
    let id: String
    let kind: String
    let title: String
    let artist: String
    let artworkURL: URL?
    let tracks: [MusicSong]?
    let detailID: String?
    let source: MusicSource?
    let song: MusicSong?

    private enum CodingKeys: String, CodingKey { case id, kind, title, artist, artworkURL, tracks, detailID, source }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = try c.decode(String.self, forKey: .kind)
        title = try c.decode(String.self, forKey: .title)
        artist = try c.decode(String.self, forKey: .artist)
        artworkURL = try c.decodeIfPresent(URL.self, forKey: .artworkURL)
        tracks = try c.decodeIfPresent([MusicSong].self, forKey: .tracks)
        detailID = try c.decodeIfPresent(String.self, forKey: .detailID)
        source = (try? c.decodeIfPresent(String.self, forKey: .source)).flatMap(MusicSource.init(rawValue:))
        song = kind == "song" ? try MusicSong(from: decoder) : nil
    }
}

struct StudioSection: Decodable, Identifiable {
    let id: String
    let type: String
    let name: String
    let items: [StudioItem]
}

struct StudioFeed: Decodable {
    let schema: Int
    let cacheTag: String?
    let intentionallyEmpty: Bool?
    let revision: Int
    let sections: [StudioSection]
}

struct StudioServer {
    static let defaultAddress = "https://8.153.96.190"
    let base: URL
    let session: URLSession

    init?(_ raw: String, session: URLSession = .shared) {
        guard let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased() == "https", url.host != nil,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil
        else { return nil }
        self.session = session
        base = url
    }

    private func file(_ key: String) throws -> URL {
        let dir = try FileManager.default.url(for: .cachesDirectory, in: .userDomainMask,
                                             appropriateFor: nil, create: true)
        let hash = SHA256.hash(data: Data((base.absoluteString + "|" + key).utf8))
        return dir.appendingPathComponent("studio-" + hash.map { String(format: "%02x", $0) }.joined())
    }

    private func decode(_ data: Data) throws -> StudioFeed {
        let value = try JSONDecoder().decode(StudioFeed.self, from: data)
        guard value.schema == 1, value.sections.count <= 32,
              value.intentionallyEmpty == true || value.sections.contains(where: { !$0.items.isEmpty }),
              Set(value.sections.map(\.id)).count == value.sections.count,
              value.sections.allSatisfy({ Set($0.items.map(\.id)).count == $0.items.count })
        else { throw URLError(.cannotParseResponse) }
        return value
    }

    func cached() -> StudioFeed? {
        try? decode(Data(contentsOf: file("home")))
    }

    func refresh(previous: StudioFeed?) async throws -> StudioFeed {
        var request = URLRequest(url: base.appendingPathComponent("api/v1/home"))
        request.timeoutInterval = 12
        if let previous {
            let tag = previous.cacheTag ?? "studio-\(previous.revision)"
            request.setValue("\"\(tag)\"", forHTTPHeaderField: "If-None-Match")
        }
        let (data, response) = try await session.data(for: request)
        if (response as? HTTPURLResponse)?.statusCode == 304, let previous { return previous }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let value = try decode(data)
        try Task.checkCancellation()
        try? data.write(to: file("home"), options: .atomic)
        return value
    }

    func songs(for item: StudioItem) async throws -> [MusicSong] {
        if let tracks = item.tracks, !tracks.isEmpty { return tracks }
        if let song = item.song { return [song] }
        let cache = try file("detail-" + item.id)
        do {
            var request = URLRequest(url: base.appendingPathComponent("api/v1/items").appendingPathComponent(item.detailID ?? item.id))
            request.timeoutInterval = 10
            let (data, response) = try await session.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.resourceUnavailable) }
            let tracks = try JSONDecoder().decode([MusicSong].self, from: data)
            guard !tracks.isEmpty else { throw URLError(.zeroByteResource) }
            try? data.write(to: cache, options: .atomic)
            return tracks
        } catch {
            if let saved = try? JSONDecoder().decode([MusicSong].self, from: Data(contentsOf: cache)) { return saved }
            throw error
        }
    }
}

/// Detail screens use the same playback and library actions as local collections.
struct StudioDestination {
    let id: String
    let title: String
    let kind: String
    let artwork: URL?
    let localArtwork: String?
    let tracks: [MusicSong]?
    let item: StudioItem?
    let server: StudioServer

    init(section: StudioSection, server: StudioServer, localArtwork: String? = nil) {
        id = "section-" + section.id
        title = section.name
        kind = section.type
        tracks = section.items.compactMap(\.song)
        artwork = section.items.first?.artworkURL
        self.localArtwork = localArtwork
        item = nil
        self.server = server
    }

    init(item: StudioItem, server: StudioServer, localArtwork: String? = nil) {
        id = item.id
        title = item.title
        kind = item.kind
        tracks = item.tracks
        artwork = item.artworkURL
        self.localArtwork = localArtwork
        self.item = item
        self.server = server
    }

    init(localID: String, title: String, artwork: String, tracks: [MusicSong], server: StudioServer) {
        id = localID
        self.title = title
        kind = "playlist"
        self.artwork = nil
        localArtwork = artwork
        self.tracks = tracks
        item = nil
        self.server = server
    }

    func load() async throws -> [MusicSong] {
        if let tracks { return tracks }
        guard let item else { return [] }
        return try await server.songs(for: item)
    }
}

struct StudioSectionGroup: Identifiable {
    var sections: [StudioSection]
    var id: String { sections[0].id }
    var isScenes: Bool { ["drive", "commute", "scene"].contains(sections[0].type) }

    static func groups(_ sections: [StudioSection], light: Bool) -> [Self] {
        var result: [Self] = []
        for section in sections {
            let next = Self(sections: [section])
            if light && next.isScenes && result.last?.isScenes == true {
                result[result.count - 1].sections.append(section)
            } else {
                result.append(next)
            }
        }
        return result
    }
}
