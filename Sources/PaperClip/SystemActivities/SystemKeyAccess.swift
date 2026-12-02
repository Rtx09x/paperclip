import AppKit
@preconcurrency import ApplicationServices

enum SystemKeyAccess: Equatable {
    case disabled
    case permissionRequired
    case active
    case unavailable
}

@MainActor
enum SystemKeyPermissions {
    static var accessibilityGranted: Bool { AXIsProcessTrusted() }

    static func requestAccessibility() {
        let option = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([option: true] as CFDictionary)
        openAccessibilitySettings()
    }

    static func openAccessibilitySettings() {
        if let settings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(settings)
        }
    }
}
