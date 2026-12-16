import CoreGraphics
import Foundation
import ImageIO

/// Decodes images at the pixel size the widget needs, on a background queue (§6.3).
final class ImageLoader {
    private let queue = DispatchQueue(label: "io.github.nicholas-sch.deck6.decode", qos: .userInitiated)

    /// Decodes `url` so the image just covers `pixelSize` (aspect fill), then calls `completion`
    /// on the main queue with the image and whether it has see-through pixels. A nil image means
    /// the file couldn't be opened.
    func load(_ url: URL, pixelSize: CGSize, completion: @escaping (CGImage?, Bool) -> Void) {
        queue.async {
            let image = Self.decode(url, pixelSize: pixelSize)
            let transparent = image.map(Self.hasTransparency) ?? false
            DispatchQueue.main.async { completion(image, transparent) }
        }
    }

    /// True if any pixel is noticeably see-through. Images without an alpha channel (JPEG, HEIC)
    /// return at once; others are checked on a small alpha-only copy (at most 256 × 256).
    static func hasTransparency(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return false
        default: break
        }
        let w = min(image.width, 256), h = min(image.height, 256)
        var alpha = [UInt8](repeating: 0, count: w * h)
        let drawn: Bool = alpha.withUnsafeMutableBytes { buffer in
            guard let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return false }   // can't tell: treat as opaque (normal look)
        return alpha.contains { $0 < 250 }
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
