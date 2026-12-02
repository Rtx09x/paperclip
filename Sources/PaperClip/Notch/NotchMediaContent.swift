import AppKit
import SwiftUI

struct NotchMediaContent: View {
    let media: NotchMedia
    let updated: Date
    let accent: Color
    let animatePlayback: Bool
    let showsOutput: Bool
    let toggleOutput: () -> Void
    let perform: (String, Int64?, Int?) -> Void
    let openPlayer: () -> Void
    var audioLevels: SystemAudioLevelMonitor? = nil
    var showsArtwork = true
    var focusSymbol: String? = nil
    @ViewState private var seekPreview: Double?
    @ViewState private var pendingSeek: Double?
    @ViewState private var seekRequest = 0

    var body: some View {
        VStack(spacing: 9) {
            if media.canOpenPlayer {
                Button(action: openPlayer) { metadata }
                    .buttonStyle(.plain)
                    .help(([media.title, media.artist, media.album].filter { !$0.isEmpty } + ["Open \(media.source)"]).joined(separator: "\n"))
            } else {
                metadata
            }

            if media.playbackStateKnown, let duration = media.duration, duration > 0 {
                seekBar(duration)
            }

            playbackControls
                .padding(.top, 10)

            if showsOutput {
                outputRow
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: NotchDesign.contentWidth, maxHeight: .infinity, alignment: .top)
        .onChange(of: media.position) { _, position in
            if let pendingSeek, let position, let duration = media.duration, duration > 0,
               abs(Double(position) - pendingSeek * Double(duration)) < 1_500 {
                self.pendingSeek = nil
            }
        }
        .onChange(of: media.title + media.source) { _, _ in
            pendingSeek = nil
            seekPreview = nil
        }
        .task(id: seekRequest) {
            guard pendingSeek != nil else { return }
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { pendingSeek = nil }
        }
    }

    private func seekBar(_ duration: Int64) -> some View {
        TimelineView(.periodic(from: .now, by: media.playing ? 1 : 60)) { context in
            let total = Double(duration) / 1_000
            let elapsed = media.playing ? max(0, context.date.timeIntervalSince(media.sampledAt ?? updated)) : 0
            let position = min(total, Double(max(0, media.position ?? 0)) / 1_000 + elapsed)
            let shown = (seekPreview ?? pendingSeek).map { $0 * total } ?? position
            HStack(spacing: 8) {
                Text(notchTime(shown)).frame(minWidth: 29, alignment: .leading)
                NotchScrubTrack(fraction: pendingSeek ?? position / total, label: "Playback position", value: notchTime(shown),
                                enabled: media.actions.contains("seek"), increment: min(1, 5 / total),
                                emphasizesDrag: true,
                                onPreview: { seekPreview = $0 }) {
                    pendingSeek = $0
                    seekRequest &+= 1
                    perform("seek", Int64(($0 * Double(duration)).rounded()), nil)
                }
                Text("−" + notchTime(max(0, total - shown))).frame(minWidth: 34, alignment: .trailing)
            }
            .font(.system(size: 10, weight: .medium).monospacedDigit())
            .foregroundStyle(NotchPalette.secondary)
        }
    }

    private var playbackControls: some View {
        let playback = media.actions.contains("toggle") ? "toggle" : media.playing ? "pause" : "play"
        return HStack(spacing: 24) {
            transport("previous", symbol: "backward.fill", label: "Previous Track")
                .keyboardShortcut(.leftArrow, modifiers: [])
            transport(playback, symbol: media.playbackStateKnown ? (media.playing ? "pause.fill" : "play.fill") : "playpause.fill",
                      label: media.playbackStateKnown ? (media.playing ? "Pause" : "Play") : "Play or Pause", prominent: true)
                .keyboardShortcut(.space, modifiers: [])
            transport("next", symbol: "forward.fill", label: "Next Track")
                .keyboardShortcut(.rightArrow, modifiers: [])
        }
        .frame(maxWidth: .infinity)
        .overlay(alignment: .trailing) {
            if media.output != nil || media.volume != nil {
                Button(action: toggleOutput) {
                    Image(systemName: media.outputSymbol)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(showsOutput ? .white : NotchPalette.secondary)
                        .frame(width: 39, height: 37)
                        .background(showsOutput ? NotchPalette.selected : .clear, in: RoundedRectangle(cornerRadius: 12))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(showsOutput ? "Hide audio output" : "Show audio output")
                .help(media.output ?? "Audio output")
            }
        }
        .overlay(alignment: .leading) {
            if media.shuffle != nil || media.repeatMode != nil || media.favorite != nil {
                Menu {
                    if let shuffle = media.shuffle {
                        Button(shuffle ? "Turn Shuffle Off" : "Turn Shuffle On") { perform("shuffle", nil, nil) }
                    }
                    if let mode = media.repeatMode {
                        Button(mode == "off" ? "Turn Repeat On" : "Change Repeat Mode") { perform("repeat", nil, nil) }
                    }
                    if let favorite = media.favorite {
                        Button(favorite ? "Remove Favorite" : "Add Favorite") { perform("favorite", nil, nil) }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(NotchPalette.secondary)
                        .frame(width: 35, height: 35)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("Playback options")
            }
        }
    }

    private var outputRow: some View {
        HStack(spacing: 11) {
            if let volume = media.volume, media.actions.contains("volume") {
                Image(systemName: "speaker.fill").accessibilityHidden(true)
                NotchScrubTrack(fraction: volume, label: "Volume for \(media.output ?? media.source)",
                                value: volume.formatted(.percent.precision(.fractionLength(0))),
                                enabled: true, continuous: true, emphasizesDrag: true) {
                    perform("volume", nil, Int(($0 * 100).rounded()))
                }
                Image(systemName: "speaker.wave.3.fill").accessibilityHidden(true)
            } else if let output = media.output {
                Label("\(output) · Fixed volume", systemImage: "speaker.fill").lineLimit(1)
            }
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(NotchPalette.secondary)
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity)
        .frame(height: 23)
    }

    private var metadata: some View {
        HStack(spacing: 12) {
            Group {
                if showsArtwork {
                    NotchArtwork(data: media.artwork, playing: !media.playbackStateKnown || media.playing,
                                 size: 36, sourceBundleIdentifier: media.sourceBundleIdentifier)
                } else {
                    Color.clear.frame(width: 36, height: 36)
                }
            }
            .frame(width: 48)
            VStack(alignment: .leading, spacing: 3) {
                NotchMarqueeText(text: media.title.isEmpty ? media.source : media.title,
                                 animates: animatePlayback)
                HStack(spacing: 5) {
                    if !media.title.isEmpty, let bundleID = media.sourceBundleIdentifier {
                        NotchSourceIcon(bundleID: bundleID)
                    }
                    Text(media.artist.isEmpty ? (media.title.isEmpty ? "Mac playback" : media.source) : media.artist)
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(NotchPalette.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 5)
            if media.isPhone {
                Image(systemName: "iphone")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(NotchPalette.secondary)
                    .frame(width: 24)
                    .accessibilityLabel("Playing on phone")
                    .help("Phone playback")
            } else {
                NotchMediaIndicator(focusSymbol: focusSymbol, playing: media.playbackStateKnown && media.playing,
                                    reducedMotion: !animatePlayback, tint: accent, audioLevels: audioLevels)
            }
        }
        .frame(height: 43)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func transport(_ action: String, symbol: String, label: String, prominent: Bool = false) -> some View {
        Button {
            perform(action, nil, nil)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: prominent ? 26 : 19, weight: .medium))
                .foregroundStyle(.white.opacity(prominent ? 1 : 0.78))
                .frame(width: 42, height: 42)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(label)
        .disabled(!media.actions.contains(action))
    }

}

private struct NotchSourceIcon: View {
    let bundleID: String
    @ViewState private var icon: NSImage?

    var body: some View {
        Group {
            if let icon {
                Image(nsImage: icon).resizable().scaledToFit().frame(width: 13, height: 13)
            }
        }
        .frame(width: 13, height: 13)
        .accessibilityHidden(true)
        .task(id: bundleID) {
            icon = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
                .map { NSWorkspace.shared.icon(forFile: $0.path) }
        }
    }
}
