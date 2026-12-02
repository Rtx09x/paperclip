import AppKit
import Combine
import CoreGraphics
import Foundation

@MainActor
final class SystemActivities: ObservableObject {
    @Published private(set) var power: SystemPowerState?
    @Published private(set) var audio: SystemAudioState?
    @Published private(set) var media: SystemMediaState?
    @Published private(set) var mediaAccess: [SystemMediaSource: SystemMusicAccess] = [:]
    var musicAccess: SystemMusicAccess { mediaAccess[.music] ?? .disabled }
    @Published private(set) var calendar = SystemCalendarState(
        selectedDay: Calendar.autoupdatingCurrent.startOfDay(for: Date())
    )
    @Published private(set) var calendarLocationAccess: SystemCalendarLocationAccess = .inactive
    @Published private(set) var hud: SystemHUD?
    @Published private(set) var nativeHUDKeyAccess: SystemKeyAccess = .disabled
    @Published private(set) var systemPlaybackKeyAccess: SystemKeyAccess = .disabled
    var systemPlaybackControlsAvailable: Bool { systemPlaybackKeyAccess == .active }
    @Published private(set) var keepAwakeActive = false
    @Published private(set) var systemSleeping = false
    @Published private(set) var screenLocked = SystemActivities.isScreenLocked
    @Published private(set) var focusSymbol: String?
    @Published private(set) var focusAccess: SystemFocusAccess = .disabled

    var onPowerChange: ((SystemPowerState?) -> Void)?
    var onAudioChange: ((SystemAudioState?) -> Void)?
    var onMediaChange: ((SystemMediaState?) -> Void)?
    var onCalendarChange: ((SystemCalendarState) -> Void)?
    var onCalendarReminder: ((SystemCalendarReminder) -> Void)?
    var onHUDChange: ((SystemHUD?) -> Void)?
    var onSleepChange: ((Bool) -> Void)?
    var onHardwareMute: (() -> Void)?
    var nativeHUDPresentationAvailable: (() -> Bool)?

    private let hardwareFeedback: SystemHardwareFeedback
    private let capsLockMonitor = SystemCapsLockMonitor()
    private let focusMonitor = SystemFocusMonitor()
    private let screenLockMonitor = SystemScreenLockMonitor()
    private let keepAwake = SystemKeepAwake()
    private var nativeHUDKeysEnabled = false
    private var volumeFeedbackEnabled = true
    private var brightnessFeedbackEnabled = true
    private var powerFeedbackEnabled = true
    private var macLowBatteryThreshold = 20
    private var capsLockIndicatorEnabled = false
    private var screenLockFeedbackEnabled = false
    private var screenLockSoundsEnabled = false
    private var lockScreenPresentationEnabled = false
    private var focusFeedbackEnabled = false
    private var screenLockSound: NSSound?
    private var keepAwakeEnabled = false
    private var userSessionActive = true
    private var activationObserver: NSObjectProtocol?
    private let powerMonitor = SystemPowerMonitor()
    private let audioMonitor: SystemAudioMonitor
    private let musicMonitor = SystemMusicMonitor()
    private let calendarMonitor = SystemCalendarMonitor()
    private let hourlyChime = SystemHourlyChime()
    private var hourlyChimeEnabled = false
    private var running = false
    private var powerEnabled = true
    private var audioEnabled = true
    private var mediaEnabled = false
    private var systemPlaybackEnabled = false
    private var calendarEnabled = true
    private var hudEnabled = true
    private var rawMedia: SystemMediaState?
    private var previousLowPowerMode: Bool?
    private var previousAudioOutput: SystemAudioOutput?
    private var lifecycleObservers: [NSObjectProtocol] = []
    private var hudTimer: Timer?

    init() {
        let audioMonitor = SystemAudioMonitor()
        self.audioMonitor = audioMonitor
        hardwareFeedback = SystemHardwareFeedback(audio: audioMonitor)
        hardwareFeedback.onAccessChange = { [weak self] in self?.nativeHUDKeyAccess = $0 }
        hardwareFeedback.onHardwareMute = { [weak self] in self?.onHardwareMute?() }
        hardwareFeedback.canPresent = { [weak self] in self?.nativeHUDPresentationAvailable?() == true }
        hardwareFeedback.onChange = { [weak self] in self?.showHardwareFeedback($0) }
        capsLockMonitor.onChange = { [weak self] enabled in
            self?.showHUD(enabled ? .capsLockOn : .capsLockOff, title: "Caps Lock", detail: enabled ? "On" : "Off")
        }
        focusMonitor.onAccessChange = { [weak self] access in
            guard let self else { return }
            self.focusAccess = access
            self.focusSymbol = self.focusMonitor.currentMode.map { mode in
                mode.symbolName.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil ? $0 : nil } ?? "moon.fill"
            }
        }
        focusMonitor.onModeChange = { [weak self] previous, current in
            guard let self else { return }
            let mode = current ?? previous
            let supplied = mode?.symbolName
            let symbol = supplied.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil ? $0 : nil }
            self.focusSymbol = current == nil ? nil : symbol ?? "moon.fill"
            self.showHUD(.focus, title: mode?.name ?? "Focus", detail: current == nil ? "Off" : "On", symbol: symbol ?? "moon.fill")
        }
        screenLockMonitor.onChange = { [weak self] locked in
            self?.screenLockChanged(locked: locked)
        }
        powerMonitor.onChange = { [weak self] in self?.refreshPower() }
        audioMonitor.onChange = { [weak self] in self?.refreshAudio() }
        musicMonitor.onChange = { [weak self] state, access in
            guard let self else { return }
            if mediaAccess != access { mediaAccess = access }
            rawMedia = state
            refreshMedia()
        }
        calendarMonitor.onChange = { [weak self] state in
            guard let self, calendar != state else { return }
            calendar = state
            onCalendarChange?(state)
        }
        calendarMonitor.onReminder = { [weak self] reminder in self?.onCalendarReminder?(reminder) }
        calendarMonitor.onLocationAccessChanged = { [weak self] access in self?.calendarLocationAccess = access }
    }

    func start() {
        guard !running else { return }
        running = true

        let center = NSWorkspace.shared.notificationCenter
        lifecycleObservers = [
            center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateSleep(true) }
            },
            center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateSleep(false) }
            },
            center.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateUserSession(active: false) }
            },
            center.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateUserSession(active: true) }
            },
            center.addObserver(forName: NSWorkspace.didDeactivateApplicationNotification, object: nil, queue: .main) { [weak self] notification in
                let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard app?.bundleIdentifier == "com.apple.systempreferences" else { return }
                MainActor.assumeIsolated { self?.refreshKeyAccess() }
            }
        ]
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshKeyAccess()
                self?.capsLockMonitor.refreshAccess()
                self?.focusMonitor.refresh()
            }
        }

        if powerEnabled {
            powerMonitor.start()
            refreshPower()
        }
        if audioEnabled {
            audioMonitor.start()
            refreshAudio()
        }
        if mediaEnabled { musicMonitor.start() }
        refreshSystemPlaybackAccess()
        refreshHUDKeyRouting()
        refreshNotchFeedbackMonitors()
        refreshKeepAwake()
        if calendarEnabled { calendarMonitor.start() }
        refreshHourlyChime()
    }

    func stop() {
        guard running else { return }
        running = false
        refreshSystemPlaybackAccess()
        refreshHUDKeyRouting()
        refreshNotchFeedbackMonitors()
        refreshKeepAwake()

        lifecycleObservers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        lifecycleObservers.removeAll()
        if let activationObserver {
            NotificationCenter.default.removeObserver(activationObserver)
            self.activationObserver = nil
        }
        powerMonitor.stop()
        previousLowPowerMode = nil
        audioMonitor.stop()
        previousAudioOutput = nil
        musicMonitor.stop()
        calendarMonitor.stop()
        refreshHourlyChime()
        dismissHUD()
        updatePower(nil)
        updateAudio(nil)
        systemSleeping = false
        musicMonitor.setSleeping(false)
    }

    deinit {
        lifecycleObservers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        if let activationObserver { NotificationCenter.default.removeObserver(activationObserver) }
        hudTimer?.invalidate()
    }

    func setPowerEnabled(_ enabled: Bool) {
        guard enabled != powerEnabled else { return }
        powerEnabled = enabled
        guard running else { return }
        if enabled {
            powerMonitor.start()
            refreshPower()
        } else {
            powerMonitor.stop()
            previousLowPowerMode = nil
            updatePower(nil)
            if hud?.kind.isPowerFeedback == true { dismissHUD() }
        }
    }

    func setAudioEnabled(_ enabled: Bool) {
        guard enabled != audioEnabled else { return }
        audioEnabled = enabled
        guard running else { return }
        refreshHUDKeyRouting()
        if enabled {
            audioMonitor.start()
            refreshAudio()
        } else {
            audioMonitor.stop()
            previousAudioOutput = nil
            updateAudio(nil)
            if let kind = hud?.kind, [.volume, .audioOutput].contains(kind) { dismissHUD() }
        }
    }

    func setMediaEnabled(_ enabled: Bool) {
        guard enabled != mediaEnabled else { return }
        mediaEnabled = enabled
        guard running else { return }
        if enabled {
            musicMonitor.start()
        } else {
            musicMonitor.stop()
        }
    }

    func setSystemPlaybackEnabled(_ enabled: Bool) {
        guard enabled != systemPlaybackEnabled else { return }
        systemPlaybackEnabled = enabled
        refreshSystemPlaybackAccess()
    }

    func requestSystemPlaybackAccess() {
        guard mayUseSystemPlaybackKeys else { return }
        SystemPlaybackKeys.requestAccess()
        refreshSystemPlaybackAccess()
    }

    func performSystemPlaybackCommand(_ command: SystemPlaybackCommand) {
        guard mayUseSystemPlaybackKeys else { return }
        SystemPlaybackKeys.post(command)
        refreshSystemPlaybackAccess()
    }

    private var mayUseSystemPlaybackKeys: Bool {
        running && systemPlaybackEnabled && userSessionActive && !systemSleeping
    }

    private func refreshSystemPlaybackAccess() {
        let access = mayUseSystemPlaybackKeys ? SystemPlaybackKeys.access : .disabled
        if systemPlaybackKeyAccess != access { systemPlaybackKeyAccess = access }
    }

    private func refreshKeyAccess() {
        hardwareFeedback.refreshAccess()
        refreshSystemPlaybackAccess()
    }

    func setCalendarEnabled(_ enabled: Bool) {
        guard enabled != calendarEnabled else { return }
        calendarEnabled = enabled
        guard running else { return }
        if enabled {
            calendarMonitor.setSleeping(systemSleeping)
            calendarMonitor.start()
        } else {
            calendarMonitor.stop()
        }
    }

    func setNativeHUDKeysEnabled(_ enabled: Bool) {
        nativeHUDKeysEnabled = enabled
        refreshHUDKeyRouting()
    }

    func requestNativeHUDKeyAccess() { hardwareFeedback.requestAccess() }

    func setHUDEnabled(_ enabled: Bool) {
        guard enabled != hudEnabled else { return }
        hudEnabled = enabled
        refreshHUDKeyRouting()
        refreshNotchFeedbackMonitors()
        if !enabled { dismissHUD() }
    }

    func setSystemEventFeedback(volume: Bool, brightness: Bool, power: Bool, lowBatteryThreshold: Int) {
        volumeFeedbackEnabled = volume
        brightnessFeedbackEnabled = brightness
        powerFeedbackEnabled = power
        macLowBatteryThreshold = min(50, max(5, lowBatteryThreshold))
        refreshHUDKeyRouting()
        if let kind = hud?.kind, !allowsFeedback(for: kind) { dismissHUD() }
    }

    private func allowsFeedback(for kind: SystemHUD.Kind) -> Bool {
        switch kind {
        case .volume, .audioOutput: return volumeFeedbackEnabled
        case .brightness: return brightnessFeedbackEnabled
        case .powerConnected, .powerDisconnected, .charging, .battery, .lowPowerMode: return powerFeedbackEnabled
        default: return true
        }
    }

    func setCapsLockIndicatorEnabled(_ enabled: Bool) {
        guard enabled != capsLockIndicatorEnabled else { return }
        capsLockIndicatorEnabled = enabled
        refreshNotchFeedbackMonitors()
    }

    func setScreenLockFeedbackEnabled(_ enabled: Bool) {
        guard enabled != screenLockFeedbackEnabled else { return }
        screenLockFeedbackEnabled = enabled
        refreshNotchFeedbackMonitors()
    }

    func setScreenLockSoundsEnabled(_ enabled: Bool) {
        guard enabled != screenLockSoundsEnabled else { return }
        screenLockSoundsEnabled = enabled
        refreshNotchFeedbackMonitors()
    }

    func setFocusFeedbackEnabled(_ enabled: Bool) {
        guard enabled != focusFeedbackEnabled else { return }
        focusFeedbackEnabled = enabled
        refreshNotchFeedbackMonitors()
    }

    func refreshFocusAccess() { focusMonitor.refresh() }

    func setLockScreenPresentationEnabled(_ enabled: Bool) {
        guard enabled != lockScreenPresentationEnabled else { return }
        lockScreenPresentationEnabled = enabled
        if enabled { screenLocked = Self.isScreenLocked }
        refreshNotchFeedbackMonitors()
    }

    static var isScreenLocked: Bool {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        return session?["CGSSessionScreenIsLocked"] as? Bool == true
    }

    func setKeepAwakeEnabled(_ enabled: Bool) {
        keepAwakeEnabled = enabled
        refreshKeepAwake()
    }

    private func refreshNotchFeedbackMonitors() {
        let capsLockActive = running && hudEnabled && capsLockIndicatorEnabled && userSessionActive && !systemSleeping
        let screenLockActive = running && hudEnabled && screenLockFeedbackEnabled
        let focusActive = running && hudEnabled && focusFeedbackEnabled && userSessionActive && !systemSleeping
        capsLockMonitor.setEnabled(capsLockActive)
        focusMonitor.setEnabled(focusActive)
        screenLockMonitor.setEnabled(screenLockActive || (running && (screenLockSoundsEnabled || lockScreenPresentationEnabled)))
        if !running || !screenLockSoundsEnabled || !userSessionActive || systemSleeping {
            screenLockSound?.stop()
            screenLockSound = nil
        }

        switch hud?.kind {
        case .capsLockOn, .capsLockOff:
            if !capsLockActive { dismissHUD() }
        case .screenLocked, .screenUnlocked:
            if !screenLockActive || !userSessionActive { dismissHUD() }
        case .focus:
            if !focusActive { dismissHUD() }
        default:
            break
        }
    }

    private func screenLockChanged(locked: Bool) {
        if screenLocked != locked { screenLocked = locked }
        guard running, userSessionActive, !systemSleeping else { return }
        if screenLockFeedbackEnabled {
            showHUD(locked ? .screenLocked : .screenUnlocked, title: "Screen", detail: locked ? "Locked" : "Unlocked")
        }
        if screenLockSoundsEnabled {
            screenLockSound?.stop()
            let sound = NSSound(named: locked ? "Tink" : "Pop")?.copy() as? NSSound
            sound?.volume = 0.35
            sound?.play()
            screenLockSound = sound
        }
    }

    private func refreshKeepAwake() {
        let active = keepAwake.setEnabled(running && keepAwakeEnabled)
        if active != keepAwakeActive { keepAwakeActive = active }
    }

    private func refreshHUDKeyRouting() {
        let active = running && hudEnabled && userSessionActive && !systemSleeping && nativeHUDKeysEnabled
        hardwareFeedback.configure(
            volume: active && audioEnabled && volumeFeedbackEnabled,
            brightness: active && brightnessFeedbackEnabled
        )
    }

    private func updateUserSession(active: Bool) {
        userSessionActive = active
        refreshSystemPlaybackAccess()
        refreshHUDKeyRouting()
        refreshNotchFeedbackMonitors()
        refreshHourlyChime()
    }

    private func showHardwareFeedback(_ change: SystemHardwareFeedback.Change) {
        switch change {
        case .brightness(let level):
            showHUD(.brightness, title: "Brightness",
                    detail: level.formatted(.percent.precision(.fractionLength(0))), fraction: level)
        case .volume(let current):
            refreshAudio()
            showVolumeHUD(audio ?? current)
        }
    }

    func requestMusicAccess(source: SystemMediaSource = .music) async {
        await musicMonitor.requestAccess(for: source)
    }
    func openMusic() { musicMonitor.open() }

    func requestCalendarAccess() async { await calendarMonitor.requestAccess() }
    func selectCalendarDay(_ date: Date) { calendarMonitor.selectDay(date) }
    func selectCalendars(_ ids: Set<String>?) { calendarMonitor.selectCalendars(ids) }
    func setCalendarRemindersEnabled(_ enabled: Bool) {
        setCalendarAlertOptions(SystemCalendarAlertOptions(baseReminders: enabled))
    }

    func setCalendarAlertOptions(_ options: SystemCalendarAlertOptions) { calendarMonitor.setAlertOptions(options) }
    func requestCalendarLocationAccess() { calendarMonitor.requestLocationAccess() }

    func setHourlyChimeEnabled(_ enabled: Bool) {
        guard enabled != hourlyChimeEnabled else { return }
        hourlyChimeEnabled = enabled
        refreshHourlyChime()
    }

    private func refreshHourlyChime() {
        hourlyChime.setEnabled(running && hourlyChimeEnabled && !systemSleeping && userSessionActive)
    }

    func performMediaAction(_ action: String, position: Int64? = nil, volume: Int? = nil) {
        guard running, !systemSleeping, let media else { return }
        switch action {
        case "volume":
            guard media.actions.contains(action), let volume, (0...100).contains(volume) else { return }
            setOutputVolume(Double(volume) / 100)
        case "seek":
            guard media.actions.contains(action), let position, let duration = media.duration,
                  (0...duration).contains(position) else { return }
            musicMonitor.perform(action, position: position)
        case "shuffle" where media.shuffle != nil,
             "repeat" where media.repeatMode != nil,
             "favorite" where media.favorite != nil:
            musicMonitor.perform(action, position: nil)
        case "toggle", "play", "pause", "next", "previous":
            guard media.actions.contains(action) else { return }
            musicMonitor.perform(action, position: nil)
        default:
            return
        }
    }

    @discardableResult
    func setOutputVolume(_ fraction: Double) -> Bool {
        guard audioEnabled, !systemSleeping else { return false }
        let updated = audioMonitor.setVolume(fraction)
        if updated {
            refreshAudio()
        }
        return updated
    }

    private func updateSleep(_ sleeping: Bool) {
        guard running, systemSleeping != sleeping else { return }
        systemSleeping = sleeping
        refreshSystemPlaybackAccess()
        refreshHUDKeyRouting()
        refreshNotchFeedbackMonitors()
        onSleepChange?(sleeping)
        musicMonitor.setSleeping(sleeping)
        calendarMonitor.setSleeping(sleeping)
        refreshHourlyChime()
        if sleeping {
            dismissHUD()
        } else {
            refreshKeepAwake()
            refreshPower()
            refreshAudio()
        }
    }

    private func refreshPower() {
        guard running, powerEnabled, !systemSleeping else { return }
        let previous = power
        let current = powerMonitor.read()
        let lowPowerMode = current?.lowPowerMode ?? ProcessInfo.processInfo.isLowPowerModeEnabled
        let lowPowerModeChanged = previousLowPowerMode.map { $0 != lowPowerMode } ?? false
        previousLowPowerMode = lowPowerMode
        updatePower(current)

        if let event = SystemPowerFeedback.event(previous: previous, current: current,
                                                 lowPowerModeChanged: lowPowerModeChanged, lowPowerMode: lowPowerMode,
                                                 threshold: macLowBatteryThreshold) {
            showHUD(event)
        }
    }

    private func updatePower(_ value: SystemPowerState?) {
        guard value != power else { return }
        power = value
        onPowerChange?(value)
    }

    private func refreshAudio() {
        guard running, audioEnabled, !systemSleeping else { return }
        let current = audioMonitor.read()
        updateAudio(current)

        guard let output = current?.output else { return }
        let previous = previousAudioOutput
        previousAudioOutput = output
        if let previous, previous != output, userSessionActive {
            showHUD(.audioOutput, title: output.name, detail: output.kind.detail)
        }
    }

    private func showVolumeHUD(_ audio: SystemAudioState) {
        let audible = audio.muted == true ? 0 : audio.volume
        let detail = audible?.formatted(.percent.precision(.fractionLength(0)))
        showHUD(.volume, title: audio.muted == true ? "Muted" : "Volume", detail: detail, fraction: audible)
    }

    private func updateAudio(_ value: SystemAudioState?) {
        guard value != audio else { return }
        audio = value
        onAudioChange?(value)
        refreshMedia()
    }

    private func refreshMedia() {
        var current = rawMedia
        if audio?.canSetVolume == true {
            current?.actions.append("volume")
        }
        if let current, let media, current.matchesPresentation(of: media) { return }
        if current == nil && media == nil { return }
        media = current
        onMediaChange?(current)
    }

    private func showHUD(_ kind: SystemHUD.Kind, title: String, detail: String? = nil, fraction: Double? = nil, symbol: String? = nil) {
        showHUD(SystemHUD(kind: kind, title: title, detail: detail, fraction: fraction, symbol: symbol))
    }

    private func showHUD(_ value: SystemHUD) {
        guard hudEnabled, !systemSleeping, allowsFeedback(for: value.kind) else { return }
        hudTimer?.invalidate()
        hud = value
        onHUDChange?(value)

        let timer = Timer(timeInterval: 1.7, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.dismissHUD() }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        hudTimer = timer
    }

    private func dismissHUD() {
        hudTimer?.invalidate()
        hudTimer = nil
        guard hud != nil else { return }
        hud = nil
        onHUDChange?(nil)
    }
}
