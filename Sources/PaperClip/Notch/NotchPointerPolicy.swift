import Foundation

struct NotchHoverSuppression {
    let origin: NSPoint
    let startedInsideRestingFrame: Bool

    func allowsEntry(at point: NSPoint) -> Bool {
        !startedInsideRestingFrame && hasMoved(to: point)
    }

    func observedDeparture(at point: NSPoint, from restingFrame: NSRect) -> Bool {
        !restingFrame.contains(point) && hasMoved(to: point)
    }

    private func hasMoved(to point: NSPoint) -> Bool {
        hypot(origin.x - point.x, origin.y - point.y) > 3
    }
}

