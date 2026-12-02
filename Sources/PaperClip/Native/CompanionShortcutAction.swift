import Foundation

enum CompanionShortcutAction: String, CaseIterable {
    case ring, battery, connection, link, file, dial

    static let enabledKey = "shortcutsEnabled"
    static let disabledActionsKey = "disabledShortcutActions"

    static func isEnabled(in defaults: UserDefaults) -> Bool {
        defaults.object(forKey: enabledKey) as? Bool ?? true
    }

    static func disabledActions(in defaults: UserDefaults) -> [String] {
        defaults.stringArray(forKey: disabledActionsKey) ?? []
    }

    func isAllowed(in defaults: UserDefaults) -> Bool {
        Self.isEnabled(in: defaults) && !Self.disabledActions(in: defaults).contains(rawValue)
    }

    var title: String {
        switch self {
        case .ring: "Ring and stop ringing"
        case .battery: "Read phone battery"
        case .connection: "Check phone connection"
        case .link: "Open links on phone"
        case .file: "Send files to phone"
        case .dial: "Send numbers to the phone dialer"
        }
    }

    var symbol: String {
        switch self {
        case .ring: "bell"
        case .battery: "battery.75percent"
        case .connection: "wifi"
        case .link: "link"
        case .file: "arrow.up.document"
        case .dial: "phone"
        }
    }
}
