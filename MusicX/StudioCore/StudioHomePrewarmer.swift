import Foundation

actor StudioHomePrewarmer {
    static let shared = StudioHomePrewarmer()
    private var running = false
    func warm(_ feed: StudioFeed, server: StudioServer) async {
        guard !running else { return }
        running = true
        defer { running = false }
        var seen = Set<String>()
        let items = feed.sections.flatMap(\.items)
        for item in items where seen.insert(item.id).inserted {
            guard !Task.isCancelled else { return }
            if let url = item.artworkURL { _ = await StudioArtworkRepository.shared.data(for: url) }
            if let song = item.song { await StudioPersistentStore.shared.write(song, key: "studio-song-metadata|" + song.id) }
            if item.detailID != nil || ["playlist","artist","category"].contains(item.kind) {
                if let rows = try? await server.songs(for: item) {
                    await cache(rows)
                }
            }
        }
        // Locally authored editorial entries have no server feed item.
        for cover in MXStudioCover.categories + MXStudioCover.scenes {
            guard !Task.isCancelled else { return }
            let operation = cover.isScene ? "scene" : "genre"
            if let rows = try? await StudioContentAPI().request([MusicSong].self,
                operation: operation, keyword: cover.keyword, limit: 50) {
                await cache(rows)
            }
        }
        for keyword in ["华语经典金曲","纯音乐 钢琴"] {
            guard !Task.isCancelled else { return }
            if let rows = try? await StudioContentAPI().request([MusicSong].self, operation: "scene", keyword: keyword, limit: 50) {
                await cache(rows)
            }
        }
    }
    func cache(_ rows: [MusicSong]) async {
        for song in rows {
            guard !Task.isCancelled else { return }
            await StudioPersistentStore.shared.write(song,key: "studio-song-metadata|" + song.id)
            if let url = song.artworkURL { _ = await StudioArtworkRepository.shared.data(for: url) }
        }
    }
}
