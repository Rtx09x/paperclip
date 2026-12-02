import Foundation

struct NotchActions {
    var startWelcome: () -> Void = {}
    var settings: () -> Void = {}
    var devices: () -> Void = {}
    var history: () -> Void = {}
    var quit: () -> Void = {}
    var ring: () -> Void = {}
    var link: () -> Void = {}
    var photo: () -> Void = {}
    var toggleKeepAwake: () -> Void = {}
    var openDownloads: () -> Void = {}
    var openMedia: () -> Void = {}
    var requestCalendarAccess: () -> Void = {}
    var chooseFiles: () -> Void = {}
    var openLink: (URL) -> Bool = { _ in false }
    var files: ([URL]) -> Void = { _ in }
    var transfer: (String, NotchTransferAction) -> Void = { _, _ in }
    var call: (String, String) -> Void = { _, _ in }
    var media: (Bool, String, Int64?, Int?) -> Void = { _, _, _, _ in }
    var calendarVisibility: (Bool) -> Void = { _ in }
    var calendarDay: (Date) -> Void = { _ in }
}

enum NotchTransferAction: String {
    case accept, reject, pause, resume, cancel
}

struct NotchTransfer: Equatable, Identifiable {
    enum State: Equatable {
        case running, paused, awaitingAcceptance, waiting, completed
    }

    var id: String
    var name: String
    var fraction: Double
    var state: State = .running
    var incoming = false
    var detail: String? = nil
    var transferredBytes: Int64 = 0
    var totalBytes: Int64 = 0

    var directionTitle: String { incoming ? "Receiving" : "Sending" }

    var showsProgress: Bool { state == .running || state == .paused || state == .waiting && fraction > 0 }

    var statusTitle: String {
        switch state {
        case .running: return directionTitle
        case .paused: return "Paused"
        case .awaitingAcceptance: return "Incoming file"
        case .waiting: return "Waiting"
        case .completed: return incoming ? "Received" : "Sent"
        }
    }
}

struct NotchCall: Equatable, Identifiable {
    enum State: Equatable {
        case ringing, active
    }

    var id: String
    var name: String? = nil
    var photo: Data? = nil
    var sourceApp: String? = nil
    var number: String? = nil
    var state: State
    var startedAt: Date? = nil
    var actions: [String] = []

    var title: String {
        if let name, !name.isEmpty { return name }
        if let number, !number.isEmpty { return number }
        return "Unknown caller"
    }
}

struct NotchMedia: Equatable {
    var title: String
    var artist: String = ""
    var album = ""
    var source: String
    var playing: Bool
    var playbackStateKnown = true
    var position: Int64? = nil
    var duration: Int64? = nil
    var actions: [String] = []
    var output: String? = nil
    var outputSymbol = "speaker.wave.2"
    var volume: Double? = nil
    var artwork: Data? = nil
    var shuffle: Bool? = nil
    var repeatMode: String? = nil
    var favorite: Bool? = nil
    var sampledAt: Date? = nil
    var canOpenPlayer = false
    var isPhone = false
    var sourceBundleIdentifier: String? = nil
}

struct NotchHUD: Equatable, Identifiable {
    var id = UUID().uuidString
    var issuedAt = Date()
    var symbol: String
    var title: String
    var detail: String? = nil
    var fraction: Double? = nil
    var isCapsLock: Bool { id == "capsLockOn" || id == "capsLockOff" }
    var usesCompactToggle: Bool { isCapsLock || id == "focus" }
    var isPowerFeedback = false
}

struct NotchCalendar: Equatable {
    struct Event: Equatable, Identifiable {
        var id: String
        var title: String
        var time: String
        var colorHex: UInt32? = nil
        var location: String? = nil
        var isAllDay = false
        var isBirthday = false
    }

    var selectedDay = Date()
    var events: [Event] = []
    var daysWithEvents: Set<Date> = []
    var eventColorsByDay: [Date: [UInt32]] = [:]
    var needsAccess = false
    var accessDenied = false
    var weather: WeatherDisplay? = nil
}

struct NotchSnapshot: Equatable {
    var deviceName: String? = nil
    var connected = false
    var phoneUsesBluetooth = false
    var connectionStatus: String? = nil
    var canPairPhone = false
    var battery: Int? = nil
    var charging = false
    var macBattery: Int? = nil
    var macCharging = false
    var macOnACPower = false
    var keepAwakeRequested = false
    var keepAwakeActive = false
    var canTakePhoto = false
    var ringing = false
    var transfers: [NotchTransfer] = []
    var call: NotchCall? = nil
    var media: NotchMedia? = nil
    var secondaryMedia: NotchMedia? = nil
    var hud: NotchHUD? = nil
    var focusSymbol: String? = nil
    var systemFeedbackEnabled = true
    var calendar: NotchCalendar? = nil

    var hasPhone: Bool { deviceName != nil || connected }
}

enum NotchMainTile: String, CaseIterable, Identifiable, Codable {
    case timer = "Timer"
    case keepAwake = "Keep Awake"
    case downloads = "Downloads"
    case pairPhone = "Pair phone"
    case sendFile = "Send file"
    case ringPhone = "Ring phone"
    case openLink = "Open link"
    case takePhoto = "Take photo"
    // Keep reading selections saved before the live camera tile was removed.
    case legacyCamera = "Camera"

    var id: Self { self }

    static let allCases: [Self] = [.timer, .keepAwake, .pairPhone, .ringPhone, .takePhoto, .downloads]
    static let defaults: [Self] = [.timer, .keepAwake, .pairPhone, .ringPhone, .takePhoto]

    func appears(for snapshot: NotchSnapshot) -> Bool {
        switch self {
        case .pairPhone: return snapshot.canPairPhone && !snapshot.hasPhone
        case .sendFile, .openLink, .legacyCamera: return false
        case .ringPhone, .takePhoto: return snapshot.hasPhone
        case .timer, .keepAwake, .downloads: return true
        }
    }
}

struct NotchPreferences: Equatable, Codable {
    enum MainTileTint: String, CaseIterable, Identifiable, Codable {
        case neutral = "Neutral"
        case mint = "Mint"
        case blue = "Blue"
        case lavender = "Lavender"
        case rose = "Rose"

        var id: Self { self }
    }

    enum ActiveActivity: String, CaseIterable, Identifiable, Codable {
        case call = "Active calls"
        case transfer = "File transfers"
        case media = "Now Playing"
        var id: Self { self }
    }

    enum HUDColorStyle: String, CaseIterable, Identifiable, Codable {
        case color = "Color"
        case monochrome = "Monochrome"
        var id: Self { self }
    }

    enum IdleActivity: String, CaseIterable, Identifiable, Codable {
        case quiet = "Quiet"
        case media = "Now Playing"
        case calendar = "Calendar"
        case combined = "Media and Calendar"
        case mostRecent = "Most Recent"
        var id: Self { self }
    }

    enum Display: String, CaseIterable, Identifiable, Codable {
        case automatic = "Automatic"
        case builtIn = "Built-In"
        case main = "Main"
        case selected = "Selected"
        case all = "All Displays"
        var id: Self { self }
    }

    var enabled = true
    var hoverToExpand = true
    var hoverDelay: Double = 0.12
    var reverseHorizontalSwipe = false
    var idleActivity: IdleActivity = .media
    var display: Display = .automatic
    var displayID: UInt32? = nil
    var simulatedNotch = true
    var scale: Double = 1
    var showInFullscreen = true
    var outline = false
    var reduceMotion = false
    var hideFromCapture = false
    var hudDuration: Double = 1.65
    var haptics = true
    var liveVisualizer: Bool? = nil
    var reduceTransparency: Bool? = nil
    var hudColorStyle: HUDColorStyle? = nil
    var showHUDNumbers: Bool? = nil
    var activityPriority: [ActiveActivity]? = nil
    var mainTiles: [NotchMainTile]? = nil
    var mainTileTint: MainTileTint? = nil

    var orderedActivities: [ActiveActivity] {
        var order = [ActiveActivity]()
        for activity in (activityPriority ?? []) + ActiveActivity.allCases where !order.contains(activity) {
            order.append(activity)
        }
        return order
    }
}

enum NotchActivity: Equatable {
    var isLevelHUD: Bool {
        guard case .hud(let hud) = self else { return false }
        return hud.id == "volume" || hud.id == "brightness"
    }

    var usesLevelStrip: Bool {
        switch self {
        case .transfer, .drop: return true
        default: return isLevelHUD
        }
    }

    case quiet
    case main
    case timer
    case call(NotchCall)
    case transfer(NotchTransfer)
    case media(NotchMedia)
    case calendar(NotchCalendar)
    case hud(NotchHUD)
    case drop
}
