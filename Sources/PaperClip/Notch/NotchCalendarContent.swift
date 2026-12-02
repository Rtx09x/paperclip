import AppKit
import SwiftUI

struct NotchCalendarContent: View, Equatable {
    let calendar: NotchCalendar
    let chooseDay: (Date) -> Void
    let requestAccess: () -> Void
    let scrollHover: (Bool) -> Void
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.calendar == rhs.calendar }
    @ViewState private var selectedEventID: String?
    @ViewState private var showsAllEvents = false

    private let weekdayGrid = Array(repeating: GridItem(.flexible(minimum: 13), spacing: 3), count: 7)
    private var systemCalendar: Calendar { .current }
    private var selected: Date { calendar.selectedDay }
    private let dayAccent = Color(red: 1, green: 55.0 / 255, blue: 95.0 / 255)

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            agenda
                .offset(y: -5)
                .frame(maxWidth: .infinity, alignment: .leading)
            month
                .frame(width: 146)
        }
        .frame(maxWidth: NotchDesign.contentWidth)
        .onChange(of: selected) { _, _ in selectedEventID = nil; showsAllEvents = false }
    }

    private var month: some View {
        VStack(spacing: 4) {
            HStack(spacing: 6) {
                RollingCalendarHeading(date: selected, field: .month)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(dayAccent)
                    .lineLimit(1)
                Spacer(minLength: 2)
                monthButton(-1, symbol: "chevron.left", label: "Previous month")
                monthButton(1, symbol: "chevron.right", label: "Next month")
            }
            LazyVGrid(columns: weekdayGrid, spacing: 1) {
                let initials = weekdayInitials
                ForEach(initials.indices, id: \.self) { index in
                    Text(initials[index]).font(.system(size: 9, weight: .semibold))
                        .foregroundStyle((systemCalendar.firstWeekday - 1 + index) % 7 == 0 ? notchSecondary : .white)
                        .accessibilityHidden(true)
                }
                let month = visibleMonth
                ForEach(month.indices, id: \.self) { index in
                    if let date = month[index] {
                        calendarDay(date)
                    } else {
                        Color.clear.frame(height: 14).accessibilityHidden(true)
                    }
                }
            }
        }
    }

    private var agenda: some View {
        VStack(alignment: .leading, spacing: 4) {
            RollingCalendarHeading(date: selected, field: .weekday)
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(dayAccent)
                .lineLimit(1)
            HStack(alignment: .center, spacing: 7) {
                Text(selected, format: .dateTime.day(.twoDigits))
                    .font(.system(size: 34, weight: .light).monospacedDigit())
                    .contentTransition(.numericText())
                    .animation(.easeOut(duration: 0.16), value: selected)
                    .fixedSize()
                if let weather = calendar.weather {
                    weatherLine(weather)
                }
            }
            if calendar.needsAccess {
                Button("Allow Access", action: requestAccess)
                    .controlSize(.small)
                    .accessibilityLabel("Allow Calendar Access")
            } else if calendar.accessDenied {
                Text("Calendar access is off")
                    .font(.system(size: 11)).foregroundStyle(notchSecondary)
            } else if let event = calendar.events.first(where: { $0.id == selectedEventID }) {
                eventDetail(event)
            } else if calendar.events.isEmpty {
                Text("No events")
                    .font(.system(size: 11)).foregroundStyle(notchSecondary)
            } else if showsAllEvents {
                ScrollView {
                    VStack(spacing: 3) { eventRows }
                }
                .frame(height: 58)
                .onHover(perform: scrollHover)
                .onDisappear { scrollHover(false) }
                .accessibilityLabel("Events")
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    eventRows
                    if calendar.events.count > 2 {
                        Button { showsAllEvents = true } label: {
                            HStack(spacing: 4) {
                                Capsule().fill(color(calendar.events[2].colorHex)).frame(width: 2, height: 12)
                                Text("\(calendar.events.count - 2) more events")
                                    .font(.system(size: 10, weight: .semibold)).foregroundStyle(notchSecondary)
                            }
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func weatherLine(_ weather: WeatherDisplay) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(weather.caption)
                .font(.system(size: 10, weight: .medium))
                .lineLimit(2)
            HStack(spacing: 4) {
                Text(weather.city).lineLimit(1)
                if weather.conditions != nil, let source = URL(string: "https://open-meteo.com/") {
                    Link("Open-Meteo", destination: source).fixedSize()
                }
            }
            .font(.system(size: 8))
        }
        .foregroundStyle(notchSecondary)
    }

    private var eventRows: some View {
        ForEach(Array(showsAllEvents ? calendar.events[...] : calendar.events.prefix(2))) { event in
            Button { selectedEventID = event.id } label: {
                HStack(spacing: 4) {
                    if event.isAllDay {
                        Image(systemName: event.isBirthday ? "star.circle.fill" : "calendar")
                            .font(.system(size: 12, weight: .semibold))
                    } else {
                        Capsule().fill(color(event.colorHex)).frame(width: 2)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(event.title).fontWeight(.semibold).lineLimit(1)
                        if !event.isAllDay {
                            if let location = event.location, !location.isEmpty, calendar.events.count == 1 {
                                Label(location, systemImage: "mappin.circle.fill").lineLimit(1).opacity(0.78)
                            }
                            Text(event.time).opacity(0.78).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .foregroundStyle(color(event.colorHex))
                .font(.system(size: 10))
                .padding(.horizontal, 4)
                .padding(.vertical, 3)
                .frame(height: event.isAllDay ? 17 : (calendar.events.count == 1 && event.location?.isEmpty == false ? 40 : 28))
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(color(event.colorHex).opacity(0.14),
                            in: RoundedRectangle(cornerRadius: event.isAllDay ? 9 : 6))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(event.title), \(event.time)")
            .accessibilityHint("Show event details")
        }
    }

    private func eventDetail(_ event: NotchCalendar.Event) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Button { selectedEventID = nil } label: {
                    Image(systemName: "chevron.left").frame(width: 13, height: 16)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back to events")
                Text(event.title).fontWeight(.semibold).lineLimit(1)
            }
            Text([event.time, event.location].compactMap { $0 }.joined(separator: " · "))
                .foregroundStyle(notchSecondary).lineLimit(1)
            Button("Open Calendar") {
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") {
                    NSWorkspace.shared.openApplication(at: url, configuration: .init())
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(NotchPalette.calendarAccent)
        }
        .font(.system(size: 10))
    }

    private func calendarDay(_ date: Date) -> some View {
        let selectedDay = systemCalendar.isDate(date, inSameDayAs: selected)
        let today = systemCalendar.isDateInToday(date)
        let day = systemCalendar.startOfDay(for: date)
        let hasEvent = calendar.daysWithEvents.contains(day)
        let markerColors = calendar.eventColorsByDay[day, default: []]
        return Button { chooseDay(date) } label: {
            ZStack(alignment: .bottom) {
                Text(date, format: .dateTime.day())
                    .font(.system(size: 10, weight: selectedDay || today ? .semibold : .regular, design: .default))
                    .foregroundStyle(selectedDay ? (today ? Color.white : .black) : today ? dayAccent : systemCalendar.isDateInWeekend(date) ? Color(white: 0.5) : .white)
                    .frame(maxWidth: .infinity, minHeight: 14)
                    .background {
                        if selectedDay {
                            Circle().fill(today ? dayAccent : .white)
                                .frame(width: 17, height: 17)
                        }
                    }
                if hasEvent {
                    HStack(spacing: 2) {
                        if markerColors.isEmpty {
                            Circle().fill(NotchPalette.calendarAccent).frame(width: 2, height: 2)
                        } else {
                            ForEach(markerColors, id: \.self) { tint in
                                Circle().fill(color(tint)).frame(width: 2, height: 2)
                            }
                        }
                    }
                    .offset(y: 1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(date.formatted(date: .complete, time: .omitted))
        .accessibilityAddTraits(selectedDay ? .isSelected : [])
        .accessibilityValue(hasEvent ? "Events scheduled" : "")
    }

    private var startOfMonth: Date {
        systemCalendar.dateInterval(of: .month, for: selected)?.start ?? selected
    }

    private var visibleMonth: [Date?] {
        let weekday = systemCalendar.component(.weekday, from: startOfMonth)
        let leading = (weekday - systemCalendar.firstWeekday + 7) % 7
        let numberOfDays = systemCalendar.range(of: .day, in: .month, for: selected)?.count ?? 0
        return Array(repeating: nil, count: leading)
            + (0..<numberOfDays).map { systemCalendar.date(byAdding: .day, value: $0, to: startOfMonth) }
            + Array(repeating: nil, count: max(0, 42 - leading - numberOfDays))
    }

    private var weekdayInitials: [String] {
        let symbols = systemCalendar.veryShortStandaloneWeekdaySymbols
        let first = systemCalendar.firstWeekday - 1
        return Array(symbols[first...] + symbols[..<first])
    }

    private func navigateMonth(_ amount: Int) {
        if let day = systemCalendar.date(byAdding: .month, value: amount, to: startOfMonth) {
            chooseDay(day)
        }
    }

    private func monthButton(_ amount: Int, symbol: String, label: String) -> some View {
        Button { navigateMonth(amount) } label: {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(NotchPalette.secondary)
                .frame(width: 17, height: 17)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(label)
    }

    private func color(_ hex: UInt32?) -> Color {
        guard let hex else { return NotchPalette.calendarAccent }
        return Color(red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

/// A date jump supplies the same direction to the weekday and month labels.
private struct RollingCalendarHeading: View {
    enum Field { case month, weekday }
    let date: Date
    let field: Field
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var displayed: String
    @ViewState private var forward = true

    init(date: Date, field: Field) {
        self.date = date
        self.field = field
        _displayed = ViewState(initialValue: Self.label(date, field))
    }

    private static func label(_ date: Date, _ field: Field) -> String {
        date.formatted(field == .month ? .dateTime.month(.abbreviated) : .dateTime.weekday(.abbreviated)).uppercased()
    }

    var body: some View {
        ZStack(alignment: .leading) {
            Text(displayed)
                .id(displayed)
                .transition(.push(from: forward ? .bottom : .top))
        }
        .clipped()
        .onChange(of: date) { old, new in
            forward = new > old
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                displayed = Self.label(new, field)
            }
        }
    }
}
