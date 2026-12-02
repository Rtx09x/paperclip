import SwiftUI

struct SettingsGeneralPage: View {
    @ObservedObject var model: CompanionModel
    @ObservedObject var prefs: Preferences
    @ObservedObject var system: SystemActivities

    var body: some View {
        SettingsPage {
            SettingsPanel("Startup") {
                SettingsSwitch("Open at login", detail: "Start PaperClip when you sign in to this Mac.", symbol: "power", tint: .red, isOn: Binding(
                    get: { model.launchAtLogin }, set: model.setLaunchAtLogin
                ))
                SettingsRule()
                SettingsSwitch("Menu bar shortcut", detail: "Open Settings, History, or the notch from the menu bar.", symbol: "menubar.rectangle", tint: .blue, isOn: $prefs.statusItem)
            }
            SettingsPanel("Power") {
                SettingsSwitch("Keep Awake", detail: "Prevent idle sleep while PaperClip runs. The display can still turn off.", symbol: "moon.zzz", tint: .indigo, isOn: $prefs.keepAwake)
                if prefs.keepAwake && !system.keepAwakeActive {
                    SettingsRule()
                    SettingsRow("Couldn’t keep this Mac awake", symbol: "exclamationmark.triangle") {}
                }
            }
            SettingsPanel("Accessibility") {
                SettingsSwitch(
                    "Reduce transparency", detail: "Use solid backgrounds and controls in PaperClip Settings.",
                    symbol: "circle.lefthalf.filled", tint: .gray, isOn: Binding(
                        get: { model.notchPreferences.reduceTransparency == true },
                        set: { model.notchPreferences.reduceTransparency = $0 }
                    )
                )
            }
        }
    }
}
