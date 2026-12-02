import AppKit

extension NotchController {
    var isAvailable: Bool {
        running && surfaces.values.contains { $0.panel.isOnActiveSpace && $0.panel.isVisible }
    }

    func start() {
        guard !running else { return }
        running = true
        trackpadSuspended = screenIsLocked
        NotificationCenter.default.addObserver(
            self, selector: #selector(rebuild), name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(activeSpaceChanged), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(resumeTrackpad), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil
        )
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(
                self, selector: #selector(suspendTrackpad), name: name, object: nil
            )
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(resumeTrackpad), name: NSWorkspace.didWakeNotification, object: nil
        )
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(
                self, selector: #selector(displayPowerChanged(_:)), name: name, object: nil)
        }
        let lockCenter = DistributedNotificationCenter.default()
        lockCenter.addObserver(self, selector: #selector(suspendTrackpad), name: .init("com.apple.screenIsLocked"), object: nil)
        lockCenter.addObserver(self, selector: #selector(screenDidUnlock), name: .init("com.apple.screenIsUnlocked"), object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(reduceMotionChanged), name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil
        )
        rebuild()
    }

    func stop() {
        guard running else { return }
        running = false
        welcomeScreen = nil
        audioLevels.setEnabled(false)
        trackpadContact.setEnabled(false)
        stopPointerInteraction()
        dragExitTask?.cancel()
        transients.clearHUD()
        transients.clearCompletion()
        strip.reset()
        isDropping = false
        dragScreen = nil
        collapse()
        uninstallOutsideClick()
        NotificationCenter.default.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        for surface in surfaces.values { surface.close() }
        surfaces.removeAll()
        clearPointerTracking()
    }

    func expandedWidth(on screen: CGDirectDisplayID) -> CGFloat {
        surfaces[screen]?.expandedWidth ?? NotchDesign.expandedWidth
    }

    func compactWidth(on screen: CGDirectDisplayID, physicalWidth: CGFloat) -> CGFloat {
        surfaces[screen]?.restingFrame.width ?? physicalWidth + NotchDesign.mediaCompactExtraWidth * preferences.scale
    }

    func contourWidth(on screen: CGDirectDisplayID, physicalWidth: CGFloat) -> CGFloat {
        surfaces[screen]?.contourWidth ?? physicalWidth + NotchDesign.mediaCompactExtraWidth * preferences.scale
    }

    func activeSurfaceID() -> CGDirectDisplayID? {
        let cursor = NSEvent.mouseLocation
        return surfaces.first { $0.value.screen.frame.contains(cursor) }?.key
            ?? surfaces.first { CGDisplayIsBuiltin($0.key) != 0 }?.key
            ?? surfaces.keys.sorted().first
    }

    var physicalWelcomeScreen: CGDirectDisplayID? {
        NSScreen.screens.first { screen in
            guard let id = screen.notchDisplayID else { return false }
            return screen.safeAreaInsets.top > 0 && surfaces[id] != nil
        }?.notchDisplayID
    }

    @objc func rebuild() {
        guard running else { return }
        let displays: [NSScreen]
        let builtIn = NSScreen.screens.first { screen in
            guard let id = screen.notchDisplayID else { return false }
            return CGDisplayIsBuiltin(id) != 0
        }
        if !preferences.enabled {
            displays = []
        } else {
            switch preferences.display {
            case .automatic: displays = [builtIn ?? NSScreen.main].compactMap { $0 }
            case .builtIn: displays = [builtIn].compactMap { $0 }
            case .main: displays = [NSScreen.screens.first].compactMap { $0 }
            case .selected: displays = NSScreen.screens.filter { $0.notchDisplayID == preferences.displayID }
            case .all: displays = NSScreen.screens
            }
        }

        let eligible = displays.filter { $0.safeAreaInsets.top > 0 || preferences.simulatedNotch }
        trackpadContact.setEnabled(!trackpadSuspended && preferences.haptics && !eligible.isEmpty)
        let required = Set(eligible.compactMap(\.notchDisplayID))
        for id in surfaces.keys.filter({ !required.contains($0) }) {
            cancelHover(on: id)
            surfaces.removeValue(forKey: id)?.close()
            removePointerTracking(on: id)
        }
        for screen in eligible {
            guard let id = screen.notchDisplayID else { continue }
            if let surface = surfaces[id] {
                surface.screen = screen
            } else {
                surfaces[id] = NotchSurface(screen: screen, id: id, controller: self)
            }
        }
        let welcomeNeedsWindow: Bool
        if let screen = welcomeScreen, (surfaces[screen]?.screen.safeAreaInsets.top ?? 0) <= 0 {
            welcomeScreen = physicalWelcomeScreen
            welcomeNeedsWindow = welcomeScreen == nil
        } else {
            welcomeNeedsWindow = false
        }
        if let id = dragScreen, surfaces[id] == nil {
            isDropping = false
            dragScreen = nil
        }
        if let id = presentingScreen, surfaces[id] == nil {
            presentingScreen = activeSurfaceID()
            if presentingScreen == nil { expanded = false }
        }
        syncOutsideClick()
        layout(animate: false)
        for surface in surfaces.values where !surface.panel.isVisible { surface.panel.orderFrontRegardless() }
        syncPointerExitWatch()
        syncVisibleServices()
        if welcomeNeedsWindow { actions.startWelcome() }
    }

    @objc private func activeSpaceChanged() {
        if preferences.showInFullscreen {
            for surface in surfaces.values { surface.panel.orderFrontRegardless() }
        }
        syncVisibleServices()
    }

    @objc private func displayPowerChanged(_ notification: Notification) {
        displaysAsleep = notification.name == NSWorkspace.screensDidSleepNotification
        syncVisibleServices()
    }

    @objc private func suspendTrackpad() {
        trackpadSuspended = true
        trackpadContact.setEnabled(false)
        syncVisibleServices()
    }

    @objc private func resumeTrackpad() {
        trackpadSuspended = screenIsLocked
        rebuild()
    }

    @objc private func screenDidUnlock() {
        trackpadSuspended = false
        rebuild()
    }

    private var screenIsLocked: Bool {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        return session?["CGSSessionScreenIsLocked"] as? Bool == true
    }

    @objc private func reduceMotionChanged() {
        if reduceMotion { strip.reset() }
        objectWillChange.send()
        layout(animate: false)
    }

    func syncVisibleServices() {
        var mediaVisible = false
        var calendarVisible = false
        if running && preferences.enabled && !trackpadSuspended && !displaysAsleep {
            for (id, surface) in surfaces where id != welcomeScreen && surface.panel.isVisible && surface.panel.isOnActiveSpace {
                switch activity(on: id) {
                case .media(let item) where !item.isPhone && item.playing: mediaVisible = true
                case .calendar where isExpanded(on: id): calendarVisible = true
                default: break
                }
            }
        }
        audioLevels.setEnabled(mediaVisible && preferences.liveVisualizer == true && !reduceMotion &&
                               snapshot.focusSymbol == nil)
        actions.calendarVisibility(calendarVisible)
    }
}
