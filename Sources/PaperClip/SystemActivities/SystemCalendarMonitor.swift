import AppKit
import EventKit
import Foundation

@MainActor
final class SystemCalendarMonitor {
    var onChange: ((SystemCalendarState) -> Void)?
    var onReminder: ((SystemCalendarReminder) -> Void)?

    private struct ReminderKey: Hashable {
        let id: String
        let date: Date
        let kind: SystemCalendarReminder.Kind
    }

    private var store: EKEventStore?
    private var observers: [NSObjectProtocol] = []
    private var timer: Timer?
    private var remindersEnabled = false
    private var nextReminderCheck = Date()
    private var delivered = Set<ReminderKey>()
    private var selectedCalendarIDs: Set<String>?
    private var selectedDay = Calendar.autoupdatingCurrent.startOfDay(for: Date())

    func start() {
        guard store == nil else { return }

        let store = EKEventStore()
        self.store = store
        nextReminderCheck = Date()
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            },
            center.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            },
            center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        ]
        refresh()
    }

    func stop() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
        timer?.invalidate()
        timer = nil
        store = nil
        refresh()
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        timer?.invalidate()
    }

    func requestAccess() async {
        guard let store, access(for: store) == .notDetermined,
              Bundle.main.object(forInfoDictionaryKey: "NSCalendarsFullAccessUsageDescription") is String else {
            refresh()
            return
        }
        _ = try? await store.requestFullAccessToEvents()
        refresh()
    }

    func selectDay(_ date: Date) {
        let day = Calendar.autoupdatingCurrent.startOfDay(for: date)
        guard day != selectedDay else { return }
        selectedDay = day
        refresh()
    }

    func selectCalendars(_ ids: Set<String>?) {
        guard ids != selectedCalendarIDs else { return }
        selectedCalendarIDs = ids
        refresh()
    }

    func setRemindersEnabled(_ enabled: Bool) {
        guard enabled != remindersEnabled else { return }
        remindersEnabled = enabled
        nextReminderCheck = Date()
        delivered.removeAll()
        refresh()
    }

    func refresh() {
        let access = access(for: store)
        var state = SystemCalendarState(
            selectedDay: selectedDay,
            access: access,
            selectedCalendarIDs: selectedCalendarIDs
        )
        guard let store, access == .authorized else {
            timer?.invalidate()
            timer = nil
            onChange?(state)
            return
        }

        let calendar = Calendar.autoupdatingCurrent
        let allCalendars = store.calendars(for: .event).sorted {
            $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
        let selectedCalendars = allCalendars.filter { selectedCalendarIDs?.contains($0.calendarIdentifier) ?? true }
        state.calendars = allCalendars.map {
            SystemCalendarInfo(id: $0.calendarIdentifier, title: $0.title, color: colorValue($0))
        }
        if let month = calendar.dateInterval(of: .month, for: selectedDay),
           let day = calendar.dateInterval(of: .day, for: selectedDay) {
            let monthEvents = listEvents(store, start: month.start, end: month.end, calendars: selectedCalendars)
            state.events = monthEvents
                .filter { overlaps($0, start: day.start, end: day.end) }
                .sorted { $0.startDate < $1.startDate }
                .map(makeEvent)
            for event in monthEvents {
                var dayStart = max(month.start, calendar.startOfDay(for: event.startDate))
                while dayStart < month.end, let end = calendar.date(byAdding: .day, value: 1, to: dayStart),
                      overlaps(event, start: dayStart, end: end) {
                    state.daysWithEvents.insert(dayStart)
                    dayStart = end
                }
            }
        }
        onChange?(state)
        scheduleReminders(store, calendars: selectedCalendars)
    }

    private func access(for store: EKEventStore?) -> SystemCalendarAccess {
        guard store != nil else { return .disabled }
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: return .authorized
        case .notDetermined, .writeOnly: return .notDetermined
        case .denied, .restricted: return .denied
        @unknown default: return .denied
        }
    }

    private func listEvents(
        _ store: EKEventStore,
        start: Date,
        end: Date,
        calendars: [EKCalendar]
    ) -> [EKEvent] {
        guard !calendars.isEmpty else { return [] }
        return store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: calendars))
    }

    private func overlaps(_ event: EKEvent, start: Date, end: Date) -> Bool {
        event.startDate < end && (event.endDate > start || (event.startDate == event.endDate && event.startDate == start))
    }

    private func makeEvent(_ event: EKEvent) -> SystemCalendarEvent {
        SystemCalendarEvent(
            id: "\(event.calendarItemIdentifier)-\(event.startDate.timeIntervalSinceReferenceDate)",
            title: event.title ?? "Untitled event",
            startDate: event.startDate,
            endDate: event.endDate,
            isAllDay: event.isAllDay,
            location: event.location,
            calendarTitle: event.calendar.title,
            color: colorValue(event.calendar)
        )
    }

    private func colorValue(_ calendar: EKCalendar) -> UInt32? {
        guard let cgColor = calendar.cgColor,
              let color = NSColor(cgColor: cgColor)?.usingColorSpace(.sRGB) else { return nil }
        let r = UInt32((min(1, max(0, color.redComponent)) * 255).rounded())
        let g = UInt32((min(1, max(0, color.greenComponent)) * 255).rounded())
        let b = UInt32((min(1, max(0, color.blueComponent)) * 255).rounded())
        return r << 16 | g << 8 | b
    }

    private func scheduleReminders(_ store: EKEventStore, calendars: [EKCalendar]) {
        timer?.invalidate()
        timer = nil
        guard remindersEnabled, !calendars.isEmpty else { return }

        let now = Date()
        let start = max(nextReminderCheck, now.addingTimeInterval(-15 * 60))
        nextReminderCheck = now
        delivered = delivered.filter { $0.date >= start }
        var next = now.addingTimeInterval(60 * 60)
        let events = listEvents(store, start: start, end: now.addingTimeInterval(14 * 24 * 60 * 60), calendars: calendars)
        var reminders: [SystemCalendarReminder] = []
        for event in events {
            let snapshot = makeEvent(event)
            if !event.isAllDay {
                reminders.append(SystemCalendarReminder(event: snapshot, scheduledAt: event.startDate, kind: .eventStart))
            }
            for alarm in event.alarms ?? [] where alarm.structuredLocation == nil {
                let date = alarm.absoluteDate ?? event.startDate.addingTimeInterval(alarm.relativeOffset)
                reminders.append(SystemCalendarReminder(event: snapshot, scheduledAt: date, kind: .calendarAlarm))
            }
        }
        for reminder in reminders.sorted(by: { $0.scheduledAt < $1.scheduledAt }) where reminder.scheduledAt >= start {
            if reminder.scheduledAt > now {
                next = min(next, reminder.scheduledAt)
            } else {
                let key = ReminderKey(id: reminder.event.id, date: reminder.scheduledAt, kind: reminder.kind)
                if delivered.insert(key).inserted { onReminder?(reminder) }
            }
        }

        let timer = Timer(fire: next, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
}
