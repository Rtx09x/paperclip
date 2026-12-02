import AppKit
import SwiftUI

/// Long titles move only while their activity is visible and motion is enabled.
struct NotchMarqueeText: View {
    let text: String
    let animates: Bool
    var fontSize: CGFloat = 14
    var semibold = false
    @ViewState private var startedAt = Date()

    private var textWidth: CGFloat {
        (text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: fontSize,
                                                                     weight: semibold ? .semibold : .medium)]).width
    }

    var body: some View {
        GeometryReader { geometry in
            let overflow = max(0, textWidth - geometry.size.width)
            TimelineView(.animation(minimumInterval: 1 / 30, paused: !animates || overflow <= 2)) { context in
                let offset = animates ? offset(for: context.date.timeIntervalSince(startedAt), overflow: overflow) : 0
                Text(text)
                    .font(.system(size: fontSize, weight: semibold ? .semibold : .medium))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .offset(x: -offset)
                    .frame(width: geometry.size.width, height: geometry.size.height, alignment: .leading)
                    .mask {
                        LinearGradient(stops: [
                            .init(color: offset > 0.5 ? .clear : .black, location: 0),
                            .init(color: .black, location: 0.06),
                            .init(color: .black, location: 0.94),
                            .init(color: overflow - offset > 0.5 ? .clear : .black, location: 1)
                        ], startPoint: .leading, endPoint: .trailing)
                    }
                    .clipped()
            }
        }
        .frame(height: fontSize + 4)
        .onChange(of: text) { _, _ in startedAt = Date() }
        .onChange(of: animates) { _, active in if active { startedAt = Date() } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }

    private func offset(for elapsed: TimeInterval, overflow: CGFloat) -> CGFloat {
        guard overflow > 2 else { return 0 }
        let hold = 1.4
        let travel = Double(overflow) / 24
        let phase = max(0, elapsed).truncatingRemainder(dividingBy: 2 * (hold + travel))
        if phase < hold { return 0 }
        if phase < hold + travel { return overflow * smooth((phase - hold) / travel) }
        if phase < 2 * hold + travel { return overflow }
        return overflow * (1 - smooth((phase - 2 * hold - travel) / travel))
    }

    private func smooth(_ progress: Double) -> CGFloat {
        let value = min(1, max(0, progress))
        return CGFloat(value * value * (3 - 2 * value))
    }
}
