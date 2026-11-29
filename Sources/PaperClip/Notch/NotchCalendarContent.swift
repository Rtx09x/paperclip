import SwiftUI

struct NotchCalendarContent: View {
    let calendar: NotchCalendar
    let chooseDay: (Date) -> Void
    let requestAccess: () -> Void
    let scrollHover: (Bool) -> Void

    private let weekdayGrid = Array(repeating: GridItem(.flexible(minimum: 14), spacing: 3), count: 7)
    private var systemCalendar: Calendar { .current }
    private var selected: Date { calendar.selectedDay }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(selected, format: .dateTime.month(.wide).year())
                    .font(.system(size: 17, weight: .semibold))
                Spacer()
                NotchIconButton("chevron.left", label: "Previous month") { navigateMonth(-1) }
                NotchIconButton("chevron.right", label: "Next month") { navigateMonth(1) }
            }

            LazyVGrid(columns: weekdayGrid, spacing: 2) {
                let initials = weekdayInitials
                ForEach(initials.indices, id: \.self) { index in
                    Text(initials[index]).font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(notchSecondary)
                        .accessibilityHidden(true)
                }
                let month = visibleMonth
                ForEach(month.indices, id: \.self) { index in
                    if let date = month[index] {
                        calendarDay(date)
                    } else {
                        Color.clear.frame(height: 20).accessibilityHidden(true)
                    }
                }
            }

            Divider().overlay(Color.white.opacity(0.15))
            agenda
        }
    }

    private var agenda: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(selected, format: .dateTime.weekday(.wide).month(.abbreviated).day())
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.84))
            if calendar.needsAccess {
                NotchTextButton("Allow Calendar Access", symbol: "calendar.badge.plus", action: requestAccess)
            } else if calendar.accessDenied {
                Text("Calendar access is off")
                    .font(.system(size: 11)).foregroundStyle(notchSecondary)
            } else if calendar.events.isEmpty {
                if let weather = calendar.weather {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(weather)
                            .font(.system(size: 11)).foregroundStyle(notchSecondary)
                        if let source = URL(string: "https://open-meteo.com/") {
                            Link("Open-Meteo", destination: source)
                                .font(.system(size: 9)).foregroundStyle(notchSecondary)
                        }
                    }
                } else {
                    Text("No events")
                        .font(.system(size: 11)).foregroundStyle(notchSecondary)
                }
            } else if calendar.events.count > 4 {
                ScrollView {
                    VStack(spacing: 0) { eventRows }
                }
                .frame(height: 68)
                .onHover(perform: scrollHover)
                .onDisappear { scrollHover(false) }
                .accessibilityLabel("Events")
            } else {
                VStack(spacing: 0) { eventRows }
            }
        }
    }

    private var eventRows: some View {
        ForEach(calendar.events) { event in
            HStack(spacing: 7) {
                Circle().fill(color(event.colorHex)).frame(width: 5, height: 5)
                    .accessibilityHidden(true)
                Text(event.title).lineLimit(1).foregroundStyle(.white.opacity(0.9))
                Spacer()
                Text(event.time).lineLimit(1).foregroundStyle(notchSecondary)
            }
            .font(.system(size: 10, weight: .medium))
            .frame(minHeight: 17)
            .accessibilityElement(children: .combine)
        }
    }

    private func calendarDay(_ date: Date) -> some View {
        let selectedDay = systemCalendar.isDate(date, inSameDayAs: selected)
        let today = systemCalendar.isDateInToday(date)
        let hasEvent = calendar.daysWithEvents.contains(systemCalendar.startOfDay(for: date))
        return Button { chooseDay(date) } label: {
            ZStack(alignment: .bottom) {
                Text(date, format: .dateTime.day())
                    .font(.system(size: 10, weight: selectedDay || today ? .semibold : .regular, design: .monospaced))
                    .foregroundStyle(selectedDay ? Color.black : today ? notchMint : .white)
                    .frame(maxWidth: .infinity, minHeight: 20)
                    .background(selectedDay ? notchMint : Color.clear, in: RoundedRectangle(cornerRadius: 5))
                if hasEvent {
                    Circle().fill(selectedDay ? .black : notchMint).frame(width: 3, height: 3)
                        .offset(y: -1)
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

    private func color(_ hex: UInt32?) -> Color {
        guard let hex else { return notchMint }
        return Color(red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
    }
}
