import AppKit
import SwiftUI

enum SettingsSection: String, CaseIterable, Identifiable {
    case devices = "Devices"
    case transfers = "Files"
    case features = "Companion"
    case notch = "Notch"
    case history = "History"

    var id: Self { self }
    var symbol: String {
        switch self {
        case .devices: return "iphone.and.arrow.forward"
        case .transfers: return "folder"
        case .features: return "switch.2"
        case .notch: return "macbook"
        case .history: return "clock"
        }
    }
}

struct SettingsWindow: View {
    @ObservedObject var model: CompanionModel
    @ObservedObject var link: MacLink
    @ObservedObject var prefs: Preferences
    @ObservedObject var system: SystemActivities
    @ObservedObject var transfers: FileTransfers
    @Binding var selection: SettingsSection?
    @ViewState private var confirmUnpair = false

    var body: some View {
        NavigationSplitView {
            List(SettingsSection.allCases, selection: $selection) { section in
                Label(section.rawValue, systemImage: section.symbol)
                    .tag(section)
            }
            .navigationSplitViewColumnWidth(min: 160, ideal: 175, max: 200)
        } detail: {
            switch selection ?? .devices {
            case .devices:
                devices
            case .transfers:
                fileSettings
            case .features:
                featureSettings
            case .notch:
                notchSettings
            case .history:
                HistoryPane(transfers: transfers, notices: model.notices)
            }
        }
        .frame(minWidth: 670, minHeight: 490)
        .alert("Forget this phone?", isPresented: $confirmUnpair) {
            Button("Forget Phone", role: .destructive) { model.unpair() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("PaperClip will clear the pairing and notification history. Downloaded files will stay on this Mac.")
        }
        .alert("PaperClip", isPresented: Binding(
            get: { model.feedback != nil },
            set: { if !$0 { model.feedback = nil } }
        )) {
            Button("OK") { model.feedback = nil }
        } message: {
            Text(model.feedback ?? "")
        }
    }

    private var devices: some View {
        Form {
            if let name = model.displayedPhoneName {
                Section {
                    LabeledContent {
                        VStack(alignment: .trailing, spacing: 3) {
                            Text(connectionLabel)
                            if let seen = link.lastSeen, !link.isConnected {
                                Text(seen, style: .relative).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    } label: {
                        Label(name, systemImage: "iphone")
                    }
                    if let battery = model.phoneBattery {
                        LabeledContent("Phone battery", value: "\(battery)%\(model.phoneCharging ? " · Charging" : "")")
                    }
                    if let status = link.statusMessage {
                        Text(status).font(.callout).foregroundStyle(.secondary)
                    }
                    LabeledContent("Display name") {
                        TextField("Display name", text: $prefs.phoneName,
                                  prompt: Text(link.peerName ?? "Android phone"))
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 190)
                    }
                }
                Section {
                    HStack {
                        Button("Check Connection") { link.checkNow() }
                        Button(model.phoneRinging || model.ringingLocally ? "Stop Ringing" : "Ring Phone") {
                            model.togglePhoneRing()
                        }
                        .disabled(!link.isConnected && !model.ringingLocally)
                        Spacer()
                    }
                    Button("Forget Phone…", role: .destructive) { confirmUnpair = true }
                }
            } else if link.pairingCredentialLocked {
                Section {
                    Text(link.statusMessage ?? "The saved phone pairing is locked.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Button("Authorize Saved Pairing…") { link.authorizeSavedPairing() }
                    Button("Forget Phone…", role: .destructive) { confirmUnpair = true }
                } header: {
                    Text("Saved phone pairing")
                }
            } else {
                Section {
                    PairingCard(link: link)
                    if let status = link.statusMessage { Text(status).foregroundStyle(.secondary) }
                } header: {
                    Text("Pair an Android phone")
                }
            }

            if link.peerName != nil {
                DialPhone(model: model)
                HandsFreeSettings(model: model, audio: model.handsFree, prefs: prefs)
            }

            Section {
                Toggle("Use Bluetooth for nearby controls when Wi‑Fi is unavailable", isOn: $prefs.bluetooth)
                if prefs.bluetooth, let detail = link.bluetoothStatusMessage {
                    Text(detail).font(.callout).foregroundStyle(.secondary)
                }
                Toggle("Open at login", isOn: Binding(get: { model.launchAtLogin }, set: model.setLaunchAtLogin))
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Devices")
    }

    private var connectionLabel: String {
        if link.presence == .sleeping { return "Phone asleep" }
        if link.presence == .closing { return "Phone disconnected" }
        switch link.route {
        case .wifi: return "Connected over Wi‑Fi"
        case .bluetooth: return "Connected over Bluetooth"
        case nil: return "Waiting for phone"
        }
    }

    private var fileSettings: some View {
        Form {
            Section {
                LabeledContent("Receive into") {
                    HStack {
                        Button(transfers.destination.lastPathComponent) {
                            NSWorkspace.shared.open(transfers.destination)
                        }
                        .buttonStyle(.link)
                        Button("Change…") { model.chooseDestination() }
                    }
                }
                Toggle("Automatically accept from paired phone", isOn: $transfers.autoAccept)
                Toggle("Send new files from the Send folder", isOn: $transfers.watchSendFolder)
            } header: {
                Text("Transfers")
            } footer: {
                Text("Files placed in Send are copied to your phone. The originals stay on this Mac.")
            }
            Section {
                Button("Choose Files…") { model.chooseFiles() }.disabled(link.route != .wifi)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Files")
    }

    private var featureSettings: some View {
        Form {
            Section {
                Toggle("Share clipboard", isOn: $prefs.clipboard)
                Toggle("Skip automatic sharing of marked sensitive items", isOn: $prefs.protectClipboard)
                    .disabled(!prefs.clipboard)
            } header: {
                Text("Clipboard")
            } footer: {
                Text("Copy on your Mac to send automatically. On Android, use PaperClip to send explicitly.")
            }

            Section {
                Toggle("Mirror phone notifications", isOn: $prefs.notifications)
                    .onChange(of: prefs.notifications) { _, enabled in
                        if enabled { model.notices.askPermission() }
                    }
                if prefs.notifications {
                    ForEach(model.knownNotificationApps.keys.sorted(), id: \.self) { key in
                        Toggle(model.knownNotificationApps[key] ?? key, isOn: Binding(
                            get: { !prefs.mutedApps.contains(key) },
                            set: { prefs.setMuted(!$0, app: key) }
                        ))
                    }
                }
            } header: {
                Text("Notifications")
            } footer: {
                Text("Enable notification access on your phone. Reply and dismissal depend on the original app.")
            }

            Section {
                Toggle("Show Music in the notch", isOn: $prefs.localMusic)
                Toggle("Share Now Playing with phone", isOn: $prefs.media)
                if prefs.localMusic || prefs.media {
                    Button("Allow Access to Music…") { Task { await model.system.requestMusicAccess() } }
                }
                Toggle("Show calendars and forward event reminders", isOn: $prefs.calendar)
                if prefs.calendar {
                    Button("Allow Calendar Access…") { Task { await model.system.requestCalendarAccess() } }
                }
            } header: {
                Text("Activities")
            }

            if prefs.calendar {
                WeatherSettings(weather: model.weather)
            }

            Section {
                Toggle("Warn when phone battery is low", isOn: $prefs.lowBatteryAlert)
                    .onChange(of: prefs.lowBatteryAlert) { _, enabled in
                        if enabled { model.notices.askPermission() }
                    }
                if prefs.lowBatteryAlert {
                    Stepper("Alert at \(prefs.lowBatteryThreshold)%", value: $prefs.lowBatteryThreshold, in: 5...50, step: 5)
                }
            } header: {
                Text("Battery")
            }

            Section {
                LabeledContent("Find this Mac", value: soundName(prefs.findSoundPath, fallback: "System sound"))
                Button("Choose Find Sound…") { model.chooseSound(call: false) }
                LabeledContent("Incoming calls", value: soundName(prefs.ringtonePath, fallback: "Phone ringtone"))
                Button("Choose Mac Ringtone…") { model.chooseSound(call: true) }
                if prefs.ringtonePath != nil {
                    Button("Use Phone Ringtone Only") { prefs.ringtonePath = nil }
                }
            } header: {
                Text("Sounds")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Companion")
    }

    private var notchSettings: some View {
        Form {
            Section {
                Toggle("Show notch controls", isOn: $model.notchPreferences.enabled)
                Toggle("Open on hover", isOn: $model.notchPreferences.hoverToExpand)
                Toggle("Show in fullscreen", isOn: $model.notchPreferences.showInFullscreen)
                Toggle("Simulate notch on other displays", isOn: $model.notchPreferences.simulatedNotch)
                Toggle("Menu bar shortcut", isOn: $prefs.statusItem)
                Picker("Display", selection: $model.notchPreferences.display) {
                    ForEach(NotchPreferences.Display.allCases.filter { $0 != .selected }) { display in
                        Text(display.rawValue).tag(display)
                    }
                }
            }
            Section {
                Picker("Idle activity", selection: $model.notchPreferences.idleActivity) {
                    ForEach(NotchPreferences.IdleActivity.allCases) { activity in
                        Text(activity.rawValue).tag(activity)
                    }
                }
                Toggle("Show system feedback", isOn: $prefs.systemFeedback)
                if prefs.systemFeedback {
                    Toggle("Replace macOS sound and brightness overlays", isOn: $prefs.replaceSystemHUDs)
                    if prefs.replaceSystemHUDs && system.nativeHUDKeyAccess != .active {
                        Button("Allow Sound and Brightness Keys…") { model.system.requestNativeHUDKeyAccess() }
                    }
                }
                Toggle("Reverse track-swipe direction", isOn: $model.notchPreferences.reverseHorizontalSwipe)
                Toggle("Reduce motion", isOn: $model.notchPreferences.reduceMotion)
                Toggle("Show contrast outline", isOn: $model.notchPreferences.outline)
                Toggle("Trackpad haptics", isOn: $model.notchPreferences.haptics)
                Slider(value: $model.notchPreferences.hudDuration, in: 0.8...3) { Text("System feedback duration") }
                Slider(value: $model.notchPreferences.scale, in: 0.85...1.2) { Text("Size") }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Notch")
    }

    private func soundName(_ path: String?, fallback: String) -> String {
        path.map { URL(fileURLWithPath: $0).lastPathComponent } ?? fallback
    }
}
