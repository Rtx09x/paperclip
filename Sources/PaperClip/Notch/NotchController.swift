import AppKit
import Combine
import CoreGraphics
import SwiftUI

@MainActor
final class NotchController: NSObject, ObservableObject {
    @Published private(set) var snapshot = NotchSnapshot()
    @Published private(set) var preferences = NotchPreferences()
    @Published var expanded = false
    @Published var isDropping = false
    @Published private(set) var swipeBlur: CGFloat = 0
    @Published private(set) var showsMediaOutput = false
    @Published private(set) var mediaUpdatedAt = Date()
    @Published private(set) var mediaAccent = Color(white: 0.76)
    @Published var welcomeScreen: CGDirectDisplayID?
    @Published private var selection: Panel?
    @Published private var playbackWasRecent = true

    typealias Panel = NotchPanelID

    let actions: NotchActions
    let audioLevels = SystemAudioLevelMonitor()
    let timer = NotchTimer()
    let pointer = NotchPointerState()
    var surfaces: [CGDirectDisplayID: NotchSurface] = [:]
    var running = false
    let transients = NotchTransients()
    let strip = NotchStripTransition()
    let trackpadContact = NotchTrackpadContact()
    var displaysAsleep = false
    var trackpadSuspended = false
    var hasTrackpadContact: Bool { trackpadContact.hasCurrentContact }
    func hasTrackpadMotion(at time: TimeInterval, within tolerance: TimeInterval = 0.08) -> Bool {
        trackpadContact.hasRecentMotion(at: time, within: tolerance)
    }
    var hud: NotchHUD? { transients.hud }
    var retainsStripCorners: Bool { strip.retainsCorners }
    var compactFocusSymbol: String? {
        if let presented = strip.presented { return presented.focusSymbol }
        return snapshot.focusSymbol
    }
    var retractingStrip: Bool { strip.retracting }
    var dragExitTask: Task<Void, Never>?
    var presentingScreen: CGDirectDisplayID?
    var dragIsLink = false
    var dragScreen: CGDirectDisplayID?
    private var selectionBeforeRinging: Panel?

    init(actions: NotchActions = NotchActions()) {
        self.actions = actions
        super.init()
        strip.onChange = { [weak self] in
            guard let self else { return }
            self.objectWillChange.send()
            self.layout()
        }
        transients.onDeadline = { [weak self] in
            guard let self else { return }
            if let selection = self.selection, self.activityState.activity(for: selection) == nil {
                self.selection = nil
            }
            self.objectWillChange.send()
            self.layout()
        }
    }

    func apply(_ preferences: NotchPreferences) {
        guard self.preferences != preferences else { return }
        if !preferences.enabled || preferences.reduceMotion || preferences.idleActivity != self.preferences.idleActivity ||
            preferences.orderedActivities != self.preferences.orderedActivities {
            strip.reset()
        }
        self.preferences = preferences
        if preferences.hudDuration <= 0 { transients.clearHUD() }
        if !preferences.hoverToExpand { cancelHover() }
        rebuild()
    }

    func update(_ snapshot: NotchSnapshot) {
        let previous = self.snapshot
        guard previous != snapshot else { return }
        if previous.media != snapshot.media {
            if previous.media?.artwork != snapshot.media?.artwork {
                mediaAccent = snapshot.media?.artwork.flatMap(NotchDesign.accentFromArtwork) ?? Color(white: 0.76)
            }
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
        if !snapshot.systemFeedbackEnabled {
            transients.clearHUD()
        } else if let value = snapshot.hud, previous.hud != value, preferences.hudDuration > 0 {
            // The open page already owns its controls. Replacing its resting strip here
            // would also change artwork ownership halfway through an interaction.
            if !expanded || !NotchActivity.hud(value).isLevelHUD {
                transients.post(value, for: preferences.hudDuration)
            }
        }

        if let call = snapshot.call, call.state == .ringing,
           previous.call?.id != call.id || previous.call?.state != .ringing {
            if previous.call?.state != .ringing { selectionBeforeRinging = selection }
            open(.call, screen: activeSurfaceID(), key: false)
        } else if previous.call?.state == .ringing, snapshot.call?.state != .ringing {
            if let screen = presentingScreen, !pointerIsInside(on: screen), !isDropping {
                collapse()
            } else if selection == .call {
                selection = selectionBeforeRinging
            }
            selectionBeforeRinging = nil
        }
        if let selection, activityState.activity(for: selection) == nil {
            showsMediaOutput = false
            self.selection = nil
        }
        layout()
        syncPointerExitWatch()
    }

    func dismissBySwipe(on screen: CGDirectDisplayID) {
        if !reduceMotion { withAnimation(.easeOut(duration: 0.085)) { swipeBlur = 4 } }
        collapse(silence: true, suppressingHoverOn: screen)
    }

    func toggleMediaOutput() {
        showsMediaOutput.toggle()
        layout()
    }

    func timerDetent(on screen: CGDirectDisplayID) {
        guard isExpanded(on: screen), expandedActivity == .timer else { return }
        surfaces[screen]?.pulse(.timerDetent)
    }

    func expandedHeight(for activity: NotchActivity) -> CGFloat {
        if case .media = activity, showsMediaOutput { return activity.expandedHeight + 32 }
        return activity.expandedHeight
    }

    func show() {
        open(nil, screen: activeSurfaceID(), key: true)
    }

    @discardableResult
    func presentWelcome() -> Bool {
        guard let screen = physicalWelcomeScreen else { return false }
        guard welcomeScreen != screen else { return true }
        if presentingScreen == screen { collapse() }
        cancelHover(on: screen)
        welcomeScreen = screen
        layout(animate: false)
        return true
    }

    func dismissWelcome() {
        guard let screen = welcomeScreen else { return }
        suppressHover(on: screen)
        clearPointerEntry(on: screen)
        welcomeScreen = nil
        layout(animate: false)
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
            clearPointerEntry(on: screen)
        }
        guard expanded else { return }
        for surface in surfaces.values where surface.panel.isKeyWindow {
            surface.panel.resignKey()
        }
        expanded = false
        showsMediaOutput = false
        selection = nil
        selectionBeforeRinging = nil
        presentingScreen = nil
        stopPointerExitWatch()
        clearContentHover()
        syncOutsideClick()
        layout()
    }

    var pageIndicator: (index: Int, count: Int)? {
        guard expanded, snapshot.call?.state != .ringing,
              let selected = panel(for: expandedActivity) else { return nil }
        let panels = availablePanels
        guard let index = panels.firstIndex(of: selected), panels.count > 1 else { return nil }
        return (index, panels.count)
    }

    func navigate(to index: Int, on screen: CGDirectDisplayID? = nil) {
        let panels = availablePanels
        guard panels.indices.contains(index) else { return }
        showPage(panels[index], on: screen)
    }

    func showPage(_ panel: Panel, on screen: CGDirectDisplayID? = nil) {
        guard snapshot.call?.state != .ringing, activityState.activity(for: panel) != nil else { return }
        open(panel, screen: screen ?? presentingScreen ?? activeSurfaceID(), key: false)
    }

    func advance(screen: CGDirectDisplayID? = nil) {
        let screen = screen ?? presentingScreen ?? activeSurfaceID()
        if snapshot.call?.state == .ringing {
            open(.call, screen: screen, key: false)
            return
        }
        guard let screen, isExpanded(on: screen) else {
            open(nil, screen: screen, key: false)
            return
        }
        if expandedActivity == .timer {
            showPage(.main, on: screen)
            return
        }
        let panels = availablePanels
        guard panels.count > 1 else { return }
        let current = panel(for: expandedActivity)
        let next = current.flatMap { panels.firstIndex(of: $0) }.map { ($0 + 1) % panels.count } ?? 0
        navigate(to: next, on: screen)
    }

    func isExpanded(on screen: CGDirectDisplayID) -> Bool {
        expanded && presentingScreen == screen && dragScreen != screen
    }

    func activity(on screen: CGDirectDisplayID) -> NotchActivity {
        if isDropping && dragScreen == screen { return .drop }
        if isExpanded(on: screen) { return expandedActivity }
        return compactActivity
    }

    private var activityState: NotchActivityState {
        NotchActivityState(snapshot: snapshot, preferences: preferences,
                           playbackWasRecent: playbackWasRecent, selection: selection, hud: hud,
                           completedTransfer: transients.completedTransfer)
    }

    func showCompletedTransfer(_ transfer: NotchTransfer) {
        guard running, preferences.enabled else { return }
        if expanded, case .transfer(let current) = expandedActivity, current.id == transfer.id {
            selection = .transfer(transfer.id)
        }
        transients.postCompletion(transfer)
        objectWillChange.send()
        layout()
    }

    func dismissCompletedTransfer(_ id: String) {
        guard transients.completedTransfer?.id == id else { return }
        transients.clearCompletion()
        if selection == .transfer(id) { selection = nil }
        objectWillChange.send()
        layout()
    }

    var transferPages: [NotchTransfer] {
        snapshot.transfers.filter { $0.id != transients.completedTransfer?.id }
            + (transients.completedTransfer.map { [$0] } ?? [])
    }

    var activeTransfer: NotchTransfer? { activityState.activeTransfer }
    var compactActivity: NotchActivity { strip.presented?.activity ?? activityState.compactActivity }
    var expandedActivity: NotchActivity { activityState.expandedActivity }
    private var availablePanels: [Panel] { activityState.availablePanels }

    var reduceMotion: Bool {
        preferences.reduceMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    private func panel(for activity: NotchActivity) -> Panel? { activityState.panel(for: activity) }

    func open(_ panel: Panel?, screen: CGDirectDisplayID?, key: Bool) {
        guard let screen, let surface = surfaces[screen], welcomeScreen != screen else { return }
        strip.reset()
        cancelHover()
        swipeBlur = 0
        if !expanded || panel != .media { showsMediaOutput = false }
        selection = panel
        presentingScreen = screen
        expanded = true
        syncOutsideClick()
        layout()
        syncPointerExitWatch()
        if key { surface.panel.makeKeyAndOrderFront(nil) }
    }

    func layout(animate: Bool = true) {
        let desired = activityState.compactActivity
        let urgentCall = snapshot.call?.state == .ringing
        strip.update(.init(activity: desired, focusSymbol: snapshot.focusSymbol),
                     animated: animate && running && preferences.enabled && !reduceMotion && !expanded && !urgentCall && !isDropping)

        syncVisibleServices()
        for surface in surfaces.values {
            surface.layout(animated: animate && !reduceMotion)
        }
    }
}
