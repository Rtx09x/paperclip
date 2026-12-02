import SwiftUI

struct NotchBattery: View {
    let level: Int
    let charging: Bool
    var deviceLabel = "Phone"
    var percentageSize: CGFloat = 10
    var showsPercentage = true
    var tint: Color? = nil

    var body: some View {
        HStack(spacing: 4) {
            if showsPercentage {
                Text("\(level)%").monospacedDigit()
            }
            HStack(spacing: 1) {
                let bodyShape = RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                bodyShape.fill(.foreground.opacity(0.20))
                    .overlay(alignment: .leading) {
                        Rectangle().fill(.foreground)
                            .frame(width: 22 * CGFloat(min(100, max(0, level))) / 100)
                    }
                    .clipShape(bodyShape)
                    .frame(width: 22, height: 11)
                Capsule().fill(.foreground.opacity(0.45)).frame(width: 1.5, height: 4)
            }
        }
        .font(.system(size: percentageSize, weight: .semibold))
        .fixedSize()
        .foregroundStyle(tint ?? (charging ? Color.green : .white))
        .accessibilityLabel("\(deviceLabel) battery \(level) percent\(charging ? ", charging" : "")")
    }


}

struct NotchMainBattery: View {
    let snapshot: NotchSnapshot

    var hasReading: Bool { (snapshot.hasPhone && snapshot.battery != nil) || snapshot.macBattery != nil }

    var body: some View {
        if snapshot.hasPhone, let level = snapshot.battery {
            NotchBattery(level: level, charging: snapshot.charging, percentageSize: 12)
                .help(snapshot.connected ? "Phone battery" : "Last reported phone battery")
        } else if let level = snapshot.macBattery {
            NotchBattery(level: level, charging: snapshot.macCharging, deviceLabel: "Mac", percentageSize: 12, tint: snapshot.macOnACPower ? .green : .yellow)
                .help("Mac battery")
        }
    }
}

struct NotchPhoneStatus: View {
    let snapshot: NotchSnapshot

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "iphone")
            Image(systemName: "wifi")
                .opacity(snapshot.connected && snapshot.phoneUsesBluetooth ? 0.32 : 1)
            Path { path in
                path.move(to: CGPoint(x: 0, y: 3))
                path.addLines([CGPoint(x: 7, y: 9), CGPoint(x: 3, y: 12),
                               CGPoint(x: 3, y: 0), CGPoint(x: 7, y: 3), CGPoint(x: 0, y: 9)])
            }
            .stroke(style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
            .frame(width: 7, height: 12)
            .foregroundStyle(snapshot.connected && snapshot.phoneUsesBluetooth ? Color.blue : .white)
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(.white)
        .accessibilityElement(children: .ignore)
        .opacity(snapshot.connected ? 1 : 0.32)
        .accessibilityLabel([snapshot.deviceName, snapshot.connectionStatus].compactMap { $0 }.joined(separator: ", "))
    }
}
