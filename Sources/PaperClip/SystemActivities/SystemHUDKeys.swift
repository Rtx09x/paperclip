import AppKit
import ApplicationServices
import IOKit.hidsystem

enum SystemHUDKeyAccess: Equatable {
    case disabled
    case permissionRequired
    case active
    case unavailable
}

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

    var onAccessChange: ((SystemHUDKeyAccess) -> Void)?
    var onPress: ((Key, Bool) -> Bool)?

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var enabled = false
    private var stoppedBySystem = false
    private var handledDowns = Set<Key>()
    private var access: SystemHUDKeyAccess = .disabled {
        didSet { if oldValue != access { onAccessChange?(access) } }
    }

    func setEnabled(_ value: Bool) {
        guard enabled != value else { return }
        enabled = value
        stoppedBySystem = false
        refreshAccess()
    }

    func requestAccess() {
        guard enabled else { return }
        stoppedBySystem = false
        if !AXIsProcessTrusted() {
            let option = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            _ = AXIsProcessTrustedWithOptions([option: true] as CFDictionary)
        } else if tap == nil, !CGPreflightListenEventAccess() {
            _ = CGRequestListenEventAccess()
        }
        refreshAccess()
    }

    func refreshAccess() {
        guard enabled else {
            removeTap()
            access = .disabled
            return
        }
        guard AXIsProcessTrusted() else {
            removeTap()
            access = .permissionRequired
            return
        }
        guard !stoppedBySystem else { return }
        if let tap, CGEvent.tapIsEnabled(tap: tap) {
            access = .active
            return
        }
        removeTap()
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
        ), let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            access = CGPreflightListenEventAccess() ? .unavailable : .permissionRequired
            return
        }
        self.tap = tap
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        access = .active
    }

    private func handle(_ type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout {
            handledDowns.removeAll()
            if let tap, AXIsProcessTrusted() { CGEvent.tapEnable(tap: tap, enable: true) }
            else { refreshAccess() }
            return Unmanaged.passUnretained(event)
        }
        if type == .tapDisabledByUserInput {
            stoppedBySystem = true
            removeTap()
            access = .unavailable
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
        if let source { CFRunLoopSourceInvalidate(source) }
        self.source = nil
        if let tap { CFMachPortInvalidate(tap) }
        self.tap = nil
        handledDowns.removeAll()
    }

    deinit {
        if let source { CFRunLoopSourceInvalidate(source) }
        if let tap { CFMachPortInvalidate(tap) }
    }
}
