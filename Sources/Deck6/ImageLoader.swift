import CoreGraphics
import Foundation
import ImageIO

/// Decodes images at the pixel size the widget needs, on a background queue (§6.3).
final class ImageLoader {
    private let queue = DispatchQueue(label: "io.github.nicholas-sch.deck6.decode", qos: .userInitiated)

    /// Decodes `url` so the image just covers `pixelSize` (aspect fill), then calls `completion`
    /// on the main queue. A nil image means the file couldn't be opened.
    func load(_ url: URL, pixelSize: CGSize, completion: @escaping (CGImage?) -> Void) {
        queue.async {
            let image = Self.decode(url, pixelSize: pixelSize)
            DispatchQueue.main.async { completion(image) }
        }
    }

    static func decode(_ url: URL, pixelSize: CGSize) -> CGImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions),
              CGImageSourceGetCount(source) > 0,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              var width = props[kCGImagePropertyPixelWidth] as? Double,
              var height = props[kCGImagePropertyPixelHeight] as? Double,
              width > 0, height > 0
        else { return nil }

        // Orientations 5–8 are rotated 90°, so the displayed width and height swap.
        let orientation = (props[kCGImagePropertyOrientation] as? Int) ?? 1
        if orientation >= 5 { swap(&width, &height) }

        // Fill: scale so the image covers the target on both axes, never upscaling.
        let scale = min(1, max(pixelSize.width / width, pixelSize.height / height))
        let maxPixel = max(1, Int((max(width, height) * scale).rounded(.up)))

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
