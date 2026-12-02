import AppKit
@preconcurrency import CoreGraphics
import IOKit.hidsystem
import OSLog

@MainActor
final class SystemHUDKeys {
    enum Key: Hashable {
        case volumeUp, volumeDown, mute, brightnessUp, brightnessDown

        init?(code: Int32) {
            switch code {
            case NX_KEYTYPE_SOUND_UP: self = .volumeUp
            case NX_KEYTYPE_SOUND_DOWN: self = .volumeDown
            case NX_KEYTYPE_MUTE: self = .mute
            case NX_KEYTYPE_BRIGHTNESS_UP: self = .brightnessUp
            case NX_KEYTYPE_BRIGHTNESS_DOWN: self = .brightnessDown
            default: return nil
            }
        }

        var isBrightness: Bool { self == .brightnessUp || self == .brightnessDown }
    }

    struct Press: Equatable {
        let key: Key
        let isDown: Bool
        let isRepeat: Bool
        let fineStep: Bool

        init?(event: NSEvent) {
            guard event.type == .systemDefined, event.subtype.rawValue == NX_SUBTYPE_AUX_CONTROL_BUTTONS,
                  let key = Key(code: Int32((event.data1 >> 16) & 0xFFFF)) else { return nil }
            let phase = (event.data1 >> 8) & 0xFF
            guard phase == NX_KEYDOWN || phase == NX_KEYUP else { return nil }
            let modifiers = event.modifierFlags.intersection([.shift, .option, .control, .command])
            let fineStep = modifiers == [.shift, .option] && key != .mute
            // Option-only opens settings and Shift-only changes the system's sound feedback behavior.
            if phase == NX_KEYDOWN, !modifiers.isEmpty, !fineStep { return nil }
            self.key = key
            self.isDown = phase == NX_KEYDOWN
            self.isRepeat = event.data1 & 1 != 0
            self.fineStep = fineStep
        }
    }

    static func steppedLevel(_ level: Double, increasing: Bool, fineStep: Bool) -> Double {
        let subdivisions: Double = fineStep ? 64 : 16
        let scaled = level * subdivisions
        let next = increasing ? floor(scaled + 0.001) + 1 : ceil(scaled - 0.001) - 1
        return min(1, max(0, next / subdivisions))
    }

    var onAccessChange: ((SystemKeyAccess) -> Void)?
    var onPress: ((Key, Bool) -> Bool)?

    private final class EventTap {
        let port: CFMachPort
        let source: CFRunLoopSource

        init(port: CFMachPort, source: CFRunLoopSource) {
            self.port = port
            self.source = source
        }

        var isActive: Bool { CFMachPortIsValid(port) && CGEvent.tapIsEnabled(tap: port) }

        deinit {
            CFRunLoopSourceInvalidate(source)
            CFMachPortInvalidate(port)
        }
    }

    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "dev.paperclip.companion", category: "HardwareKeys")
    private var tap: EventTap?
    private var enabled = false
    private var recoveryTimer: Timer?
    private var handledDowns = Set<Key>()
    private var access: SystemKeyAccess = .disabled {
        didSet {
            guard oldValue != access else { return }
            logger.notice("Hardware key access: \(String(describing: self.access), privacy: .public)")
            onAccessChange?(access)
        }
    }

    func setEnabled(_ value: Bool) {
        guard enabled != value else { return }
        enabled = value
        refreshAccess()
    }

    func requestAccess() {
        guard enabled else { return }
        refreshAccess()
        if access == .permissionRequired { SystemKeyPermissions.requestAccessibility() }
    }

    func refreshAccess() {
        recoveryTimer?.invalidate()
        recoveryTimer = nil
        checkAccess(retryOnFailure: true)
    }

    private func checkAccess(retryOnFailure: Bool) {
        guard enabled else {
            removeTap()
            access = .disabled
            return
        }
        guard SystemKeyPermissions.accessibilityGranted else {
            removeTap()
            access = .permissionRequired
            return
        }
        if tap?.isActive == true {
            access = .active
            return
        }
        removeTap()
        if installTap() {
            access = .active
        } else {
            access = .unavailable
            if retryOnFailure { scheduleRecovery() }
        }
    }

    private func installTap() -> Bool {
        let mask = CGEventMask(1) << NSEvent.EventType.systemDefined.rawValue
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, data in
                guard let data else { return Unmanaged.passUnretained(event) }
                let router = Unmanaged<SystemHUDKeys>.fromOpaque(data).takeUnretainedValue()
                return MainActor.assumeIsolated { router.handle(type, event: event) }
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0),
              CGEvent.tapIsEnabled(tap: tap) else {
            CFMachPortInvalidate(tap)
            return false
        }
        self.tap = EventTap(port: tap, source: source)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        return true
    }

    private func scheduleRecovery() {
        guard enabled, recoveryTimer == nil else { return }
        let timer = Timer(timeInterval: 0.5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.recoveryTimer = nil
                self.checkAccess(retryOnFailure: false)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        recoveryTimer = timer
    }

    private func handle(_ type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            handledDowns.removeAll()
            access = .unavailable
            scheduleRecovery()
            return Unmanaged.passUnretained(event)
        }
        guard type.rawValue == NSEvent.EventType.systemDefined.rawValue,
              let event = NSEvent(cgEvent: event), let press = Press(event: event),
              shouldConsume(press) else { return Unmanaged.passUnretained(event) }
        return nil
    }

    func shouldConsume(_ press: Press) -> Bool {
        if !press.isDown { return handledDowns.remove(press.key) != nil }
        if press.isRepeat, !handledDowns.contains(press.key) { return false }
        if press.isRepeat, press.key == .mute { return true }
        guard onPress?(press.key, press.fineStep) == true else {
            handledDowns.remove(press.key)
            return false
        }
        handledDowns.insert(press.key)
        return true
    }

    private func removeTap() {
        tap = nil
        handledDowns.removeAll()
    }
}
