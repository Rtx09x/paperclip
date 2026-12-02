import EventKit
import Foundation

@MainActor
final class SystemCalendarAlerts {
    var onReminder: ((SystemCalendarReminder) -> Void)?
    var onLocationAccessChanged: ((SystemCalendarLocationAccess) -> Void)?
    var onRefreshNeeded: (() -> Void)?

    private struct ReminderKey: Hashable {
        let eventID: String
        let date: Date
        let timeToLeave: Bool

        init(_ reminder: SystemCalendarReminder) {
            eventID = reminder.event.id
            timeToLeave = reminder.kind == .timeToLeave
            date = timeToLeave ? reminder.event.startDate : reminder.scheduledAt
        }

        init(_ destination: SystemCalendarTravel.Destination) {
            eventID = destination.eventID
            date = destination.arrival
            timeToLeave = true
        }
    }

    private let travel = SystemCalendarTravel()
    private var timer: Timer?
    private var lastCheck: Date
    private var delivered = Set<ReminderKey>()

    init(now: Date = .now) {
        lastCheck = now
        travel.onEstimatesChanged = { [weak self] in self?.onRefreshNeeded?() }
        travel.onAccessChanged = { [weak self] in self?.onLocationAccessChanged?($0) }
    }

    func stop() {
        suspend()
        resetCheckTime()
    }

    func suspend() {
        timer?.invalidate()
        timer = nil
        travel.setMode(.off)
    }

    func resetCheckTime() { lastCheck = .now }
    func requestLocationAccess() { travel.requestAccess() }

    func refresh(
        events: [EKEvent], options: SystemCalendarAlertOptions, now: Date,
        snapshot: (EKEvent) -> SystemCalendarEvent
    ) {
        timer?.invalidate()
        timer = nil
        travel.setMode(options.travelMode)
        let recent = now.addingTimeInterval(-15 * 60)
        let start = max(lastCheck, recent)
        lastCheck = now
        delivered = delivered.filter { $0.date >= recent }

        // Refill the EventKit search window even if there are no known alerts.
        var next: Date? = options.baseReminders || options.leadMinutes > 0 ? now.addingTimeInterval(24 * 3600) : nil
        var reminders: [SystemCalendarReminder] = []
        var destinations: [SystemCalendarTravel.Destination] = []
        for event in events where event.status != .canceled {
            let eventSnapshot = snapshot(event)
            if options.baseReminders {
                if !event.isAllDay {
                    reminders.append(SystemCalendarReminder(event: eventSnapshot, scheduledAt: event.startDate, kind: .eventStart))
                }
                for alarm in event.alarms ?? [] where alarm.structuredLocation == nil {
                    let date = alarm.absoluteDate ?? event.startDate.addingTimeInterval(alarm.relativeOffset)
                    reminders.append(SystemCalendarReminder(event: eventSnapshot, scheduledAt: date, kind: .calendarAlarm))
                }
            }
            guard !event.isAllDay else { continue }
            if let date = options.upcomingDate(for: event.startDate) {
                reminders.append(SystemCalendarReminder(event: eventSnapshot, scheduledAt: date, kind: .upcoming))
            }
            guard options.travelMode != .off, event.startDate > now,
                  let coordinate = event.structuredLocation?.geoLocation?.coordinate,
                  let destination = SystemCalendarTravel.Destination(eventID: eventSnapshot.id, arrival: event.startDate, coordinate: coordinate),
                  !delivered.contains(ReminderKey(destination)) else { continue }
            let estimateWindow = event.startDate.addingTimeInterval(-SystemCalendarTravel.lookAhead)
            if estimateWindow > now {
                next = min(next ?? estimateWindow, estimateWindow)
            } else {
                destinations.append(destination)
                if let travelTime = travel.estimate(for: destination),
                   let depart = options.departureDate(for: event.startDate, travelTime: travelTime) {
                    reminders.append(SystemCalendarReminder(
                        event: eventSnapshot, scheduledAt: depart, kind: .timeToLeave,
                        travelMinutes: Int(min(1440, ceil(travelTime / 60)))
                    ))
                }
            }
        }

        for reminder in reminders.sorted(by: { $0.scheduledAt < $1.scheduledAt }) {
            // A newly calculated departure can already be due for a future event.
            guard reminder.scheduledAt >= start || reminder.kind == .timeToLeave else { continue }
            if reminder.scheduledAt > now {
                next = min(next ?? reminder.scheduledAt, reminder.scheduledAt)
            } else if delivered.insert(ReminderKey(reminder)).inserted {
                onReminder?(reminder)
            }
        }

        let active = Array(destinations.filter { !delivered.contains(ReminderKey($0)) }
            .sorted { $0.arrival < $1.arrival }.prefix(3))
        if let retry = travel.refresh(candidates: active, now: now) { next = min(next ?? retry, retry) }
        if let expiry = active.first?.arrival { next = min(next ?? expiry, expiry) }
        if options.travelMode != .off, next == nil {
            next = now.addingTimeInterval(24 * 3600)
        }
        guard let next else { return }
        let timer = Timer(fire: next, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.onRefreshNeeded?() }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    deinit { timer?.invalidate() }
}
