import AppKit
import Combine
import ImageIO

/// Keeps one bounded decode for an artwork view's lifetime. Geometry frames and
/// playback ticks must not create a fresh full-resolution NSImage each time.
@MainActor
final class NotchArtworkImage: ObservableObject {
    @Published private(set) var image: NSImage?
    private var data: Data?

    init(data: Data?) {
        self.data = data
        image = Self.decode(data)
    }

    func update(_ data: Data?) {
        guard self.data != data else { return }
        self.data = data
        image = Self.decode(data)
    }

    private static func decode(_ data: Data?) -> NSImage? {
        guard let data, let source = CGImageSourceCreateWithData(data as CFData, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 160,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { return nil }
        return NSImage(cgImage: thumbnail,
                       size: NSSize(width: thumbnail.width, height: thumbnail.height))
    }
}
