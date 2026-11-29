import Foundation

@MainActor
final class TransferChannel {
    typealias Send = ([String: Any], @escaping (Bool) -> Void) -> Void

    private struct Frame {
        let message: [String: Any]
        let completion: ((Bool) -> Void)?
    }

    private let send: Send
    private var queue: [Frame] = []
    private var sending = false
    private var generation = 0

    init(send: @escaping Send) {
        self.send = send
    }

    func enqueue(_ message: [String: Any], completion: ((Bool) -> Void)?) {
        queue.append(Frame(message: message, completion: completion))
        flush()
    }

    func reset() {
        generation += 1
        queue.removeAll()
        sending = false
    }

    private func flush() {
        guard !sending, let next = queue.first else { return }
        sending = true
        let generation = self.generation
        send(next.message) { [weak self] sent in
            Task { @MainActor in
                guard let self, self.generation == generation else { return }
                if sent {
                    self.queue.removeFirst()
                    self.sending = false
                    next.completion?(true)
                } else {
                    // Other feature traffic can temporarily fill the link's bounded queue.
                    try? await Task.sleep(for: .milliseconds(100))
                    guard self.generation == generation else { return }
                    self.sending = false
                }
                self.flush()
            }
        }
    }
}
