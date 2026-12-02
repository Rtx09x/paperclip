import AppKit

@MainActor
final class SystemHourlyChime {
    private var timer: Timer?
    private var sound: NSSound?
    private var clockObserver: NSObjectProtocol?
    private var timeZoneObserver: NSObjectProtocol?

    func setEnabled(_ enabled: Bool) {
        guard enabled != (timer != nil) else { return }
        if enabled {
            let center = NotificationCenter.default
            clockObserver = center.addObserver(forName: .NSSystemClockDidChange, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.schedule() }
            }
            timeZoneObserver = center.addObserver(forName: .NSSystemTimeZoneDidChange, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.schedule() }
            }
            schedule()
        } else {
            timer?.invalidate()
            timer = nil
            if let clockObserver { NotificationCenter.default.removeObserver(clockObserver) }
            if let timeZoneObserver { NotificationCenter.default.removeObserver(timeZoneObserver) }
            clockObserver = nil
            timeZoneObserver = nil
            sound?.stop()
            sound = nil
        }
    }

    private func schedule() {
        timer?.invalidate()
        let date = Self.nextHour(after: .now)
        let timer = Timer(fire: date, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.ring(at: date)
                self?.schedule()
            }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    static func nextHour(after date: Date, calendar: Calendar = .autoupdatingCurrent) -> Date {
        calendar.dateInterval(of: .hour, for: date)?.end ?? date.addingTimeInterval(3600)
    }

    private func ring(at date: Date) {
        // A timer that became due while asleep must not chime after wake.
        guard abs(date.timeIntervalSinceNow) < 5, !SystemActivities.isScreenLocked else { return }
        sound = NSSound(named: "Glass")?.copy() as? NSSound
        sound?.play()
    }

    deinit {
        timer?.invalidate()
        if let clockObserver { NotificationCenter.default.removeObserver(clockObserver) }
        if let timeZoneObserver { NotificationCenter.default.removeObserver(timeZoneObserver) }
    }
}
