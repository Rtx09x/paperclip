import Foundation

/// A track handoff can briefly contain no item, followed by an untitled item.
/// Bridge that bounded gap without publishing a false stop/restart to the UI.
@MainActor
final class SystemMediaContinuity {
    private(set) var value: SystemMediaState?
    var onChange: ((SystemMediaState?) -> Void)?
    private let grace: Duration
    private var pending: Task<Void, Never>?
    private var latestIncomplete: SystemMediaState?

    init(grace: Duration = .milliseconds(750)) { self.grace = grace }

    func accept(_ state: SystemMediaState?) {
        if let value, !value.title.isEmpty, state?.title.isEmpty != false {
            latestIncomplete = state
            guard pending == nil else { return }
            pending = Task { [weak self] in
                guard let self else { return }
                do { try await Task.sleep(for: self.grace) } catch { return }
                self.pending = nil
                self.publish(self.latestIncomplete)
                self.latestIncomplete = nil
            }
            return
        }
        pending?.cancel()
        pending = nil
        latestIncomplete = nil
        publish(state)
    }

    func reset() {
        pending?.cancel()
        pending = nil
        latestIncomplete = nil
        value = nil
    }

    private func publish(_ state: SystemMediaState?) {
        guard value != state else { return }
        value = state
        onChange?(state)
    }

    deinit { pending?.cancel() }
}
