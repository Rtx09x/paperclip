import Foundation

struct SystemPowerState: Equatable, Sendable {
    let level: Int
    let charging: Bool
    let onACPower: Bool
    let lowPowerMode: Bool
}

struct SystemAudioState: Equatable, Sendable {
    let output: SystemAudioOutput
    let volume: Double?
    let muted: Bool?
    let canSetVolume: Bool

    var outputName: String { output.name }
}

struct SystemAudioOutput: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case builtIn, headphoneJack, bluetooth, airPlay, display, usb, other

        var detail: String? {
            switch self {
            case .builtIn, .other: return nil
            case .headphoneJack: return "Headphone jack"
            case .bluetooth: return "Bluetooth"
            case .airPlay: return "AirPlay"
            case .display: return "Display audio"
            case .usb: return "USB"
            }
        }
    }

    let deviceUID: String
    let dataSource: UInt32?
    let name: String
    let kind: Kind
    var isHeadphones = false

    var symbol: String {
        if kind == .bluetooth {
            let modelName = name.lowercased().replacingOccurrences(of: " ", with: "")
            if modelName.contains("airpodsmax") { return "airpodsmax" }
            if modelName.contains("airpodspro") { return "airpodspro" }
            if modelName.contains("airpods") { return "airpods" }
        }
        if isHeadphones || kind == .headphoneJack { return "headphones" }
        switch kind {
        case .airPlay: return "airplay.audio"
        case .display: return "display"
        case .usb: return "cable.connector"
        default: return "speaker.wave.2"
        }
    }
}

struct SystemMediaState: Equatable, Sendable {
    let title: String
    let artist: String
    var album = ""
    let source: String
    var sourceBundleIdentifier: String? = nil
    let playing: Bool
    var playbackStateKnown = true
    var position: Int64?
    let duration: Int64?
    var actions: [String]
    var artwork: Data? = nil
    var sampledAt: Date = Date()
    var shuffle: Bool? = nil
    var repeatMode: String? = nil
    var favorite: Bool? = nil

    func matchesPresentation(of prior: Self) -> Bool {
        var comparable = self
        comparable.sampledAt = prior.sampledAt
        comparable.position = prior.position
        guard comparable == prior else { return false }
        switch (position, prior.position(at: sampledAt)) {
        case (nil, nil): return true
        case (let actual?, let estimated?):
            return abs(Double(actual) - Double(estimated)) <= 850
        default: return false
        }
    }

    func position(at date: Date) -> Int64? {
        guard let position else { return nil }
        let elapsed = playing ? Int64(max(0, date.timeIntervalSince(sampledAt) * 1000)) : 0
        return min(position + elapsed, duration ?? .max)
    }
}

enum SystemMusicAccess: Equatable, Sendable {
    case disabled, appNotRunning, permissionRequired, denied, available, unavailable
}

enum SystemCalendarAccess: Equatable, Sendable {
    case disabled, notDetermined, denied, authorized
}

struct SystemCalendarInfo: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let color: UInt32?
}

struct SystemCalendarEvent: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let startDate: Date
    let endDate: Date
    let isAllDay: Bool
    let location: String?
    let calendarTitle: String
    let color: UInt32?
    var isBirthday = false
}

struct SystemCalendarState: Equatable, Sendable {
    var selectedDay: Date
    var events: [SystemCalendarEvent] = []
    var access: SystemCalendarAccess = .disabled
    var daysWithEvents: Set<Date> = []
    var eventColorsByDay: [Date: [UInt32]] = [:]
    var calendars: [SystemCalendarInfo] = []
    var selectedCalendarIDs: Set<String>?
}

struct SystemCalendarReminder: Equatable, Sendable {
    enum Kind: String, Sendable {
        case calendarAlarm, eventStart, upcoming, timeToLeave
    }

    let event: SystemCalendarEvent
    let scheduledAt: Date
    let kind: Kind
    var travelMinutes: Int? = nil
}

struct SystemHUD: Identifiable, Equatable, Sendable {
    enum Kind: String, Sendable {
        case powerConnected, powerDisconnected, charging, battery, lowPowerMode
        case volume, audioOutput, brightness, capsLockOn, capsLockOff
        case screenLocked, screenUnlocked
        case focus

        var isPowerFeedback: Bool {
            switch self {
            case .powerConnected, .powerDisconnected, .charging, .battery, .lowPowerMode: return true
            default: return false
            }
        }
    }

    var id: Kind { kind }
    var issuedAt: Date = .now
    let kind: Kind
    let title: String
    let detail: String?
    let fraction: Double?
    var symbol: String? = nil
}
