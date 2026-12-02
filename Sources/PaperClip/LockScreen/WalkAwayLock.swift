import AppKit
import Carbon
import Combine

@MainActor
final class WalkAwayLock: ObservableObject {
    @Published var enabled: Bool {
        didSet {
            UserDefaults.standard.set(enabled, forKey: "walkAwayLock")
            cancelCalibration()
            resetSignal()
            screenLockMonitor.setEnabled(enabled)
            onChange?()
        }
    }

    @Published private(set) var isReceiving = false
    @Published private(set) var calibration: Calibration?
    @Published private(set) var calibrationMessage: String?

    struct Calibration: Codable {
        let near: Int
        let far: Int

        var nearThreshold: Int { near - 4 }
        var farThreshold: Int { far + 3 }
    }

    private struct Signal {
        let rssi: Int
        let time: ContinuousClock.Instant
    }

    private let clock = ContinuousClock()
    private let screenLockMonitor = SystemScreenLockMonitor()
    private var signals: [Signal] = []
    private var armed = false
    private var weakSince: ContinuousClock.Instant?
    private var expiryTask: Task<Void, Never>?
    private var nearReading: Int?
    private var captureStarted: ContinuousClock.Instant?

    var onChange: (() -> Void)?

    var shouldSample: Bool { enabled && !SystemActivities.isScreenLocked }
    var needsPermission: Bool { !CGPreflightPostEventAccess() }

    init() {
        enabled = UserDefaults.standard.bool(forKey: "walkAwayLock")
        if let stored = UserDefaults.standard.data(forKey: "walkAwayCalibration"),
           let saved = try? JSONDecoder().decode(Calibration.self, from: stored),
           (-100 ... -10).contains(saved.near), (-105 ... -22).contains(saved.far), saved.near - saved.far >= 12 {
            calibration = saved
        }
        screenLockMonitor.onChange = { [weak self] locked in
            if locked { self?.cancelCalibration() }
            self?.resetSignal()
            self?.onChange?()
        }
        screenLockMonitor.setEnabled(enabled)
    }

    func requestPermission() {
        _ = CGRequestPostEventAccess()
        objectWillChange.send()
    }

    func startCalibration() {
        guard shouldSample else { return }
        nearReading = nil
        captureStarted = clock.now
        armed = false
        weakSince = nil
        calibrationMessage = "Keep your phone beside the Mac, then record the nearby signal."
    }

    func recordCalibration() {
        guard let captureStarted else { return }
        let readings = signals.filter { $0.time > captureStarted }.map(\.rssi)
        guard readings.count >= 4, let first = readings.min(), let last = readings.max(), last - first <= 10 else {
            calibrationMessage = "Hold the phone still for a few seconds, then record again."
            return
        }
        let measurement = readings.sorted()[readings.count / 2]
        guard let nearReading else {
            guard (-100 ... -10).contains(measurement) else {
                calibrationMessage = "Move the phone closer to the Mac and record the nearby signal again."
                return
            }
            self.nearReading = measurement
            self.captureStarted = clock.now
            calibrationMessage = "Move the phone to where you want the Mac to lock, then record the distant signal."
            return
        }
        guard nearReading - measurement >= 12, (-105 ... -22).contains(measurement) else {
            calibrationMessage = "The two readings are too close. Move the phone farther away and record again."
            return
        }

        let saved = Calibration(near: nearReading, far: measurement)
        calibration = saved
        UserDefaults.standard.set(try? JSONEncoder().encode(saved), forKey: "walkAwayCalibration")
        cancelCalibration()
    }

    func cancelCalibration() {
        captureStarted = nil
        nearReading = nil
        calibrationMessage = nil
        armed = false
        weakSince = nil
    }

    func forgetPhone() {
        enabled = false
        calibration = nil
        UserDefaults.standard.removeObject(forKey: "walkAwayCalibration")
    }

    func stop() {
        screenLockMonitor.setEnabled(false)
        cancelCalibration()
        resetSignal()
    }

    func resetSignal() {
        expiryTask?.cancel()
        expiryTask = nil
        signals.removeAll()
        armed = false
        weakSince = nil
        if isReceiving { isReceiving = false }
    }

    func receive(_ rssi: Int) {
        guard shouldSample else { return }
        let now = clock.now
        if let previous = signals.last, previous.time.duration(to: now) > .seconds(7) {
            resetSignal()
        }
        // The phone samples every two seconds. Extra frames cannot shorten the decision window.
        if let previous = signals.last, previous.time.duration(to: now) < .seconds(1) { return }
        signals.removeAll { $0.time.duration(to: now) > .seconds(11) }
        signals.append(Signal(rssi: rssi, time: now))
        if !isReceiving { isReceiving = true }
        expiryTask?.cancel()
        expiryTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(7)) } catch { return }
            self?.resetSignal()
        }

        guard captureStarted == nil, let calibration, let strength = medianSignal else { return }
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any],
              session[kCGSessionOnConsoleKey as String] as? Bool == true,
              session["CGSSessionScreenIsLocked"] as? Bool != true else {
            armed = false
            weakSince = nil
            return
        }
        if strength >= calibration.nearThreshold {
            armed = true
        }
        guard armed, strength <= calibration.farThreshold else {
            weakSince = nil
            return
        }
        let weakSince = self.weakSince ?? now
        self.weakSince = weakSince
        guard weakSince.duration(to: now) >= .seconds(6),
              let anyInputEvent = CGEventType(rawValue: UInt32.max),
              CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInputEvent) >= 12,
              CGPreflightPostEventAccess() else { return }
        lockScreen()
    }

    private var medianSignal: Int? {
        let readings = signals.suffix(3).map(\.rssi).sorted()
        return readings.count == 3 ? readings[1] : nil
    }

    private func lockScreen() {
        guard let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_Q), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_Q), keyDown: false) else { return }
        armed = false
        weakSince = nil
        for event in [down, up] {
            event.flags = [.maskControl, .maskCommand]
            event.post(tap: .cghidEventTap)
        }
    }
}
