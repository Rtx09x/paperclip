import AppKit
import SwiftUI

struct SettingsPlaybackPage: View {
    @ObservedObject var model: CompanionModel
    @ObservedObject var prefs: Preferences
    @ObservedObject var system: SystemActivities

    var body: some View {
        SettingsPage {
            SettingsPanel("Playback activity") {
                SettingsSwitch(
                    "Now Playing",
                    detail: "Show track details, artwork, and controls from your Mac’s active media session.",
                    symbol: "play.fill", tint: .pink, isOn: $prefs.localMusic
                )
                SettingsRule()
                SettingsSwitch(
                    "Live visualizer", detail: "React to this Mac’s audio. Requires system audio capture access; audio is never saved.",
                    symbol: "waveform", tint: .purple, isOn: Binding(
                        get: { model.notchPreferences.liveVisualizer == true },
                        set: { model.notchPreferences.liveVisualizer = $0 }
                    )
                )
                .disabled(!prefs.localMusic)
                if model.notchPreferences.liveVisualizer == true {
                    SettingsRule()
                    SettingsRow("System audio access", detail: "If the visualizer stays still during playback, allow PaperClip under System Audio Only Recording.") {
                        Button("Open Settings…") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                }
            }
            if prefs.localMusic {
                SettingsPanel("Compatibility") {
                    DisclosureGroup {
                        SettingsRule().padding(.vertical, 7)
                        SettingsRow("Legacy media key access", detail: playbackKeyAccessDetail) {
                            if system.systemPlaybackKeyAccess == .permissionRequired {
                                SettingsPrimaryAction(title: "Allow Access…") { system.requestSystemPlaybackAccess() }
                            } else if system.systemPlaybackKeyAccess == .unavailable {
                                SettingsPrimaryAction(title: "Retry") { system.requestSystemPlaybackAccess() }
                            }
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Legacy media keys").fontWeight(.medium)
                            Text("Use this fallback if normal playback commands don’t work.")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    .modifier(SettingsRowPadding())
                }
            }
            if prefs.localMusic || (model.link.peerName != nil && prefs.media) {
                SettingsPanel("Optional desktop fallback") {
                    SettingsRow(
                        "Music and Spotify",
                        detail: "Use these apps’ Automation interface if system-wide playback is unavailable.",
                        symbol: "music.note"
                    ) {
                        Menu("App Access") {
                            ForEach(SystemMediaSource.allCases, id: \.self) { source in
                                musicAccessOption(source)
                            }
                            Divider()
                            Button("Manage Automation Access…") {
                                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                        }
                        .fixedSize()
                    }
                }
            }
        }
    }

    private var playbackKeyAccessDetail: String {
        switch system.systemPlaybackKeyAccess {
        case .active: return "Allowed"
        case .permissionRequired: return "Allow Accessibility access for apps that need the fallback."
        case .unavailable: return "PaperClip couldn’t send legacy media keys."
        case .disabled: return "Available while the Mac session is active."
        }
    }

    @ViewBuilder
    private func musicAccessOption(_ source: SystemMediaSource) -> some View {
        switch system.mediaAccess[source] ?? .appNotRunning {
        case .available:
            Label(source.title, systemImage: "checkmark").disabled(true)
        case .appNotRunning, .disabled:
            if let application = NSWorkspace.shared.urlForApplication(withBundleIdentifier: source.rawValue) {
                Button("Open " + source.title) { NSWorkspace.shared.open(application) }
            }
        case .permissionRequired:
            Button("Allow " + source.title + " Access…") {
                Task { await system.requestMusicAccess(source: source) }
            }
        case .denied, .unavailable:
            Text(source.title).disabled(true)
        }
    }
}
