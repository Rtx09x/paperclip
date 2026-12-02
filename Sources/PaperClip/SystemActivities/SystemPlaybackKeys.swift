import AppKit
import ApplicationServices
import IOKit.hidsystem

enum SystemPlaybackCommand: CaseIterable {
    case previous, toggle, next

    var title: String {
        switch self {
        case .previous: return "Previous track"
        case .toggle: return "Play or pause"
        case .next: return "Next track"
        }
    }

    var symbol: String {
        switch self {
        case .previous: return "backward.end.fill"
        case .toggle: return "playpause.fill"
        case .next: return "forward.end.fill"
        }
    }

    fileprivate var key: Int32 {
        switch self {
        case .previous: return NX_KEYTYPE_REWIND
        case .toggle: return NX_KEYTYPE_PLAY
        case .next: return NX_KEYTYPE_FAST
        }
    }
}

@MainActor
enum SystemPlaybackKeys {
    static var access: SystemKeyAccess {
        guard SystemKeyPermissions.accessibilityGranted else { return .permissionRequired }
        return CGPreflightPostEventAccess() ? .active : .unavailable
    }

    static func requestAccess() {
        switch access {
        case .permissionRequired:
            SystemKeyPermissions.requestAccessibility()
        case .unavailable:
            if !CGRequestPostEventAccess() { SystemKeyPermissions.openAccessibilitySettings() }
        case .disabled, .active:
            break
        }
    }

    static func post(_ command: SystemPlaybackCommand) {
        guard access == .active, let down = event(for: command, phase: NX_KEYDOWN),
              let up = event(for: command, phase: NX_KEYUP) else { return }
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }

    static func event(for command: SystemPlaybackCommand, phase: Int32) -> CGEvent? {
        let phaseBits = Int(phase) << 8
        return NSEvent.otherEvent(
            with: .systemDefined, location: .zero,
            modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(phaseBits)),
            timestamp: 0, windowNumber: 0, context: nil,
            subtype: Int16(NX_SUBTYPE_AUX_CONTROL_BUTTONS),
            data1: (Int(command.key) << 16) | phaseBits, data2: -1
        )?.cgEvent
    }
}
