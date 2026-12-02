import AppKit
import SwiftUI

struct NotchButtonStyle: ButtonStyle {
    var tint: Color = .white
    var prominent = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(prominent ? .black : tint)
            .background(prominent ? notchMint : notchSurface, in: RoundedRectangle(cornerRadius: 8))
            .opacity(enabled ? (configuration.isPressed ? 0.72 : 1) : 0.38)
            .contentShape(RoundedRectangle(cornerRadius: 8))
    }
}

struct NotchTextButton: View {
    let title: String
    let symbol: String
    var tint: Color = .white
    var prominent = false
    let action: () -> Void

    init(_ title: String, symbol: String, tint: Color = .white, prominent: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.tint = tint
        self.prominent = prominent
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 13)
                .frame(height: 32)
        }
        .buttonStyle(NotchButtonStyle(tint: tint, prominent: prominent))
    }
}

struct NotchIconButton: View {
    let symbol: String
    let label: String
    let action: () -> Void

    init(_ symbol: String, label: String, action: @escaping () -> Void) {
        self.symbol = symbol
        self.label = label
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 26, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(notchSecondary)
        .accessibilityLabel(label)
        .help(label)
    }
}

struct NotchGlyph: View {
    let symbol: String
    let tint: Color

    init(_ symbol: String, tint: Color) {
        self.symbol = symbol
        self.tint = tint
    }

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: 40, height: 40)
            .background(tint.opacity(0.11), in: RoundedRectangle(cornerRadius: 11))
            .accessibilityHidden(true)
    }
}

struct NotchProgress: View {
    let fraction: Double
    let color: Color
    let height: CGFloat

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.17))
                Capsule().fill(color).frame(width: geometry.size.width * min(1, max(0, fraction)))
            }
        }
        .frame(height: height)
        .accessibilityLabel("Progress")
        .accessibilityValue(fraction.formatted(.percent))
        .transaction { $0.animation = nil }
    }
}

@MainActor
struct NotchArtwork: View {
    let data: Data?
    let playing: Bool
    let size: CGFloat
    var sourceBundleIdentifier: String? = nil
    @ViewState private var sourceIcon: NSImage?
    @StateObject private var artwork: NotchArtworkImage

    init(data: Data?, playing: Bool, size: CGFloat, sourceBundleIdentifier: String? = nil) {
        self.data = data
        self.playing = playing
        self.size = size
        self.sourceBundleIdentifier = sourceBundleIdentifier
        _artwork = StateObject(wrappedValue: NotchArtworkImage(data: data))
    }

    var body: some View {
        Group {
            if let image = artwork.image {
                Image(nsImage: image).resizable().scaledToFill()
            } else if let sourceIcon {
                Image(nsImage: sourceIcon).resizable().scaledToFit()
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: max(8, size * 0.34), weight: .semibold))
                    .foregroundStyle(notchMint)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(notchSurface)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.2))
        .contentTransition(.opacity)
        .animation(.easeInOut(duration: NotchDesign.trackContentDuration), value: data)
        .opacity(playing ? 1 : 0.72)
        .scaleEffect(playing ? 1 : 0.93)
        .animation(.easeInOut(duration: 0.18), value: playing)
        .accessibilityHidden(true)
        .onChange(of: data) { _, data in artwork.update(data) }
        .task(id: data == nil ? sourceBundleIdentifier : nil) {
            sourceIcon = data == nil ? sourceBundleIdentifier
                .flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
                .map { NSWorkspace.shared.icon(forFile: $0.path) } : nil
        }
    }
}

struct NotchCallTimer: View {
    let startedAt: Date
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let time = notchTime(max(0, context.date.timeIntervalSince(startedAt)))
            Text(time)
                .monospacedDigit()
        }
    }
}

func notchTime(_ seconds: TimeInterval) -> String {
    let total = Int(seconds)
    let hours = total / 3600
    let minutes = total / 60 % 60
    let remainder = total % 60
    if hours > 0 { return String(format: "%d:%02d:%02d", hours, minutes, remainder) }
    return String(format: "%d:%02d", minutes, remainder)
}

extension View {
    @ViewBuilder
    func notchGlass<S: InsettableShape>(shape: S, interactive: Bool = true) -> some View {
        if #available(macOS 26, *) {
            self.glassEffect(.regular.interactive(interactive), in: shape)
        } else {
            self.background(.white.opacity(0.085), in: shape)
                .overlay { shape.strokeBorder(.white.opacity(0.09)).allowsHitTesting(false) }
        }
    }
}

struct NotchScrubTrack: View {
    let fraction: Double
    let label: String
    let value: String
    let enabled: Bool
    var increment = 0.05
    var continuous = false
    var emphasizesDrag = false
    var onPreview: (Double?) -> Void = { _ in }
    let onSet: (Double) -> Void
    @ViewState private var preview: Double?
    @ViewState private var lastAppliedStep: Int?
    @GestureState private var scrubbing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            let width = max(1, geometry.size.width)
            let level = min(1, max(0, preview ?? fraction))
            ZStack(alignment: .leading) {
                NotchLevelTrack(fraction: level, height: scrubbing && emphasizesDrag ? 8 : 5)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: scrubbing)
                    .transaction { if !emphasizesDrag { $0.animation = nil } }
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).updating($scrubbing) { _, active, _ in
                active = enabled
            }.onChanged { gesture in
                guard enabled else { return }
                let value = min(1, max(0, gesture.location.x / width))
                preview = value
                onPreview(value)
                if continuous { apply(value) }
            }.onEnded { gesture in
                if enabled { apply(min(1, max(0, gesture.location.x / width))) }
                preview = nil
                lastAppliedStep = nil
                onPreview(nil)
            })
        }
        // Enlarge the grab area without shifting the player rows around it.
        .frame(height: 25)
        .padding(.vertical, -4)
        .onChange(of: scrubbing) { _, active in
            if !active {
                preview = nil
                lastAppliedStep = nil
                onPreview(nil)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(value)
        .accessibilityAdjustableAction { direction in
            guard enabled else { return }
            switch direction {
            case .increment: onSet(min(1, fraction + increment))
            case .decrement: onSet(max(0, fraction - increment))
            @unknown default: break
            }
        }
        .disabled(!enabled)
    }

    private func apply(_ value: Double) {
        guard continuous else { onSet(value); return }
        // Volume commands are whole percentages. Don't rewrite the device for
        // pointer movement that hasn't changed the audible setting.
        let step = Int((value * 100).rounded())
        guard step != lastAppliedStep else { return }
        lastAppliedStep = step
        onSet(Double(step) / 100)
    }
}

struct NotchLevelTrack: View {
    let fraction: Double
    let height: CGFloat

    var body: some View {
        GeometryReader { geometry in
            Capsule().fill(NotchPalette.track)
                .overlay(alignment: .leading) {
                    Capsule().fill(NotchPalette.fill)
                        .frame(width: geometry.size.width * min(1, max(0, fraction)))
                }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

enum NotchPalette {
    static let secondary = Color(white: 0.55)
    static let track = Color(white: 0.16)
    static let fill = Color(white: 0.56)
    static let selected = Color(white: 0.12)
    static let calendarAccent = Color(red: 0.66, green: 0.81, blue: 0.87)

    static func eventColor(_ hex: UInt32?) -> Color {
        guard let hex else { return calendarAccent }
        return Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                     blue: Double(hex & 0xFF) / 255)
    }
}

struct NotchPlaybackBars: View {
    let playing: Bool
    let reducedMotion: Bool
    let tint: Color
    var audioLevels: SystemAudioLevelMonitor? = nil

    var body: some View {
        Group {
            if let audioLevels {
                NotchLivePlaybackBars(monitor: audioLevels, moving: playing && !reducedMotion, tint: tint)
            } else {
                PlaybackLevelBars(levels: [], moving: false, tint: tint)
            }
        }
        .frame(width: 21, height: 17)
        .accessibilityHidden(true)
    }
}

private struct PlaybackLevelBars: View {
    let levels: [Double]
    let moving: Bool
    let tint: Color

    var body: some View {
        HStack(spacing: 2.2) {
            ForEach(0..<5) { index in
                let level = moving && levels.indices.contains(index) ? levels[index] : 0
                Capsule().fill(tint.opacity(moving ? 1 : 0.45))
                    .frame(width: 1.8, height: 3 + 14 * min(1, max(0, level)))
            }
        }
        .animation(moving ? .linear(duration: 0.06) : nil, value: levels)
    }
}
