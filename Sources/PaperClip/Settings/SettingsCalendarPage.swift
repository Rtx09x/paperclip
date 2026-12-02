import AppKit
import SwiftUI

struct SettingsCalendarPage: View {
    let model: CompanionModel
    @ObservedObject var prefs: Preferences
    @ObservedObject var system: SystemActivities
    let openWeather: () -> Void

    var body: some View {
        SettingsPage {
            SettingsPanel("Calendar activity") {
                SettingsSwitch(
                    "Show Calendar in the notch",
                    detail: "See upcoming events. PaperClip also sends reminders to your connected Android phone.",
                    symbol: "calendar", tint: .blue, isOn: $prefs.calendar
                )
                if prefs.calendar && system.calendar.access != .authorized {
                    SettingsRule()
                    SettingsRow("Calendar access", detail: "Allow PaperClip to read your events.") {
                        if system.calendar.access == .denied {
                            SettingsPrimaryAction(title: "Open System Settings…") {
                                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                        } else {
                            SettingsPrimaryAction(title: "Allow Access…") {
                                Task { await system.requestCalendarAccess() }
                            }
                        }
                    }
                }
            }
            if prefs.calendar {
                SettingsCalendarAlerts(prefs: prefs, system: system, setCalendarAlerts: model.setCalendarAlerts)
                if system.calendar.access == .authorized, !system.calendar.calendars.isEmpty {
                    calendarSources
                }
            }
            SettingsPanel {
                SettingsRow("Weather", detail: "Choose a city and show current conditions in the notch.",
                            symbol: "cloud.sun.fill", tint: .orange) {
                    Button("Weather Settings…", action: openWeather)
                }
            }
        }
    }

    private var calendarSources: some View {
        SettingsPanel("Event sources") {
            SettingsSwitch(
                "Use all calendars", detail: "Include events from every calendar on this Mac.",
                symbol: "calendar.badge.plus", tint: .indigo, isOn: Binding(
                    get: { system.calendar.selectedCalendarIDs == nil },
                    set: { all in system.selectCalendars(all ? nil : Set(system.calendar.calendars.map(\.id))) }
                )
            )
            if let selected = system.calendar.selectedCalendarIDs {
                ForEach(system.calendar.calendars) { calendar in
                    SettingsRule()
                    SettingsSwitch(calendar.title, isOn: Binding(get: {
                        system.calendar.selectedCalendarIDs?.contains(calendar.id) ?? selected.contains(calendar.id)
                    }, set: { enabled in
                        var updated = system.calendar.selectedCalendarIDs ?? selected
                        if enabled { updated.insert(calendar.id) } else { updated.remove(calendar.id) }
                        system.selectCalendars(updated)
                    }))
                }
            }
        }
    }
}
