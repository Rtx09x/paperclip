// DynamicLanding — IslandShape.swift
import SwiftUI

/// The island's silhouette. Notch look: the top corners flare outward so the shape meets the
/// menu bar like the real notch; pill look: rounded below, and flat on top but for small
/// fillets (`topCornerRadius`) that round the join between the screen's edge and its sides.
/// Both are the one construction; a top radius of zero is a plain flat top.
public struct IslandShape: Shape {
    public var look: IslandLook
    public var topCornerRadius: CGFloat
    public var bottomCornerRadius: CGFloat
    var expandedNotchCurves: CGFloat

    public init(look: IslandLook, topCornerRadius: CGFloat, bottomCornerRadius: CGFloat) {
        self.init(look: look, topCornerRadius: topCornerRadius, bottomCornerRadius: bottomCornerRadius, expandedNotchCurves: 0)
    }

    public init(look: IslandLook, topCornerRadius: CGFloat, bottomCornerRadius: CGFloat, expandedNotchCurves: CGFloat) {
        self.look = look
        self.topCornerRadius = topCornerRadius
        self.bottomCornerRadius = bottomCornerRadius
        self.expandedNotchCurves = expandedNotchCurves
    }

    public var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, CGFloat> {
        get { AnimatablePair(AnimatablePair(topCornerRadius, bottomCornerRadius), expandedNotchCurves) }
        set {
            topCornerRadius = newValue.first.first
            bottomCornerRadius = newValue.first.second
            expandedNotchCurves = newValue.second
        }
    }

    public func path(in rect: CGRect) -> Path {
        switch look {
        case .pill where topCornerRadius <= 0:
            return Path(roundedRect: rect, cornerRadii: RectangleCornerRadii(
                topLeading: 0, bottomLeading: bottomCornerRadius, bottomTrailing: bottomCornerRadius, topTrailing: 0))
        case .pill, .notch:
            let top = min(topCornerRadius, rect.width / 4, rect.height / 2)
            let bottom = min(bottomCornerRadius, (rect.width - 2 * top) / 2, max(0, rect.height - top))
            // Two-thirds is the original quadratic expressed as a cubic. Interpolating
            // its handles keeps the contour continuous between compact and expanded.
            let blend = min(1, max(0, expandedNotchCurves))
            let topRun = top * (2.0 / 3 + (0.60 - 2.0 / 3) * blend)
            let topRise = top * (2.0 / 3 + (0.82 - 2.0 / 3) * blend)
            let lowerSideRun = bottom * (2.0 / 3 + (0.53 - 2.0 / 3) * blend)
            let lowerBaseRun = bottom * (2.0 / 3 + (0.69 - 2.0 / 3) * blend)
            let left = rect.minX + top
            let right = rect.maxX - top
            let shoulder = rect.minY + top
            let floor = rect.maxY
            let turnStart = floor - bottom
            var path = Path()
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addCurve(to: CGPoint(x: left, y: shoulder),
                          control1: CGPoint(x: rect.minX + topRun, y: rect.minY),
                          control2: CGPoint(x: left, y: shoulder - topRise))
            path.addLine(to: CGPoint(x: left, y: turnStart))
            path.addCurve(to: CGPoint(x: left + bottom, y: floor),
                          control1: CGPoint(x: left, y: turnStart + lowerSideRun),
                          control2: CGPoint(x: left + bottom - lowerBaseRun, y: floor))
            path.addLine(to: CGPoint(x: right - bottom, y: floor))
            path.addCurve(to: CGPoint(x: right, y: turnStart),
                          control1: CGPoint(x: right - bottom + lowerBaseRun, y: floor),
                          control2: CGPoint(x: right, y: turnStart + lowerSideRun))
            path.addLine(to: CGPoint(x: right, y: shoulder))
            path.addCurve(to: CGPoint(x: rect.maxX, y: rect.minY),
                          control1: CGPoint(x: right, y: shoulder - topRise),
                          control2: CGPoint(x: rect.maxX - topRun, y: rect.minY))
            path.closeSubpath()
            return path
        }
    }
}
