import AppKit
import Combine
import DynamicLanding
import SwiftUI

@MainActor
final class NotchPrototype: NSObject, NSApplicationDelegate, ObservableObject {
    enum Page: Equatable { case player, calendar }
    private enum Surface: Equatable { case hidden, music, hud(SystemHUD.Kind), expanded }

    let system = SystemActivities()
    @Published private(set) var page: Page = .player
    @Published private(set) var reducedMotion = false
    @Published private(set) var showsOutput = false
    @Published private(set) var displayedHUD: SystemHUD?
    @Published private(set) var playbackAccent = Color(white: 0.76)
    @Published private var sampleVolume = 0.42
    @Published private var sample: SystemMediaState?
    private var previewsIdle = CommandLine.arguments.contains("--idle")

    var media: SystemMediaState? { sample ?? system.media }
    var outputVolume: Double? {
        sample != nil ? sampleVolume : system.audio?.canSetVolume == true ? system.audio?.volume : nil
    }
    var outputName: String { sample != nil ? "Sample output" : system.audio?.outputName ?? "Sound output" }

    func toggleOutput() { showsOutput.toggle() }

    func setOutputVolume(_ level: Double) {
        if sample != nil { sampleVolume = level }
        else { system.setOutputVolume(level) }
    }

    func requestMusicAccess() async {
        useMacPlayback()
        await system.requestMusicAccess()
    }

    private var island: DynamicLanding!
    private var shown: Surface = .hidden
    private var expanded = false
    private var suppressHover = false
    private var pointerInActivation = false
    private var showingMenu = false
    private var hoverTask: Task<Void, Never>?
    private var departureTask: Task<Void, Never>?
    private var renderTask: Task<Void, Never>?
    private var hudRetractTask: Task<Void, Never>?
    private var pageTransitionTask: Task<Void, Never>?
    private var monitors: [Any] = []
    private var gesture = NotchScrollGesture()
    private var ownsScroll = false
    private var motionObserver: NSObjectProtocol?
    private var tintedArtwork: Data?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        island = DynamicLanding(configuration: configuration())
        island.prepare()
        island.onTap = { [weak self] in
            guard let self, !self.expanded else { return }
            self.open()
        }
        motionObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.island.configuration = self.configuration()
            }
        }

        system.nativeHUDPresentationAvailable = { [weak self] in
            self?.island.model.metrics.hasNotch == true
        }
        system.onMediaChange = { [weak self] _ in
            self?.refreshPlaybackAccent()
            self?.render()
        }
        system.onHUDChange = { [weak self] _ in self?.render() }
        system.setMediaEnabled(!previewsIdle)
        system.setCalendarRemindersEnabled(false)
        system.setNativeHUDKeysEnabled(UserDefaults.standard.bool(forKey: "prototypeSystemKeys"))
        system.start()
        installMonitors()
        if CommandLine.arguments.contains("--sample") { toggleSample() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        open()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        if let motionObserver { NSWorkspace.shared.notificationCenter.removeObserver(motionObserver) }
        hoverTask?.cancel()
        departureTask?.cancel()
        renderTask?.cancel()
        hudRetractTask?.cancel()
        pageTransitionTask?.cancel()
        system.stop()
    }

    private func configuration() -> IslandConfiguration {
        reducedMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        var config = IslandConfiguration()
        config.coordination = .none
        config.notchCornerRadii = (top: 10, bottom: 25)
        config.expandedNotchCornerRadii = (top: NotchDesign.shoulder, bottom: NotchDesign.expandedCorner)
        config.compactNotchBottomCornerRadius = 14
        config.compactNotchBottomExtension = 1
        config.expandedShadow = .soft(radius: 17, opacity: 0.67)
        config.contentPadding = EdgeInsets(top: 5, leading: NotchDesign.horizontalInset,
                                          bottom: 19, trailing: NotchDesign.horizontalInset)
        config.slotPadding = 5
        config.stageNotchTransitions = false
        let animationSpeed = NotchDesign.speed
        config.animation = reducedMotion ? .linear(duration: 0)
            : .spring(duration: NotchDesign.openDuration, bounce: NotchDesign.bounce).speed(animationSpeed)
        if !reducedMotion {
            config.collapseAnimation = .easeOut(duration: NotchDesign.closeDuration).speed(animationSpeed)
            config.collapseDuration = .seconds(NotchDesign.closeDuration / animationSpeed)
            config.scalesExpandedContentWithWidth = true
            config.expandedOvershootScale = 0.44
            config.contentFade = (outgoing: .easeOut(duration: 0.075).speed(animationSpeed),
                                  incoming: .easeOut(duration: 0.12).delay(0.05).speed(animationSpeed))
        }
        config.animationDuration = .seconds(reducedMotion ? 0 : NotchDesign.openDuration / animationSpeed)
        return config
    }

    private var activation: CGRect {
        let metrics = island.model.metrics
        let size = metrics.notchSize ?? CGSize(width: 126, height: metrics.menuBarHeight)
        return CGRect(x: metrics.frame.midX - size.width / 2, y: metrics.frame.maxY - size.height - 2,
                      width: size.width, height: size.height + 2)
    }

    private func contains(_ point: CGPoint) -> Bool {
        activation.containsIncludingTop(point) ||
            (shown != .hidden && island.model.layout.rect.containsIncludingTop(point))
    }

    /// Keep an open panel steady near its edge without expanding its click or gesture targets.
    private func retainsHover(at point: CGPoint) -> Bool {
        let bounds = island.model.layout.rect
        let horizontal = max(0, bounds.minX - point.x, point.x - bounds.maxX)
        let vertical = max(0, bounds.minY - point.y, point.y - bounds.maxY)
        return hypot(horizontal, vertical) <= NotchDesign.hoverBuffer
    }

    private func installMonitors() {
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown, .rightMouseDown, .scrollWheel]
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            let handled = MainActor.assumeIsolated { self?.handle(event) == true }
            return handled ? nil : event
        }) { monitors.append(monitor) }
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { _ = self?.handle(event) }
        }) { monitors.append(monitor) }
    }

    private func handle(_ event: NSEvent) -> Bool {
        guard !showingMenu, !system.systemSleeping else { return false }
        let point = NSEvent.mouseLocation
        switch event.type {
        case .mouseMoved: updatePointer(at: point)
        case .leftMouseDown:
            if !contains(point) { close(suppressingHover: false) }
        case .rightMouseDown:
            if contains(point) {
                showMenu(at: point)
                return true
            }
            close(suppressingHover: false)
        case .scrollWheel: return scroll(event, at: point)
        default: break
        }
        return false
    }

    private func updatePointer(at point: CGPoint) {
        let inActivation = activation.containsIncludingTop(point) || (!expanded && contains(point))
        if !inActivation {
            pointerInActivation = false
            if !expanded { suppressHover = false }
            hoverTask?.cancel()
            hoverTask = nil
        }
        if expanded {
            if retainsHover(at: point) {
                departureTask?.cancel()
                departureTask = nil
            } else if departureTask == nil {
                departureTask = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(65))
                    guard !Task.isCancelled, let self else { return }
                    self.departureTask = nil
                    if !self.retainsHover(at: NSEvent.mouseLocation) { self.close(suppressingHover: false) }
                }
            }
        } else if inActivation && !pointerInActivation && !suppressHover {
            pointerInActivation = true
            hoverTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(105))
                guard !Task.isCancelled, let self, self.contains(NSEvent.mouseLocation),
                      !self.suppressHover else { return }
                self.open()
            }
        }
    }

    private func scroll(_ event: NSEvent, at point: CGPoint) -> Bool {
        guard event.hasPreciseScrollingDeltas, !event.phase.isEmpty, event.momentumPhase.isEmpty else {
            return false
        }
        if event.phase.contains(.began) { ownsScroll = contains(point) }
        guard ownsScroll else { return false }
        let result = gesture.handle(x: event.scrollingDeltaX, y: event.scrollingDeltaY,
                                    phase: event.phase, momentum: event.momentumPhase,
                                    natural: event.isDirectionInvertedFromDevice, scrollsContent: false,
                                    deferDownward: expanded)
        if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
            ownsScroll = false
            withAnimation(reducedMotion ? nil : .spring(duration: NotchDesign.pullReturnDuration, bounce: 0.13)) {
                island.model.verticalPull = 0
            }
        } else if expanded && !reducedMotion {
            let distance = gesture.downwardPull
            island.model.verticalPull = NotchDesign.pull(for: distance)
        }
        switch result {
        case .up: close(suppressingHover: true)
        case .down:
            if expanded {
                changePage()
            }
            else { open() }
        case .left, .right:
            if page == .player, let media {
                let action = result == .left ? "next" : "previous"
                if media.actions.contains(action) { performMedia(action) }
            }
        case .consume: break
        case .passThrough: return false
        }
        return true
    }

    private func changePage() {
        guard pageTransitionTask == nil else { return }
        if reducedMotion {
            advancePage()
            return
        }
        withAnimation(.easeOut(duration: 0.045)) { island.model.contentBlur = 1.8 }
        pageTransitionTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(45))
            guard let self, !Task.isCancelled else { return }
            self.pageTransitionTask = nil
            self.advancePage()
            withAnimation(.easeOut(duration: 0.14)) { self.island.model.contentBlur = 0 }
        }
    }

    private func advancePage() {
        showsOutput = false
        page = page == .player ? .calendar : .player
    }

    private func open() {
        hoverTask?.cancel()
        hoverTask = nil
        departureTask?.cancel()
        departureTask = nil
        suppressHover = false
        island.model.contentBlur = 0
        expanded = true
        render()
    }

    private func close(suppressingHover: Bool) {
        hoverTask?.cancel()
        hoverTask = nil
        departureTask?.cancel()
        departureTask = nil
        guard expanded else { return }
        pageTransitionTask?.cancel()
        pageTransitionTask = nil
        island.model.verticalPull = 0
        withAnimation(reducedMotion ? nil : .easeOut(duration: 0.085)) {
            island.model.contentBlur = suppressingHover && !reducedMotion ? 4 : 0
        }
        suppressHover = suppressingHover
        pointerInActivation = suppressingHover
        expanded = false
        showsOutput = false
        render()
    }

    private func render() {
        guard island != nil else { return }
        if let hudRetractTask {
            guard expanded else { return }
            hudRetractTask.cancel()
            self.hudRetractTask = nil
        }
        let target: Surface = expanded ? .expanded
            : system.hud.map { .hud($0.kind) } ?? (media != nil ? .music : .hidden)
        if case .hud = shown, case .hud = target, shown != target, !reducedMotion {
            retractHUD()
            return
        }
        if case .hud = target { displayedHUD = system.hud }
        guard target != shown else { return }
        shown = target
        renderTask?.cancel()
        renderTask = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            switch target {
            case .expanded:
                await island.show { PrototypeExpandedView(prototype: self, system: self.system) }
            case .music:
                await island.show(compactLeading: { PrototypeMusicWing(prototype: self, system: self.system, leading: true) },
                                  trailing: { PrototypeMusicWing(prototype: self, system: self.system, leading: false) })
            case .hud:
                let config = island.configuration
                let radius = island.model.metrics.hasNotch
                    ? config.expandedNotchCornerRadii?.top ?? config.notchCornerRadii.top : config.pillTopCornerRadius
                let width = PrototypeExpandedView.contentWidth +
                    config.contentPadding.leading + config.contentPadding.trailing + radius * 2
                await island.show(compactWidth: width,
                                  compactLeading: { PrototypeHUDLabel(prototype: self) },
                                  trailing: { PrototypeHUDLevel(prototype: self) })
            case .hidden: await island.hide()
            }
        }
    }

    private func retractHUD() {
        renderTask?.cancel()
        shown = .hidden
        hudRetractTask = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            await self.island.hide()
            guard !Task.isCancelled else { return }
            self.hudRetractTask = nil
            self.render()
        }
    }

    private func showMenu(at point: CGPoint) {
        showingMenu = true
        hoverTask?.cancel()
        let menu = NSMenu()
        menu.addItem(withTitle: "Open Now Playing", action: #selector(showPlayer), keyEquivalent: "")
        if sample == nil {
            menu.addItem(withTitle: "Try Sample Playback", action: #selector(toggleSample), keyEquivalent: "")
        }
        if previewsIdle || sample != nil {
            menu.addItem(withTitle: "Use Mac Playback", action: #selector(useMacPlayback), keyEquivalent: "")
        }
        let enabled = UserDefaults.standard.bool(forKey: "prototypeSystemKeys")
        if enabled && system.nativeHUDKeyAccess != .active {
            menu.addItem(withTitle: "Allow Sound and Brightness Keys…", action: #selector(requestSystemKeys),
                         keyEquivalent: "")
        }
        menu.addItem(withTitle: enabled ? "Use macOS Sound and Brightness Overlays" : "Enable Notch Sound and Brightness",
                     action: #selector(toggleSystemKeys), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit PaperClip Notch", action: #selector(quit), keyEquivalent: "q")
        menu.items.forEach { $0.target = self }
        menu.popUp(positioning: nil, at: point, in: nil)
        showingMenu = false
        updatePointer(at: NSEvent.mouseLocation)
    }

    @objc private func showPlayer() { page = .player; open() }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func requestSystemKeys() { system.requestNativeHUDKeyAccess() }

    @objc private func toggleSample() {
        sample = SystemMediaState(title: "Afterlight", artist: "Sample playback", source: "Preview",
                                  playing: true, position: 45_000, duration: 196_000,
                                  actions: ["play", "pause", "previous", "next", "seek"])
        refreshPlaybackAccent(force: true)
        showPlayer()
    }

    @objc private func useMacPlayback() {
        previewsIdle = false
        sample = nil
        system.setMediaEnabled(true)
        refreshPlaybackAccent(force: true)
        render()
    }

    func performMedia(_ action: String, position: Int64? = nil) {
        guard let sample else {
            system.performMediaAction(action, position: position)
            return
        }
        let date = Date.now
        let title = action == "next" || action == "previous"
            ? (sample.title == "Afterlight" ? "Soft Focus" : "Afterlight") : sample.title
        self.sample = SystemMediaState(
            title: title, artist: sample.artist, source: sample.source,
            playing: action == "play" || (action != "pause" && sample.playing),
            position: title == sample.title ? position ?? sample.position(at: date) : 0,
            duration: sample.duration, actions: sample.actions, sampledAt: date
        )
        if title != sample.title { refreshPlaybackAccent(force: true) }
    }

    private func refreshPlaybackAccent(force: Bool = false) {
        if let sample {
            playbackAccent = sample.title == "Afterlight"
                ? Color(red: 0.69, green: 0.78, blue: 0.91)
                : Color(red: 0.86, green: 0.69, blue: 0.55)
            return
        }

        let artwork = system.media?.artwork
        guard force || artwork != tintedArtwork else { return }
        tintedArtwork = artwork
        playbackAccent = artwork.flatMap(NotchDesign.accentFromArtwork) ?? Color(white: 0.76)
    }


    @objc private func toggleSystemKeys() {
        let enabled = !UserDefaults.standard.bool(forKey: "prototypeSystemKeys")
        UserDefaults.standard.set(enabled, forKey: "prototypeSystemKeys")
        system.setNativeHUDKeysEnabled(enabled)
        if enabled { system.requestNativeHUDKeyAccess() }
    }
}

private extension CGRect {
    func containsIncludingTop(_ point: CGPoint) -> Bool {
        !isEmpty && point.x >= minX && point.x <= maxX && point.y >= minY && point.y <= maxY
    }
}
