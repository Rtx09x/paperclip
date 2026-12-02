import AppKit

struct NotchScrollGesture {
    enum Result: Equatable {
        case passThrough, consume, up, down, left, right
    }

    private var x: CGFloat = 0
    private var y: CGFloat = 0
    private var active = false
    private var acted = false
    private var scrollsContent = false
    private var choosingRulerAxis = false

    var downwardPull: CGFloat {
        active && !acted && y > abs(x) * 1.35 ? y : 0
    }

    mutating func handle(x: CGFloat, y: CGFloat, phase: NSEvent.Phase, momentum: NSEvent.Phase,
                         natural: Bool, scrollsContent: Bool, overRuler: Bool = false, deferDownward: Bool = false) -> Result {
        if !momentum.isEmpty { return self.scrollsContent ? .passThrough : .consume }
        guard !phase.isEmpty else { return .passThrough }
        if phase.contains(.ended) || phase.contains(.cancelled) {
            let committed = phase.contains(.ended) && !self.scrollsContent && deferDownward && downwardPull >= 28
            active = false
            if committed { return .down }
            return self.scrollsContent ? .passThrough : .consume
        }
        if phase.contains(.mayBegin) && !phase.contains(.began) {
            return scrollsContent ? .passThrough : .consume
        }
        if !active || phase.contains(.began) {
            active = true
            acted = false
            self.x = 0
            self.y = 0
            choosingRulerAxis = overRuler
            self.scrollsContent = scrollsContent
        }
        guard !self.scrollsContent else { return .passThrough }
        guard !acted else { return .consume }

        // Normalize to the physical gesture. In AppKit's natural scroll direction,
        // the negative vertical delta corresponds to fingers traveling upward.
        let direction: CGFloat = natural ? 1 : -1
        self.x += x * direction
        self.y += y * direction
        let distanceX = abs(self.x)
        let distanceY = abs(self.y)
        if choosingRulerAxis {
            guard max(distanceX, distanceY) >= 2 else { return .consume }
            choosingRulerAxis = false
            if distanceX > distanceY {
                self.scrollsContent = true
                return .passThrough
            }
        }
        if distanceY >= 28 && distanceY > distanceX * 1.35 {
            if deferDownward && self.y > 0 { return .consume }
            acted = true
            return self.y < 0 ? .up : .down
        }
        if distanceX >= 40 && distanceX > distanceY * 1.35 {
            acted = true
            return self.x < 0 ? .left : .right
        }
        return .consume
    }
}
