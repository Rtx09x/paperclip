import SwiftUI

struct SettingsLockScreenPage: View {
    @ObservedObject var prefs: Preferences
    @ObservedObject var walkAway: WalkAwayLock
    @ObservedObject var link: MacLink
    let openWeather: () -> Void

    var body: some View {
        SettingsPage {
            SettingsPanel("On the lock screen") {
                SettingsSwitch(
                    "Now Playing", detail: "Show the current track and playback status while your Mac is locked.",
                    symbol: "music.note", tint: .pink, isOn: $prefs.lockScreenMedia
                )
                SettingsRule()
                SettingsRow(
                    "Weather", detail: "Show current conditions for your chosen city.",
                    symbol: "cloud.sun.fill", tint: .orange
                ) {
                    Button("Weather Settings…", action: openWeather)
                }
                if prefs.lockScreenMedia || prefs.lockScreenWeather {
                    SettingsRule()
                    SettingsRow("Card style") {
                        Picker("Card style", selection: $prefs.lockScreenStyle) {
                            ForEach(LockScreenCardStyle.allCases, id: \.self) { style in
                                Text(style.title).tag(style)
                            }
                        }
                        .labelsHidden()
                    }
                }
            }
            .disabled(!LockScreenOverlay.isSupported)

            Text(LockScreenOverlay.isSupported
                 ? "These optional details are visible without unlocking your Mac. Playback controls remain available after you unlock."
                 : "Lock-screen information is unavailable on this version of macOS.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)

            SettingsPanel("Walk-away lock") {
                SettingsSwitch(
                    "Lock when my phone moves away",
                    detail: "Use the Bluetooth signal from your paired phone to lock this Mac when it is idle.",
                    symbol: "lock.iphone", tint: .blue, isOn: $walkAway.enabled
                )
                .disabled(link.peerName == nil)
                if walkAway.enabled {
                    SettingsRule()
                    if walkAway.needsPermission {
                        SettingsRow("Accessibility access") {
                            Button("Allow Locking") { walkAway.requestPermission() }
                        }
                        SettingsRule()
                    }
                    SettingsRow(walkAwayStatus) {
                        if walkAway.calibrationMessage != nil {
                            Button("Record Signal", action: walkAway.recordCalibration)
                                .disabled(!walkAway.isReceiving)
                            Button("Cancel", action: walkAway.cancelCalibration)
                        } else {
                            Button(walkAway.calibration == nil ? "Calibrate" : "Recalibrate", action: walkAway.startCalibration)
                                .disabled(link.peerName == nil)
                        }
                    }
                    if let message = walkAway.calibrationMessage {
                        Text(message).font(.callout).foregroundStyle(.secondary).padding(.horizontal, 14)
                    }
                    if !walkAway.isReceiving {
                        Text(walkAwayWaitingMessage)
                            .font(.callout).foregroundStyle(.secondary).padding(.horizontal, 14)
                    }
                }
            }

            SettingsPanel("Sound") {
                SettingsSwitch(
                    "Play sounds when locking or unlocking", detail: "Play a brief cue on this Mac.",
                    symbol: "speaker.fill", tint: .pink, isOn: $prefs.screenLockSounds
                )
            }
        }
    }

    private var walkAwayStatus: String {
        if !walkAway.isReceiving { return "Waiting for Bluetooth signal" }
        return walkAway.calibration == nil ? "Paired phone detected" : "Calibrated"
    }

    private var walkAwayWaitingMessage: String {
        if let issue = link.bluetoothStatusMessage { return issue }
        if !link.isConnected { return "Open PaperClip on your paired phone and connect it to this Mac." }
        return "Keep your phone near the Mac. Turn on Bluetooth on both devices and allow Nearby devices access for PaperClip on your phone."
    }
}
