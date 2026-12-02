import AppKit

@MainActor
final class SystemCapsLockMonitor {
    var onChange: ((Bool) -> Void)?

    private var monitors: [Any] = []
    private var timer: Timer?
    private var enabled = false
    private var capsLockOn = false

    func setEnabled(_ enabled: Bool) {
        guard enabled != self.enabled else { return }
        self.enabled = enabled
        capsLockOn = NSEvent.modifierFlags.contains(.capsLock)
        if enabled { refreshAccess() } else { clearObservation() }
    }

    func refreshAccess() {
        guard enabled else { return }
        let trusted = AXIsProcessTrusted()
        if !trusted && !monitors.isEmpty { clearObservation() }
        if trusted,
           monitors.isEmpty,
           let global = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: { [weak self] event in
               MainActor.assumeIsolated { self?.update(event.modifierFlags) }
           }) {
            clearObservation()
            monitors.append(global)
            if let local = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { [weak self] event in
                MainActor.assumeIsolated { self?.update(event.modifierFlags) }
                return event
            }) {
                monitors.append(local)
            }
        }

        guard monitors.isEmpty, timer == nil else { return }
        // Lock-state sampling keeps the opt-in working without Accessibility access.
        let timer = Timer(timeInterval: 0.24, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.update(NSEvent.modifierFlags) }
        }
        timer.tolerance = 0.07
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func clearObservation() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        timer?.invalidate()
        timer = nil
    }

    deinit {
        monitors.forEach(NSEvent.removeMonitor)
        timer?.invalidate()
    }

    private func update(_ flags: NSEvent.ModifierFlags) {
        guard enabled else { return }
        let current = flags.contains(.capsLock)
        guard current != capsLockOn else { return }
        capsLockOn = current
        onChange?(current)
    }
}
