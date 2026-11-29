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
    var screen: NSScreen
    let id: CGDirectDisplayID
    let panel: NotchPanel
    let host: NotchHost
    private weak var controller: NotchController?
    private var targetFrame = NSRect.zero
    private var sizeAnimation: NotchFrameAnimation?
    private var displayLink: CADisplayLink?

    init(screen: NSScreen, id: CGDirectDisplayID, controller: NotchController) {
        self.screen = screen
        self.id = id
        self.controller = controller
        panel = NotchPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        host = NotchHost(
            rootView: NotchView(controller: controller, screenID: id, cutout: screen.notchWidth, band: screen.safeAreaInsets.top)
        )
        super.init()
        panel.controller = controller
        panel.displayID = id
        host.controller = controller
        host.displayID = id
        host.registerForDraggedTypes([.fileURL])
        panel.contentView = host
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
        panel.setAccessibilityTitle("PaperClip notch")
    }

    var target: NSRect { screen.notchTarget }

    var expandedWidth: CGFloat {
        let scale = max(0.85, min(controller?.preferences.scale ?? 1, 1.2))
        return min(342 * scale, screen.frame.width - 24)
    }

    var restingFrame: NSRect {
        let activity = controller?.compactActivity ?? .quiet
        return compactFrame(for: activity)
    }

    func containsPointer(_ point: NSPoint, includingDestination: Bool = false) -> Bool {
        panel.frame.containsNotchPointer(point)
            || (includingDestination && targetFrame.containsNotchPointer(point))
    }

    func layout(animated: Bool) {
        guard let controller else { return }
        let behavior: NSWindow.CollectionBehavior = controller.preferences.showInFullscreen
            ? [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            : [.canJoinAllSpaces, .stationary, .ignoresCycle]
        if panel.collectionBehavior != behavior { panel.collectionBehavior = behavior }
        let sharing: NSWindow.SharingType = controller.preferences.hideFromCapture ? .none : .readOnly
        if panel.sharingType != sharing { panel.sharingType = sharing }
        host.setTouchFeedbackEnabled(controller.preferences.haptics)

        let band = screen.safeAreaInsets.top
        let cutout = screen.notchWidth
        if host.rootView.cutout != cutout || host.rootView.band != band {
            host.rootView = NotchView(controller: controller, screenID: id, cutout: cutout, band: band)
        }

        let activity = controller.activity(on: id)
        let expanded = controller.isExpanded(on: id)
        let destination = expanded
            ? frame(width: expandedWidth, height: band + activity.expandedHeight)
            : compactFrame(for: activity)
        resize(to: destination, animated: animated && panel.isVisible)
    }

    func close() {
        stopAnimation()
        panel.close()
    }

    func pulse(_ pattern: NSHapticFeedbackManager.FeedbackPattern) {
        guard controller?.preferences.haptics == true, host.hasTrackpadContact else { return }
        if pattern == .generic && !host.hasTrackpadHoverContact { return }
        if pattern == .alignment && !host.hasRecentTrackpadMotion { return }
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }

    private func compactFrame(for activity: NotchActivity) -> NSRect {
        guard activity != .quiet, activity != .phone, activity != .phoneActions,
              let controller else { return target }
        let band = screen.safeAreaInsets.top
        let scale = max(0.85, min(controller.preferences.scale, 1.2))
        let width = screen.notchWidth + activity.extraCompactWidth(controller: controller) * scale
        let compactLimit = max(screen.notchWidth + 18, expandedWidth - 10)
        let height = (band > 0 ? band : 28) + activity.extraCompactHeight
        return frame(width: min(width, compactLimit, screen.frame.width - 24), height: height)
    }

    private func resize(to destination: NSRect, animated: Bool) {
        let current = panel.frame
        guard destination != targetFrame || (!animated && destination != current) else { return }
        targetFrame = destination
        if !animated || current.isEmpty || current == destination {
            stopAnimation()
            panel.setFrame(destination, display: true)
            return
        }

        let grows = destination.height > current.height + 12
        let shrinks = destination.height < current.height - 12
        sizeAnimation = NotchFrameAnimation(
            start: current, end: destination, startedAt: CACurrentMediaTime(),
            duration: grows ? 0.19 : shrinks ? 0.17 : 0.145
        )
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
            panel.setFrame(motion.end, display: true)
        } else {
            panel.setFrame(motion.sample(elapsed: elapsed), display: false)
        }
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

struct NotchFrameAnimation {
    let start: NSRect
    let end: NSRect
    let startedAt: TimeInterval
    let duration: TimeInterval

    func sample(elapsed: TimeInterval) -> NSRect {
        let t = min(1, max(0, elapsed / duration))
        let progress = 0.92 * t * t * (3 - 2 * t) + 0.08 * t
        let width = start.width + (end.width - start.width) * progress
        let height = start.height + (end.height - start.height) * progress
        let midX = start.midX + (end.midX - start.midX) * progress
        let maxY = start.maxY + (end.maxY - start.maxY) * progress
        return NSRect(x: midX - width / 2, y: maxY - height, width: width, height: height)
    }
}

@MainActor
final class NotchPanel: NSPanel {
    weak var controller: NotchController?
    var displayID: CGDirectDisplayID = 0
    private var scrollGesture = NotchScrollGesture()

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .rightMouseDown, let view = contentView {
            controller?.contextMenuWillOpen(on: displayID)
            let menu = NSMenu()
            addMenuItem("Settings…", action: #selector(openSettings), to: menu)
            addMenuItem("History", action: #selector(openHistory), to: menu)
            menu.addItem(.separator())
            addMenuItem("Quit PaperClip", action: #selector(quit), to: menu)
            NSMenu.popUpContextMenu(menu, with: event, for: view)
            controller?.contextMenuDidClose()
            return
        }
        if event.type == .keyDown && event.keyCode == 53 {
            controller?.collapse()
            return
        }
        if event.type == .scrollWheel && handleScroll(event) { return }
        super.sendEvent(event)
    }

    private func addMenuItem(_ title: String, action: Selector, to menu: NSMenu) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        menu.addItem(item)
    }

    @objc private func openSettings() {
        controller?.collapse()
        controller?.actions.settings()
    }

    @objc private func openHistory() {
        controller?.collapse()
        controller?.actions.history()
    }

    @objc private func quit() { controller?.actions.quit() }

    private func handleScroll(_ event: NSEvent) -> Bool {
        guard event.hasPreciseScrollingDeltas else { return false }
        switch scrollGesture.handle(
            x: event.scrollingDeltaX, y: event.scrollingDeltaY,
            phase: event.phase, momentum: event.momentumPhase,
            natural: event.isDirectionInvertedFromDevice,
            scrollsContent: controller?.canScrollContent(on: displayID) == true
        ) {
        case .passThrough:
            return false
        case .consume:
            break
        case .up:
            controller?.collapse(silence: true, suppressingHoverOn: displayID)
        case .down:
            controller?.advance(screen: displayID)
        case .left:
            controller?.performHorizontalSwipe(left: true, on: displayID)
        case .right:
            controller?.performHorizontalSwipe(left: false, on: displayID)
        }
        return true
    }
}

struct NotchScrollGesture {
    enum Result: Equatable {
        case passThrough, consume, up, down, left, right
    }

    private var x: CGFloat = 0
    private var y: CGFloat = 0
    private var active = false
    private var acted = false
    private var scrollsContent = false

    mutating func handle(x: CGFloat, y: CGFloat, phase: NSEvent.Phase, momentum: NSEvent.Phase,
                         natural: Bool, scrollsContent: Bool) -> Result {
        if !momentum.isEmpty { return self.scrollsContent ? .passThrough : .consume }
        guard !phase.isEmpty else { return .passThrough }
        if phase.contains(.ended) || phase.contains(.cancelled) {
            active = false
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
        if distanceY >= 28 && distanceY > distanceX * 1.35 {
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

@MainActor
final class NotchHost: NSView {
    private let hostingView: NotchContentHost

    var rootView: NotchView {
        get { hostingView.rootView }
        set { hostingView.rootView = newValue }
    }

    init(rootView: NotchView) {
        hostingView = NotchContentHost(rootView: rootView)
        super.init(frame: .zero)
        hostingView.touchObserver = self
        hostingView.sizingOptions = []
        hostingView.autoresizingMask = [.width, .height]
        hostingView.frame = bounds
        addSubview(hostingView)
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .inVisibleRect, .activeAlways, .enabledDuringMouseDrag],
            owner: self,
            userInfo: nil
        ))
    }

    required init?(coder: NSCoder) { nil }

    var displayID: CGDirectDisplayID = 0
    weak var controller: NotchController?
    private var pointerEntryTime: TimeInterval?
    private var lastTrackpadMovementTime: TimeInterval?
    private var touching = false

    var hasTrackpadContact: Bool { touching }

    var hasTrackpadHoverContact: Bool {
        guard let pointerEntryTime, let lastTrackpadMovementTime else { return false }
        return abs(pointerEntryTime - lastTrackpadMovementTime) < 0.10
    }

    var hasRecentTrackpadMotion: Bool {
        guard let lastTrackpadMovementTime else { return false }
        let age = ProcessInfo.processInfo.systemUptime - lastTrackpadMovementTime
        return age >= 0 && age < 0.18
    }

    func setTouchFeedbackEnabled(_ enabled: Bool) {
        let types: NSTouch.TouchTypeMask = enabled ? .indirect : []
        guard allowedTouchTypes != types else { return }
        allowedTouchTypes = types
        hostingView.allowedTouchTypes = types
        if !enabled { clearTouchContact() }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseEntered(with event: NSEvent) {
        pointerEntryTime = event.timestamp
        controller?.hover(true, on: displayID)
    }

    override func mouseExited(with event: NSEvent) {
        pointerEntryTime = nil
        clearTouchContact()
        controller?.hover(false, on: displayID)
    }

    override func touchesBegan(with event: NSEvent) { updateTouches(event) }
    override func touchesMoved(with event: NSEvent) { updateTouches(event) }
    override func touchesEnded(with event: NSEvent) { updateTouches(event) }
    override func touchesCancelled(with event: NSEvent) { clearTouchContact() }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { dragOperation(sender) }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let operation = dragOperation(sender)
        if operation.isEmpty { controller?.dragExited(on: displayID) }
        return operation
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        controller?.dragExited(on: displayID)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let point = window?.convertPoint(toScreen: sender.draggingLocation),
              controller?.dragEntered(on: displayID, location: point) == true else { return false }
        let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return controller?.acceptDrop(urls, on: displayID) == true
    }

    fileprivate func updateTouches(_ event: NSEvent) {
        let current = event.touches(matching: .touching, in: self).filter {
            $0.type == .indirect && !$0.isResting
        }
        guard !current.isEmpty else {
            clearTouchContact()
            return
        }
        touching = true
        if current.contains(where: { $0.phase == .moved }) {
            lastTrackpadMovementTime = event.timestamp
        }
    }

    fileprivate func clearTouchContact() {
        touching = false
        lastTrackpadMovementTime = nil
    }

    private func dragOperation(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingSourceOperationMask.contains(.copy),
              sender.draggingPasteboard.availableType(from: [.fileURL]) != nil,
              let point = window?.convertPoint(toScreen: sender.draggingLocation),
              controller?.dragEntered(on: displayID, location: point) == true else { return [] }
        return .copy
    }
}


@MainActor
private final class NotchContentHost: NSHostingView<NotchView> {
    weak var touchObserver: NotchHost?

    override func touchesBegan(with event: NSEvent) {
        touchObserver?.updateTouches(event)
        super.touchesBegan(with: event)
    }

    override func touchesMoved(with event: NSEvent) {
        touchObserver?.updateTouches(event)
        super.touchesMoved(with: event)
    }

    override func touchesEnded(with event: NSEvent) {
        touchObserver?.updateTouches(event)
        super.touchesEnded(with: event)
    }

    override func touchesCancelled(with event: NSEvent) {
        touchObserver?.clearTouchContact()
        super.touchesCancelled(with: event)
    }
}

extension NotchActivity {
    var expandedHeight: CGFloat {
        switch self {
        case .phone, .quiet, .drop, .hud: return 81
        case .phoneActions: return 100
        case .call: return 104
        case .transfer: return 104
        case .media: return 162
        case .calendar: return 184
        }
    }

    @MainActor
    func extraCompactWidth(controller: NotchController) -> CGFloat {
        switch self {
        case .quiet, .phone, .phoneActions: return 0
        case .drop: return 162
        case .transfer: return controller.hud == nil ? 152 : 246
        case .call(let call):
            return controller.activeTransfer != nil || (call.state == .ringing && controller.hud != nil) ? 250 : 188
        case .media: return controller.preferences.idleActivity == .combined && controller.snapshot.calendar != nil ? 206 : 142
        case .calendar: return 132
        case .hud: return 162
        }
    }

    var extraCompactHeight: CGFloat {
        switch self {
        case .transfer, .call, .hud: return 9
        case .drop, .media, .calendar: return 7
        case .quiet, .phone, .phoneActions: return 2
        }
    }
}

private extension NSRect {
    func containsNotchPointer(_ point: NSPoint) -> Bool {
        !isEmpty && point.x >= minX && point.x < maxX && point.y >= minY && point.y <= maxY
    }
}
