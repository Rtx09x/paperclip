import AppKit
import EventKit
import Foundation
import OSLog

@MainActor
final class SystemCalendarMonitor {
    var onChange: ((SystemCalendarState) -> Void)?
    var onReminder: ((SystemCalendarReminder) -> Void)?
    var onLocationAccessChanged: ((SystemCalendarLocationAccess) -> Void)?

    private var store: EKEventStore?
    private var accessRequest: Task<Void, Never>?
    private let logger = Logger(subsystem: "dev.paperclip.companion", category: "CalendarAccess")
    private var lastAuthorization: EKAuthorizationStatus?
    private var observers: [NSObjectProtocol] = []
    private let alerts = SystemCalendarAlerts()
    private var alertOptions = SystemCalendarAlertOptions()
    private var sleeping = false
    private var selectedCalendarIDs = UserDefaults.standard.stringArray(forKey: "selectedCalendarIDs").map(Set.init)
    private var selectedDay = Calendar.autoupdatingCurrent.startOfDay(for: Date())

    init() {
        alerts.onReminder = { [weak self] in self?.onReminder?($0) }
        alerts.onLocationAccessChanged = { [weak self] in self?.onLocationAccessChanged?($0) }
        alerts.onRefreshNeeded = { [weak self] in self?.refreshAlerts() }
    }

    func start() {
        guard store == nil else { return }

        let store = EKEventStore()
        self.store = store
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
            },
            center.addObserver(forName: .NSSystemClockDidChange, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.clockChanged() }
            },
            center.addObserver(forName: .NSSystemTimeZoneDidChange, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.clockChanged() }
            }
        ]
        refresh()
    }

    func stop() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
        store = nil
        alerts.stop()
        sleeping = false
        refresh()
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    func requestAccess() async {
        if let accessRequest {
            await accessRequest.value
            return
        }
        guard let store, access(for: store) == .notDetermined,
              Bundle.main.object(forInfoDictionaryKey: "NSCalendarsFullAccessUsageDescription") is String else {
            refresh()
            return
        }
        logger.notice("Explicit calendar access request; prior status: \(EKEventStore.authorizationStatus(for: .event).rawValue)")
        let request = Task { [logger] in
            do {
                let granted = try await store.requestFullAccessToEvents()
                logger.notice("Calendar access completed: \(granted); status: \(EKEventStore.authorizationStatus(for: .event).rawValue)")
            } catch {
                logger.error("Calendar access failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        accessRequest = request
        await request.value
        accessRequest = nil
        refresh()
    }

    func selectDay(_ date: Date) {
        let day = Calendar.autoupdatingCurrent.startOfDay(for: date)
        guard day != selectedDay else { return }
        selectedDay = day
        refresh(refreshReminders: false)
    }

    func selectCalendars(_ ids: Set<String>?) {
        guard ids != selectedCalendarIDs else { return }
        selectedCalendarIDs = ids
        UserDefaults.standard.set(ids.map { Array($0).sorted() }, forKey: "selectedCalendarIDs")
        refresh()
    }

    func setAlertOptions(_ options: SystemCalendarAlertOptions) {
        guard options != alertOptions else { return }
        alertOptions = options
        alerts.resetCheckTime()
        refreshAlerts()
    }

    func setSleeping(_ sleeping: Bool) {
        guard sleeping != self.sleeping else { return }
        self.sleeping = sleeping
        if sleeping { alerts.suspend() } else { refresh() }
    }

    func requestLocationAccess() { alerts.requestLocationAccess() }

    private func clockChanged() {
        alerts.resetCheckTime()
        refresh()
    }

    func refresh(refreshReminders: Bool = true) {
        let access = access(for: store)
        var state = SystemCalendarState(
            selectedDay: selectedDay,
            access: access,
            selectedCalendarIDs: selectedCalendarIDs
        )
        guard let store, access == .authorized else {
            alerts.stop()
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
                let tint = colorValue(event.calendar)
                var dayStart = max(month.start, calendar.startOfDay(for: event.startDate))
                while dayStart < month.end, let end = calendar.date(byAdding: .day, value: 1, to: dayStart),
                      overlaps(event, start: dayStart, end: end) {
                    state.daysWithEvents.insert(dayStart)
                    if let tint, state.eventColorsByDay[dayStart, default: []].count < 3,
                       !state.eventColorsByDay[dayStart, default: []].contains(tint) {
                        state.eventColorsByDay[dayStart, default: []].append(tint)
                    }
                    dayStart = end
                }
            }
        }
        onChange?(state)
        if refreshReminders { refreshAlerts(store, calendars: selectedCalendars) }
    }

    private func access(for store: EKEventStore?) -> SystemCalendarAccess {
        guard store != nil else { return .disabled }
        let status = EKEventStore.authorizationStatus(for: .event)
        if status != lastAuthorization {
            logger.notice("Calendar authorization changed: \(self.lastAuthorization?.rawValue ?? -1) -> \(status.rawValue); pid: \(ProcessInfo.processInfo.processIdentifier)")
            lastAuthorization = status
        }
        switch status {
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
            color: colorValue(event.calendar),
            isBirthday: event.calendar.type == .birthday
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

    private func refreshAlerts() {
        guard let store, alertOptions.isEnabled, !sleeping, access(for: store) == .authorized else {
            if !sleeping { alerts.stop() }
            return
        }
        let calendars = store.calendars(for: .event).filter { selectedCalendarIDs?.contains($0.calendarIdentifier) ?? true }
        refreshAlerts(store, calendars: calendars)
    }

    private func refreshAlerts(_ store: EKEventStore, calendars: [EKCalendar]) {
        guard !sleeping else { return }
        guard alertOptions.isEnabled, !calendars.isEmpty else {
            alerts.stop()
            return
        }
        let now = Date()
        let events = listEvents(store, start: now.addingTimeInterval(-15 * 60),
                                end: now.addingTimeInterval(14 * 24 * 3600), calendars: calendars)
        alerts.refresh(events: events, options: alertOptions, now: now, snapshot: makeEvent)
    }
}
