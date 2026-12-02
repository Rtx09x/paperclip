import AppKit

@MainActor
final class NotchPointerState {
    fileprivate var closeMonitor: Any?
    fileprivate var globalCloseMonitor: Any?
    fileprivate var hoverTask: Task<Void, Never>?
    fileprivate var hoverTaskScreen: CGDirectDisplayID?
    fileprivate var hoveredScreens: Set<CGDirectDisplayID> = []
    fileprivate var hoveredAgendas: Set<CGDirectDisplayID> = []
    fileprivate var hoveredTimerRulers: Set<CGDirectDisplayID> = []
    fileprivate var hoverSuppressions: [CGDirectDisplayID: NotchHoverSuppression] = [:]
    fileprivate var pointerExitWatch: NotchPointerExitMonitor?
    fileprivate var pointerExitScreen: CGDirectDisplayID?
    fileprivate var contextMenuVisible = false
}

extension NotchController {
    func pull(_ distance: CGFloat, on screen: CGDirectDisplayID, released: Bool) {
        guard snapshot.call?.state != .ringing else { return }
        surfaces[screen]?.setPull(distance, released: released)
    }

    func agendaHover(_ inside: Bool, on screen: CGDirectDisplayID) {
        if inside { pointer.hoveredAgendas.insert(screen) }
        else { pointer.hoveredAgendas.remove(screen) }
    }

    func timerRulerHover(_ inside: Bool, on screen: CGDirectDisplayID) {
        if inside { pointer.hoveredTimerRulers.insert(screen) }
        else { pointer.hoveredTimerRulers.remove(screen) }
    }

    func canScrollContent(on screen: CGDirectDisplayID) -> Bool {
        guard isExpanded(on: screen) else { return false }
        switch expandedActivity {
        case .calendar: return pointer.hoveredAgendas.contains(screen)
        default: return false
        }
    }

    func isOverTimerRuler(on screen: CGDirectDisplayID) -> Bool {
        isExpanded(on: screen) && expandedActivity == .timer && pointer.hoveredTimerRulers.contains(screen)
    }

    func performHorizontalSwipe(left: Bool, on screen: CGDirectDisplayID) {
        let activity = activity(on: screen)
        guard case .media(let media) = activity else { return }
        let action = left != preferences.reverseHorizontalSwipe ? "next" : "previous"
        guard media.actions.contains(action) else { return }
        actions.media(media.isPhone, action, nil, nil)
    }

    func primaryClick(on screen: CGDirectDisplayID) {
        if expanded && presentingScreen == screen {
            // A compact button's mouse-up can arrive after hover already opened the panel.
            surfaces[screen]?.panel.makeKeyAndOrderFront(nil)
            return
        }
        open(nil, screen: screen, key: true)
    }

    func contextMenuWillOpen(on screen: CGDirectDisplayID) {
        pointer.contextMenuVisible = true
        cancelHover()
        stopPointerExitWatch()
        suppressHover(on: screen)
    }

    func contextMenuDidClose() {
        pointer.contextMenuVisible = false
        syncPointerExitWatch()
    }

    func hover(_ inside: Bool, on screen: CGDirectDisplayID) {
        guard let surface = surfaces[screen], welcomeScreen != screen else { return }
        let location = NSEvent.mouseLocation
        if inside {
            guard surface.containsPointer(location) else { return }
            if let suppression = pointer.hoverSuppressions[screen] {
                guard suppression.allowsEntry(at: location) else { return }
                pointer.hoverSuppressions.removeValue(forKey: screen)
                pointer.hoveredScreens.remove(screen)
            }
            guard pointer.hoveredScreens.insert(screen).inserted else { return }
            if expanded && presentingScreen == screen { syncPointerExitWatch() }
            guard !expanded, !isDropping, !pointer.contextMenuVisible,
                  preferences.hoverToExpand || snapshot.call?.state == .ringing else { return }
            cancelHover()
            surface.pulse(.hover)
            let delay = max(0, min(preferences.hoverDelay, 2))
            pointer.hoverTaskScreen = screen
            pointer.hoverTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled, let self, !self.expanded, !self.isDropping, !self.pointer.contextMenuVisible,
                      self.pointer.hoverSuppressions[screen] == nil, self.pointerIsInside(on: screen) else { return }
                self.open(nil, screen: screen, key: false)
            }
            return
        }

        if let suppression = pointer.hoverSuppressions[screen],
           suppression.observedDeparture(at: location, from: surface.restingFrame) {
            pointer.hoverSuppressions.removeValue(forKey: screen)
            pointer.hoveredScreens.remove(screen)
        }
        guard !surface.containsPointer(location) else { return }
        pointer.hoveredScreens.remove(screen)
        cancelHover(on: screen)
        pointer.pointerExitWatch?.check()
    }

    func syncPointerExitWatch() {
        // Observe movement only while a non-sticky panel is open. A stationary
        // pointer needs no polling; surface settlement checks geometry changes.
        guard running, expanded, !isDropping, !pointer.contextMenuVisible,
              snapshot.call?.state != .ringing, let screen = presentingScreen else {
            stopPointerExitWatch()
            return
        }
        guard pointer.pointerExitScreen != screen else { return }
        stopPointerExitWatch()
        guard pointerIsInside(on: screen) else { return }
        pointer.pointerExitScreen = screen
        pointer.pointerExitWatch = NotchPointerExitMonitor(
            isInside: { [weak self] in self?.pointerIsInside(on: screen) == true },
            onExit: { [weak self] in self?.collapse() }
        )
    }

    func stopPointerExitWatch() {
        pointer.pointerExitWatch?.stop()
        pointer.pointerExitWatch = nil
        pointer.pointerExitScreen = nil
    }

    func surfaceDidSettle(on screen: CGDirectDisplayID) {
        if pointer.pointerExitScreen == screen { pointer.pointerExitWatch?.check() }
    }

    func pointerIsInside(on screen: CGDirectDisplayID) -> Bool {
        surfaces[screen]?.containsPointer(NSEvent.mouseLocation, includingDestination: expanded) == true
    }

    func suppressHover(on screen: CGDirectDisplayID) {
        guard let surface = surfaces[screen] else { return }
        let location = NSEvent.mouseLocation
        guard surface.containsPointer(location, includingDestination: true) else { return }
        pointer.hoverSuppressions[screen] = NotchHoverSuppression(
            origin: location, startedInsideRestingFrame: surface.restingFrame.contains(location)
        )
    }

    func dragEntered(on screen: CGDirectDisplayID, location: NSPoint, isLink: Bool = false) -> Bool {
        guard !isLink || snapshot.connected else { return false }
        guard welcomeScreen != screen, snapshot.deviceName != nil || snapshot.connected, let surface = surfaces[screen],
              (isDropping && dragScreen == screen ? surface.presentedFrame : surface.target).contains(location) else {
            return false
        }
        dragExitTask?.cancel()
        cancelHover()
        if !isDropping || dragScreen != screen || dragIsLink != isLink {
            dragIsLink = isLink
            dragScreen = screen
            isDropping = true
            stopPointerExitWatch()
            layout()
        }
        return true
    }

    func dragExited(on screen: CGDirectDisplayID) {
        guard isDropping, dragScreen == screen else { return }
        dragExitTask?.cancel()
        dragExitTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(45))
            guard !Task.isCancelled else { return }
            self?.clearDrag()
        }
    }

    func acceptLinkDrop(_ url: URL, on screen: CGDirectDisplayID) -> Bool {
        guard isDropping, dragScreen == screen, dragIsLink else { return false }
        defer { clearDrag() }
        guard actions.openLink(url) else { return false }
        surfaces[screen]?.pulse(.drop)
        return true
    }

    func acceptDrop(_ urls: [URL], on screen: CGDirectDisplayID) -> Bool {
        guard isDropping, dragScreen == screen else { return false }
        guard !urls.isEmpty else {
            clearDrag()
            return false
        }
        dragExitTask?.cancel()
        surfaces[screen]?.pulse(.drop)
        isDropping = false
        dragScreen = nil
        actions.files(urls)
        open(nil, screen: screen, key: false)
        if let surface = surfaces[screen], !surface.presentedFrame.contains(NSEvent.mouseLocation) {
            collapse()
        }
        return true
    }

    private func clearDrag() {
        guard isDropping else { return }
        isDropping = false
        dragScreen = nil
        if expanded, let screen = presentingScreen, !pointerIsInside(on: screen), snapshot.call?.state != .ringing {
            collapse()
            return
        }
        layout()
        syncPointerExitWatch()
    }

    func clearPointerEntry(on screen: CGDirectDisplayID) {
        pointer.hoveredScreens.remove(screen)
    }

    func clearContentHover() {
        pointer.hoveredAgendas.removeAll()
        pointer.hoveredTimerRulers.removeAll()
    }

    func removePointerTracking(on screen: CGDirectDisplayID) {
        clearPointerEntry(on: screen)
        pointer.hoveredAgendas.remove(screen)
        pointer.hoveredTimerRulers.remove(screen)
        pointer.hoverSuppressions.removeValue(forKey: screen)
    }

    func stopPointerInteraction() {
        cancelHover()
        stopPointerExitWatch()
        pointer.contextMenuVisible = false
    }

    func clearPointerTracking() {
        pointer.hoveredScreens.removeAll()
        clearContentHover()
        pointer.hoverSuppressions.removeAll()
    }

    func cancelHover(on screen: CGDirectDisplayID? = nil) {
        if let screen, pointer.hoverTaskScreen != screen { return }
        pointer.hoverTask?.cancel()
        pointer.hoverTask = nil
        pointer.hoverTaskScreen = nil
    }

    private func handleOutsideClick(at point: NSPoint) {
        guard expanded, !surfaces.values.contains(where: { $0.containsPointer(point) }) else { return }
        collapse()
    }

    func syncOutsideClick() {
        if !expanded {
            uninstallOutsideClick()
            return
        }
        guard pointer.closeMonitor == nil else { return }
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        pointer.closeMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            let point = event.window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
            self?.handleOutsideClick(at: point)
            return event
        }
        pointer.globalCloseMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] _ in
            self?.handleOutsideClick(at: NSEvent.mouseLocation)
        }
    }

    func uninstallOutsideClick() {
        if let monitor = pointer.closeMonitor { NSEvent.removeMonitor(monitor) }
        if let monitor = pointer.globalCloseMonitor { NSEvent.removeMonitor(monitor) }
        pointer.closeMonitor = nil
        pointer.globalCloseMonitor = nil
    }
}
