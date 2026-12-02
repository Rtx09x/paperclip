import Foundation

/// A strip replaces its contents only at its narrow point. Value updates within
/// one activity (volume, elapsed time, transfer bytes) remain continuous.
@MainActor
final class NotchStripTransition {
    struct Content: Equatable {
        let activity: NotchActivity
        var focusSymbol: String?

        var identity: String {
            switch activity {
            case .media(let media): return "media|\(media.source)|\(media.title)|\(focusSymbol ?? "")"
            case .hud(let hud):
                if hud.isCapsLock { return "hud|capsLock" }
                switch hud.id {
                case "screenLocked", "screenUnlocked": return "hud|screenLock"
                case "charging", "powerConnected", "powerDisconnected": return "hud|powerConnection"
                default: return "hud|\(hud.id)"
                }
            case .call(let call): return "call|\(call.id)|\(call.state)"
            case .transfer(let transfer): return "transfer|\(transfer.id)"
            case .calendar(let calendar): return "calendar|\(Calendar.current.startOfDay(for: calendar.selectedDay))"
            case .quiet: return "quiet"
            case .main: return "main"
            case .timer: return "timer"
            case .drop: return "drop"
            }
        }
    }

    private(set) var presented: Content?
    private(set) var retracting = false
    var switching: Bool { task != nil }
    private(set) var retainsCorners = false
    var onChange: () -> Void = {}
    private var pending: Content?
    private var task: Task<Void, Never>?

    func update(_ content: Content, animated: Bool) {
        guard animated else { reset(to: content); return }
        pending = content
        if task != nil {
            if !retracting, presented?.identity == content.identity { presented = content }
            return
        }
        guard let previous = presented else { presented = content; return }
        guard previous.identity != content.identity else { presented = content; return }
        // Starting from the bare notch already provides the closed half.
        guard previous.activity != .quiet else { presented = content; return }
        retracting = true
        retainsCorners = content.activity != .quiet
        task = Task { [weak self] in
            let leg = Duration.seconds(NotchDesign.stripTransitionDuration / NotchDesign.speed + 0.02)
            do { try await Task.sleep(for: leg) } catch { return }
            guard let self, let next = self.pending else { return }
            self.presented = next
            self.retracting = false
            self.onChange()
            do { try await Task.sleep(for: leg) } catch { return }
            self.task = nil
            self.retainsCorners = false
            if let pending = self.pending { self.update(pending, animated: true) }
            self.onChange()
        }
    }

    func reset(to content: Content? = nil) {
        task?.cancel()
        task = nil
        pending = content
        presented = content
        retracting = false
        retainsCorners = false
    }
}
