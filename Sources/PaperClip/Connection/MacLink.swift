import AppKit
import Combine
import Foundation
import Network

@MainActor
final class MacLink: ObservableObject {
    enum Presence: String {
        case unknown, awake, sleeping, closing
    }

    typealias Route = LinkRoute

    private struct PairingTicket {
        let id = UUID()
        let secret: Data
        let host: String
        let port: UInt16
        let deadline: DispatchTime
    }

    @Published private(set) var pairingResolved = false
    @Published private(set) var pairingCredentialLocked = false
    @Published private(set) var pairingURL: URL?
    @Published private(set) var peerName: String?
    @Published private(set) var route: Route?
    @Published private(set) var bluetoothStatusMessage: String?
    @Published private(set) var isConnected = false
    @Published private(set) var presence = Presence.unknown
    @Published private(set) var lastSeen: Date?
    @Published private(set) var statusMessage: String?

    var onMessage: (([String: Any], @escaping () -> Void) -> Void)?
    var onConnectionChanged: ((Bool) -> Void)?

    private let service = LinkIdentity.bonjourName()
    private let computerName = LinkIdentity.computerName()
    private var credential: LinkCredential?
    private var credentialLoaded = false
    private var credentialRead: UUID?
    private var ticket: PairingTicket?
    private var ticketRefresh: DispatchWorkItem?
    private var pairingVisible = false
    private var listener: NWListener?
    private var preferredPort = UInt16(exactly: UserDefaults.standard.integer(forKey: "PaperClip.LocalPort"))
        .flatMap { $0 == 0 ? nil : NWEndpoint.Port(rawValue: $0) }
    private var listenerReady = false
    private var listenerRetry: DispatchWorkItem?
    private var monitor: NWPathMonitor?
    private var networkPath: NWPath?
    private var bluetooth: LinkBluetooth?
    private var bluetoothEnabled = false
    private var pending: [ObjectIdentifier: LinkSocket] = [:]
    private var active: LinkSocket?
    private var running = false
    private var localSleep = false
    private var lastActivity = DispatchTime.now()
    private var heartbeat: DispatchWorkItem?
    private var probeAttempts = 0
    private var workspaceObservers: [NSObjectProtocol] = []
    private var appObserver: NSObjectProtocol?

    func start() {
        guard !running else { return }
        running = true
        loadCredential()
        startListener()
        updateBluetooth()
        observeLifecycle()

        let monitor = NWPathMonitor()
        self.monitor = monitor
        monitor.pathUpdateHandler = { [weak self, weak monitor] path in
            MainActor.assumeIsolated {
                guard let self, let monitor, self.monitor === monitor else { return }
                self.networkChanged(path)
            }
        }
        monitor.start(queue: .main)
    }

    func stop() {
        guard running else { return }
        running = false
        credentialRead = nil
        let socket = active
        let bluetooth = self.bluetooth
        self.bluetooth = nil
        bluetoothStatusMessage = nil
        socket?.send(["type": "presence", "state": "closing"]) { [weak socket] _ in
            socket?.close()
        }
        detachActive()
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(250)) {
            socket?.close()
            bluetooth?.stop()
        }

        revokeTicket()
        closeCandidates()
        listenerRetry?.cancel()
        listenerRetry = nil
        listener?.cancel()
        listener = nil
        listenerReady = false
        monitor?.cancel()
        monitor = nil
        networkPath = nil
        localSleep = false

        let workspaceCenter = NSWorkspace.shared.notificationCenter
        workspaceObservers.forEach { workspaceCenter.removeObserver($0) }
        workspaceObservers.removeAll()
        if let appObserver {
            NotificationCenter.default.removeObserver(appObserver)
            self.appObserver = nil
        }
    }

    func setPairingVisible(_ visible: Bool) {
        pairingVisible = visible
        if visible {
            updatePairingCode()
        } else {
            revokeTicket()
        }
    }

    func setBluetoothEnabled(_ enabled: Bool) {
        guard bluetoothEnabled != enabled else { return }
        bluetoothEnabled = enabled
        updateBluetooth()
    }

    func refreshPairingCode() {
        revokeTicket()
        updatePairingCode()
    }

    @discardableResult
    func unpair() -> Bool {
        do {
            try LinkIdentity.removeCredential()
        } catch {
            statusMessage = "PaperClip couldn’t remove the phone from Keychain."
            return false
        }
        credential = nil
        credentialRead = nil
        pairingCredentialLocked = false
        credentialLoaded = true
        peerName = nil
        lastSeen = nil
        presence = .unknown
        statusMessage = nil
        revokeTicket()
        closeCandidates()
        let socket = active
        detachActive()
        socket?.close()
        updateBluetooth()
        updatePairingCode()
        return true
    }

    func checkNow() {
        if !running { start() }
        if !credentialLoaded { loadCredential() }
        if listener == nil {
            listenerRetry?.cancel()
            listenerRetry = nil
            startListener()
        }
        if active != nil { beginProbe() }
        updateBluetooth()
        updatePairingCode()
    }

    @discardableResult
    func send(_ message: [String: Any], completion: ((Bool) -> Void)? = nil) -> Bool {
        guard let active, active.route.allows(message) else { return false }
        return active.send(message, completion: completion)
    }

    func authorizeSavedPairing() {
        loadCredential(interactive: true)
    }

    private func loadCredential(interactive: Bool = false) {
        guard !credentialLoaded, credentialRead == nil else { return }
        let request = UUID()
        credentialRead = request
        if interactive { statusMessage = "Waiting for Keychain authorization." }
        Task { [weak self] in
            let result = await Task.detached(priority: .utility) {
                Result { try LinkIdentity.loadCredential(interactive: interactive) }
            }.value
            guard let self, running, credentialRead == request else { return }
            credentialRead = nil
            switch result {
            case .success(let saved):
                credential = saved
                peerName = saved?.peerName
                credentialLoaded = true
                pairingCredentialLocked = false
                statusMessage = nil
                updateBluetooth()
                updatePairingCode()
            case .failure:
                credentialLoaded = false
                pairingCredentialLocked = true
                statusMessage = "Allow this build to read the saved phone pairing in macOS Keychain."
                revokeTicket()
            }
            pairingResolved = true
        }
    }

    private func startListener() {
        guard running, listener == nil else { return }
        do {
            let options = NWProtocolTCP.Options()
            options.noDelay = true
            let parameters = NWParameters(tls: nil, tcp: options)
            let listener = try NWListener(using: parameters, on: preferredPort ?? .any)
            self.listener = listener
            listener.service = NWListener.Service(name: service, type: "_paperclip._tcp")
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                MainActor.assumeIsolated {
                    guard let self, let listener, self.listener === listener else { return }
                    self.listenerChanged(state)
                }
            }
            listener.newConnectionHandler = { [weak self, weak listener] connection in
                MainActor.assumeIsolated {
                    guard let self, let listener, self.listener === listener else {
                        connection.cancel()
                        return
                    }
                    self.accept(LinkTCPStream(connection), route: .wifi)
                }
            }
            listener.start(queue: .main)
        } catch {
            listenerFailed()
        }
    }

    private func networkChanged(_ path: NWPath) {
        let routeChanged = networkPath.map { $0 != path } ?? false
        networkPath = path
        updatePairingCode()
        if routeChanged, presence == .awake, probeAttempts == 0 {
            beginProbe()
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
            if credentialLoaded { statusMessage = nil }
            updatePairingCode()
        case .waiting:
            listenerReady = false
            revokeTicket()
            if credentialLoaded { statusMessage = "Waiting for a local network." }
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
        revokeTicket()
        if credentialLoaded { statusMessage = "PaperClip couldn’t start its local connection." }
        let retry = DispatchWorkItem { [weak self] in
            self?.listenerRetry = nil
            self?.startListener()
        }
        listenerRetry = retry
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(5), execute: retry)
    }

    private func updatePairingCode() {
        guard running, !localSleep, pairingVisible, credentialLoaded, credential == nil,
              listenerReady, let port = listener?.port?.rawValue else { return }
        guard let host = LinkIdentity.localAddress(on: networkPath) else {
            revokeTicket()
            statusMessage = "Connect this Mac to a local network to pair."
            return
        }
        if ticket?.host == host, ticket?.port == port,
           let deadline = ticket?.deadline, deadline > .now() { return }

        revokeTicket()
        statusMessage = nil
        let ticket = PairingTicket(
            secret: LinkWire.random(), host: host, port: port, deadline: .now() + .seconds(180)
        )
        self.ticket = ticket
        let encodedSecret = ticket.secret.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        var pairingAddress = URLComponents()
        pairingAddress.scheme = "paperclip"
        pairingAddress.host = "pair"
        pairingAddress.queryItems = [
            URLQueryItem(name: "v", value: "1"),
            URLQueryItem(name: "host", value: host),
            URLQueryItem(name: "port", value: String(port)),
            URLQueryItem(name: "key", value: encodedSecret),
            URLQueryItem(name: "service", value: service)
        ]
        pairingURL = pairingAddress.url
        let refresh = DispatchWorkItem { [weak self] in self?.refreshPairingCode() }
        ticketRefresh = refresh
        DispatchQueue.main.asyncAfter(deadline: ticket.deadline, execute: refresh)
    }

    private func revokeTicket() {
        ticket = nil
        if pairingURL != nil { pairingURL = nil }
        ticketRefresh?.cancel()
        ticketRefresh = nil
    }

    private func updateBluetooth() {
        if running, bluetoothEnabled, credential != nil {
            guard bluetooth == nil else { return }
            let peripheral = LinkBluetooth()
            bluetooth = peripheral
            peripheral.onClient = { [weak self] in self?.accept($0, route: .bluetooth) }
            peripheral.onUnavailable = { [weak self] in self?.bluetoothStatusMessage = $0 }
            peripheral.start()
        } else if let bluetooth {
            self.bluetooth = nil
            bluetooth.stop()
            bluetoothStatusMessage = nil
        }
    }

    private func accept(_ stream: any LinkByteStream, route: Route) {
        guard running,
              pending.values.filter({ $0.route == route }).count < 4,
              route == .wifi || credential != nil else {
            stream.close()
            return
        }
        let currentTicket = ticket.flatMap { $0.deadline > .now() ? $0 : nil }
        guard let secret = credential?.secret ?? currentTicket?.secret else {
            stream.close()
            return
        }

        let acceptedAt = DispatchTime.now()
        let socket = LinkSocket(stream, route: route, secret: secret, computerName: computerName)
        pending[ObjectIdentifier(socket)] = socket
        socket.authorize = { [weak self] _, peerName in
            guard let self else { return false }
            // A phone that lost Wi-Fi may still leave a half-open TCP socket on the Mac.
            // Wi-Fi activity during the fallback handshake confirms the TCP route still works.
            if route == .bluetooth, self.active?.route == .wifi,
               self.lastActivity >= acceptedAt { return false }
            return authorize(secret: secret, ticketID: currentTicket?.id, peerName: peerName)
        }
        socket.onReady = { [weak self] in self?.activate($0) }
        socket.onMessage = { [weak self] socket, message, completion in
            guard let self else {
                completion()
                return
            }
            self.receive(message, from: socket, completion: completion)
        }
        socket.onClose = { [weak self] in self?.socketClosed($0) }
        socket.start()
    }

    private func authorize(secret: Data, ticketID: UUID?, peerName: String) -> Bool {
        // A consumed ticket is one-use even if a second connection began its handshake earlier.
        guard let ticketID else { return credential?.secret == secret }
        guard credential == nil, let ticket, ticket.id == ticketID, ticket.deadline > .now() else {
            return false
        }
        let credential = LinkCredential(secret: secret, peerName: peerName)
        do {
            try LinkIdentity.saveCredential(credential)
        } catch {
            statusMessage = "PaperClip couldn’t save the pairing in Keychain."
            return false
        }
        self.credential = credential
        self.peerName = credential.peerName
        statusMessage = nil
        revokeTicket()
        return true
    }

    private func closeCandidates() {
        let candidates = Array(pending.values)
        pending.removeAll()
        candidates.forEach { $0.close() }
    }

    private func activate(_ socket: LinkSocket) {
        pending.removeValue(forKey: ObjectIdentifier(socket))
        if let previous = active {
            detachActive()
            previous.close()
        }
        guard running, credential != nil else {
            socket.close()
            return
        }
        active = socket
        route = socket.route
        presence = .awake
        noteActivity()
        send(["type": "presence", "state": localSleep ? "sleeping" : "awake"])
        isConnected = true
        updateBluetooth()
        onConnectionChanged?(true)
    }

    private func socketClosed(_ socket: LinkSocket) {
        pending.removeValue(forKey: ObjectIdentifier(socket))
        if socket === active {
            detachActive()
            updateBluetooth()
        }
    }

    private func detachActive() {
        guard active != nil else { return }
        active = nil
        route = nil
        heartbeat?.cancel()
        heartbeat = nil
        probeAttempts = 0
        if presence == .awake { presence = .unknown }
        isConnected = false
        onConnectionChanged?(false)
    }

    private func receive(_ message: [String: Any], from socket: LinkSocket, completion: @escaping () -> Void) {
        guard socket === active else {
            completion()
            return
        }
        let type = message["type"] as? String
        if type != "presence", presence != .awake { presence = .awake }
        switch type {
        case "ping":
            var pong: [String: Any] = ["type": "pong"]
            pong["id"] = message["id"] as? String
            send(pong)
        case "presence":
            if let state = message["state"] as? String,
               let reported = Presence(rawValue: state), reported != .unknown {
                if presence != reported { presence = reported }
            }
        default:
            break
        }
        noteActivity()
        if socket.route.allows(message), let onMessage {
            onMessage(message, completion)
        } else {
            completion()
        }
    }

    private func observeLifecycle() {
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        workspaceObservers = [
            workspaceCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) {
                [weak self] _ in MainActor.assumeIsolated { self?.sleeping() }
            },
            workspaceCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) {
                [weak self] _ in MainActor.assumeIsolated { self?.wokeUp() }
            }
        ]
        appObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.stop() } }
    }

    private func sleeping() {
        localSleep = true
        revokeTicket()
        heartbeat?.cancel()
        heartbeat = nil
        probeAttempts = 0
        send(["type": "presence", "state": "sleeping"])
    }

    private func wokeUp() {
        localSleep = false
        send(["type": "presence", "state": "awake"])
        if presence == .awake { beginProbe() }
        updatePairingCode()
    }

    private func noteActivity() {
        lastActivity = .now()
        let now = Date()
        if lastSeen.map({ now.timeIntervalSince($0) >= 1 }) ?? true {
            lastSeen = now
        }

        if probeAttempts > 0 || presence == .sleeping || presence == .closing {
            heartbeat?.cancel()
            heartbeat = nil
            probeAttempts = 0
        }
        if !localSleep, presence == .awake, heartbeat == nil {
            scheduleHeartbeat(after: .seconds(30 * 60))
        }
    }

    private func beginProbe() {
        guard !localSleep, active != nil else { return }
        heartbeat?.cancel()
        heartbeat = nil
        probeAttempts = 0
        sendProbe()
    }

    private func sendProbe() {
        guard !localSleep, let active else { return }
        if probeAttempts == 3 {
            active.close()
            return
        }
        probeAttempts += 1
        send(["type": "ping", "id": UUID().uuidString])
        scheduleHeartbeat(after: .seconds(8))
    }

    private func scheduleHeartbeat(after delay: DispatchTimeInterval) {
        let timer = DispatchWorkItem { [weak self] in self?.heartbeatElapsed() }
        heartbeat = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: timer)
    }

    private func heartbeatElapsed() {
        heartbeat = nil
        if probeAttempts > 0 {
            sendProbe()
        } else if !localSleep, presence == .awake {
            let now = DispatchTime.now()
            let expired = lastActivity + .seconds(30 * 60)
            if expired <= now {
                beginProbe()
            } else {
                scheduleHeartbeat(after: .nanoseconds(Int(expired.uptimeNanoseconds - now.uptimeNanoseconds)))
            }
        }
    }
}
