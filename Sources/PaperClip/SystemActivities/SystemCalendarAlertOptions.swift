import Foundation

enum SystemCalendarTravelMode: String, CaseIterable {
    case off, driving, walking, transit

    var title: String { rawValue.capitalized }
}

enum SystemCalendarLocationAccess: Equatable {
    case inactive, permissionRequired, denied, available, locationUnavailable, routeUnavailable
}

struct SystemCalendarAlertOptions: Equatable {
    var baseReminders = false
    var leadMinutes = 0
    var travelMode: SystemCalendarTravelMode = .off
    var travelBufferMinutes = 0

    var isEnabled: Bool { baseReminders || leadMinutes > 0 || travelMode != .off }

    func upcomingDate(for start: Date) -> Date? {
        guard leadMinutes > 0 else { return nil }
        return start.addingTimeInterval(-Double(leadMinutes) * 60)
    }

    func departureDate(for start: Date, travelTime: TimeInterval) -> Date? {
        guard travelTime.isFinite, travelTime >= 0 else { return nil }
        return start.addingTimeInterval(-travelTime - Double(travelBufferMinutes) * 60)
    }
}
