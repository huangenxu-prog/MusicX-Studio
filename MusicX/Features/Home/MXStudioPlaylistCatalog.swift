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
        let queries = source == .kuwo ? Array(kuwoTags.prefix(2)) : Array(keywords.prefix(2))
        let requested = queries.isEmpty ? [""] : queries
        let groups = await withTaskGroup(of: (Int,[MusicPlaylist]).self) { group in
            for (index, keyword) in requested.enumerated() {
                group.addTask {
                    let rows = (try? await StudioContentAPI().request([MusicPlaylist].self,
                        operation: "playlists", platform: source.rawValue, keyword: keyword,
                        limit: 24, refresh: true)) ?? []
                    return (index,rows)
                }
            }
            var ordered: [Int:[MusicPlaylist]] = [:]
            for await (index,rows) in group { ordered[index] = rows }
            return requested.indices.map { ordered[$0] ?? [] }
        }
        let fresh = Self.interleave(groups)
        guard !Task.isCancelled else { return [] }
        let valid = fresh.filter { $0.source == source && !$0.sourceID.isEmpty && !$0.name.isEmpty }
        if valid.isEmpty { return saved?.value ?? [] }
        let limited = Array(valid.prefix(24))
        await MusicCatalogStore.shared.save(limited, for: key, refreshAfter: 6 * 60 * 60)
        return limited
    }
}
