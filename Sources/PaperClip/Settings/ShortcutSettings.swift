import AppKit
import SwiftUI

struct ShortcutSettings: View {
    @ObservedObject var prefs: Preferences

    private var metadataAvailable: Bool {
        Bundle.main.url(forResource: "extract", withExtension: "actionsdata", subdirectory: "Metadata.appintents") != nil
    }

    var body: some View {
        SettingsPage {
            SettingsPanel {
                SettingsSwitch("Allow phone actions", symbol: "square.on.square", isOn: $prefs.shortcutsEnabled)
                SettingsRule()
                SettingsRow(
                    "Create a shortcut",
                    detail: metadataAvailable
                        ? "Add a PaperClip action in Shortcuts, then ask Siri to run the shortcut by name."
                        : "This build needs Xcode’s Shortcuts metadata to make PaperClip actions available in Shortcuts.",
                    symbol: "sparkle"
                ) {
                    if metadataAvailable {
                        Button("Open Shortcuts") {
                            if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.shortcuts") {
                                NSWorkspace.shared.open(app)
                            }
                        }
                    }
                }
            }
            SettingsPanel("Phone actions") {
                ForEach(CompanionShortcutAction.allCases, id: \.self) { action in
                    if action != .ring { SettingsRule() }
                    SettingsSwitch(action.title, symbol: action.symbol, isOn: permission(for: action))
                }
            }
            .disabled(!prefs.shortcutsEnabled)
        }
    }

    private func permission(for action: CompanionShortcutAction) -> Binding<Bool> {
        Binding {
            !prefs.disabledShortcutActions.contains(action.rawValue)
        } set: { allowed in
            var disabled = prefs.disabledShortcutActions.filter { $0 != action.rawValue }
            if !allowed { disabled.append(action.rawValue) }
            prefs.disabledShortcutActions = disabled
        }
    }
}
