import Combine
import Foundation

@MainActor
final class Preferences: ObservableObject {
    private let defaults = UserDefaults.standard

    @Published var phoneName: String { didSet { update("phoneName", phoneName) } }
    @Published var bluetooth: Bool { didSet { update("bluetooth", bluetooth) } }
    @Published var lowBatteryAlert: Bool { didSet { update("lowBatteryAlert", lowBatteryAlert) } }
    @Published var lowBatteryThreshold: Int { didSet { update("lowBatteryThreshold", lowBatteryThreshold) } }
    @Published var clipboard: Bool { didSet { update("clipboard", clipboard) } }
    @Published var protectClipboard: Bool { didSet { update("protectClipboard", protectClipboard) } }
    @Published var notifications: Bool { didSet { update("notifications", notifications) } }
    @Published var localMusic: Bool { didSet { update("localMusic", localMusic) } }
    @Published var media: Bool { didSet { update("media", media) } }
    @Published var calendar: Bool { didSet { update("calendar", calendar) } }
    @Published var calendarWeather: Bool { didSet { update("notch.weather.enabled", calendarWeather) } }
    @Published var calendarAlerts: Bool { didSet { update("calendarAlerts", calendarAlerts) } }
    @Published var calendarLeadMinutes: Int { didSet { update("calendarLeadMinutes", calendarLeadMinutes) } }
    @Published var calendarAlertSound: Bool { didSet { update("calendarAlertSound", calendarAlertSound) } }
    @Published var calendarTravelMode: SystemCalendarTravelMode { didSet { update("calendarTravelMode", calendarTravelMode.rawValue) } }
    @Published var calendarTravelBuffer: Int { didSet { update("calendarTravelBuffer", calendarTravelBuffer) } }
    @Published var hourlyChime: Bool { didSet { update("hourlyChime", hourlyChime) } }
    @Published var replaceSystemHUDs: Bool { didSet { update("replaceSystemHUDs", replaceSystemHUDs) } }
    @Published var systemFeedback: Bool { didSet { update("systemFeedback", systemFeedback) } }
    @Published var volumeFeedback: Bool { didSet { update("volumeFeedback", volumeFeedback) } }
    @Published var brightnessFeedback: Bool { didSet { update("brightnessFeedback", brightnessFeedback) } }
    @Published var powerFeedback: Bool { didSet { update("powerFeedback", powerFeedback) } }
    @Published var macLowBatteryThreshold: Int { didSet { update("macLowBatteryThreshold", macLowBatteryThreshold) } }
    @Published var capsLockIndicator: Bool { didSet { update("capsLockIndicator", capsLockIndicator) } }
    @Published var focusFeedback: Bool { didSet { update("focusFeedback", focusFeedback) } }
    @Published var screenLockFeedback: Bool { didSet { update("screenLockFeedback", screenLockFeedback) } }
    @Published var screenLockSounds: Bool { didSet { update("screenLockSounds", screenLockSounds) } }
    @Published var lockScreenMedia: Bool { didSet { update("lockScreenMedia", lockScreenMedia) } }
    @Published var lockScreenWeather: Bool { didSet { update("lockScreenWeather", lockScreenWeather) } }
    @Published var lockScreenStyle: LockScreenCardStyle { didSet { update("lockScreenStyle", lockScreenStyle.rawValue) } }
    @Published var keepAwake: Bool { didSet { update("keepAwake", keepAwake) } }
    @Published var statusItem: Bool { didSet { update("statusItem", statusItem) } }
    @Published var findVolume: Double { didSet { update("findVolume", findVolume) } }
    @Published var callVolume: Double { didSet { update("callVolume", callVolume) } }
    @Published var findSoundPath: String? { didSet { update("findSoundPath", findSoundPath) } }
    @Published var ringtonePath: String? { didSet { update("ringtonePath", ringtonePath) } }
    @Published var shortcutsEnabled: Bool { didSet { update(CompanionShortcutAction.enabledKey, shortcutsEnabled) } }
    @Published var disabledShortcutActions: [String] { didSet { update(CompanionShortcutAction.disabledActionsKey, disabledShortcutActions) } }
    @Published var mutedApps: [String] { didSet { update("mutedApps", mutedApps) } }

    init() {
        defaults.register(defaults: [
            "protectClipboard": true,
            "systemFeedback": true,
            "localMusic": true,
            "media": true,
            "lowBatteryThreshold": 20
        ])
        phoneName = defaults.string(forKey: "phoneName") ?? ""
        bluetooth = defaults.bool(forKey: "bluetooth")
        lowBatteryAlert = defaults.bool(forKey: "lowBatteryAlert")
        lowBatteryThreshold = defaults.integer(forKey: "lowBatteryThreshold")
        clipboard = defaults.bool(forKey: "clipboard")
        protectClipboard = defaults.bool(forKey: "protectClipboard")
        notifications = defaults.bool(forKey: "notifications")
        localMusic = defaults.object(forKey: "localMusic") as? Bool ?? true
        media = defaults.bool(forKey: "media")
        calendar = defaults.object(forKey: "calendar") as? Bool ?? true
        calendarWeather = defaults.bool(forKey: "notch.weather.enabled")
        calendarAlerts = defaults.bool(forKey: "calendarAlerts")
        calendarLeadMinutes = defaults.integer(forKey: "calendarLeadMinutes")
        let calendarSound = defaults.object(forKey: "calendarAlertSound") as? Bool ?? defaults.bool(forKey: "calendarAlerts")
        calendarAlertSound = calendarSound
        defaults.set(calendarSound, forKey: "calendarAlertSound")
        calendarTravelMode = SystemCalendarTravelMode(rawValue: defaults.string(forKey: "calendarTravelMode") ?? "") ?? .off
        calendarTravelBuffer = defaults.integer(forKey: "calendarTravelBuffer")
        hourlyChime = defaults.bool(forKey: "hourlyChime")
        replaceSystemHUDs = defaults.bool(forKey: "replaceSystemHUDs")
        systemFeedback = defaults.object(forKey: "systemFeedback") as? Bool ?? true
        volumeFeedback = defaults.object(forKey: "volumeFeedback") as? Bool ?? true
        brightnessFeedback = defaults.object(forKey: "brightnessFeedback") as? Bool ?? true
        powerFeedback = defaults.object(forKey: "powerFeedback") as? Bool ?? true
        macLowBatteryThreshold = defaults.object(forKey: "macLowBatteryThreshold") as? Int ?? 20
        capsLockIndicator = defaults.bool(forKey: "capsLockIndicator")
        focusFeedback = defaults.bool(forKey: "focusFeedback")
        screenLockFeedback = defaults.bool(forKey: "screenLockFeedback")
        screenLockSounds = defaults.bool(forKey: "screenLockSounds")
        lockScreenMedia = defaults.bool(forKey: "lockScreenMedia")
        lockScreenWeather = defaults.bool(forKey: "lockScreenWeather")
        lockScreenStyle = LockScreenCardStyle(rawValue: defaults.string(forKey: "lockScreenStyle") ?? "") ?? .glass
        keepAwake = defaults.bool(forKey: "keepAwake")
        statusItem = defaults.bool(forKey: "statusItem")
        findVolume = defaults.object(forKey: "findVolume") as? Double ?? 0.8
        callVolume = defaults.object(forKey: "callVolume") as? Double ?? 0.7
        findSoundPath = defaults.string(forKey: "findSoundPath")
        ringtonePath = defaults.string(forKey: "ringtonePath")
        shortcutsEnabled = CompanionShortcutAction.isEnabled(in: defaults)
        disabledShortcutActions = CompanionShortcutAction.disabledActions(in: defaults)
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
