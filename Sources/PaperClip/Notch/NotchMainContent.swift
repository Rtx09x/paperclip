import SwiftUI

struct NotchMainContent: View {
    let snapshot: NotchSnapshot
    let preferences: NotchPreferences
    let actions: NotchActions
    @ObservedObject var timer: NotchTimer
    let openTimer: () -> Void
    let showsInlineBattery: Bool

    private var visibleTiles: [NotchMainTile] {
        let selected = preferences.mainTiles ?? NotchMainTile.defaults
        return NotchMainTile.allCases.filter { tile in
            tile.appears(for: snapshot) && (selected.contains(tile) || (tile == .timer && timer.phase != .ready))
        }
    }

    private var tint: Color { (preferences.mainTileTint ?? .mint).tileColor }

    var body: some View {
        let battery = NotchMainBattery(snapshot: snapshot)
        let tiles = visibleTiles
        VStack(spacing: 8) {
            if showsInlineBattery && (snapshot.hasPhone || battery.hasReading) {
                HStack(spacing: 9) {
                    if snapshot.hasPhone { NotchPhoneStatus(snapshot: snapshot) }
                    Spacer(minLength: 4)
                    if showsInlineBattery { battery }
                }
            }

            if tiles.isEmpty {
                Text("Choose quick tiles in Settings")
                    .font(.system(size: 11))
                    .foregroundStyle(notchSecondary)
                    .frame(maxWidth: .infinity, minHeight: 44)
            } else {
                let columnCount = min(4, tiles.count)
                let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: columnCount)
                LazyVGrid(columns: columns, spacing: 6) {
                    ForEach(tiles) { tile in
                        control(tile, height: tiles.count > 4 ? 37 : 45)
                    }
                }
                .frame(maxWidth: CGFloat(columnCount) * 70)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Main")
    }

    @ViewBuilder
    private func control(_ item: NotchMainTile, height: CGFloat) -> some View {
        switch item {
        case .timer:
            tile(item.rawValue, "timer", height: height, active: timer.phase != .ready, action: openTimer) {
                if timer.phase != .ready {
                    NotchTimerReadout(timer: timer).font(.system(size: 10, weight: .medium))
                }
            }
        case .keepAwake:
            let active = snapshot.keepAwakeActive
            let failed = snapshot.keepAwakeRequested && !active
            tile(item.rawValue, active ? "cup.and.saucer.fill" : "cup.and.saucer",
                 height: height, active: active,
                 help: failed ? "Couldn’t prevent idle sleep" : active ? "Allow idle sleep" : "Prevent idle sleep",
                 action: actions.toggleKeepAwake)
                .accessibilityValue(active ? "On" : failed ? "Couldn’t activate" : "Off")
        case .downloads:
            tile(item.rawValue, "arrow.down.to.line", height: height,
                 help: "Open Downloads in Finder", action: actions.openDownloads)
        case .pairPhone:
            tile(item.rawValue, "iphone", height: height, action: actions.devices)
        case .sendFile:
            tile(item.rawValue, "paperclip", height: height, action: actions.chooseFiles)
        case .ringPhone:
            tile(snapshot.ringing ? "Stop ringing" : item.rawValue, snapshot.ringing ? "stop.fill" : "bell",
                 height: height, available: snapshot.connected || snapshot.ringing, active: snapshot.ringing,
                 action: actions.ring)
        case .openLink:
            tile(item.rawValue, "link", height: height, available: snapshot.connected, action: actions.link)
        case .takePhoto:
            tile(item.rawValue, "camera", height: height, available: snapshot.canTakePhoto,
                 help: snapshot.phoneUsesBluetooth && !snapshot.canTakePhoto
                    ? "Update PaperClip on Android or connect over Wi-Fi" : nil,
                 action: actions.photo)
        case .legacyCamera:
            EmptyView()
        }
    }

    private func tile(_ title: String, _ symbol: String, height: CGFloat, available: Bool = true,
                      active: Bool = false, help: String? = nil,
                      action: @escaping () -> Void) -> some View {
        tile(title, symbol, height: height, available: available, active: active, help: help, action: action) {
            EmptyView()
        }
    }

    private func tile<Status: View>(_ title: String, _ symbol: String, height: CGFloat, available: Bool = true,
                                    active: Bool = false, help: String? = nil,
                                    action: @escaping () -> Void, @ViewBuilder status: () -> Status) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9)
        let iconTint = active && (preferences.mainTileTint ?? .mint) == .neutral ? notchMint : tint
        return Button(action: action) {
            VStack(spacing: 3) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 3) {
                        PaperClipMark.symbol(symbol, size: 14)
                        status().fixedSize()
                    }
                    PaperClipMark.symbol(symbol, size: 14)
                }
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(iconTint)
                .frame(height: 17)
                Text(title)
                    .font(.system(size: 9, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .foregroundStyle(.white.opacity(0.82))
            }
            .padding(.horizontal, 3)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(iconTint.opacity(active ? 0.19 : 0.08), in: shape)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .help(help ?? title)
        .disabled(!available)
        .opacity(available ? 1 : 0.43)
    }
}

extension NotchPreferences.MainTileTint {
    var tileColor: Color {
        switch self {
        case .neutral: return .white.opacity(0.90)
        case .mint: return notchMint
        case .blue: return Color(red: 0.59, green: 0.77, blue: 1)
        case .lavender: return Color(red: 0.78, green: 0.68, blue: 1)
        case .rose: return Color(red: 1, green: 0.67, blue: 0.76)
        }
    }
}
