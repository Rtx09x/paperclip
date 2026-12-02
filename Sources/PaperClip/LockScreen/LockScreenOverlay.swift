import AppKit
import Combine
import SwiftUI

enum LockScreenCardStyle: String, CaseIterable {
    case glass, frosted, clear

    var title: String { rawValue.capitalized }
}

@MainActor
final class LockScreenOverlay {
    var onVisibilityChanged: ((Bool) -> Void)?
    static var isSupported: Bool { LockScreenSpace.isSupported }

    private var card: LockScreenCard?
    private var panel: LockScreenPanel?
    private var space: LockScreenSpace?
    private var isVisible = false
    private var screensSleeping = false
    private var observers: Set<AnyCancellable> = []
    private var wakeTask: Task<Void, Never>?

    func present(locked: Bool, media: SystemMediaState?, weather: WeatherDisplay?,
                 style: LockScreenCardStyle = .glass) {
        guard locked, Self.isSupported, SystemActivities.isScreenLocked else {
            stop()
            return
        }
        let card = LockScreenCard(media: media, weather: weather, style: style)
        guard card.hasContent else {
            stop()
            return
        }
        let changesContent = self.card != card
        self.card = card
        observeDisplays()
        reconcile(changesContent: changesContent)
    }

    func stop() {
        observers.removeAll()
        wakeTask?.cancel()
        wakeTask = nil
        card = nil
        screensSleeping = false
        closePanel()
    }

    private func observeDisplays() {
        guard observers.isEmpty else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.publisher(for: NSWorkspace.screensDidSleepNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.screensSleeping = true
                self?.wakeTask?.cancel()
                self?.closePanel()
            }
            .store(in: &observers)
        workspace.publisher(for: NSWorkspace.screensDidWakeNotification)
            .merge(with: NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification))
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.displaysChanged() }
            .store(in: &observers)
    }

    private func displaysChanged() {
        screensSleeping = false
        wakeTask?.cancel()
        reconcile(reassertSpace: true)
        guard card != nil else { return }

        // loginwindow can rebuild visible spaces after the wake notification.
        // Reapply this window's placement on a short, bounded wake schedule.
        wakeTask = Task { [weak self] in
            for delay in [Duration.milliseconds(180), .milliseconds(550), .milliseconds(850)] {
                do { try await Task.sleep(for: delay) } catch { return }
                self?.reconcile(reassertSpace: true)
            }
        }
    }

    private func reconcile(changesContent: Bool = false, reassertSpace: Bool = false) {
        guard let card else { return }
        guard SystemActivities.isScreenLocked else {
            stop()
            return
        }
        guard !screensSleeping, let screen = Self.awakeScreen, let frame = card.frame(on: screen) else {
            closePanel()
            return
        }

        if let panel, let space {
            if changesContent, let host = panel.contentView as? NSHostingView<LockScreenCard> {
                host.rootView = card
            }
            if panel.frame != frame { panel.setFrame(frame, display: true) }
            if reassertSpace {
                guard space.show(panel) else {
                    closePanel()
                    return
                }
                panel.orderFrontRegardless()
            }
            return
        }

        let panel = LockScreenPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                    backing: .buffered, defer: false)
        panel.title = "PaperClip Lock Screen"
        panel.identifier = NSUserInterfaceItemIdentifier("paperclip.lockScreen")
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isExcludedFromWindowsMenu = true
        panel.animationBehavior = .none
        panel.sharingType = .none
        panel.contentView = NSHostingView(rootView: card)

        guard let space = LockScreenSpace(), space.show(panel), SystemActivities.isScreenLocked else {
            panel.close()
            return
        }
        self.space = space
        self.panel = panel
        panel.orderFrontRegardless()
        setVisible(true)
    }

    private static var awakeScreen: NSScreen? {
        let awake = NSScreen.screens.filter { screen in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else {
                return false
            }
            return CGDisplayIsActive(id) != 0 && CGDisplayIsAsleep(id) == 0
        }
        return awake.first { screen in
            screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID == CGMainDisplayID()
        } ?? awake.first
    }

    private func closePanel() {
        panel?.orderOut(nil)
        panel?.close()
        panel = nil
        space = nil
        setVisible(false)
    }

    private func setVisible(_ visible: Bool) {
        guard isVisible != visible else { return }
        isVisible = visible
        onVisibilityChanged?(visible)
    }
}

private final class LockScreenPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private struct LockScreenCard: View, Equatable {
    var media: SystemMediaState?
    var weather: WeatherDisplay?
    var style: LockScreenCardStyle
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.media == rhs.media && lhs.weather == rhs.weather && lhs.style == rhs.style
    }

    var hasContent: Bool { media != nil || weather != nil }

    func frame(on screen: NSScreen) -> NSRect? {
        let bounds = screen.frame
        let width = min(320, bounds.width / 2 - 68)
        let height: CGFloat = media == nil ? 62 : weather == nil ? 68 : 112
        guard width >= 200, bounds.height * 0.28 > height else { return nil }
        return NSRect(x: bounds.minX + 28, y: bounds.midY - height / 2, width: width, height: height).integral
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 22)
        Group {
            if reduceTransparency {
                contents.background(.black.opacity(0.93), in: shape)
            } else {
                switch style {
                case .glass:
                    contents.background(.black.opacity(0.42), in: shape)
                        .notchGlass(shape: shape, interactive: false)
                case .frosted:
                    contents.background {
                        shape.fill(.regularMaterial).overlay { shape.fill(.black.opacity(0.36)) }
                    }
                case .clear:
                    contents.background(.black.opacity(0.24), in: shape)
                        .shadow(color: .black.opacity(0.65), radius: 2, y: 1)
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .allowsHitTesting(false)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("PaperClip")
    }

    private var contents: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let media {
                mediaRow(media)
            }
            if let weather {
                if media != nil { Divider().overlay(.white.opacity(0.09)) }
                Label {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(weather.caption)
                            .font(.system(size: 12, weight: .medium))
                            .lineLimit(1)
                        Text(weather.conditions == nil ? weather.city : "\(weather.city) · Open-Meteo")
                            .font(.system(size: 10))
                            .foregroundStyle(.white.opacity(0.66))
                            .lineLimit(1)
                    }
                } icon: {
                    Image(systemName: "thermometer.medium")
                        .font(.system(size: 12, weight: .medium))
                        .accessibilityHidden(true)
                }
                .foregroundStyle(.white.opacity(0.8))
            }
        }
        .padding(.horizontal, 13)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func mediaRow(_ media: SystemMediaState) -> some View {
        HStack(spacing: 10) {
            NotchArtwork(data: media.artwork, playing: media.playing, size: 36,
                         sourceBundleIdentifier: media.sourceBundleIdentifier)
            VStack(alignment: .leading, spacing: 3) {
                Text(media.title.isEmpty ? media.source : media.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(media.artist.isEmpty && !media.title.isEmpty ? media.source : media.artist)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if media.playbackStateKnown {
                Text(media.playing ? "Playing" : "Paused")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.65))
                    .fixedSize()
            }
        }
    }
}
