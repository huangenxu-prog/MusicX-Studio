import Foundation

actor StudioHomePrewarmer {
    static let shared = StudioHomePrewarmer()
    private var running = false
    func warm(_ feed: StudioFeed, server: StudioServer) async {
        guard !running else { return }
        running = true
        defer { running = false }
        let api = StudioContentAPI(server: server)
        var seen = Set<String>()
        // Supplemental shelves load on demand; keep the original warmup budget.
        let items = feed.sections.filter { !$0.type.hasPrefix("home_") }
            .flatMap(\.items).filter { seen.insert($0.id).inserted }
        let urls = Set(items.compactMap(\.artworkURL))
        // Metadata requests take priority over image downloads. Warm the same
        // keys consumed by category/scene/detail views, not a separate cache.
        let editorial = (MXStudioCover.categories + MXStudioCover.scenes).map {
            ($0.isScene ? "scene" : "genre", $0.keyword)
        } + [("scene","华语经典金曲"),("scene","纯音乐 钢琴"),
             ("chart","热歌榜"),("chart","新歌榜"),("chart","飙升榜"),("daily","")]
        for index in stride(from: 0, to: editorial.count, by: 2) {
            guard !Task.isCancelled else { return }
            let group = Array(editorial[index..<min(index+2,editorial.count)])
            await withTaskGroup(of: [MusicSong].self) { tasks in
                for (operation,keyword) in group {
                    tasks.addTask {
                        (try? await api.request([MusicSong].self, operation: operation, keyword: keyword, limit: 50, refresh: true)) ?? []
                    }
                }
                for await rows in tasks { await cache(rows) }
            }
        }
        for item in items {
            guard !Task.isCancelled else { return }
            if let song = item.song { await cache([song]) }
            if item.detailID != nil || ["playlist","artist","category"].contains(item.kind) {
                if let rows = try? await server.songs(for: item) { await cache(rows) }
            }
        }
        let covers = Array(urls)
        for index in stride(from: 0, to: covers.count, by: 3) {
            guard !Task.isCancelled else { return }
            let group = Array(covers[index..<min(index+3,covers.count)])
            await withTaskGroup(of: Void.self) { tasks in
                for url in group {
                    tasks.addTask { _ = await StudioArtworkRepository.shared.data(for: url) }
                }
            }
        }
    }

    /// Full track metadata, but no mass lyric/image/audio requests for huge
    /// playlists. Images and lyrics become permanent on first actual load.
    func cache(_ rows: [MusicSong]) async {
        for song in rows {
            guard !Task.isCancelled else { return }
            await StudioPersistentStore.shared.write(song,key: "studio-song-metadata|" + song.id)
        }
    }
}
