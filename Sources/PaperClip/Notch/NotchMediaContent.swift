import SwiftUI

struct NotchMediaContent: View {
    let media: NotchMedia
    let updated: Date
    let perform: (String, Int64?, Int?) -> Void
    let openPlayer: () -> Void
    @ViewState private var scrubbing = false
    @ViewState private var seekPreview: Double = 0
    @ViewState private var adjustingVolume = false
    @ViewState private var volumePreview: Double = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if media.canOpenPlayer {
                Button(action: openPlayer) { metadata }
                    .buttonStyle(.plain)
                    .help("Open \(media.source)")
            } else {
                metadata
            }

            if let duration = media.duration, duration > 0 {
                TimelineView(.periodic(from: .now, by: media.playing ? 1 : 60)) { context in
                    let position = seconds(at: context.date, duration: duration)
                    VStack(spacing: 1) {
                        if media.actions.contains("seek") {
                            Slider(value: Binding(
                                get: { scrubbing ? seekPreview : position },
                                set: { newValue in
                                    seekPreview = newValue
                                    if !scrubbing { perform("seek", Int64(newValue * 1000), nil) }
                                }
                            ), in: 0...Double(duration) / 1000) { editing in
                                if editing { seekPreview = position }
                                else { perform("seek", Int64(seekPreview * 1000), nil) }
                                scrubbing = editing
                            }
                            .controlSize(.small)
                            .tint(notchMint)
                            .accessibilityLabel("Playback position")
                        } else {
                            NotchProgress(fraction: position * 1000 / Double(duration), color: notchMint, height: 3)
                        }
                        HStack {
                            Text(notchTime(scrubbing ? seekPreview : position))
                            Spacer()
                            Text("−" + notchTime(max(0, Double(duration) / 1000 - (scrubbing ? seekPreview : position))))
                        }
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(notchSecondary)
                    }
                }
            }

            HStack(spacing: 12) {
                if let shuffle = media.shuffle {
                    toggle("shuffle", symbol: "shuffle", label: "Shuffle", active: shuffle)
                }
                if let mode = media.repeatMode {
                    toggle("repeat", symbol: mode == "one" ? "repeat.1" : "repeat",
                           label: "Repeat", active: mode != "off")
                }
                Spacer(minLength: 0)
                transport("previous", symbol: "backward.fill", label: "Previous Track")
                    .keyboardShortcut(.leftArrow, modifiers: [])
                let playback = media.actions.contains("toggle") ? "toggle" : media.playing ? "pause" : "play"
                Button {
                    perform(playback, nil, nil)
                } label: {
                    Image(systemName: media.playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(width: 36, height: 32)
                        .notchGlass(shape: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(media.playing ? "Pause" : "Play")
                .keyboardShortcut(.space, modifiers: [])
                .disabled(!media.actions.contains(playback))
                transport("next", symbol: "forward.fill", label: "Next Track")
                    .keyboardShortcut(.rightArrow, modifiers: [])
                Spacer(minLength: 0)
                if let favorite = media.favorite {
                    toggle("favorite", symbol: favorite ? "heart.fill" : "heart", label: "Favorite", active: favorite)
                }
            }

            if let volume = media.volume, media.actions.contains("volume") {
                Slider(value: Binding(
                    get: { adjustingVolume ? volumePreview : volume },
                    set: { newValue in
                        volumePreview = newValue
                        if !adjustingVolume { perform("volume", nil, Int((newValue * 100).rounded())) }
                    }
                ), in: 0...1) {
                    Label(media.output ?? "Player volume", systemImage: "speaker.wave.2")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(notchSecondary).lineLimit(1)
                } onEditingChanged: { editing in
                    if editing { volumePreview = volume }
                    else { perform("volume", nil, Int((volumePreview * 100).rounded())) }
                    adjustingVolume = editing
                }
                .controlSize(.mini)
                .tint(notchMint)
            } else if let output = media.output {
                Label(output, systemImage: "speaker.wave.2")
                    .font(.system(size: 10, weight: .medium)).foregroundStyle(notchSecondary)
            }
        }
    }

    private var metadata: some View {
        HStack(spacing: 13) {
            NotchArtwork(data: media.artwork, playing: media.playing, size: 42)
            VStack(alignment: .leading, spacing: 3) {
                Text(media.title.isEmpty ? media.source : media.title)
                    .font(.system(size: 14, weight: .semibold)).lineLimit(1)
                if !media.artist.isEmpty {
                    Text(media.artist).font(.system(size: 11)).foregroundStyle(notchSecondary).lineLimit(1)
                } else {
                    Text(media.source).font(.system(size: 11)).foregroundStyle(notchSecondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if media.canOpenPlayer {
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(notchSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func seconds(at date: Date, duration: Int64) -> Double {
        let elapsed = media.playing ? max(0, date.timeIntervalSince(media.sampledAt ?? updated)) : 0
        return min(Double(duration) / 1000, Double(max(0, media.position ?? 0)) / 1000 + elapsed)
    }

    private func transport(_ action: String, symbol: String, label: String) -> some View {
        NotchIconButton(symbol, label: label) { perform(action, nil, nil) }
            .disabled(!media.actions.contains(action))
    }

    private func toggle(_ action: String, symbol: String, label: String, active: Bool) -> some View {
        NotchIconButton(symbol, label: label) { perform(action, nil, nil) }
            .foregroundStyle(active ? notchMint : notchSecondary)
            .accessibilityValue(active ? "On" : "Off")
    }
}
