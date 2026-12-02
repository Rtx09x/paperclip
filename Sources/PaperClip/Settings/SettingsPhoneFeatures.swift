import SwiftUI

struct SettingsPhoneFeatures: View {
    @ObservedObject var model: CompanionModel
    @ObservedObject var link: MacLink
    @ObservedObject var prefs: Preferences

    var body: some View {
        Group {
            SettingsPanel("Clipboard") {
                SettingsSwitch(
                    "Share clipboard", detail: "Send automatically when you copy on Mac. Use PaperClip to send from Android.",
                    symbol: "doc.on.clipboard", isOn: $prefs.clipboard
                )
                SettingsRule()
                SettingsSwitch("Protect marked sensitive items", detail: "Skip automatic sharing for items marked sensitive.", symbol: "hand.raised", isOn: $prefs.protectClipboard)
                    .disabled(!prefs.clipboard)
                SettingsRule()
                SettingsRow("Current clipboard", detail: "Send the current text or image once, including a marked item.", symbol: "paperplane") {
                    Button("Send Clipboard") { model.sendClipboardNow() }.disabled(!link.canSend(type: "clipboard"))
                }
            }
            SettingsPanel("Notifications") {
                SettingsSwitch(
                    "Mirror phone notifications", detail: "Enable notification access in the PaperClip app on your phone.",
                    symbol: "bell", isOn: $prefs.notifications
                )
                .onChange(of: prefs.notifications) { _, enabled in
                    if enabled { model.notices.askPermission() }
                }
                if prefs.notifications {
                    ForEach(model.knownNotificationApps.keys.sorted(), id: \.self) { key in
                        SettingsRule()
                        SettingsSwitch(model.knownNotificationApps[key] ?? key, isOn: Binding(
                            get: { !prefs.mutedApps.contains(key) }, set: { prefs.setMuted(!$0, app: key) }
                        ))
                    }
                }
            }
            SettingsPanel("Now Playing") {
                SettingsSwitch(
                    "Share Now Playing with phone", detail: "Share track details from your Mac’s active player.",
                    symbol: "music.note", isOn: $prefs.media
                )
            }
            SettingsPanel("Battery") {
                SettingsSwitch("Warn when phone battery is low", symbol: "battery.25percent", isOn: $prefs.lowBatteryAlert)
                    .onChange(of: prefs.lowBatteryAlert) { _, enabled in
                        if enabled { model.notices.askPermission() }
                    }
                if prefs.lowBatteryAlert {
                    SettingsRule()
                    SettingsRow("Alert threshold") {
                        Stepper("\(prefs.lowBatteryThreshold)%", value: $prefs.lowBatteryThreshold, in: 5...50, step: 5)
                            .fixedSize()
                    }
                }
            }
            SettingsPanel("Sounds") {
                SettingsRow("Find this Mac", detail: soundName(prefs.findSoundPath, fallback: "System sound"), symbol: "location") {
                    Button("Choose Sound…") { model.chooseSound(call: false) }
                }
                SettingsRule()
                SettingsRow("Incoming calls", detail: soundName(prefs.ringtonePath, fallback: "Sosumi"), symbol: "phone") {
                    if prefs.ringtonePath != nil {
                        Button("Reset") { prefs.ringtonePath = nil }
                            .accessibilityLabel("Use default Mac ringtone")
                    }
                    Button("Choose Ringtone…") { model.chooseSound(call: true) }
                }
                SettingsRule()
                SettingsRow("Incoming call volume") {
                    Slider(value: $prefs.callVolume, in: 0...1).frame(width: 120)
                }
                SettingsRule()
                SettingsRow("Find this Mac volume") {
                    Slider(value: $prefs.findVolume, in: 0...1).frame(width: 120)
                }
            }
        }
    }

    private func soundName(_ path: String?, fallback: String) -> String {
        path.map { URL(fileURLWithPath: $0).lastPathComponent } ?? fallback
    }
}
