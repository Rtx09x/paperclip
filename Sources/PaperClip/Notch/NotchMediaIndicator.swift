import SwiftUI

/// Focus and live audio occupy the same slot, with no hidden audio subscription.
struct NotchMediaIndicator: View {
    let focusSymbol: String?
    let playing: Bool
    let reducedMotion: Bool
    let tint: Color
    let audioLevels: SystemAudioLevelMonitor?

    var body: some View {
        Group {
            if let focusSymbol {
                Image(systemName: focusSymbol)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(tint)
                    .accessibilityLabel("Focus is on")
                    .transition(.opacity.combined(with: .scale(scale: 0.8)))
            } else {
                NotchPlaybackBars(playing: playing, reducedMotion: reducedMotion,
                                  tint: tint, audioLevels: audioLevels)
                    .transition(.opacity.combined(with: .scale(scale: 0.8)))
            }
        }
        .frame(width: 23, height: 19)
        .animation(reducedMotion ? nil : .easeInOut(duration: 0.18), value: focusSymbol)
    }
}
