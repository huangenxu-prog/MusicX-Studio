import SwiftUI
import UIKit
import ImageIO

actor StudioArtworkRepository {
    static let shared = StudioArtworkRepository()
    private var pending: [URL: Task<Data?, Never>] = [:]
    private var songPending: [String: Task<Data?, Never>] = [:]
    private var failedUntil: [String: Date] = [:]
    private var activeMetadata = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private func acquireMetadata(priority: Bool) async {
        if activeMetadata < 4 { activeMetadata += 1; return }
        await withCheckedContinuation { continuation in
            if priority { waiters.insert(continuation, at: 0) }
            else { waiters.append(continuation) }
        }
    }

    private func releaseMetadata() {
        if waiters.isEmpty { activeMetadata -= 1 }
        else { waiters.removeFirst().resume() }
    }

    func data(for song: MusicSong, priority: Bool = false) async -> Data? {
        let key = "song-artwork-v2|" + StudioContentAPI().address + "|" + song.id
        if let saved = await StudioPersistentStore.shared.read(Data.self, key: key),
           CGImageSourceCreateWithData(saved as CFData, nil) != nil { return saved }
        if let pending = songPending[key] { return await pending.value }
        if let until = failedUntil[key], until > Date() { return nil }
        let task = Task<Data?, Never> {
            if let url = song.artworkURL, let image = await data(for: url) { return image }
            await acquireMetadata(priority: priority)
            defer { releaseMetadata() }
            guard let url = try? await GDStudioMetadataService().artworkURL(for: song),
                  let image = await data(for: url) else { return nil }
            return image
        }
        songPending[key] = task
        let value = await task.value
        if let value {
            await StudioPersistentStore.shared.write(value, key: key)
            failedUntil[key] = nil
        } else { failedUntil[key] = Date().addingTimeInterval(60) }
        songPending[key] = nil
        return value
    }

    func data(for url: URL) async -> Data? {
        guard ["http","https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        let key = "artwork-data|" + url.absoluteString
        if let saved = await StudioPersistentStore.shared.read(Data.self,key: key),
           CGImageSourceCreateWithData(saved as CFData,nil) != nil { return saved }
        if let task = pending[url] { return await task.value }
        let task = Task.detached(priority: .utility) { () -> Data? in
            var request = URLRequest(url: url)
            request.timeoutInterval = 12
            guard let (data,response) = try? await URLSession.shared.data(for: request),
                  (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) == true,
                  CGImageSourceCreateWithData(data as CFData,nil) != nil else { return nil }
            await StudioPersistentStore.shared.write(data,key: key)
            return data
        }
        pending[url] = task
        let value = await task.value
        pending[url] = nil
        return value
    }
}
struct StudioCachedImage<Content: View>: View {
    let url: URL?
    var song: MusicSong? = nil
    @ViewBuilder let content: (AsyncImagePhase) -> Content
    @State private var phase: AsyncImagePhase = .empty
    var body: some View {
        content(phase).task(id: (song?.id ?? "") + "|" + (url?.absoluteString ?? "")) {
            phase = .empty
            let data: Data?
            if let song { data = await StudioArtworkRepository.shared.data(for: song) }
            else if let url { data = await StudioArtworkRepository.shared.data(for: url) }
            else { return }
            guard !Task.isCancelled else { return }
            if let data, let image = UIImage(data: data) { phase = .success(Image(uiImage: image)) }
            else { phase = .failure(URLError(.cannotDecodeContentData)) }
        }
    }
}
