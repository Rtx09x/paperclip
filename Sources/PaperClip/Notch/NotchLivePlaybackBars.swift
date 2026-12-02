import AppKit
import Combine
import QuartzCore
import SwiftUI

/// Audio updates change five compositor layers, not the SwiftUI view hierarchy.
struct NotchLivePlaybackBars: NSViewRepresentable {
    let monitor: SystemAudioLevelMonitor
    let moving: Bool
    let tint: Color

    func makeNSView(context: Context) -> PlaybackBarsView { PlaybackBarsView() }

    func updateNSView(_ view: PlaybackBarsView, context: Context) {
        view.configure(monitor: monitor, moving: moving, color: NSColor(tint))
    }

    static func dismantleNSView(_ view: PlaybackBarsView, coordinator: ()) {
        view.stop()
    }
}

@MainActor
final class PlaybackBarsView: NSView {
    private let bars = (0..<5).map { _ in CALayer() }
    private weak var monitor: SystemAudioLevelMonitor?
    private var observation: AnyCancellable?
    private var levels = SystemAudioLevelMonitor.restingLevels
    private var moving = false
    private var color = NSColor.white

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for bar in bars {
            bar.cornerRadius = 0.9
            layer?.addSublayer(bar)
        }
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }

    func configure(monitor: SystemAudioLevelMonitor, moving: Bool, color: NSColor) {
        let reconnect = self.monitor !== monitor || self.moving != moving
        let recolor = reconnect || self.color != color
        self.monitor = monitor
        self.moving = moving
        self.color = color
        if recolor {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for bar in bars { bar.backgroundColor = color.withAlphaComponent(moving ? 1 : 0.45).cgColor }
            CATransaction.commit()
        }
        guard reconnect else { return }
        observation = nil
        if moving {
            // The monitor publishes only on the main actor, at most 30 times/second.
            observation = monitor.$levels.sink { [weak self] levels in
                MainActor.assumeIsolated { self?.setLevels(levels) }
            }
        } else {
            setLevels(SystemAudioLevelMonitor.restingLevels, animated: false)
        }
    }

    func stop() {
        observation = nil
        monitor = nil
        for bar in bars { bar.removeAllAnimations() }
    }

    override func layout() {
        super.layout()
        setLevels(levels, animated: false)
    }

    private func setLevels(_ levels: [Double], animated: Bool = true) {
        self.levels = levels
        CATransaction.begin()
        CATransaction.setDisableActions(!animated || !moving || window == nil)
        CATransaction.setAnimationDuration(0.06)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .linear))
        for (index, bar) in bars.enumerated() {
            let level = levels.indices.contains(index) ? min(1, max(0, levels[index])) : 0
            let height = 3 + 14 * level
            // Subpixel audio changes cannot move a bar on this screen.
            let scale = window?.backingScaleFactor ?? 2
            let roundedHeight = (height * scale).rounded() / scale
            if bar.bounds.height != roundedHeight {
                bar.bounds = CGRect(x: 0, y: 0, width: 1.8, height: roundedHeight)
            }
            let position = CGPoint(x: (bounds.width - 17.8) / 2 + 0.9 + Double(index) * 4,
                                   y: bounds.height / 2)
            if bar.position != position { bar.position = position }
        }
        CATransaction.commit()
    }
}
