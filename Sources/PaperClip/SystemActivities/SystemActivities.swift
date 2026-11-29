import AppKit
import Combine
import Foundation

@MainActor
final class SystemActivities: ObservableObject {
    @Published private(set) var power: SystemPowerState?
    @Published private(set) var audio: SystemAudioState?
    @Published private(set) var media: SystemMediaState?
    @Published private(set) var musicAccess: SystemMusicAccess = .disabled
    @Published private(set) var calendar = SystemCalendarState(
        selectedDay: Calendar.autoupdatingCurrent.startOfDay(for: Date())
    )
    @Published private(set) var hud: SystemHUD?
    @Published private(set) var nativeHUDKeyAccess: SystemHUDKeyAccess = .disabled
    @Published private(set) var systemSleeping = false

    var onPowerChange: ((SystemPowerState?) -> Void)?
    var onAudioChange: ((SystemAudioState?) -> Void)?
    var onMediaChange: ((SystemMediaState?) -> Void)?
    var onCalendarChange: ((SystemCalendarState) -> Void)?
    var onCalendarReminder: ((SystemCalendarReminder) -> Void)?
    var onHUDChange: ((SystemHUD?) -> Void)?
    var onSleepChange: ((Bool) -> Void)?
    var onHardwareMute: (() -> Void)?
    var nativeHUDPresentationAvailable: (() -> Bool)?

    private let brightnessMonitor = SystemBrightnessMonitor()
    private let hudKeys = SystemHUDKeys()
    private var nativeHUDKeysEnabled = false
    private var userSessionActive = true
    private var activationObserver: NSObjectProtocol?
    private let powerMonitor = SystemPowerMonitor()
    private let audioMonitor = SystemAudioMonitor()
    private let musicMonitor = SystemMusicMonitor()
    private let calendarMonitor = SystemCalendarMonitor()
    private var running = false
    private var powerEnabled = true
    private var audioEnabled = true
    private var mediaEnabled = false
    private var calendarEnabled = true
    private var hudEnabled = true
    private var rawMedia: SystemMediaState?
    private var previousLowPowerMode: Bool?
    private var lifecycleObservers: [NSObjectProtocol] = []
    private var hudTimer: Timer?

    init() {
        hudKeys.onAccessChange = { [weak self] in self?.nativeHUDKeyAccess = $0 }
        hudKeys.onPress = { [weak self] key, fineStep in
            self?.routeHUDKey(key, fineStep: fineStep) ?? false
        }
        powerMonitor.onChange = { [weak self] in self?.refreshPower() }
        audioMonitor.onChange = { [weak self] in self?.refreshAudio() }
        musicMonitor.onChange = { [weak self] state, access in
            guard let self else { return }
            if musicAccess != access { musicAccess = access }
            rawMedia = state
            refreshMedia()
        }
        calendarMonitor.onChange = { [weak self] state in
            guard let self, calendar != state else { return }
            calendar = state
            onCalendarChange?(state)
        }
        calendarMonitor.onReminder = { [weak self] reminder in self?.onCalendarReminder?(reminder) }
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
            }
        ]
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.hudKeys.refreshAccess() }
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
        refreshHUDKeyRouting()
        if calendarEnabled { calendarMonitor.start() }
    }

    func stop() {
        guard running else { return }
        running = false
        refreshHUDKeyRouting()

        lifecycleObservers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        lifecycleObservers.removeAll()
        if let activationObserver {
            NotificationCenter.default.removeObserver(activationObserver)
            self.activationObserver = nil
        }
        powerMonitor.stop()
        previousLowPowerMode = nil
        audioMonitor.stop()
        musicMonitor.stop()
        calendarMonitor.stop()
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
            if let kind = hud?.kind, [.charging, .battery, .lowPowerMode].contains(kind) { dismissHUD() }
        }
    }

    func setAudioEnabled(_ enabled: Bool) {
        guard enabled != audioEnabled else { return }
        audioEnabled = enabled
        guard running else { return }
        if enabled {
            audioMonitor.start()
            refreshAudio()
        } else {
            audioMonitor.stop()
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

    func setCalendarEnabled(_ enabled: Bool) {
        guard enabled != calendarEnabled else { return }
        calendarEnabled = enabled
        guard running else { return }
        if enabled {
            calendarMonitor.start()
        } else {
            calendarMonitor.stop()
        }
    }

    func setNativeHUDKeysEnabled(_ enabled: Bool) {
        nativeHUDKeysEnabled = enabled
        refreshHUDKeyRouting()
    }

    func requestNativeHUDKeyAccess() { hudKeys.requestAccess() }

    func setHUDEnabled(_ enabled: Bool) {
        hudEnabled = enabled
        refreshHUDKeyRouting()
        if !enabled { dismissHUD() }
    }

    private func refreshHUDKeyRouting() {
        let shouldRoute = running && hudEnabled && userSessionActive && !systemSleeping && nativeHUDKeysEnabled
        hudKeys.setEnabled(shouldRoute)
        if !shouldRoute { brightnessMonitor.stop() }
    }

    private func updateUserSession(active: Bool) {
        userSessionActive = active
        refreshHUDKeyRouting()
    }

    private func routeHUDKey(_ key: SystemHUDKeys.Key, fineStep: Bool) -> Bool {
        guard running, hudEnabled, userSessionActive, !systemSleeping, nativeHUDKeysEnabled else { return false }
        if key == .mute {
            DispatchQueue.main.async { [weak self] in self?.onHardwareMute?() }
        }
        guard nativeHUDPresentationAvailable?() == true else { return false }

        if key.isBrightness {
            guard let brightness = brightnessMonitor.adjust(increasing: key == .brightnessUp, fineStep: fineStep) else {
                return false
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, running, nativeHUDKeysEnabled, userSessionActive else { return }
                showHUD(.brightness, title: "Brightness",
                        detail: brightness.formatted(.percent.precision(.fractionLength(0))), fraction: brightness)
            }
            return true
        }

        guard audioEnabled else { return false }
        let current: SystemAudioState?
        if key == .mute {
            current = audioMonitor.toggleVerifiedMute()
        } else {
            guard let before = audioMonitor.read(), let existing = before.volume else { return false }
            let target = SystemHUDKeys.steppedLevel(existing, increasing: key == .volumeUp, fineStep: fineStep)
            current = audioMonitor.setVerifiedVolume(target, from: before)
        }
        guard let current else { return false }
        DispatchQueue.main.async { [weak self] in
            guard let self, running, nativeHUDKeysEnabled, userSessionActive else { return }
            refreshAudio()
            showVolumeHUD(audio ?? current)
        }
        return true
    }

    func requestMusicAccess() async { await musicMonitor.requestAccess() }
    func openMusic() { musicMonitor.open() }

    func requestCalendarAccess() async { await calendarMonitor.requestAccess() }
    func selectCalendarDay(_ date: Date) { calendarMonitor.selectDay(date) }
    func selectCalendars(_ ids: Set<String>?) { calendarMonitor.selectCalendars(ids) }
    func setCalendarRemindersEnabled(_ enabled: Bool) { calendarMonitor.setRemindersEnabled(enabled) }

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
        case "play", "pause", "next", "previous":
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
            if let audio { showVolumeHUD(audio) }
        }
        return updated
    }

    private func updateSleep(_ sleeping: Bool) {
        guard running, systemSleeping != sleeping else { return }
        systemSleeping = sleeping
        refreshHUDKeyRouting()
        onSleepChange?(sleeping)
        musicMonitor.setSleeping(sleeping)
        if sleeping {
            dismissHUD()
        } else {
            refreshPower()
            refreshAudio()
            calendarMonitor.refresh()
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

        if let previous, let current,
           previous.onACPower != current.onACPower || previous.charging != current.charging {
            let title = current.charging ? "Charging" : current.onACPower ? "Power connected" : "On battery"
            showHUD(.charging, title: title, detail: "\(current.level)%", fraction: Double(current.level) / 100)
        } else if lowPowerModeChanged {
            showHUD(.lowPowerMode, title: lowPowerMode ? "Low Power Mode on" : "Low Power Mode off")
        } else if let previous, let current, previous.level > 20, current.level <= 20, !current.onACPower {
            showHUD(.battery, title: "Low battery", detail: "\(current.level)%", fraction: Double(current.level) / 100)
        }
    }

    private func updatePower(_ value: SystemPowerState?) {
        guard value != power else { return }
        power = value
        onPowerChange?(value)
    }

    private func refreshAudio() {
        guard running, audioEnabled, !systemSleeping else { return }
        let previous = audio
        let current = audioMonitor.read()
        updateAudio(current)

        guard let previous, let current, previous != current else { return }
        if previous.outputName != current.outputName {
            showHUD(.audioOutput, title: current.outputName)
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

    private func showHUD(_ kind: SystemHUD.Kind, title: String, detail: String? = nil, fraction: Double? = nil) {
        guard hudEnabled, !systemSleeping else { return }
        hudTimer?.invalidate()
        let value = SystemHUD(kind: kind, title: title, detail: detail, fraction: fraction)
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
