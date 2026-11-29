import Combine
import Foundation

@MainActor
final class Preferences: ObservableObject {
    private let defaults = UserDefaults.standard

    @Published var phoneName: String { didSet { update("phoneName", phoneName) } }
    @Published var handsFreeAudio: Bool { didSet { update("handsFreeAudio", handsFreeAudio) } }
    @Published var bluetooth: Bool { didSet { update("bluetooth", bluetooth) } }
    @Published var lowBatteryAlert: Bool { didSet { update("lowBatteryAlert", lowBatteryAlert) } }
    @Published var lowBatteryThreshold: Int { didSet { update("lowBatteryThreshold", lowBatteryThreshold) } }
    @Published var clipboard: Bool { didSet { update("clipboard", clipboard) } }
    @Published var protectClipboard: Bool { didSet { update("protectClipboard", protectClipboard) } }
    @Published var notifications: Bool { didSet { update("notifications", notifications) } }
    @Published var localMusic: Bool { didSet { update("localMusic", localMusic) } }
    @Published var media: Bool { didSet { update("media", media) } }
    @Published var calendar: Bool { didSet { update("calendar", calendar) } }
    @Published var replaceSystemHUDs: Bool { didSet { update("replaceSystemHUDs", replaceSystemHUDs) } }
    @Published var systemFeedback: Bool { didSet { update("systemFeedback", systemFeedback) } }
    @Published var statusItem: Bool { didSet { update("statusItem", statusItem) } }
    @Published var findSoundPath: String? { didSet { update("findSoundPath", findSoundPath) } }
    @Published var ringtonePath: String? { didSet { update("ringtonePath", ringtonePath) } }
    @Published var mutedApps: [String] { didSet { update("mutedApps", mutedApps) } }

    init() {
        defaults.register(defaults: [
            "protectClipboard": true,
            "systemFeedback": true,
            "localMusic": true,
            "lowBatteryThreshold": 20
        ])
        phoneName = defaults.string(forKey: "phoneName") ?? ""
        handsFreeAudio = defaults.bool(forKey: "handsFreeAudio")
        bluetooth = defaults.bool(forKey: "bluetooth")
        lowBatteryAlert = defaults.bool(forKey: "lowBatteryAlert")
        lowBatteryThreshold = defaults.integer(forKey: "lowBatteryThreshold")
        clipboard = defaults.bool(forKey: "clipboard")
        protectClipboard = defaults.bool(forKey: "protectClipboard")
        notifications = defaults.bool(forKey: "notifications")
        localMusic = defaults.bool(forKey: "localMusic")
        media = defaults.bool(forKey: "media")
        calendar = defaults.bool(forKey: "calendar")
        replaceSystemHUDs = defaults.bool(forKey: "replaceSystemHUDs")
        systemFeedback = defaults.bool(forKey: "systemFeedback")
        statusItem = defaults.bool(forKey: "statusItem")
        findSoundPath = defaults.string(forKey: "findSoundPath")
        ringtonePath = defaults.string(forKey: "ringtonePath")
        mutedApps = defaults.stringArray(forKey: "mutedApps") ?? []
    }

    func setMuted(_ muted: Bool, app: String) {
        let others = mutedApps.filter { $0 != app }
        mutedApps = muted ? others + [app] : others
    }

    private func update(_ key: String, _ value: Any?) {
        defaults.set(value, forKey: key)
    }
}
