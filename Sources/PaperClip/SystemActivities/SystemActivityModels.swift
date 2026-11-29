import Foundation

struct SystemPowerState: Equatable, Sendable {
    let level: Int
    let charging: Bool
    let onACPower: Bool
    let lowPowerMode: Bool
}

struct SystemAudioState: Equatable, Sendable {
    let outputName: String
    let volume: Double?
    let muted: Bool?
    let canSetVolume: Bool
}

struct SystemMediaState: Equatable, Sendable {
    let title: String
    let artist: String
    let source: String
    let playing: Bool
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
}

struct SystemCalendarState: Equatable, Sendable {
    var selectedDay: Date
    var events: [SystemCalendarEvent] = []
    var access: SystemCalendarAccess = .disabled
    var daysWithEvents: Set<Date> = []
    var calendars: [SystemCalendarInfo] = []
    var selectedCalendarIDs: Set<String>?
}

struct SystemCalendarReminder: Equatable, Sendable {
    enum Kind: String, Sendable {
        case calendarAlarm, eventStart
    }

    let event: SystemCalendarEvent
    let scheduledAt: Date
    let kind: Kind
}

struct SystemHUD: Identifiable, Equatable, Sendable {
    enum Kind: String, Sendable {
        case charging, battery, lowPowerMode, volume, audioOutput, brightness
    }

    var id: Kind { kind }
    var issuedAt: Date = .now
    let kind: Kind
    let title: String
    let detail: String?
    let fraction: Double?
}
