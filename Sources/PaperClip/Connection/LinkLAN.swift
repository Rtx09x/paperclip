import Foundation
import Network

@MainActor
final class LinkLAN {
    private var listener: NWListener?
    private var preferredPort = UInt16(exactly: UserDefaults.standard.integer(forKey: "PaperClip.LocalPort"))
        .flatMap { $0 == 0 ? nil : NWEndpoint.Port(rawValue: $0) }
    private var listenerReady = false
    private var listenerRetry: DispatchWorkItem?
    private var monitor: NWPathMonitor?
    private var service: NWListener.Service?
    private var path: NWPath?

    var onConnection: ((LinkTCPStream) -> Void)?
    var onNetworkChanged: ((NWPath, Bool) -> Void)?
    var onAvailabilityChanged: ((String?) -> Void)?

    var isRunning: Bool { monitor != nil }
    var port: UInt16? { listenerReady ? listener?.port?.rawValue : nil }
    var address: String? { LinkIdentity.localAddress(on: path) }

    func start(service: NWListener.Service) {
        guard !isRunning else { return }
        self.service = service
        let monitor = NWPathMonitor()
        self.monitor = monitor
        monitor.pathUpdateHandler = { [weak self, weak monitor] path in
            MainActor.assumeIsolated {
                guard let self, let monitor, self.monitor === monitor else { return }
                let changed = self.path.map { $0 != path } ?? false
                self.path = path
                self.onNetworkChanged?(path, changed)
            }
        }
        monitor.start(queue: .main)
        ensureListening()
    }

    func stop() {
        listenerRetry?.cancel()
        listenerRetry = nil
        let previous = listener
        listener = nil
        listenerReady = false
        previous?.cancel()
        monitor?.cancel()
        monitor = nil
        path = nil
        service = nil
    }

    func advertise(_ service: NWListener.Service) {
        self.service = service
        updateAdvertisement()
    }

    private func updateAdvertisement() {
        listener?.service = service
    }

    func ensureListening() {
        guard isRunning, listener == nil else { return }
        listenerRetry?.cancel()
        listenerRetry = nil
        do {
            let options = NWProtocolTCP.Options()
            options.noDelay = true
            let parameters = NWParameters(tls: nil, tcp: options)
            let listener = try NWListener(using: parameters, on: preferredPort ?? .any)
            self.listener = listener
            updateAdvertisement()
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                MainActor.assumeIsolated {
                    guard let self, let listener, self.listener === listener else { return }
                    self.listenerChanged(state)
                }
            }
            listener.newConnectionHandler = { [weak self, weak listener] connection in
                MainActor.assumeIsolated {
                    guard let self, let listener, self.listener === listener, let onConnection = self.onConnection else {
                        connection.cancel()
                        return
                    }
                    onConnection(LinkTCPStream(connection))
                }
            }
            listener.start(queue: .main)
        } catch {
            listenerFailed()
        }
    }

    private func listenerChanged(_ state: NWListener.State) {
        switch state {
        case .ready:
            listenerReady = true
            if let port = listener?.port {
                preferredPort = port
                UserDefaults.standard.set(Int(port.rawValue), forKey: "PaperClip.LocalPort")
            }
            onAvailabilityChanged?(nil)
        case .waiting:
            listenerReady = false
            onAvailabilityChanged?("Waiting for a local network.")
        case .failed, .cancelled:
            listenerFailed()
        default:
            break
        }
    }

    private func listenerFailed() {
        let failed = listener
        preferredPort = nil
        listener = nil
        listenerReady = false
        failed?.cancel()
        onAvailabilityChanged?("PaperClip couldn’t start its local connection.")
        let retry = DispatchWorkItem { [weak self] in
            self?.listenerRetry = nil
            self?.ensureListening()
        }
        listenerRetry = retry
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(5), execute: retry)
    }
}
