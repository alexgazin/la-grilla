import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 57 · The photo sent to Claude for "Read with Claude": the long edge at most 2000 px, upright,
/// re-encoded as JPEG at 0.8 with no metadata (EXIF, GPS and the camera's details are dropped,
/// because only the pixels are written), and shrunk until it is at most 2 MB. ImageIO only, so
/// it runs off the main thread; no UIImage crosses actors.
enum ChordPhotoImage {
    static let longEdge = 2000
    static let quality = 0.8
    static let maxBytes = 2_000_000

    enum Failure: Error, LocalizedError {
        case unreadable
        var errorDescription: String? { NSLocalizedString("This photo could not be opened.", comment: "Chord import") }
    }

    /// JPEG data ready to send, or nil when the photo can't be decoded.
    nonisolated static func prepare(_ data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0 else { return nil }
        var edge = longEdge
        var compression = quality
        for _ in 0..<8 {
            guard let encoded = encode(source, edge: edge, quality: compression) else { return nil }
            if encoded.count <= maxBytes { return encoded }
            // Smaller first, then a little more compression.
            edge = max(640, Int(Double(edge) * 0.8))
            compression = max(0.5, compression - 0.05)
        }
        return nil
    }

    private nonisolated static func encode(_ source: CGImageSource, edge: Int, quality: Double) -> Data? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,   // bakes in the orientation
            kCGImageSourceThumbnailMaxPixelSize: edge,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        // Only the pixels and the compression are written: no properties from the source.
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}
