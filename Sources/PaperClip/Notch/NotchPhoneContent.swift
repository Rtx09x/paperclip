import SwiftUI

struct NotchBattery: View {
    let level: Int
    let charging: Bool

    var body: some View {
        HStack(spacing: 4) {
            Text("\(level)%")
                .monospacedDigit()
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
        }
        .font(.system(size: 10, weight: .semibold))
        .foregroundStyle(charging ? notchMint : .white.opacity(0.82))
        .accessibilityLabel("Phone battery \(level) percent\(charging ? ", charging" : "")")
    }

    private var symbol: String {
        if charging { return "battery.100percent.bolt" }
        switch level {
        case 0...10: return "battery.0percent"
        case 11...35: return "battery.25percent"
        case 36...60: return "battery.50percent"
        case 61...85: return "battery.75percent"
        default: return "battery.100percent"
        }
    }
}

struct NotchPhoneSummary: View {
    let snapshot: NotchSnapshot
    let showBattery: Bool

    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: "iphone")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(.white.opacity(0.94))
                .frame(width: 34, height: 34)
                .background(.white.opacity(0.07), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(snapshot.deviceName ?? "No phone paired")
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                HStack(spacing: 5) {
                    Circle().fill(snapshot.connected ? notchMint : .white.opacity(0.35))
                        .frame(width: 4, height: 4)
                        .accessibilityHidden(true)
                    Text(snapshot.connected ? "Connected" : snapshot.deviceName == nil ? "Right-click to open Settings" : "Waiting for phone")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(notchSecondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if showBattery, let level = snapshot.battery {
                NotchBattery(level: level, charging: snapshot.charging)
            }
        }
    }
}

struct NotchPhoneActions: View {
    let snapshot: NotchSnapshot
    let actions: NotchActions

    var body: some View {
        controls.accessibilityElement(children: .contain)
            .accessibilityLabel("Phone controls")
    }

    private var controls: some View {
        HStack(spacing: 5) {
            tile("Send file", "paperclip", action: actions.chooseFiles)
            tile(snapshot.ringing ? "Stop ringing" : "Ring phone",
                 snapshot.ringing ? "stop.fill" : "bell", action: actions.ring)
            tile("Open link", "link", action: actions.link)
            tile("Take photo", "camera", action: actions.photo)
            if snapshot.webcamAvailable {
                tile("Use camera", "video", action: actions.camera)
            }
        }
    }

    private func tile(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .medium))
                    .frame(height: 17)
                Text(title)
                    .font(.system(size: 9, weight: .medium))
                    .lineLimit(1)
                    .foregroundStyle(.white.opacity(0.78))
            }
            .frame(maxWidth: .infinity, minHeight: 42)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .help(title)
        .disabled(!snapshot.connected)
        .opacity(snapshot.connected ? 1 : 0.43)
    }
}
