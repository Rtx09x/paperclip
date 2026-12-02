import AppKit
import Combine

@MainActor
final class NotchTimer: ObservableObject {
    enum Phase: Equatable {
        case ready, running, paused, finished
    }

    static let durationRange = 1...180

    @Published private(set) var phase: Phase = .ready
    @Published private(set) var minutes = 5

    private let clock = ContinuousClock()
    private var deadline: ContinuousClock.Instant?
    private var pausedRemaining: Duration = .zero
    private var completionTask: Task<Void, Never>?
    private var sound: NSSound?

    var remainingSeconds: Int {
        let remaining: Duration
        switch phase {
        case .ready: return minutes * 60
        case .running: remaining = deadline.map { max(.zero, clock.now.duration(to: $0)) } ?? .zero
        case .paused: remaining = pausedRemaining
        case .finished: return 0
        }
        let parts = remaining.components
        return Int(parts.seconds) + (parts.attoseconds > 0 ? 1 : 0)
    }

    @discardableResult
    func setMinutes(_ value: Int) -> Bool {
        let selection = min(Self.durationRange.upperBound, max(Self.durationRange.lowerBound, value))
        guard phase == .ready, selection != minutes else { return false }
        minutes = selection
        return true
    }

    func start() {
        guard phase == .ready else { return }
        run(for: .seconds(minutes * 60))
    }

    func pause() {
        guard phase == .running, let deadline else { return }
        let remaining = clock.now.duration(to: deadline)
        guard remaining > .zero else { finish(); return }
        clearDeadline()
        pausedRemaining = remaining
        phase = .paused
    }

    func resume() {
        guard phase == .paused else { return }
        run(for: pausedRemaining)
    }

    func cancel() {
        guard phase != .ready else { return }
        clearDeadline()
        sound?.stop()
        sound = nil
        pausedRemaining = .zero
        phase = .ready
    }

    private func run(for remaining: Duration) {
        clearDeadline()
        pausedRemaining = .zero
        // ContinuousClock measures elapsed time through sleep and ignores wall clock edits.
        let deadline = clock.now.advanced(by: remaining)
        self.deadline = deadline
        completionTask = Task { [weak self, clock] in
            do {
                try await clock.sleep(until: deadline, tolerance: .milliseconds(50))
                guard !Task.isCancelled else { return }
                self?.finish()
            } catch {
                // A paused or cancelled timer has no pending completion.
            }
        }
        phase = .running
    }

    private func finish() {
        guard phase == .running else { return }
        clearDeadline()
        sound = NSSound(named: "Glass")?.copy() as? NSSound
        if sound?.play() != true { NSSound.beep() }
        phase = .finished
    }

    private func clearDeadline() {
        completionTask?.cancel()
        completionTask = nil
        deadline = nil
    }

    deinit { completionTask?.cancel() }
}
