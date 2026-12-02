import Foundation

@MainActor
final class LinkHeartbeat {
    enum Status {
        case idle, checking, failed
    }

    private static let idleSeconds = 30 * 60
    private let onStatusChanged: (Status) -> Void
    private let canProbe: () -> Bool
    private let shouldProbeWhenIdle: () -> Bool
    private let onProbe: () -> Bool
    private let onTimeout: () -> Void
    private var status = Status.idle {
        didSet { if status != oldValue { onStatusChanged(status) } }
    }
    private var timer: DispatchWorkItem?
    private var probeAttempts = 0
    private(set) var lastActivity = DispatchTime.now()

    var isProbing: Bool { probeAttempts > 0 }

    init(
        onStatusChanged: @escaping (Status) -> Void,
        canProbe: @escaping () -> Bool,
        shouldProbeWhenIdle: @escaping () -> Bool,
        onProbe: @escaping () -> Bool,
        onTimeout: @escaping () -> Void
    ) {
        self.onStatusChanged = onStatusChanged
        self.canProbe = canProbe
        self.shouldProbeWhenIdle = shouldProbeWhenIdle
        self.onProbe = onProbe
        self.onTimeout = onTimeout
    }

    func reset() {
        cancelTimer()
        status = .idle
    }

    func disconnected() {
        cancelTimer()
        if status == .checking { status = .failed }
    }

    func waitForConnection() {
        guard status != .checking else { return }
        status = .checking
        schedule(after: .seconds(8))
    }

    func noteActivity(awake: Bool) {
        lastActivity = .now()
        if status == .checking || !awake { cancelTimer() }
        status = .idle
        if awake, timer == nil { schedule(after: .seconds(Self.idleSeconds)) }
    }

    func beginProbe() {
        guard canProbe() else { return }
        cancelTimer()
        status = .checking
        sendProbe()
    }

    private func sendProbe() {
        guard canProbe() else { return }
        if probeAttempts == 3 {
            probeAttempts = 0
            status = .failed
            onTimeout()
            return
        }
        probeAttempts += 1
        if onProbe() { schedule(after: .seconds(probeAttempts * 5)) }
    }

    private func cancelTimer() {
        timer?.cancel()
        timer = nil
        probeAttempts = 0
    }

    private func schedule(after delay: DispatchTimeInterval) {
        let timer = DispatchWorkItem { [weak self] in self?.timerElapsed() }
        self.timer = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: timer)
    }

    private func timerElapsed() {
        timer = nil
        if isProbing {
            sendProbe()
        } else if status == .checking, !canProbe() {
            status = .failed
        } else if shouldProbeWhenIdle() {
            let now = DispatchTime.now()
            let expired = lastActivity + .seconds(Self.idleSeconds)
            if expired <= now {
                beginProbe()
            } else {
                schedule(after: .nanoseconds(Int(expired.uptimeNanoseconds - now.uptimeNanoseconds)))
            }
        }
    }
}
