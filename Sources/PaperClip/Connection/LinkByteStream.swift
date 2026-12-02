import Foundation
import Network

@MainActor
protocol LinkByteStream: AnyObject {
    func start(whenReady: @escaping () -> Void, onClose: @escaping () -> Void)
    func readExactly(_ count: Int, receive: @escaping (Data?) -> Void)
    func write(_ data: Data, completion: @escaping (Bool) -> Void)
    func close()
}

@MainActor
final class LinkTCPStream: LinkByteStream {
    private let connection: NWConnection
    private(set) var localIPv4Address: String?

    init(_ connection: NWConnection) {
        self.connection = connection
    }

    func start(whenReady: @escaping () -> Void, onClose: @escaping () -> Void) {
        connection.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                switch state {
                case .ready:
                    if case let .hostPort(host, _)? = self?.connection.currentPath?.localEndpoint,
                       case let .ipv4(address) = host {
                        self?.localIPv4Address = address.debugDescription
                    }
                    whenReady()
                case .failed, .cancelled: onClose()
                default: break
                }
            }
        }
        connection.start(queue: .main)
    }

    func readExactly(_ count: Int, receive: @escaping (Data?) -> Void) {
        connection.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, error in
            MainActor.assumeIsolated {
                receive(error == nil && data?.count == count ? data : nil)
            }
        }
    }

    func write(_ data: Data, completion: @escaping (Bool) -> Void) {
        connection.send(content: data, completion: .contentProcessed { error in
            MainActor.assumeIsolated { completion(error == nil) }
        })
    }

    func close() {
        connection.stateUpdateHandler = nil
        connection.cancel()
    }
}
