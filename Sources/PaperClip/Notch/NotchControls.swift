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
    }
}

struct NotchArtwork: View {
    let data: Data?
    let playing: Bool
    let size: CGFloat

    var body: some View {
        Group {
            if let data, let image = NSImage(data: data) {
                Image(nsImage: image).resizable().scaledToFill()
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
        .opacity(playing ? 1 : 0.72)
        .scaleEffect(playing ? 1 : 0.93)
        .animation(.easeInOut(duration: 0.18), value: playing)
        .accessibilityHidden(true)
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
