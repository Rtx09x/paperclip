import AppKit

/// Checks the hover boundary on movement, with one cancellable departure delay.
/// Keeping a panel open under a stationary pointer causes no timer wakeups.
@MainActor
final class NotchPointerExitMonitor {
    private let isInside: () -> Bool
    private let onExit: () -> Void
    private var localMonitor: Any?
    private var globalMonitor: Any?
    private var departure: Task<Void, Never>?

    init(isInside: @escaping () -> Bool, onExit: @escaping () -> Void) {
        self.isInside = isInside
        self.onExit = onExit
        let movement: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: movement) { [weak self] event in
            self?.check()
            return event
        }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: movement) { [weak self] _ in
            self?.check()
        }
    }

    func check() {
        if isInside() {
            departure?.cancel()
            departure = nil
            return
        }
        guard departure == nil else { return }
        departure = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(48)) } catch { return }
            guard let self else { return }
            self.departure = nil
            if !self.isInside() { self.onExit() }
        }
    }

    func stop() {
        departure?.cancel()
        departure = nil
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        localMonitor = nil
        globalMonitor = nil
    }

    deinit {
        departure?.cancel()
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
    }
}
