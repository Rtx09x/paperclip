import AppKit

@MainActor
final class FindSound {
    private var audio: NSSound?
    private var timeout: Task<Void, Never>?
    var onStopped: (() -> Void)?

    func start(path: String?, volume: Double = 1, untilStopped: Bool = false) {
        stop()
        audio = path.flatMap { NSSound(contentsOfFile: $0, byReference: true) } ?? NSSound(named: "Sosumi")
        audio?.volume = Float(min(1, max(0, volume)))
        audio?.loops = true
        if audio?.play() != true && volume > 0 { NSSound.beep() }
        guard !untilStopped else { return }
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(30))
            if !Task.isCancelled { self?.stop() }
        }
    }

    func stop() {
        timeout?.cancel()
        timeout = nil
        audio?.stop()
        audio = nil
        onStopped?()
    }
}
