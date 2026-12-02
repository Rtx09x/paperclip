import Foundation

/// Only owns expiry. Presentation replacement belongs to NotchStripTransition.
@MainActor
final class NotchTransients {
    private(set) var hud: NotchHUD?
    private(set) var completedTransfer: NotchTransfer?
    private var completionExpiry: Task<Void, Never>?
    var onDeadline: () -> Void = {}
    private var hudExpiry: Task<Void, Never>?

    func post(_ value: NotchHUD, for duration: TimeInterval) {
        hud = value
        hudExpiry?.cancel()
        hudExpiry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(min(duration, 10))) } catch { return }
            guard let self else { return }
            self.hud = nil
            self.onDeadline()
        }
    }

    func clearHUD() {
        hudExpiry?.cancel()
        hudExpiry = nil
        hud = nil
    }

    func postCompletion(_ transfer: NotchTransfer) {
        clearCompletion()
        completedTransfer = transfer
        completionExpiry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2.6)) } catch { return }
            guard let self else { return }
            self.clearCompletion()
            self.onDeadline()
        }
    }

    func clearCompletion() {
        completionExpiry?.cancel()
        completionExpiry = nil
        completedTransfer = nil
    }
}
