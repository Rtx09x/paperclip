import AppKit
import SwiftUI

struct SettingsFeedbackPage: View {
    @ObservedObject var model: CompanionModel
    @ObservedObject var prefs: Preferences
    @ObservedObject var system: SystemActivities

    var body: some View {
        SettingsPage {
            SettingsPanel("Notch feedback") {
                SettingsSwitch(
                    "Show system feedback", detail: "Show brief status changes in the notch.",
                    symbol: "bell.fill", tint: .cyan, isOn: $prefs.systemFeedback
                )
                SettingsRule()
                SettingsSwitch(
                    "Caps Lock", detail: "Show when Caps Lock turns on or off.",
                    symbol: "capslock.fill", tint: .indigo, isOn: $prefs.capsLockIndicator
                )
                .disabled(!prefs.systemFeedback)
                SettingsRule()
                SettingsSwitch(
                    "Screen lock and unlock", detail: "Show feedback when the screen locks or unlocks.",
                    symbol: "lock.fill", tint: .blue, isOn: $prefs.screenLockFeedback
                )
                .disabled(!prefs.systemFeedback)
                SettingsRule()
                SettingsSwitch(
                    "Focus changes", detail: "Show when your active Focus changes.",
                    symbol: "moon.fill", tint: .purple, isOn: $prefs.focusFeedback
                )
                .disabled(!prefs.systemFeedback)
                if prefs.focusFeedback && prefs.systemFeedback {
                    focusAccess
                }
            }

            SettingsPanel("Sound") {
                SettingsSwitch(
                    "Volume and output changes", detail: "Show volume levels and changes to the active audio output.",
                    symbol: "speaker.wave.2.fill", tint: .cyan, isOn: $prefs.volumeFeedback
                )
                .disabled(!prefs.systemFeedback)
            }

            SettingsPanel("Display") {
                SettingsSwitch(
                    "Brightness changes", detail: "Show the brightness level when PaperClip handles the brightness keys.",
                    symbol: "sun.max.fill", tint: .orange, isOn: $prefs.brightnessFeedback
                )
            }
            .disabled(!prefs.systemFeedback)

            SettingsPanel("Battery") {
                SettingsSwitch(
                    "Power and battery changes", detail: "Show plug, unplug, charging, low battery, and Low Power Mode feedback.",
                    symbol: "battery.100", tint: .green, isOn: $prefs.powerFeedback
                )
                SettingsRule()
                SettingsRow("Low battery threshold", detail: "Show a warning at this battery level.") {
                    Stepper("\(prefs.macLowBatteryThreshold)%", value: $prefs.macLowBatteryThreshold, in: 5...50, step: 5)
                        .fixedSize()
                }
                .disabled(!prefs.powerFeedback)
            }
            .disabled(!prefs.systemFeedback)

            SettingsPanel("Hardware keys") {
                SettingsSwitch(
                    "Replace macOS overlays", detail: "Show volume and brightness changes in the notch.",
                    symbol: "slider.horizontal.3", tint: .cyan, isOn: $prefs.replaceSystemHUDs
                )
                if prefs.replaceSystemHUDs && system.nativeHUDKeyAccess == .permissionRequired {
                    SettingsRule()
                    SettingsRow("Accessibility access", detail: "Enable PaperClip in System Settings. If it’s already enabled, remove PaperClip and add it again.") {
                        SettingsPrimaryAction(title: "Open System Settings…") { system.requestNativeHUDKeyAccess() }
                    }
                } else if prefs.replaceSystemHUDs && system.nativeHUDKeyAccess == .unavailable {
                    SettingsRule()
                    SettingsRow("Hardware keys unavailable", detail: "PaperClip couldn’t start handling volume and brightness keys.") {
                        SettingsPrimaryAction(title: "Retry") { system.requestNativeHUDKeyAccess() }
                    }
                }
            }
            .disabled(!prefs.systemFeedback)

            SettingsPanel("Duration") {
                SettingsSlider(
                    title: "Feedback duration", detail: "Choose how long a status overlay stays visible.",
                    range: 0.8...3, readout: model.notchPreferences.hudDuration.formatted(.number.precision(.fractionLength(1))) + " s",
                    value: $model.notchPreferences.hudDuration
                )
            }
            .disabled(!prefs.systemFeedback)

            SettingsPanel("Appearance") {
                SettingsRow("Level bar style", detail: "Use color to distinguish activities or keep the bars monochrome.") {
                    Picker("Level bar style", selection: Binding(
                        get: { model.notchPreferences.hudColorStyle ?? .color },
                        set: { model.notchPreferences.hudColorStyle = $0 }
                    )) {
                        Text("Color").tag(NotchPreferences.HUDColorStyle.color)
                        Text("Monochrome").tag(NotchPreferences.HUDColorStyle.monochrome)
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                SettingsRule()
                SettingsSwitch(
                    "Show level values", detail: "Show a percentage next to volume, brightness, and battery bars.",
                    symbol: "number", tint: .indigo, isOn: Binding(
                        get: { model.notchPreferences.showHUDNumbers ?? true },
                        set: { model.notchPreferences.showHUDNumbers = $0 }
                    )
                )
            }
            .disabled(!prefs.systemFeedback)
        }
    }

    @ViewBuilder
    private var focusAccess: some View {
        if system.focusAccess == .accessRequired {
            SettingsRule()
            SettingsRow("Allow Focus access", detail: "macOS requires Full Disk Access to read Focus changes. Enable PaperClip, then check again.") {
                Button("Open Settings…") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                        NSWorkspace.shared.open(url)
                    }
                }
                Button("Check Again") { system.refreshFocusAccess() }
            }
        } else if system.focusAccess == .unavailable {
            SettingsRule()
            SettingsRow("Focus status unavailable", detail: "PaperClip could not read your Mac’s current Focus.") {
                Button("Check Again") { system.refreshFocusAccess() }
            }
        }
    }
}
