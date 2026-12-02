import SwiftUI

struct SettingsCalendarAlerts: View {
    @ObservedObject var prefs: Preferences
    @ObservedObject var system: SystemActivities
    var setCalendarAlerts: (Bool) -> Void

    var body: some View {
        SettingsPanel("Calendar alerts") {
            SettingsSwitch(
                "Event notifications", detail: "Show Mac notifications for event starts and calendar alarms.",
                symbol: "bell.badge.fill", tint: .red,
                isOn: Binding(get: { prefs.calendarAlerts }, set: setCalendarAlerts)
            )
            if prefs.calendarAlerts {
                SettingsRule()
                SettingsRow("Upcoming events", detail: "Send an additional notification before a timed event.") {
                    Picker("Upcoming events", selection: $prefs.calendarLeadMinutes) {
                        Text("Off").tag(0)
                        ForEach([5, 10, 15, 30, 60], id: \.self) { minutes in
                            Text("\(minutes) min before").tag(minutes)
                        }
                    }
                    .labelsHidden()
                }
                SettingsRule()
                SettingsRow("Time to Leave", detail: "Use your Mac’s location and Apple Maps estimates for events with a mapped place.") {
                    Picker("Time to Leave", selection: $prefs.calendarTravelMode) {
                        ForEach(SystemCalendarTravelMode.allCases, id: \.self) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .labelsHidden()
                }
                if prefs.calendarTravelMode != .off {
                    SettingsRule()
                    SettingsRow("Extra time", detail: "Add time before the estimated departure.") {
                        Picker("Extra time", selection: $prefs.calendarTravelBuffer) {
                            ForEach([0, 5, 10, 15, 30], id: \.self) { minutes in
                                Text(minutes == 0 ? "None" : "\(minutes) min").tag(minutes)
                            }
                        }
                        .labelsHidden()
                    }
                    locationAccess
                }
                SettingsRule()
                SettingsSwitch("Notification sound", isOn: $prefs.calendarAlertSound)
            }
            SettingsRule()
            SettingsSwitch(
                "Hourly chime", detail: "Play a brief sound on the hour while your Mac is awake and unlocked.",
                symbol: "clock", tint: .orange, isOn: $prefs.hourlyChime
            )
        }
    }

    @ViewBuilder private var locationAccess: some View {
        switch system.calendarLocationAccess {
        case .permissionRequired:
            SettingsRule()
            SettingsRow("Location access", detail: "Allow PaperClip to estimate when to leave.") {
                SettingsPrimaryAction(title: "Allow Access…", action: system.requestCalendarLocationAccess)
            }
        case .denied:
            SettingsRule()
            SettingsRow("Location access is off", detail: "Allow PaperClip in Location Services to use Time to Leave.") {
                SettingsPrimaryAction(title: "Open System Settings…") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        case .locationUnavailable:
            SettingsRule()
            SettingsRow("Current location unavailable", detail: "PaperClip will retry for upcoming events with a mapped place.") {}
        case .routeUnavailable:
            SettingsRule()
            SettingsRow("Travel estimate unavailable", detail: "Apple Maps couldn’t estimate this trip with your selected travel mode.") {}
        case .inactive, .available:
            EmptyView()
        }
    }
}
