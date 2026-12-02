import AppKit
import SwiftUI

/// The cover has one rendering owner while the two player layouts exchange places.
struct NotchTransitionArtwork: View {
    let media: NotchMedia
    let size: CGSize
    let band: CGFloat
    let cutout: CGFloat
    let expandedWidth: CGFloat
    let expandedHeight: CGFloat
    let compactWidth: CGFloat
    let compactHeight: CGFloat
    let contentWidth: CGFloat
    let combinedDay: String?
    let resizingOutput: Bool

    var body: some View {
        let blend = resizingOutput ? 1 : max(0, (size.height - compactHeight) / max(1, expandedHeight - compactHeight))
        let dayWidth = combinedDay.map {
            ($0 as NSString).size(withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)]).width
        } ?? 0
        let compactOffset = 9 + (compactWidth - 18 - cutout) / 4 - compactWidth / 2 -
            (combinedDay == nil ? 0 : (dayWidth + 5) / 2)
        let expandedOffset = 24 - contentWidth / 2
        let expandedY = band + 1 + 21.5
        let edge = 17 + (36 - 17) * blend
        NotchArtwork(data: media.artwork, playing: !media.playbackStateKnown || media.playing,
                     size: 36, sourceBundleIdentifier: media.sourceBundleIdentifier)
            .blur(radius: NotchDesign.artworkTransitionBlur(progress: blend))
            .scaleEffect(edge / 36)
            .position(x: size.width / 2 + compactOffset + (expandedOffset - compactOffset) * blend,
                      y: band / 2 + (expandedY - band / 2) * blend)
            .accessibilityHidden(true)
    }
}
