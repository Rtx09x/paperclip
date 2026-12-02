import AppKit
import SwiftUI

struct WelcomeView: View {
    static let windowSize = NSSize(width: 560, height: 350)

    @ObservedObject var model: CompanionModel
    @ObservedObject var link: MacLink
    @ObservedObject var preferences: Preferences
    @ObservedObject var system: SystemActivities
    var finish: () -> Void
    var pair: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 7) {
                Text("Set Up PaperClip")
                    .font(.system(size: 28, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text("Choose which features to allow. You can change access later.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 0) {
                if preferences.calendar || model.notchPreferences.enabled {
                    permissionRow("Calendar", detail: "Show upcoming events in the notch.", icon: "calendar") {
                        calendarAction
                    }
                }
                if model.notchPreferences.enabled && preferences.systemFeedback &&
                    (preferences.volumeFeedback || preferences.brightnessFeedback) {
                    Divider().padding(.horizontal, 13)
                    permissionRow("Accessibility", detail: "Show volume and brightness changes in the notch.", icon: "accessibility") {
                        hardwareKeysAction
                    }
                }
            }
            .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(.white.opacity(0.08), lineWidth: 1)
                    .allowsHitTesting(false)
            }

            Spacer(minLength: 0)
            Label("Right-click the notch anytime to open Settings.", systemImage: "cursorarrow.click.2")
                .font(.callout)
                .foregroundStyle(.secondary)

            HStack {
                if link.peerName == nil {
                    Button("Pair a Phone…", action: pair)
                }
                Spacer()
                Button("Done", action: finish)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
        }
        .padding(.horizontal, 32)
        .padding(.top, 43)
        .padding(.bottom, 25)
        .frame(width: Self.windowSize.width, height: Self.windowSize.height)
        .background {
            ZStack {
                Color(red: 0.045, green: 0.065, blue: 0.07)
                RadialGradient(
                    colors: [Color(red: 0.115, green: 0.20, blue: 0.19), .clear],
                    center: .topLeading, startRadius: 12, endRadius: 345
                )
            }
            .ignoresSafeArea()
        }
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private var calendarAction: some View {
        switch system.calendar.access {
        case .authorized:
            allowed
        case .denied:
            Button("Open Settings…") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
                    NSWorkspace.shared.open(url)
                }
            }
        case .notDetermined, .disabled:
            Button("Allow…") { Task { await model.enableNotchCalendar() } }
                .accessibilityLabel("Allow calendar access")
        }
    }

    @ViewBuilder
    private var hardwareKeysAction: some View {
        switch system.nativeHUDKeyAccess {
        case .active:
            allowed
        case .disabled:
            Button("Enable…", action: model.enableHardwareKeyReplacement)
                .accessibilityLabel("Enable volume and brightness overlays")
        case .permissionRequired:
            Button("Open Settings…", action: model.enableHardwareKeyReplacement)
                .accessibilityLabel("Open Accessibility settings")
        case .unavailable:
            Button("Retry", action: model.enableHardwareKeyReplacement)
                .accessibilityLabel("Retry volume and brightness overlays")
        }
    }

    private var allowed: some View {
        Label("Allowed", systemImage: "checkmark.circle.fill")
            .font(.callout.weight(.medium))
            .foregroundStyle(notchMint)
    }

    private func permissionRow(
        _ title: String, detail: String, icon: String, @ViewBuilder action: () -> some View
    ) -> some View {
        HStack(spacing: 11) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(notchMint)
                .frame(width: 29, height: 29)
                .background(.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 7))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.callout.weight(.semibold))
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)

            Spacer(minLength: 8)
            action().fixedSize()
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 12)
    }
}
