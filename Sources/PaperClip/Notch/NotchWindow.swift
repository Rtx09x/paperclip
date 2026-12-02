import AppKit
import QuartzCore
import SwiftUI

extension NSScreen {
    var notchDisplayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    var notchCenter: CGFloat {
        guard let left = auxiliaryTopLeftArea, let right = auxiliaryTopRightArea else { return frame.midX }
        return (left.maxX + right.minX) / 2
    }

    var notchWidth: CGFloat {
        guard let left = auxiliaryTopLeftArea, let right = auxiliaryTopRightArea else { return 102 }
        return right.minX > left.maxX ? right.minX - left.maxX : 102
    }

    var notchTarget: NSRect {
        let band = safeAreaInsets.top
        let height = (band > 0 ? band : 28) + NotchActivity.quiet.extraCompactHeight
        return NSRect(x: notchCenter - notchWidth / 2, y: frame.maxY - height, width: notchWidth, height: height)
    }
}

@MainActor
final class NotchSurface: NSObject {
    enum Feedback { case hover, drop, timerDetent }
    var screen: NSScreen
    let id: CGDirectDisplayID
    let panel: NotchPanel
    let host: NotchHost
    private let presentation = NotchPresentation()
    private let container = NSView()
    private let shadowLayer = CALayer()
    private let shadowPanel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private let shadowContainer = NSView()
    private weak var controller: NotchController?
    private var targetFrame = NSRect.zero
    private(set) var presentedFrame = NSRect.zero
    private var sizeAnimation: NotchFrameAnimation?
    private var displayLink: CADisplayLink?
    private var pull: CGFloat = 0
    private var wasExpanded = false
    private var wasShowingMediaOutput = false

    init(screen: NSScreen, id: CGDirectDisplayID, controller: NotchController) {
        self.screen = screen
        self.id = id
        self.controller = controller
        panel = NotchPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        host = NotchHost(
            rootView: NotchView(controller: controller, presentation: presentation, screenID: id, cutout: screen.notchWidth, band: screen.safeAreaInsets.top)
        )
        super.init()
        panel.controller = controller
        panel.displayID = id
        host.controller = controller
        host.displayID = id
        host.registerForDraggedTypes([.fileURL, .URL, .string])
        container.addSubview(host)
        shadowContainer.wantsLayer = true
        shadowLayer.shadowColor = NSColor.black.cgColor
        shadowLayer.shadowRadius = 18
        shadowLayer.shadowOffset = CGSize(width: 0, height: -8)
        shadowContainer.layer?.addSublayer(shadowLayer)
        shadowPanel.contentView = shadowContainer
        shadowPanel.backgroundColor = .clear
        shadowPanel.isOpaque = false
        shadowPanel.hasShadow = false
        shadowPanel.ignoresMouseEvents = true
        shadowPanel.hidesOnDeactivate = false
        shadowPanel.animationBehavior = .none
        shadowPanel.isExcludedFromWindowsMenu = true
        panel.contentView = container
        panel.title = "PaperClip notch"
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.isMovable = false
        panel.isExcludedFromWindowsMenu = true
        panel.animationBehavior = .none
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        shadowPanel.level = panel.level
        panel.setAccessibilityTitle("PaperClip notch")
    }

    var target: NSRect { screen.notchTarget }

    var expandedWidth: CGFloat {
        let scale = max(0.85, min(controller?.preferences.scale ?? 1, 1.2))
        return min(NotchDesign.expandedWidth * scale, screen.frame.width - 24)
    }

    var restingFrame: NSRect {
        let activity = controller?.compactActivity ?? .quiet
        return compactFrame(for: activity)
    }

    var contourWidth: CGFloat {
        guard let controller else { return screen.notchWidth }
        if case .hud(let hud) = controller.compactActivity, hud.usesCompactToggle { return compactWidth(extra: NotchDesign.toggleStripExtraWidth) }
        if case .hud(let hud) = controller.compactActivity, hud.isPowerFeedback {
            return powerStripWidth(for: hud)
        }
        return compactWidth(extra: max(NotchDesign.mediaCompactExtraWidth, controller.compactActivity.extraCompactWidth(controller: controller)))
    }

    private func compactWidth(extra: CGFloat) -> CGFloat {
        let scale = max(0.85, min(controller?.preferences.scale ?? 1, 1.2))
        let limit = max(screen.notchWidth + 18, expandedWidth - 10)
        return min(screen.notchWidth + extra * scale, limit, screen.frame.width - 24)
    }

    func containsPointer(_ point: NSPoint, includingDestination: Bool = false) -> Bool {
        let margin = includingDestination ? NotchDesign.hoverBuffer : 0
        return presentedFrame.insetBy(dx: -margin, dy: -margin).containsNotchPointer(point)
            || (includingDestination && targetFrame.insetBy(dx: -margin, dy: -margin).containsNotchPointer(point))
    }

    func layout(animated: Bool) {
        guard let controller else { return }
        let behavior: NSWindow.CollectionBehavior = controller.preferences.showInFullscreen
            ? [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            : [.canJoinAllSpaces, .stationary, .ignoresCycle]
        if panel.collectionBehavior != behavior { panel.collectionBehavior = behavior }
        if shadowPanel.collectionBehavior != behavior { shadowPanel.collectionBehavior = behavior }
        let sharing: NSWindow.SharingType = controller.preferences.hideFromCapture ? .none : .readOnly
        if panel.sharingType != sharing { panel.sharingType = sharing }
        if shadowPanel.sharingType != sharing { shadowPanel.sharingType = sharing }
        host.setTouchFeedbackEnabled(controller.preferences.haptics)

        let band = screen.safeAreaInsets.top
        let cutout = screen.notchWidth
        if host.rootView.cutout != cutout || host.rootView.band != band {
            host.rootView = NotchView(controller: controller, presentation: presentation, screenID: id, cutout: cutout, band: band)
        }

        if controller.welcomeScreen == id {
            resize(to: frame(width: expandedWidth, height: band + NotchWelcomeView.contentHeight), animated: false)
            return
        }

        let activity = controller.activity(on: id)
        let expanded = controller.isExpanded(on: id)
        if expanded && wasExpanded && wasShowingMediaOutput != controller.showsMediaOutput {
            presentation.resizingMediaOutput = true
        }
        if !expanded { presentation.resizingMediaOutput = false }
        wasShowingMediaOutput = controller.showsMediaOutput
        if expanded && !presentation.expandedContentVisible { presentation.expandedContentVisible = true }
        if !expanded { pull = 0 }
        let restBand = band > 0 ? band : 28
        let destination = expanded
            ? frame(width: expandedWidth, height: restBand + controller.expandedHeight(for: activity) + pull)
            : compactFrame(for: activity)
        let opening = expanded && !wasExpanded
        wasExpanded = expanded
        resize(to: destination, animated: animated && panel.isVisible, opening: opening)
    }

    func setPull(_ distance: CGFloat, released: Bool) {
        guard let controller, controller.isExpanded(on: id), !controller.reduceMotion else { return }
        let next = NotchDesign.pull(for: distance)
        guard next != pull else { return }
        pull = next
        let band = screen.safeAreaInsets.top
        let height = (band > 0 ? band : 28) + controller.expandedHeight(for: controller.activity(on: id)) + pull
        let destination = frame(width: expandedWidth, height: height)
        if released {
            resize(to: destination, animated: true, springReturn: true)
        } else {
            stopAnimation()
            targetFrame = destination
            let envelope = frame(width: expandedWidth, height: height - pull + NotchDesign.maximumPull)
            if !panel.frame.contains(envelope) { panel.setFrame(envelope, display: false) }
            present(destination)
        }
    }

    func close() {
        stopAnimation()
        presentation.expandedContentVisible = false
        presentation.resizingMediaOutput = false
        shadowPanel.close()
        panel.close()
    }

    func pulse(_ feedback: Feedback) {
        guard controller?.preferences.haptics == true else { return }
        switch feedback {
        case .hover: break
        case .drop, .timerDetent: guard host.hasTrackpadContact, host.hasRecentTrackpadMotion else { return }
        }
        let pattern: NSHapticFeedbackManager.FeedbackPattern = feedback == .hover ? .levelChange : .alignment
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }

    private func compactFrame(for activity: NotchActivity) -> NSRect {
        guard activity != .quiet,
              let controller else { return target }
        let band = screen.safeAreaInsets.top
        let height = (band > 0 ? band : 28) + activity.extraCompactHeight
        let width: CGFloat
        if controller.retractingStrip {
            width = controller.retainsStripCorners
                ? NotchDesign.trackRetractionWidth(physicalWidth: screen.notchWidth, compactWidth: contourWidth)
                : screen.notchWidth
        } else if activity.usesLevelStrip {
            let centralGap = band > 0 ? screen.notchWidth : 10
            let wings = activity == .drop
                ? activity.extraCompactWidth(controller: controller)
                : NotchHUDLevel.stripWidth(cutout: 0, showsNumber: controller.preferences.showHUDNumbers != false)
            width = min(screen.frame.width - 24, centralGap + wings)
        } else if case .hud(let hud) = activity, hud.usesCompactToggle {
            width = compactWidth(extra: NotchDesign.toggleStripExtraWidth)
        } else if case .hud(let hud) = activity {
            width = hud.isPowerFeedback ? powerStripWidth(for: hud) : expandedWidth
        } else {
            width = compactWidth(extra: activity.extraCompactWidth(controller: controller))
        }
        return frame(width: width, height: height)
    }

    private func powerStripWidth(for hud: NotchHUD) -> CGFloat {
        let centralGap = screen.safeAreaInsets.top > 0 ? screen.notchWidth : 10
        let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        let titleWidth = ceil((hud.title as NSString).size(withAttributes: [.font: font]).width)
        let wing = max(hud.fraction == nil ? 106 : 96, titleWidth + NotchDesign.compactTopCorner + 20)
        return min(screen.frame.width - 24, centralGap + 2 * wing)
    }

    private func resize(to destination: NSRect, animated: Bool, springReturn: Bool = false, opening: Bool = false) {
        let current = presentedFrame
        guard destination != targetFrame || (!animated && destination != current) else { return }
        targetFrame = destination
        if !animated || current.isEmpty || current == destination {
            stopAnimation()
            settle(at: destination)
            return
        }

        let heightDelta = destination.height - current.height
        let isOpening = opening
        let isClosing = destination.height <= restingFrame.height + 12 && current.height > restingFrame.height + 12
        let compactTransition = !presentation.expandedContentVisible && !opening
        let travel = max(abs(destination.width - current.width) / 186, abs(heightDelta) / 81)
        let duration: Double
        if isOpening { duration = NotchDesign.openDuration / NotchDesign.speed }
        else if compactTransition {
            duration = NotchDesign.stripTransitionDuration / NotchDesign.speed
        }
        else if isClosing { duration = NotchDesign.closeDuration / NotchDesign.speed }
        else if springReturn { duration = NotchDesign.pullReturnDuration }
        else { duration = 0.18 * min(1, max(0.55, sqrt(travel))) }
        let animation = NotchFrameAnimation(
            start: current, end: destination, startedAt: CACurrentMediaTime(),
            duration: duration, opening: isOpening || springReturn,
            reversible: compactTransition
        )
        sizeAnimation = animation
        // Keep the WindowServer surface stationary during the spring. AppKit lays
        // out only the notch content while it moves within the transition's bounds.
        panel.setFrame(animation.envelope, display: false)
        present(current)
        guard displayLink == nil else { return }
        let link = panel.displayLink(target: self, selector: #selector(animateFrame(_:)))
        displayLink = link
        link.add(to: .main, forMode: .common)
    }

    @objc private func animateFrame(_ link: CADisplayLink) {
        guard let motion = sizeAnimation else { return }
        let elapsed = link.targetTimestamp - motion.startedAt
        if elapsed >= motion.duration {
            stopAnimation()
            settle(at: motion.end)
        } else {
            present(motion.sample(elapsed: elapsed))
        }
    }

    private func present(_ frame: NSRect) {
        presentedFrame = frame
        host.frame = frame.offsetBy(dx: -panel.frame.minX, dy: -panel.frame.minY)
        let shadowBounds = shadowEnvelope(panel.frame)
        if shadowPanel.frame != shadowBounds { shadowPanel.setFrame(shadowBounds, display: false) }
        let band = screen.safeAreaInsets.top > 0 ? screen.safeAreaInsets.top : 28
        let outline = NotchOutline(restHeight: band,
                                   physicalWidth: screen.safeAreaInsets.top > 0 && controller?.retainsStripCorners != true ? screen.notchWidth : 0,
                                   compactWidth: contourWidth)
        var transform = CGAffineTransform(a: 1, b: 0, c: 0, d: -1,
                                         tx: frame.minX - shadowBounds.minX, ty: frame.maxY - shadowBounds.minY)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shadowLayer.frame = shadowContainer.bounds
        shadowLayer.shadowPath = outline.path(in: CGRect(origin: .zero, size: frame.size)).cgPath.copy(using: &transform)
        let shadowProgress = min(1, max(0, (frame.height - band) / 144))
        shadowLayer.shadowOpacity = presentation.expandedContentVisible || controller?.welcomeScreen == id ?
            Float(shadowProgress * shadowProgress * (3 - 2 * shadowProgress)) * 0.45 : 0
        CATransaction.commit()
        if shadowLayer.shadowOpacity > 0 && panel.isVisible {
            if !shadowPanel.isVisible { shadowPanel.order(.below, relativeTo: panel.windowNumber) }
        } else if shadowPanel.isVisible {
            shadowPanel.orderOut(nil)
        }
    }

    private func settle(at frame: NSRect) {
        let expanded = controller?.isExpanded(on: id) == true
        if !expanded && presentation.expandedContentVisible { presentation.expandedContentVisible = false }
        // Keep the same backing surface through the last frame of the spring.
        // Reclaim its transparent margins when the notch comes back to rest.
        if panel.frame != frame && (!expanded || !panel.frame.contains(frame)) {
            panel.setFrame(frame, display: false)
        }
        present(frame)
        if presentation.resizingMediaOutput { presentation.resizingMediaOutput = false }
        controller?.surfaceDidSettle(on: id)
    }

    private func shadowEnvelope(_ frame: NSRect) -> NSRect {
        NSRect(x: frame.minX - 40, y: frame.minY - 40,
               width: frame.width + 80, height: frame.height + 40)
    }

    private func stopAnimation() {
        displayLink?.invalidate()
        displayLink = nil
        sizeAnimation = nil
    }

    private func frame(width: CGFloat, height: CGFloat) -> NSRect {
        let origin = NSPoint(x: screen.notchCenter - width / 2, y: screen.frame.maxY - height)
        return NSRect(origin: origin, size: NSSize(width: width, height: height))
    }
}

extension NotchActivity {
    var expandedHeight: CGFloat {
        if case .call = self { return 74 }
        return 144
    }

    @MainActor
    func extraCompactWidth(controller: NotchController) -> CGFloat {
        switch self {
        case .quiet, .main, .timer: return 0
        case .drop: return 2 * NotchDropStrip.wingWidth
        case .transfer: return NotchHUDLevel.stripWidth(cutout: 0, showsNumber: controller.preferences.showHUDNumbers != false)
        case .call(let call):
            let font = NSFont.systemFont(ofSize: 11, weight: .semibold)
            let nameWidth = ceil((call.title as NSString).size(withAttributes: [.font: font]).width)
            return 2 * (min(74, max(54, nameWidth)) + NotchDesign.compactTopCorner + 13)
        case .media: return controller.preferences.idleActivity == .combined && controller.snapshot.calendar != nil ? 104 : NotchDesign.mediaCompactExtraWidth
        case .calendar: return 132
        case .hud: return 162
        }
    }

    var extraCompactHeight: CGFloat {
        switch self {
        case .call: return NotchDesign.compactBottomExtension
        case .media, .calendar, .quiet, .main, .timer, .hud, .transfer, .drop: return NotchDesign.compactBottomExtension
        }
    }
}

private extension NSRect {
    func containsNotchPointer(_ point: NSPoint) -> Bool {
        !isEmpty && point.x >= minX && point.x < maxX && point.y >= minY && point.y <= maxY
    }
}
