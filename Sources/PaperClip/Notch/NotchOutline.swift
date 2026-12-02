import DynamicLanding
import SwiftUI

struct NotchOutline: InsettableShape {
    let restHeight: CGFloat
    var physicalWidth: CGFloat = 0
    var compactWidth: CGFloat = 0
    var inset: CGFloat = 0

    func path(in bounds: CGRect) -> Path {
        let rect = bounds.insetBy(dx: inset, dy: inset)
        let expansion = min(1, max(0, (rect.height - restHeight) / 144))
        let shoulder = NotchDesign.compactTopCorner + (NotchDesign.shoulder - NotchDesign.compactTopCorner) * expansion
        let corner = NotchDesign.compactBottomCorner + (NotchDesign.expandedCorner - NotchDesign.compactBottomCorner) * expansion
        let corners = NotchDesign.contourCorners(width: bounds.width, physicalWidth: physicalWidth,
                                                 compactWidth: compactWidth, shoulder: shoulder, corner: corner)
        return IslandShape(look: .notch, topCornerRadius: corners.top,
                           bottomCornerRadius: corners.bottom, expandedNotchCurves: expansion).path(in: rect)
    }

    func inset(by amount: CGFloat) -> Self {
        Self(restHeight: restHeight, physicalWidth: physicalWidth,
             compactWidth: compactWidth, inset: inset + amount)
    }
}
