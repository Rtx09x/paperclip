import Foundation

struct NotchActions {
    var settings: () -> Void = {}
    var history: () -> Void = {}
    var quit: () -> Void = {}
    var ring: () -> Void = {}
    var link: () -> Void = {}
    var photo: () -> Void = {}
    var camera: () -> Void = {}
    var openMedia: () -> Void = {}
    var requestCalendarAccess: () -> Void = {}
    var chooseFiles: () -> Void = {}
    var files: ([URL]) -> Void = { _ in }
    var transfer: (String, NotchTransferAction) -> Void = { _, _ in }
    var call: (String, String) -> Void = { _, _ in }
    var media: (String, Int64?, Int?) -> Void = { _, _, _ in }
    var calendarVisibility: (Bool) -> Void = { _ in }
    var calendarDay: (Date) -> Void = { _ in }
}

enum NotchTransferAction: String {
    case accept, reject, pause, resume, cancel
}

struct NotchTransfer: Equatable, Identifiable {
    enum State: Equatable {
        case running, paused, awaitingAcceptance, waiting
    }

    var id: String
    var name: String
    var fraction: Double
    var state: State = .running
    var incoming = false
    var detail: String? = nil
}

struct NotchCall: Equatable, Identifiable {
    enum State: Equatable {
        case ringing, active
    }

    var id: String
    var name: String? = nil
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
    var source: String
    var playing: Bool
    var position: Int64? = nil
    var duration: Int64? = nil
    var actions: [String] = []
    var output: String? = nil
    var volume: Double? = nil
    var artwork: Data? = nil
    var shuffle: Bool? = nil
    var repeatMode: String? = nil
    var favorite: Bool? = nil
    var sampledAt: Date? = nil
    var canOpenPlayer = false
}

struct NotchHUD: Equatable, Identifiable {
    var id = UUID().uuidString
    var issuedAt = Date()
    var symbol: String
    var title: String
    var detail: String? = nil
    var fraction: Double? = nil
}

struct NotchCalendar: Equatable {
    struct Event: Equatable, Identifiable {
        var id: String
        var title: String
        var time: String
        var colorHex: UInt32? = nil
    }

    var selectedDay = Date()
    var events: [Event] = []
    var daysWithEvents: Set<Date> = []
    var needsAccess = false
    var accessDenied = false
    var weather: String? = nil
}

struct NotchSnapshot: Equatable {
    var deviceName: String? = nil
    var connected = false
    var battery: Int? = nil
    var charging = false
    var webcamAvailable = false
    var ringing = false
    var transfers: [NotchTransfer] = []
    var call: NotchCall? = nil
    var media: NotchMedia? = nil
    var hud: NotchHUD? = nil
    var calendar: NotchCalendar? = nil
}

struct NotchPreferences: Equatable, Codable {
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
    var hoverDelay: Double = 0.18
    var reverseHorizontalSwipe = false
    var idleActivity: IdleActivity = .mostRecent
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
}
