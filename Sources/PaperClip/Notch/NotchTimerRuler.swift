import AppKit
import SwiftUI

@MainActor
struct NotchTimerRuler: View {
    @ObservedObject var timer: NotchTimer
    let scrollHover: (Bool) -> Void
    let tickFeedback: () -> Void

    @ViewState private var position: Double?

    private let tickSpacing: CGFloat = 13
    private var center: Double { position ?? Double(timer.minutes) }

    var body: some View {
        Canvas { context, size in
            let midpoint = size.width / 2
            let ticksOnEitherSide = Int(ceil(midpoint / tickSpacing))
            let low = max(NotchTimer.durationRange.lowerBound, Int(floor(center)) - ticksOnEitherSide)
            let high = min(NotchTimer.durationRange.upperBound, Int(ceil(center)) + ticksOnEitherSide)
            for tick in low...high {
                let x = midpoint + (Double(tick) - center) * tickSpacing
                let labeled = tick == NotchTimer.durationRange.lowerBound || tick.isMultiple(of: 5)
                let height: CGFloat = labeled ? 13 : 7
                let opacity = min(1, max(0, (midpoint - abs(x - midpoint)) / 30))
                let mark = CGRect(x: x - 0.5, y: 17 - height, width: 1, height: height)
                context.fill(Path(roundedRect: mark, cornerRadius: 0.5),
                             with: .color(.white.opacity(opacity * (labeled ? 0.53 : 0.27))))
                if labeled {
                    context.draw(Text("\(tick)").font(.system(size: 9, weight: .medium).monospacedDigit())
                        .foregroundStyle(notchSecondary.opacity(opacity)), at: CGPoint(x: x, y: 27))
                }
            }
            let indicator = CGRect(x: midpoint - 1, y: 0, width: 2, height: 19)
            context.fill(Path(roundedRect: indicator, cornerRadius: 1), with: .color(notchMint))
        }
        .overlay {
            NotchTimerRulerInput(tickSpacing: tickSpacing, hover: scrollHover, move: move, snap: snap)
                .accessibilityHidden(true)
        }
        .frame(height: 35)
        .accessibilityElement()
        .accessibilityLabel("Timer duration")
        .accessibilityValue(Text("\(timer.minutes) minutes"))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: timer.setMinutes(timer.minutes + 1)
            case .decrement: timer.setMinutes(timer.minutes - 1)
            @unknown default: break
            }
        }
        .onDisappear { scrollHover(false) }
    }

    private func move(_ ticks: Double) {
        let next = min(Double(NotchTimer.durationRange.upperBound),
                       max(Double(NotchTimer.durationRange.lowerBound), center + ticks))
        position = next
        if timer.setMinutes(Int(next.rounded())) { tickFeedback() }
    }

    private func snap() {
        position = nil
    }
}

private struct NotchTimerRulerInput: NSViewRepresentable {
    let tickSpacing: CGFloat
    let hover: (Bool) -> Void
    let move: (Double) -> Void
    let snap: () -> Void

    func makeNSView(context: Context) -> InputView { InputView() }

    func updateNSView(_ view: InputView, context: Context) {
        view.tickSpacing = tickSpacing
        view.hover = hover
        view.move = move
        view.snap = snap
    }

    final class InputView: NSView {
        var tickSpacing: CGFloat = 13
        var hover: (Bool) -> Void = { _ in }
        var move: (Double) -> Void = { _ in }
        var snap: () -> Void = {}
        private var tracking: NSTrackingArea?
        private var dragged = false
        private var horizontalScroll: Bool?

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let tracking { removeTrackingArea(tracking) }
            let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                      owner: self)
            addTrackingArea(area)
            tracking = area
        }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .resizeLeftRight)
        }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseEntered(with event: NSEvent) { hover(true) }
        override func mouseExited(with event: NSEvent) { hover(false) }

        override func mouseDown(with event: NSEvent) { dragged = false }

        override func mouseDragged(with event: NSEvent) {
            dragged = true
            move(-event.deltaX / tickSpacing)
        }

        override func mouseUp(with event: NSEvent) {
            if !dragged {
                let x = convert(event.locationInWindow, from: nil).x
                move(((x - bounds.midX) / tickSpacing).rounded())
            }
            snap()
        }

        override func scrollWheel(with event: NSEvent) {
            guard event.momentumPhase.isEmpty else { return }
            if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
                horizontalScroll = nil
                snap()
                return
            }
            let x = -event.scrollingDeltaX
            let y = event.scrollingDeltaY
            guard x != 0 || y != 0 else { return }
            if !event.hasPreciseScrollingDeltas {
                let delta = abs(x) > abs(y) ? x : y
                move(delta.sign == .minus ? -1 : 1)
                snap()
                return
            }
            if event.phase.contains(.began) || horizontalScroll == nil {
                horizontalScroll = abs(x) > abs(y)
            }
            move((horizontalScroll == true ? x : y) / tickSpacing)
            if event.phase.isEmpty { snap() }
        }
    }
}
