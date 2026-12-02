import ImageIO
import SwiftUI

enum NotchDesign {
    static let contentWidth: CGFloat = 306
    static let horizontalInset: CGFloat = 18
    static let shoulder: CGFloat = 24
    static let expandedCorner: CGFloat = 42
    static let compactTopCorner: CGFloat = 10
    static let compactBottomCorner: CGFloat = 14
    static let physicalTopCorner: CGFloat = 4
    static let physicalBottomCorner: CGFloat = 8
    static let toggleStripExtraWidth: CGFloat = 84
    static let mediaCompactExtraWidth: CGFloat = 88
    static let compactBottomExtension: CGFloat = 0.5
    static let expandedWidth = contentWidth + 2 * (horizontalInset + shoulder)
    static let openDuration = 0.39
    static let closeDuration = 0.225
    static let trackContentDuration = 0.36
    static let stripTransitionDuration = 0.32 / 1.1
    static let pullReturnDuration = 0.30
    static let speed = 0.95
    static let bounce = 0.29
    static let hoverBuffer: CGFloat = 12

    static let openingSpring = Spring(duration: openDuration, bounce: bounce)

    static func contourCorners(width: CGFloat, physicalWidth: CGFloat, compactWidth: CGFloat,
                               shoulder: CGFloat, corner: CGFloat) -> (top: CGFloat, bottom: CGFloat) {
        guard physicalWidth > 0, compactWidth > physicalWidth else { return (shoulder, corner) }
        let progress = min(1, max(0, (width - physicalWidth) / (compactWidth - physicalWidth)))
        return (physicalTopCorner + (shoulder - physicalTopCorner) * progress,
                physicalBottomCorner + (corner - physicalBottomCorner) * progress)
    }

    // Leave room for the two compact corner turns around the physical cutout.
    static func trackRetractionWidth(physicalWidth: CGFloat, compactWidth: CGFloat) -> CGFloat {
        min(compactWidth, physicalWidth + 2 * max(compactTopCorner, compactBottomCorner))
    }

    static func artworkTransitionBlur(progress: CGFloat) -> CGFloat {
        let phase = min(1, max(0, progress))
        return 2.2 * 4 * phase * (1 - phase)
    }

    static let maximumPull: CGFloat = 32

    static func pull(for distance: CGFloat) -> CGFloat {
        maximumPull * distance / (distance + 55)
    }

    static func accentFromArtwork(_ data: Data) -> Color? {
        let size = 12
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                       kCGImageSourceThumbnailMaxPixelSize: size] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let bitmap = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                                     bytesPerRow: size * 4, space: space,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue |
                                         CGBitmapInfo.byteOrder32Big.rawValue),
              let pixels = bitmap.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        bitmap.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
        var total = SIMD3<Double>.zero
        var count: Double = 0
        for index in stride(from: 0, to: size * size * 4, by: 4) where pixels[index + 3] > 240 {
            let rgb = SIMD3(Double(pixels[index]), Double(pixels[index + 1]), Double(pixels[index + 2])) / 255
            let low = min(rgb.x, rgb.y, rgb.z)
            let high = max(rgb.x, rgb.y, rgb.z)
            let saturation = high - low
            guard high > 0.18, saturation > 0.12 else { continue }
            let weight = saturation * saturation
            total += rgb * weight
            count += weight
        }
        guard count > 0 else { return nil }
        let average = total / count
        let high = max(average.x, average.y, average.z)
        let color = (average / high) * 0.76 + SIMD3<Double>(repeating: 0.16)
        return Color(red: color.x, green: color.y, blue: color.z)
    }
}

struct NotchFrameAnimation {
    let start: NSRect
    let end: NSRect
    let startedAt: TimeInterval
    let duration: TimeInterval
    let opening: Bool
    var reversible = false

    func sample(elapsed: TimeInterval) -> NSRect {
        if elapsed >= duration { return end }
        let t = min(1, max(0, elapsed / duration))
        let progress: Double
        if opening {
            let spring = NotchDesign.openingSpring.value(target: 1.0, time: t * NotchDesign.openDuration)
            let tail = max(0, (t - 0.67) / 0.33)
            let settle = tail * tail * tail * (10 + tail * (6 * tail - 15))
            progress = spring + (1 - spring) * settle
        } else {
            // A single decelerating curve carries the surface all the way to rest.
            progress = reversible ? t * t * t * (10 + t * (6 * t - 15)) : 1 - (1 - t) * (1 - t)
        }
        let width = start.width + (end.width - start.width) * progress
        let height = start.height + (end.height - start.height) * progress
        let midX = start.midX + (end.midX - start.midX) * progress
        let maxY = start.maxY + (end.maxY - start.maxY) * progress
        return NSRect(x: midX - width / 2, y: maxY - height, width: width, height: height)
    }

    var envelope: NSRect {
        let bounds = (0...16).reduce(start.union(end)) { bounds, frame in
            bounds.union(sample(elapsed: duration * Double(frame) / 16))
        }
        return NSRect(x: bounds.minX - 1, y: bounds.minY - 1,
                      width: bounds.width + 2, height: bounds.height + 1).integral
    }
}
