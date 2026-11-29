import Foundation

/// Dedicated four-platform catalog for the new playlist tab. The old search
/// page and playback source policy are intentionally not changed.
struct MXStudioPlaylistCatalog {
    static let sources: [MusicSource] = [.netease, .qq, .kugou, .kuwo]

    func load(keywords: [String], kuwoTags: [String], force: Bool) async -> [MusicPlaylist] {
        await withTaskGroup(of: (MusicSource, [MusicPlaylist]).self) { group in
            for source in Self.sources {
                group.addTask {
                    let rows = await self.loadSource(source, keywords: keywords, kuwoTags: kuwoTags, force: force)
                    return (source, rows)
                }
            }
            var results: [MusicSource: [MusicPlaylist]] = [:]
            for await (source, rows) in group { results[source] = rows }
            return Self.interleave(Self.sources.map { results[$0] ?? [] })
        }
    }

    static func interleave(_ groups: [[MusicPlaylist]]) -> [MusicPlaylist] {
        var result: [MusicPlaylist] = []
        var seen = Set<String>()
        for index in 0..<(groups.map(\.count).max() ?? 0) {
            for group in groups where index < group.count {
                let item = group[index]
                if seen.insert(item.id).inserted { result.append(item) }
            }
        }
        return result
    }

    private func loadSource(_ source: MusicSource, keywords: [String], kuwoTags: [String], force: Bool) async -> [MusicPlaylist] {
        let key = "studio-playlists-four-v1|" + source.rawValue + "|" + (keywords + kuwoTags).joined(separator: "|")
        let saved: MusicCatalogStore.Snapshot<[MusicPlaylist]>? = await MusicCatalogStore.shared.snapshot(for: key)
        if let saved, !saved.needsRefresh, !force { return saved.value }
        let native = NetEaseNativeAPIClient()
        let qq = GDStudioMusicSearchService()
        let domestic = DomesticPlaylistDiscoveryService()
        let fresh: [MusicPlaylist]
        if source == .kuwo {
            fresh = (try? await domestic.studioKuwoPlaylists(tags: kuwoTags, count: 24)) ?? []
        } else if keywords.isEmpty {
            switch source {
            case .netease: fresh = (try? await native.recommendedPlaylists(count: 24)) ?? []
            case .qq: fresh = (try? await qq.recommendedPlaylists(count: 24)) ?? []
            case .kugou: fresh = (try? await domestic.studioKugouPlaylists(keyword: nil, count: 24, forceRefresh: force)) ?? []
            default: fresh = []
            }
        } else {
            // Two queries per source, run independently; never let one platform's
            // full result list consume another platform's quota.
            let queries = Array(keywords.prefix(2))
            let groups = await withTaskGroup(of: (Int, [MusicPlaylist]).self) { group in
                for (index, keyword) in queries.enumerated() {
                    group.addTask {
                        let rows: [MusicPlaylist]
                        switch source {
                        case .netease: rows = (try? await NetEaseNativeAPIClient().searchPlaylists(keyword: keyword, count: 12)) ?? []
                        case .qq: rows = (try? await GDStudioMusicSearchService().searchPlaylists(keyword: keyword, count: 12)) ?? []
                        case .kugou: rows = (try? await DomesticPlaylistDiscoveryService().studioKugouPlaylists(keyword: keyword, count: 12, forceRefresh: force)) ?? []
                        default: rows = []
                        }
                        return (index, rows)
                    }
                }
                var ordered: [Int: [MusicPlaylist]] = [:]
                for await (index, rows) in group { ordered[index] = rows }
                return queries.indices.map { ordered[$0] ?? [] }
            }
            fresh = Self.interleave(groups)
        }
        guard !Task.isCancelled else { return [] }
        let valid = fresh.filter { $0.source == source && !$0.sourceID.isEmpty && !$0.name.isEmpty }
        if valid.isEmpty { return saved?.value ?? [] }
        let limited = Array(valid.prefix(24))
        await MusicCatalogStore.shared.save(limited, for: key, refreshAfter: 6 * 60 * 60)
        return limited
    }
}
