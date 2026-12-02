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

    private struct LANEndpoint: Equatable {
        let host: String
        let port: UInt16
    }

    private struct PairingTicket {
        let id = UUID()
        let secret: Data
        let host: String
        let port: UInt16
        let deadline: DispatchTime
    }

    @Published private(set) var pairingResolved = false
    @Published private(set) var pairingCredentialLocked = false
    @Published private(set) var pairingVisible = false
    @Published private(set) var pairingURL: URL?
    @Published private(set) var peerName: String?
    @Published private(set) var route: Route?
    @Published private(set) var bluetoothStatusMessage: String?
    @Published private(set) var isConnected = false
    @Published private(set) var presence = Presence.unknown
    @Published private(set) var lastSeen: Date?
    @Published private(set) var statusMessage: String?
    @Published private var reachability = LinkHeartbeat.Status.idle

    var connectionLabel: String {
        if reachability == .checking { return "Checking connection…" }
        if presence == .sleeping { return "Phone asleep" }
        if presence == .closing { return "Phone disconnected" }
        if reachability == .failed { return "Phone didn’t respond" }
        switch route {
        case .wifi: return "Connected over Wi‑Fi"
        case .bluetooth: return "Connected over Bluetooth"
        case nil: return lastSeen == nil ? "Waiting for phone" : "Last seen"
        }
    }

    var onMessage: (([String: Any], @escaping () -> Void) -> Void)?
    var onConnectionChanged: ((Bool) -> Void)?

    private lazy var service = LinkIdentity.bonjourName()
    private lazy var computerName = LinkIdentity.computerName()
    private var credential: LinkCredential?
    private var credentialLoaded = false
    private var credentialRead: UUID?
    private var ticket: PairingTicket?
    private var ticketRefresh: DispatchWorkItem?
    private let lan = LinkLAN()
    private var bluetooth: LinkBluetooth?
    private var bluetoothEnabled = false
    private var proximityEnabled = false
    private var proximity: LinkSocket?
    var onProximitySample: ((Int) -> Void)?
    var onProximityEnded: (() -> Void)?
    private var advertisedBluetoothEndpoint: LANEndpoint?
    private var pending: [ObjectIdentifier: LinkSocket] = [:]
    private var active: LinkSocket?
    private var running = false
    private var wakeID = UUID().uuidString
    private var localSleep = false
    private lazy var heartbeat = LinkHeartbeat(
        onStatusChanged: { [weak self] in self?.reachability = $0 },
        canProbe: { [weak self] in self?.active != nil && self?.localSleep == false },
        shouldProbeWhenIdle: { [weak self] in self?.presence == .awake && self?.localSleep == false },
        onProbe: { [weak self] in
            guard let self, let socket = self.active else { return false }
            self.send(["type": "ping", "id": UUID().uuidString])
            return self.active === socket
        },
        onTimeout: { [weak self] in self?.active?.close() }
    )
    private var workspaceObservers: [NSObjectProtocol] = []
    private var appObserver: NSObjectProtocol?

    func start() {
        guard !running else { return }
        running = true
        loadCredential()
        updateTransport()
    }

    func stop() {
        running = false
        credentialRead = nil
        pairingVisible = false
        updateTransport()
    }

    private func updateTransport() {
        if running && (credential != nil || credentialLoaded && pairingVisible) {
            startTransport()
            updateBluetooth()
            updatePairingCode()
        } else {
            stopTransport()
        }
    }

    private func startTransport() {
        guard !lan.isRunning else { return }
        lan.onConnection = { [weak self] stream in
            guard let self else { stream.close(); return }
            self.accept(stream, route: .wifi)
        }
        lan.onNetworkChanged = { [weak self] path, changed in
            self?.networkChanged(path, routeChanged: changed)
        }
        lan.onAvailabilityChanged = { [weak self] message in
            guard let self else { return }
            if message != nil { self.revokeTicket() }
            if self.credentialLoaded { self.statusMessage = message }
            self.updatePairingCode()
            self.refreshBluetoothEndpoint()
        }
        lan.start(service: advertisedService)
        observeLifecycle()
    }

    private func stopTransport() {
        guard lan.isRunning else { return }
        let socket = active
        let bluetooth = self.bluetooth
        self.bluetooth = nil
        bluetoothStatusMessage = nil
        if let socket {
            socket.send(["type": "presence", "state": "closing"]) { [weak socket] _ in
                socket?.close()
            }
            detachActive()
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(250)) {
                socket.close()
                bluetooth?.stop()
            }
        } else {
            bluetooth?.stop()
        }

        revokeTicket()
        closeCandidates()
        endProximity()
        lan.stop()
        localSleep = false
        statusMessage = nil
        heartbeat.reset()

        let workspaceCenter = NSWorkspace.shared.notificationCenter
        workspaceObservers.forEach { workspaceCenter.removeObserver($0) }
        workspaceObservers.removeAll()
        if let appObserver {
            NotificationCenter.default.removeObserver(appObserver)
            self.appObserver = nil
        }
    }

    func setPairingVisible(_ visible: Bool) {
        guard pairingVisible != visible else { return }
        if visible, credential != nil || pairingCredentialLocked { return }
        pairingVisible = visible
        updateTransport()
    }

    func setBluetoothEnabled(_ enabled: Bool) {
        guard bluetoothEnabled != enabled else { return }
        bluetoothEnabled = enabled
        if !enabled, active?.route == .bluetooth { active?.close() }
        updateBluetooth()
    }

    func setProximityEnabled(_ enabled: Bool) {
        guard proximityEnabled != enabled else { return }
        proximityEnabled = enabled
        updateBluetooth()
        updateProximityRequest()
    }

    private func updateProximityRequest() {
        let shouldSample = proximityEnabled && !localSleep
        if !shouldSample {
            endProximity()
            if route == .bluetooth { onProximityEnded?() }
        }
        _ = send(["type": "proximity", "enabled": shouldSample])
    }

    private func endProximity() {
        proximity?.close()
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
        endProximity()
        credential = nil
        credentialRead = nil
        pairingVisible = false
        pairingCredentialLocked = false
        credentialLoaded = true
        pairingResolved = true
        peerName = nil
        lastSeen = nil
        presence = .unknown
        statusMessage = nil
        revokeTicket()
        closeCandidates()
        let socket = active
        detachActive()
        socket?.close()
        updateTransport()
        return true
    }

    func checkNow() {
        if !running { start() }
        if !credentialLoaded { loadCredential() }
        guard lan.isRunning else { return }
        lan.ensureListening()
        guard credential != nil, !localSleep else { return }
        if active != nil {
            heartbeat.beginProbe()
        } else {
            heartbeat.waitForConnection()
        }
        updateBluetooth()
        updatePairingCode()
    }

    func checkReachability() async throws -> Route? {
        // Only a fresh authenticated message or handshake proves the phone is reachable.
        let previousActivity = heartbeat.lastActivity
        if reachability != .checking { checkNow() }
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(8)
        while true {
            try Task.checkCancellation()
            if heartbeat.lastActivity > previousActivity, isConnected, presence == .awake { return route }
            guard reachability == .checking, clock.now < deadline else { return nil }
            try await clock.sleep(for: .milliseconds(100))
        }
    }

    func canSend(type: String) -> Bool {
        guard let active else { return false }
        return active.route.allows(type: type, bluetoothPayloads: active.supportsBluetoothPayloads)
    }

    @discardableResult
    func send(_ message: [String: Any], completion: ((Bool) -> Void)? = nil) -> Bool {
        guard let active, active.route.allows(message, bluetoothPayloads: active.supportsBluetoothPayloads) else { return false }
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
                if saved != nil { pairingVisible = false }
                credentialLoaded = true
                pairingCredentialLocked = false
                statusMessage = nil
                updateTransport()
            case .failure(let error):
                credentialLoaded = false
                pairingCredentialLocked = true
                statusMessage = "Allow this build to read the saved phone pairing in macOS Keychain."
                revokeTicket()
                if !interactive, LinkIdentity.shouldRequestAccess(for: error) {
                    loadCredential(interactive: true)
                }
            }
            pairingResolved = true
        }
    }

    private var advertisedService: NWListener.Service {
        .init(name: service, type: "_paperclip._tcp", txtRecord: NWTXTRecord(["wake": wakeID]))
    }

    private func networkChanged(_ path: NWPath, routeChanged: Bool) {
        updatePairingCode()
        refreshBluetoothEndpoint()
        guard routeChanged, !localSleep, presence != .sleeping, presence != .closing else { return }
        if path.status == .satisfied, let socket = active, let address = socket.localIPv4Address,
           let currentAddresses = LinkIdentity.localAddresses(on: path),
           !currentAddresses.isEmpty, !currentAddresses.contains(address) {
            // A TCP socket cannot follow this Mac to a new local address.
            socket.close()
        } else if !heartbeat.isProbing {
            heartbeat.beginProbe()
        }
    }

    private func updatePairingCode() {
        guard running, !localSleep, pairingVisible, credentialLoaded, credential == nil,
              let port = lan.port else { return }
        guard let host = lan.address else {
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
        if running, bluetoothEnabled || proximityEnabled, credential != nil {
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
        socket.authorize = { [weak self] socket, peerName in
            guard let self else { return false }
            if socket.isProximity {
                return proximityEnabled && !localSleep && active?.route == .wifi && credential?.secret == secret
            }
            guard route != .bluetooth || bluetoothEnabled else { return false }
            // A phone that lost Wi-Fi may still leave a half-open TCP socket on the Mac.
            // Wi-Fi activity during the fallback handshake confirms the TCP route still works.
            if route == .bluetooth, self.active?.route == .wifi,
               self.heartbeat.lastActivity >= acceptedAt { return false }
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
        socket.onPayloadProgress = { [weak self] socket in
            guard let self, socket === self.active else { return }
            if presence != .awake { presence = .awake }
            noteActivity()
        }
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
        pairingVisible = false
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
        if socket.isProximity {
            endProximity()
            proximity = socket
            return
        }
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
        if localSleep { send(["type": "presence", "state": "sleeping", "wake": wakeID]) }
        else { sendAwakePresence() }
        isConnected = true
        updateBluetooth()
        onConnectionChanged?(true)
        if proximityEnabled { updateProximityRequest() }
    }

    private func socketClosed(_ socket: LinkSocket) {
        pending.removeValue(forKey: ObjectIdentifier(socket))
        if socket === proximity {
            proximity = nil
            onProximityEnded?()
        }
        if socket === active {
            detachActive()
            updateBluetooth()
        }
    }

    private func detachActive() {
        guard let previous = active else { return }
        active = nil
        endProximity()
        if previous.route == .bluetooth { onProximityEnded?() }
        route = nil
        advertisedBluetoothEndpoint = nil
        heartbeat.disconnected()
        if presence == .awake { presence = .unknown }
        isConnected = false
        onConnectionChanged?(false)
    }

    private func receive(_ message: [String: Any], from socket: LinkSocket, completion: @escaping () -> Void) {
        if socket === proximity {
            receiveProximitySample(message)
            completion()
            return
        }
        guard socket === active else {
            completion()
            return
        }
        let type = message["type"] as? String
        if type == "proximitySample" {
            if socket.route == .bluetooth, receiveProximitySample(message) {
                heartbeat.noteActivity(awake: presence == .awake && !localSleep)
            }
            completion()
            return
        }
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
        if socket.route.allows(message, bluetoothPayloads: socket.supportsBluetoothPayloads), let onMessage {
            onMessage(message, completion)
        } else {
            completion()
        }
    }

    @discardableResult
    private func receiveProximitySample(_ message: [String: Any]) -> Bool {
        guard proximityEnabled, !localSleep,
              message["type"] as? String == "proximitySample",
              let rssi = message["rssi"] as? Int, (-110 ... -1).contains(rssi) else { return false }
        onProximitySample?(rssi)
        return true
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
        if proximityEnabled { updateProximityRequest() }
        revokeTicket()
        heartbeat.reset()
        send(["type": "presence", "state": "sleeping", "wake": wakeID])
    }

    private func wokeUp() {
        guard localSleep else { return }
        localSleep = false
        if proximityEnabled { updateProximityRequest() }
        wakeID = UUID().uuidString
        lan.advertise(advertisedService)
        sendAwakePresence()
        if presence == .awake { heartbeat.beginProbe() }
        updatePairingCode()
    }

    private func bluetoothEndpoint() -> LANEndpoint? {
        guard route == .bluetooth, let port = lan.port,
              let host = lan.address, IPv4Address(host) != nil else {
            return nil
        }
        return LANEndpoint(host: host, port: port)
    }

    private func refreshBluetoothEndpoint() {
        guard !localSleep, route == .bluetooth else { return }
        let endpoint = bluetoothEndpoint()
        if endpoint != advertisedBluetoothEndpoint { sendAwakePresence(endpoint: endpoint) }
    }

    private func sendAwakePresence() {
        sendAwakePresence(endpoint: bluetoothEndpoint())
    }

    private func sendAwakePresence(endpoint: LANEndpoint?) {
        var message: [String: Any] = ["type": "presence", "state": "awake", "wake": wakeID]
        if let endpoint { message["lan"] = ["host": endpoint.host, "port": Int(endpoint.port)] }
        if send(message), route == .bluetooth { advertisedBluetoothEndpoint = endpoint }
    }

    private func noteActivity() {
        heartbeat.noteActivity(awake: presence == .awake && !localSleep)
        let now = Date()
        if lastSeen.map({ now.timeIntervalSince($0) >= 1 }) ?? true {
            lastSeen = now
        }
    }
}
