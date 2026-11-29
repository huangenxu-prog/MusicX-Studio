import SwiftUI
import UIKit
import ImageIO

actor StudioArtworkRepository {
    static let shared = StudioArtworkRepository()
    private var pending: [URL: Task<Data?, Never>] = [:]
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
    @ViewBuilder let content: (AsyncImagePhase) -> Content
    @State private var phase: AsyncImagePhase = .empty
    var body: some View {
        content(phase).task(id: url) {
            phase = .empty
            guard let url else { return }
            let data = await StudioArtworkRepository.shared.data(for: url)
            guard !Task.isCancelled else { return }
            if let data, let image = UIImage(data: data) { phase = .success(Image(uiImage: image)) }
            else { phase = .failure(URLError(.cannotDecodeContentData)) }
        }
    }
}
