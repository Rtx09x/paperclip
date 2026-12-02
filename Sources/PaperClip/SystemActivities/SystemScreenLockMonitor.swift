import Foundation

@MainActor
final class SystemScreenLockMonitor {
    var onChange: ((Bool) -> Void)?

    private var observers: [NSObjectProtocol] = []
    private var lastLocked: Bool?

    func setEnabled(_ enabled: Bool) {
        if !enabled {
            for observer in observers { DistributedNotificationCenter.default().removeObserver(observer) }
            observers.removeAll()
            lastLocked = nil
            return
        }
        guard observers.isEmpty else { return }
        let center = DistributedNotificationCenter.default()

        // loginwindow publishes these undocumented names through the public notification center.
        // Use these broadcasts for feedback only. They are not authentication signals.
        observers = [
            ("com.apple.screenIsLocked", true),
            ("com.apple.screenIsUnlocked", false)
        ].map { name, locked in
            center.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, !self.observers.isEmpty, self.lastLocked != locked else { return }
                    self.lastLocked = locked
                    self.onChange?(locked)
                }
            }
        }
    }

    deinit {
        for observer in observers { DistributedNotificationCenter.default().removeObserver(observer) }
    }
}
