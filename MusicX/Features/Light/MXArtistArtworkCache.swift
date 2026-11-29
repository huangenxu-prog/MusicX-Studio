import Foundation
import UIKit
import ImageIO
import CoreGraphics

/// Predecoded, bounded image plus color sampled off the main actor.
final class MXArtistPreparedArtwork: @unchecked Sendable {
    let image: UIImage
    let shortSide: Int
    let rgb: (Double, Double, Double)
    init(image: UIImage, shortSide: Int, rgb: (Double, Double, Double)) {
        self.image = image
        self.shortSide = shortSide
        self.rgb = rgb
    }
}

actor MXArtistArtworkCache {
    static let shared = MXArtistArtworkCache()
    private let cache = NSCache<NSURL, MXArtistPreparedArtwork>()
    private var pending: [URL: Task<MXArtistPreparedArtwork?, Never>] = [:]
    init() { cache.countLimit = 24; cache.totalCostLimit = 48 * 1024 * 1024 }

    func image(for url: URL) async -> MXArtistPreparedArtwork? {
        if let item = cache.object(forKey: url as NSURL) { return item }
        if let task = pending[url] { return await task.value }
        let task = Task.detached(priority: .utility) { () -> MXArtistPreparedArtwork? in
            var request = URLRequest(url: url)
            request.timeoutInterval = 8
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
                  let height = properties[kCGImagePropertyPixelHeight] as? NSNumber else { return nil }
            let shortSide = min(width.intValue, height.intValue)
            guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1800,
                kCGImageSourceShouldCacheImmediately: true
            ] as CFDictionary) else { return nil }
            var rgb = [UInt8](repeating: 0, count: 4)
            rgb.withUnsafeMutableBytes { buffer in
                guard let context = CGContext(data: buffer.baseAddress, width: 1, height: 1,
                    bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
                context.interpolationQuality = .medium
                context.draw(cgImage, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
            let r = Double(rgb[0]) / 255, g = Double(rgb[1]) / 255, b = Double(rgb[2]) / 255
            let scale = min(1, 0.38 / max(0.001, max(r, max(g, b))))
            return MXArtistPreparedArtwork(image: UIImage(cgImage: cgImage), shortSide: shortSide,
                rgb: (max(0.035, r * scale), max(0.035, g * scale), max(0.035, b * scale)))
        }
        pending[url] = task
        let result = await task.value
        pending[url] = nil
        if let result, let image = result.image.cgImage {
            cache.setObject(result, forKey: url as NSURL, cost: image.bytesPerRow * image.height)
        }
        return result
    }
}
