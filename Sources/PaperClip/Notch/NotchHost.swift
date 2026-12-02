import AppKit
import SwiftUI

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
    private var lastTrackpadMovementTime: TimeInterval?
    private var touching = false

    var hasTrackpadContact: Bool { touching || controller?.hasTrackpadContact == true }

    var hasRecentTrackpadMotion: Bool {
        if controller?.hasTrackpadMotion(at: ProcessInfo.processInfo.systemUptime, within: 0.18) == true { return true }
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
        controller?.hover(true, on: displayID)
    }

    override func mouseExited(with event: NSEvent) {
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
        guard !dragOperation(sender).isEmpty else { return false }
        let pasteboard = sender.draggingPasteboard
        if let url = draggedLink(pasteboard) {
            return controller?.acceptLinkDrop(url, on: displayID) == true
        }
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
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
        let pasteboard = sender.draggingPasteboard
        let isLink = draggedLink(pasteboard) != nil
        let mask = sender.draggingSourceOperationMask
        let operation: NSDragOperation = mask.contains(.copy) ? .copy : isLink && mask.contains(.link) ? .link : []
        guard !operation.isEmpty, isLink || pasteboard.availableType(from: [.fileURL]) != nil,
              let point = window?.convertPoint(toScreen: sender.draggingLocation),
              controller?.dragEntered(on: displayID, location: point, isLink: isLink) == true else { return [] }
        return operation
    }

    private func draggedLink(_ pasteboard: NSPasteboard) -> URL? {
        guard pasteboard.availableType(from: [.fileURL]) == nil,
              let text = pasteboard.string(forType: .URL) ?? pasteboard.string(forType: .string) else { return nil }
        return CompanionModel.selectedWebURL(text)
    }
}


@MainActor
private final class NotchContentHost: NSHostingView<NotchView> {
    weak var touchObserver: NotchHost?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        if let host = touchObserver, host.controller?.welcomeScreen == host.displayID { return true }
        return super.acceptsFirstMouse(for: event)
    }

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
