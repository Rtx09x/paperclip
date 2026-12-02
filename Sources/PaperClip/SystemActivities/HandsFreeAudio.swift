import Combine
import Foundation
import IOBluetooth

/// Experimental HFP audio routing for a phone already paired in macOS Bluetooth settings.
@MainActor
final class HandsFreeAudio: NSObject, ObservableObject, IOBluetoothHandsFreeDeviceDelegate {
    struct Gateway: Identifiable, Equatable {
        let id: String
        let name: String
    }

    enum State: Equatable {
        case disabled
        case ready
        case connecting
        case routingToMac
        case scoConnected
        case returningToPhone
        case gatewayConnected
        case failed(Failure)
    }

    enum Failure: Equatable {
        case bluetoothUnavailable
        case noGateway
        case selectGateway
        case initialization
        case connection(Int32)
        case noActiveCall
        case audioConnection(Int32)
        case timedOut
        case disconnected

        var message: String {
            switch self {
            case .bluetoothUnavailable: return "Bluetooth is unavailable or turned off."
            case .noGateway: return "No paired Bluetooth device reports an audio gateway."
            case .selectGateway: return "Choose a paired phone that supports hands-free audio."
            case .initialization: return "macOS could not initialize hands-free audio for this phone."
            case .connection: return "macOS could not connect to the phone’s hands-free gateway."
            case .noActiveCall: return "The phone’s Bluetooth gateway reports no active call."
            case .audioConnection(let status) where status == kIOReturnUnsupported: return "Bluetooth voice did not open. Audio is on the phone."
            case .audioConnection: return "macOS could not change the Bluetooth call audio connection."
            case .timedOut: return "The Bluetooth call audio request timed out."
            case .disconnected: return "The Bluetooth call audio connection ended."
            }
        }
    }

    @Published private(set) var gateways: [Gateway] = []
    @Published private(set) var selectedGatewayID: String?
    @Published private(set) var state: State = .disabled

    private var requestedGatewayAudio = false
    private var wantsMacAudio = false
    private var enabled = false
    private var session: IOBluetoothHandsFreeDevice?
    private var deadline: Timer?

    func setEnabled(_ value: Bool) {
        guard enabled != value else { return }
        enabled = value
        if enabled {
            refreshGateways()
        } else {
            releaseSession()
            gateways = []
            selectedGatewayID = nil
            state = .disabled
        }
    }

    func refreshGateways() {
        guard enabled else { return }
        guard IOBluetoothHostController.default()?.powerState == kBluetoothHCIPowerStateON else {
            gateways = []
            selectedGatewayID = nil
            fail(.bluetoothUnavailable)
            return
        }
        var seen = Set<String>()
        gateways = pairedGateways().compactMap { device in
            guard let id = device.addressString, seen.insert(id).inserted else { return nil }
            return Gateway(id: id, name: device.nameOrAddress ?? "Bluetooth phone")
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

        if let selectedGatewayID, !gateways.contains(where: { $0.id == selectedGatewayID }) {
            releaseSession()
            self.selectedGatewayID = nil
        }
        if selectedGatewayID == nil {
            let saved = UserDefaults.standard.string(forKey: "callAudioGateway")
            selectedGatewayID = gateways.first { $0.id == saved }?.id ?? (gateways.count == 1 ? gateways.first?.id : nil)
        }
        prepareIncomingSession()
    }

    func selectGateway(_ id: String?) {
        guard enabled, id != selectedGatewayID else { return }
        guard id == nil || gateways.contains(where: { $0.id == id }) else {
            fail(.selectGateway)
            return
        }
        releaseSession()
        selectedGatewayID = id
        UserDefaults.standard.set(id, forKey: "callAudioGateway")
        prepareIncomingSession()
    }

    private func prepareIncomingSession() {
        guard session == nil else { return }
        state = baselineState
        guard let selectedGatewayID,
              let device = pairedGateways().first(where: { $0.addressString == selectedGatewayID }) else { return }
        // Creating the hands-free device registers Apple's listener for incoming connections.
        session = IOBluetoothHandsFreeDevice(device: device, delegate: self)
    }

    func routeToMac() {
        guard enabled else { return }
        wantsMacAudio = true
        switch state {
        case .connecting, .routingToMac, .scoConnected, .returningToPhone: return
        default: break
        }
        if let session, session.isConnected {
            beginMacRoute(session)
            return
        }

        refreshGateways()
        guard selectedGatewayID != nil else {
            if !gateways.isEmpty { fail(.selectGateway) }
            return
        }
        guard let session else {
            fail(.initialization)
            return
        }
        state = .connecting
        startDeadline(for: session)
        session.connect()
    }

    func routeToPhone() {
        guard enabled, let session else { return }
        wantsMacAudio = false
        if state == .connecting || state == .routingToMac { return }
        guard state == .scoConnected, session.isSCOConnected() else { return }
        state = .returningToPhone
        startDeadline(for: session)
        session.transferAudioToPhone()
    }

    func disconnect() {
        releaseSession()
        wantsMacAudio = false
        if enabled { prepareIncomingSession() } else { state = .disabled }
    }

    nonisolated func handsFree(_ device: IOBluetoothHandsFree!, connected status: NSNumber!) {
        guard let device else { return }
        let id = ObjectIdentifier(device)
        let result = status?.int32Value ?? kIOReturnError
        Task { @MainActor [weak self] in
            guard let self, let session = activeSession(id), (state == .connecting || state == .ready) else { return }
            if result == kIOReturnSuccess {
                if wantsMacAudio { beginMacRoute(session) }
                else { cancelDeadline(); state = .gatewayConnected }
            } else {
                fail(.connection(result))
            }
        }
    }

    nonisolated func handsFree(_ device: IOBluetoothHandsFree!, disconnected status: NSNumber!) {
        guard let device else { return }
        let id = ObjectIdentifier(device)
        Task { @MainActor [weak self] in
            guard let self, activeSession(id) != nil else { return }
            fail(.disconnected)
        }
    }

    nonisolated func handsFree(_ device: IOBluetoothHandsFree!, scoConnectionOpened status: NSNumber!) {
        guard let device else { return }
        let id = ObjectIdentifier(device)
        let result = status?.int32Value ?? kIOReturnError
        Task { @MainActor [weak self] in
            guard let self, let session = activeSession(id) else { return }
            if result == kIOReturnSuccess, session.isSCOConnected() {
                cancelDeadline()
                let cancelled = state == .routingToMac && !wantsMacAudio
                state = .scoConnected
                wantsMacAudio = !cancelled
                if cancelled { routeToPhone() }
            } else if state == .routingToMac && result != kIOReturnSuccess {
                cancelDeadline()
                if result == kIOReturnUnsupported && wantsMacAudio && !requestedGatewayAudio {
                    requestedGatewayAudio = true
                    startDeadline(for: session)
                    session.send(atCommand: "AT+BCC")
                } else {
                    fail(.audioConnection(result))
                }
            }
        }
    }

    nonisolated func handsFree(_ device: IOBluetoothHandsFree!, scoConnectionClosed status: NSNumber!) {
        guard let device else { return }
        let id = ObjectIdentifier(device)
        let result = status?.int32Value ?? kIOReturnError
        Task { @MainActor [weak self] in
            guard let self, let session = activeSession(id) else { return }
            switch state {
            case .returningToPhone, .scoConnected:
                cancelDeadline()
                if result == kIOReturnSuccess {
                    let reversePendingSwitch = state == .returningToPhone && wantsMacAudio
                    state = .gatewayConnected
                    if reversePendingSwitch { beginMacRoute(session) }
                } else {
                    fail(.audioConnection(result))
                }
            default:
                break
            }
        }
    }

    nonisolated func handsFree(_ device: IOBluetoothHandsFreeDevice!, isCallActive value: NSNumber!) {
        guard let value else { return }
        let active = value.boolValue
        guard let device else { return }
        let id = ObjectIdentifier(device)
        Task { @MainActor [weak self] in
            guard let self, let session = activeSession(id) else { return }
            if active {
                if wantsMacAudio && state == .gatewayConnected { beginMacRoute(session) }
            } else if state == .scoConnected {
                routeToPhone()
            }
        }
    }

    private var baselineState: State {
        gateways.isEmpty ? .failed(.noGateway) : .ready
    }

    private func pairedGateways() -> [IOBluetoothDevice] {
        (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []).filter {
            $0.isPaired() && $0.isHandsFreeAudioGateway
        }
    }

    private func activeSession(_ id: ObjectIdentifier) -> IOBluetoothHandsFreeDevice? {
        guard enabled, let session, ObjectIdentifier(session) == id else { return nil }
        return session
    }

    private func beginMacRoute(_ session: IOBluetoothHandsFreeDevice) {
        // The system transfer API can affect future calls, so require an active HFP call.
        guard session.indicator(IOBluetoothHandsFreeIndicatorCall) > 0 else {
            state = .gatewayConnected
            startDeadline(for: session)
            return
        }
        if session.isSCOConnected() {
            cancelDeadline()
            state = .scoConnected
            return
        }
        state = .routingToMac
        startDeadline(for: session)
        requestedGatewayAudio = false
        session.transferAudioToComputer()
    }

    private func startDeadline(for session: IOBluetoothHandsFreeDevice) {
        cancelDeadline()
        let id = ObjectIdentifier(session)
        let timer = Timer(timeInterval: 10, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleDeadline(for: id) }
        }
        RunLoop.main.add(timer, forMode: .common)
        deadline = timer
    }

    private func handleDeadline(for id: ObjectIdentifier) {
        guard let session = activeSession(id) else { return }
        if state == .gatewayConnected && wantsMacAudio {
            if session.indicator(IOBluetoothHandsFreeIndicatorCall) > 0 { beginMacRoute(session) }
            else { fail(.noActiveCall) }
        } else if state == .routingToMac, session.isSCOConnected() {
            cancelDeadline()
            state = .scoConnected
        } else if state == .returningToPhone, !session.isSCOConnected() {
            cancelDeadline()
            state = .gatewayConnected
        } else if state == .routingToMac && requestedGatewayAudio {
            cancelDeadline()
            wantsMacAudio = false
            state = .failed(.audioConnection(kIOReturnUnsupported))
        } else {
            fail(.timedOut)
        }
    }

    private func cancelDeadline() {
        deadline?.invalidate()
        deadline = nil
    }

    private func fail(_ problem: Failure) {
        releaseSession()
        state = .failed(problem)
    }

    private func releaseSession() {
        cancelDeadline()
        guard let session else { return }
        self.session = nil
        session.delegate = nil
        if session.isSCOConnected() { session.transferAudioToPhone() }
        session.disconnect()
    }

    deinit {
        deadline?.invalidate()
        session?.delegate = nil
        session?.disconnect()
    }
}
