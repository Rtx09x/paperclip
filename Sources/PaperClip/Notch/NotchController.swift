import AppKit
import CoreGraphics
import SwiftUI

enum NotchActivity: Equatable {
    case quiet
    case phone
    case phoneActions
    case call(NotchCall)
    case transfer(NotchTransfer)
    case media(NotchMedia)
    case calendar(NotchCalendar)
    case hud(NotchHUD)
    case drop
}

@MainActor
final class NotchController: NSObject, ObservableObject {
    @Published private(set) var snapshot = NotchSnapshot()
    @Published private(set) var preferences = NotchPreferences()
    @Published private(set) var expanded = false
    @Published private(set) var isDropping = false
    @Published private(set) var hud: NotchHUD?
    @Published private(set) var mediaUpdatedAt = Date()
    @Published private var selection: Panel?
    @Published private var playbackWasRecent = true

    enum Panel: Equatable {
        case phone, phoneActions, media, calendar, transfer(String), call
    }

    let actions: NotchActions
    private var surfaces: [CGDirectDisplayID: NotchSurface] = [:]
    private var running = false
    private var closeMonitor: Any?
    private var globalCloseMonitor: Any?
    private var hoverTask: Task<Void, Never>?
    private var hoverTaskScreen: CGDirectDisplayID?
    private var hudTask: Task<Void, Never>?
    private var dragExitTask: Task<Void, Never>?
    private var hoveredScreens: Set<CGDirectDisplayID> = []
    private var hoveredAgendas: Set<CGDirectDisplayID> = []
    private var hoverSuppressions: [CGDirectDisplayID: NotchHoverSuppression] = [:]
    private var pointerExitWatch: Task<Void, Never>?
    private var pointerExitScreen: CGDirectDisplayID?
    private var contextMenuVisible = false
    private var presentingScreen: CGDirectDisplayID?
    private var dragScreen: CGDirectDisplayID?
    private var selectionBeforeRinging: Panel?

    init(actions: NotchActions = NotchActions()) {
        self.actions = actions
        super.init()
    }

    var isAvailable: Bool {
        running && surfaces.values.contains { $0.panel.isOnActiveSpace && $0.panel.isVisible }
    }

    func start() {
        guard !running else { return }
        running = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(rebuild), name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(activeSpaceChanged), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(reduceMotionChanged), name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil
        )
        rebuild()
    }

    func stop() {
        guard running else { return }
        running = false
        cancelHover()
        stopPointerExitWatch()
        contextMenuVisible = false
        dragExitTask?.cancel()
        hudTask?.cancel()
        hud = nil
        isDropping = false
        dragScreen = nil
        collapse()
        uninstallOutsideClick()
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        for surface in surfaces.values { surface.close() }
        surfaces.removeAll()
        hoveredScreens.removeAll()
        hoveredAgendas.removeAll()
        hoverSuppressions.removeAll()
    }

    func apply(_ preferences: NotchPreferences) {
        guard self.preferences != preferences else { return }
        self.preferences = preferences
        if preferences.hudDuration <= 0 {
            hudTask?.cancel()
            hud = nil
        }
        if !preferences.hoverToExpand { cancelHover() }
        rebuild()
    }

    func update(_ snapshot: NotchSnapshot) {
        let previous = self.snapshot
        guard previous != snapshot else { return }
        if previous.media != snapshot.media {
            if let current = snapshot.media,
               previous.media?.position != current.position ||
               previous.media?.title != current.title ||
               previous.media?.source != current.source ||
               previous.media?.playing != current.playing {
                mediaUpdatedAt = Date()
            }
            if snapshot.media?.playing == true || previous.media == nil {
                playbackWasRecent = true
            }
        }
        if let calendar = snapshot.calendar, let oldCalendar = previous.calendar,
           (calendar.selectedDay != oldCalendar.selectedDay || calendar.events != oldCalendar.events) {
            playbackWasRecent = false
        }
        self.snapshot = snapshot

        if let value = snapshot.hud, previous.hud != value, preferences.hudDuration > 0 {
            hud = value
            hudTask?.cancel()
            hudTask = Task { [weak self] in
                let duration = self?.preferences.hudDuration ?? 1.65
                try? await Task.sleep(for: .seconds(min(duration, 10)))
                guard !Task.isCancelled, let self else { return }
                self.hud = nil
                self.layout()
            }
        }

        if let call = snapshot.call, call.state == .ringing,
           previous.call?.id != call.id || previous.call?.state != .ringing {
            if previous.call?.state != .ringing { selectionBeforeRinging = selection }
            open(.call, screen: activeSurfaceID(), key: false)
        } else if previous.call?.state == .ringing, snapshot.call?.state != .ringing,
                  let screen = presentingScreen, !pointerIsInside(on: screen), !isDropping {
            collapse()
        } else if snapshot.call == nil {
            if selection == .call { selection = selectionBeforeRinging }
            selectionBeforeRinging = nil
        }
        if case .transfer(let id) = selection, !snapshot.transfers.contains(where: { $0.id == id }) {
            selection = nil
        }
        layout()
        syncPointerExitWatch()
    }

    func show() {
        open(nil, screen: activeSurfaceID(), key: true)
    }

    func toggle() {
        if expanded { collapse() } else { show() }
    }

    func silenceRinging() {
        guard let call = snapshot.call, call.state == .ringing else { return }
        actions.call(call.id, "silence")
    }

    func collapse(silence: Bool = false, suppressingHoverOn screen: CGDirectDisplayID? = nil) {
        if silence { silenceRinging() }
        cancelHover()
        if let screen = screen ?? presentingScreen {
            suppressHover(on: screen)
            hoveredScreens.remove(screen)
        }
        guard expanded else { return }
        expanded = false
        selection = nil
        selectionBeforeRinging = nil
        presentingScreen = nil
        stopPointerExitWatch()
        hoveredAgendas.removeAll()
        syncOutsideClick()
        layout()
    }

    func expandedWidth(on screen: CGDirectDisplayID) -> CGFloat {
        surfaces[screen]?.expandedWidth ?? 342
    }

    var pageIndicator: (index: Int, count: Int)? {
        guard expanded, snapshot.call?.state != .ringing,
              let selected = panel(for: expandedActivity) else { return nil }
        let panels = availablePanels
        guard let index = panels.firstIndex(of: selected), panels.count > 1 else { return nil }
        return (index, panels.count)
    }

    func navigate(to index: Int, on screen: CGDirectDisplayID? = nil) {
        guard snapshot.call?.state != .ringing else { return }
        let panels = availablePanels
        guard panels.indices.contains(index) else { return }
        open(panels[index], screen: screen ?? presentingScreen ?? activeSurfaceID(), key: false)
    }

    func advance(screen: CGDirectDisplayID? = nil) {
        let screen = screen ?? presentingScreen ?? activeSurfaceID()
        if snapshot.call?.state == .ringing {
            open(.call, screen: screen, key: false)
            return
        }
        let panels = availablePanels
        let current = expanded ? panel(for: expandedActivity) : panel(for: compactActivity)
        let next = current.flatMap { panels.firstIndex(of: $0) }.map { ($0 + 1) % panels.count } ?? 0
        navigate(to: next, on: screen)
    }

    func agendaHover(_ inside: Bool, on screen: CGDirectDisplayID) {
        if inside { hoveredAgendas.insert(screen) }
        else { hoveredAgendas.remove(screen) }
    }

    func canScrollContent(on screen: CGDirectDisplayID) -> Bool {
        guard isExpanded(on: screen), case .calendar = expandedActivity else { return false }
        return hoveredAgendas.contains(screen)
    }

    func performHorizontalSwipe(left: Bool, on screen: CGDirectDisplayID) {
        let activity = activity(on: screen)
        guard case .media(let media) = activity else { return }
        let action = left != preferences.reverseHorizontalSwipe ? "next" : "previous"
        guard media.actions.contains(action) else { return }
        actions.media(action, nil, nil)
    }

    func primaryClick(on screen: CGDirectDisplayID) {
        if expanded && presentingScreen == screen {
            // A compact button's mouse-up can arrive after hover already opened the panel.
            surfaces[screen]?.panel.makeKeyAndOrderFront(nil)
            return
        }
        open(panel(for: compactActivity) ?? panel(for: expandedActivity), screen: screen, key: true)
    }

    func contextMenuWillOpen(on screen: CGDirectDisplayID) {
        contextMenuVisible = true
        cancelHover()
        stopPointerExitWatch()
        suppressHover(on: screen)
    }

    func contextMenuDidClose() {
        contextMenuVisible = false
        syncPointerExitWatch()
    }

    func hover(_ inside: Bool, on screen: CGDirectDisplayID) {
        guard let surface = surfaces[screen] else { return }
        let pointer = NSEvent.mouseLocation
        if inside {
            guard surface.containsPointer(pointer) else { return }
            if let suppression = hoverSuppressions[screen] {
                guard suppression.allowsEntry(at: pointer) else { return }
                hoverSuppressions.removeValue(forKey: screen)
                hoveredScreens.remove(screen)
            }
            guard hoveredScreens.insert(screen).inserted else { return }
            if expanded && presentingScreen == screen { syncPointerExitWatch() }
            guard !expanded, !isDropping, !contextMenuVisible,
                  preferences.hoverToExpand || snapshot.call?.state == .ringing else { return }
            cancelHover()
            let delay = max(0, min(preferences.hoverDelay, 2))
            hoverTaskScreen = screen
            hoverTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled, let self, !self.expanded, !self.isDropping, !self.contextMenuVisible,
                      self.hoverSuppressions[screen] == nil, self.pointerIsInside(on: screen) else { return }
                self.surfaces[screen]?.pulse(.generic)
                self.open(nil, screen: screen, key: false)
            }
            return
        }

        if let suppression = hoverSuppressions[screen],
           suppression.observedDeparture(at: pointer, from: surface.restingFrame) {
            hoverSuppressions.removeValue(forKey: screen)
            hoveredScreens.remove(screen)
        }
        guard !surface.containsPointer(pointer) else { return }
        hoveredScreens.remove(screen)
        cancelHover(on: screen)
    }

    private func syncPointerExitWatch() {
        // Resizing can move the tracking area away from the cursor without a fresh mouseExited.
        // Sample only while a real, non-sticky panel is open so the closed notch stays idle.
        guard running, expanded, !isDropping, !contextMenuVisible,
              snapshot.call?.state != .ringing, let screen = presentingScreen else {
            stopPointerExitWatch()
            return
        }
        guard pointerExitScreen != screen else { return }
        stopPointerExitWatch()
        guard pointerIsInside(on: screen) else { return }
        pointerExitScreen = screen
        pointerExitWatch = Task { [weak self] in
            var departure = NotchPointerDeparture(initiallyInside: true)
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(24))
                guard !Task.isCancelled, let self else { return }
                if departure.observe(inside: self.pointerIsInside(on: screen), at: ProcessInfo.processInfo.systemUptime) {
                    self.collapse()
                    return
                }
            }
        }
    }

    private func stopPointerExitWatch() {
        pointerExitWatch?.cancel()
        pointerExitWatch = nil
        pointerExitScreen = nil
    }

    private func pointerIsInside(on screen: CGDirectDisplayID) -> Bool {
        surfaces[screen]?.containsPointer(NSEvent.mouseLocation, includingDestination: expanded) == true
    }

    private func suppressHover(on screen: CGDirectDisplayID) {
        guard let surface = surfaces[screen] else { return }
        let pointer = NSEvent.mouseLocation
        guard surface.containsPointer(pointer, includingDestination: true) else { return }
        hoverSuppressions[screen] = NotchHoverSuppression(
            origin: pointer, startedInsideRestingFrame: surface.restingFrame.contains(pointer)
        )
    }

    func dragEntered(on screen: CGDirectDisplayID, location: NSPoint) -> Bool {
        guard snapshot.deviceName != nil || snapshot.connected, let surface = surfaces[screen],
              (isDropping && dragScreen == screen ? surface.panel.frame : surface.target).contains(location) else {
            return false
        }
        dragExitTask?.cancel()
        cancelHover()
        if !isDropping || dragScreen != screen {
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

    func acceptDrop(_ urls: [URL], on screen: CGDirectDisplayID) -> Bool {
        guard isDropping, dragScreen == screen else { return false }
        guard !urls.isEmpty else {
            clearDrag()
            return false
        }
        dragExitTask?.cancel()
        surfaces[screen]?.pulse(.alignment)
        isDropping = false
        dragScreen = nil
        actions.files(urls)
        open(nil, screen: screen, key: false)
        if let surface = surfaces[screen], !surface.panel.frame.contains(NSEvent.mouseLocation) {
            collapse()
        }
        return true
    }

    func isExpanded(on screen: CGDirectDisplayID) -> Bool {
        expanded && presentingScreen == screen && dragScreen != screen
    }

    func activity(on screen: CGDirectDisplayID) -> NotchActivity {
        if isDropping && dragScreen == screen { return .drop }
        if isExpanded(on: screen) { return expandedActivity }
        return compactActivity
    }

    var activeTransfer: NotchTransfer? {
        snapshot.transfers.first { $0.state == .running }
            ?? snapshot.transfers.first { $0.state == .awaitingAcceptance }
            ?? snapshot.transfers.first { $0.state == .waiting }
    }

    var compactActivity: NotchActivity {
        if let call = snapshot.call, call.state == .ringing { return .call(call) }
        if let call = snapshot.call, hud == nil { return .call(call) }
        if let transfer = activeTransfer { return .transfer(transfer) }
        if let hud { return .hud(hud) }
        return idleActivity
    }

    private var idleActivity: NotchActivity {
        switch preferences.idleActivity {
        case .quiet: return .quiet
        case .media: return snapshot.media.map(NotchActivity.media) ?? .quiet
        case .calendar: return snapshot.calendar.map(NotchActivity.calendar) ?? .quiet
        case .combined: return snapshot.media.map(NotchActivity.media) ?? snapshot.calendar.map(NotchActivity.calendar) ?? .quiet
        case .mostRecent:
            if playbackWasRecent, let media = snapshot.media { return .media(media) }
            return snapshot.calendar.map(NotchActivity.calendar) ?? snapshot.media.map(NotchActivity.media) ?? .quiet
        }
    }

    var expandedActivity: NotchActivity {
        if let call = snapshot.call, call.state == .ringing { return .call(call) }
        if let selection, let selected = activity(for: selection) { return selected }
        if let call = snapshot.call { return .call(call) }
        if let transfer = activeTransfer { return .transfer(transfer) }
        let idle = idleActivity
        return idle == .quiet ? .phone : idle
    }

    var reduceMotion: Bool {
        preferences.reduceMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    private var availablePanels: [Panel] {
        var panels: [Panel] = [.phone, .phoneActions]
        if snapshot.media != nil { panels.append(.media) }
        if snapshot.calendar != nil { panels.append(.calendar) }
        if snapshot.call != nil { panels.append(.call) }
        panels.append(contentsOf: snapshot.transfers.map { .transfer($0.id) })
        return panels
    }

    private func panel(for activity: NotchActivity) -> Panel? {
        switch activity {
        case .phone: return .phone
        case .phoneActions: return .phoneActions
        case .media: return .media
        case .calendar: return .calendar
        case .transfer(let transfer): return .transfer(transfer.id)
        case .call: return .call
        case .quiet, .hud, .drop: return nil
        }
    }

    private func activity(for panel: Panel) -> NotchActivity? {
        switch panel {
        case .phone: return .phone
        case .phoneActions: return .phoneActions
        case .media: return snapshot.media.map(NotchActivity.media)
        case .calendar: return snapshot.calendar.map(NotchActivity.calendar)
        case .call: return snapshot.call.map(NotchActivity.call)
        case .transfer(let id): return snapshot.transfers.first { $0.id == id }.map(NotchActivity.transfer)
        }
    }

    private func open(_ panel: Panel?, screen: CGDirectDisplayID?, key: Bool) {
        guard let screen, let surface = surfaces[screen] else { return }
        cancelHover()
        selection = panel
        presentingScreen = screen
        expanded = true
        syncOutsideClick()
        layout()
        syncPointerExitWatch()
        if key { surface.panel.makeKeyAndOrderFront(nil) }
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

    private func cancelHover(on screen: CGDirectDisplayID? = nil) {
        if let screen, hoverTaskScreen != screen { return }
        hoverTask?.cancel()
        hoverTask = nil
        hoverTaskScreen = nil
    }

    private func activeSurfaceID() -> CGDirectDisplayID? {
        let cursor = NSEvent.mouseLocation
        return surfaces.first { $0.value.screen.frame.contains(cursor) }?.key
            ?? surfaces.first { CGDisplayIsBuiltin($0.key) != 0 }?.key
            ?? surfaces.keys.sorted().first
    }

    @objc private func rebuild() {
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
        let required = Set(eligible.compactMap(\.notchDisplayID))
        for id in surfaces.keys.filter({ !required.contains($0) }) {
            cancelHover(on: id)
            surfaces.removeValue(forKey: id)?.close()
            hoveredScreens.remove(id)
            hoveredAgendas.remove(id)
            hoverSuppressions.removeValue(forKey: id)
        }
        for screen in eligible {
            guard let id = screen.notchDisplayID else { continue }
            if let surface = surfaces[id] {
                surface.screen = screen
            } else {
                surfaces[id] = NotchSurface(screen: screen, id: id, controller: self)
            }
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
    }

    @objc private func activeSpaceChanged() {
        if preferences.showInFullscreen {
            for surface in surfaces.values { surface.panel.orderFrontRegardless() }
        }
    }

    @objc private func reduceMotionChanged() {
        objectWillChange.send()
        layout(animate: false)
    }

    private func layout(animate: Bool = true) {
        let showingCalendar: Bool
        if expanded, case .calendar = expandedActivity { showingCalendar = true }
        else { showingCalendar = false }
        actions.calendarVisibility(showingCalendar)
        for surface in surfaces.values {
            surface.layout(animated: animate && !reduceMotion)
        }
    }

    private func handleOutsideClick(at point: NSPoint) {
        guard expanded, !surfaces.values.contains(where: { $0.containsPointer(point) }) else { return }
        collapse()
    }

    private func syncOutsideClick() {
        if !expanded {
            uninstallOutsideClick()
            return
        }
        guard closeMonitor == nil else { return }
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        closeMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            let point = event.window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
            self?.handleOutsideClick(at: point)
            return event
        }
        globalCloseMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] _ in
            self?.handleOutsideClick(at: NSEvent.mouseLocation)
        }
    }

    private func uninstallOutsideClick() {
        if let closeMonitor { NSEvent.removeMonitor(closeMonitor) }
        if let globalCloseMonitor { NSEvent.removeMonitor(globalCloseMonitor) }
        closeMonitor = nil
        globalCloseMonitor = nil
    }
}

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

struct NotchPointerDeparture {
    private var hasEntered: Bool
    private var firstOutsideTime: TimeInterval?

    init(initiallyInside: Bool = false) {
        hasEntered = initiallyInside
    }

    mutating func observe(inside: Bool, at timestamp: TimeInterval) -> Bool {
        if inside {
            hasEntered = true
            firstOutsideTime = nil
            return false
        }
        guard hasEntered else { return false }
        guard let firstOutsideTime else {
            self.firstOutsideTime = timestamp
            return false
        }
        return timestamp - firstOutsideTime >= 0.036
    }
}
