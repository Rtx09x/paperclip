import CoreBluetooth
import Foundation

@MainActor
final class LinkBluetooth: NSObject, @preconcurrency CBPeripheralManagerDelegate {
    private static let transportUUID = CBUUID(string: "b4817810-b88c-4d86-ba6b-bdcf870c34d0")
    private static let writeUUID = CBUUID(string: "b4817810-b88c-4d86-ba6b-bdcf870c34d1")
    private static let indicateUUID = CBUUID(string: "b4817810-b88c-4d86-ba6b-bdcf870c34d2")

    private let writable = CBMutableCharacteristic(
        type: writeUUID, properties: .write, value: nil, permissions: .writeable
    )
    private let indicative = CBMutableCharacteristic(
        type: indicateUUID, properties: .indicate, value: nil, permissions: []
    )
    private var manager: CBPeripheralManager?
    private var transportService: CBMutableService?
    private var clients: [UUID: LinkBluetoothStream] = [:]

    var onClient: ((LinkBluetoothStream) -> Void)?
    var onUnavailable: ((String?) -> Void)?

    func start() {
        guard manager == nil else { return }
        manager = CBPeripheralManager(
            delegate: self, queue: .main, options: [CBPeripheralManagerOptionShowPowerAlertKey: false]
        )
    }

    func stop() {
        let stoppedManager = manager
        manager = nil
        stoppedManager?.delegate = nil
        clearService(from: stoppedManager)
    }

    private func clearService(from peripheral: CBPeripheralManager?) {
        let closing = Array(clients.values)
        clients.removeAll()
        closing.forEach { $0.close() }
        if peripheral?.state == .poweredOn {
            peripheral?.stopAdvertising()
            if let transportService { peripheral?.remove(transportService) }
        }
        transportService = nil
    }

    func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        guard peripheral === manager else { return }
        if peripheral.state != .poweredOn {
            clearService(from: peripheral)
            switch peripheral.state {
            case .poweredOff: onUnavailable?("Bluetooth fallback is off while Bluetooth is disabled.")
            case .unauthorized: onUnavailable?("Allow Bluetooth access for PaperClip in System Settings.")
            case .unsupported: onUnavailable?("Bluetooth fallback isn’t available on this Mac.")
            default: break
            }
            return
        }
        onUnavailable?(nil)
        guard transportService == nil else { return }
        let transport = CBMutableService(type: Self.transportUUID, primary: true)
        transport.characteristics = [writable, indicative]
        transportService = transport
        peripheral.add(transport)
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, didAdd service: CBService, error: Error?) {
        guard peripheral === manager, service.uuid == Self.transportUUID else { return }
        guard error == nil else {
            clearService(from: peripheral)
            onUnavailable?("PaperClip couldn’t set up Bluetooth fallback.")
            return
        }
        peripheral.startAdvertising([CBAdvertisementDataServiceUUIDsKey: [Self.transportUUID]])
    }

    func peripheralManagerDidStartAdvertising(_ peripheral: CBPeripheralManager, error: Error?) {
        guard peripheral === manager, error != nil else { return }
        onUnavailable?("PaperClip couldn’t advertise Bluetooth fallback.")
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral,
                           didSubscribeTo characteristic: CBCharacteristic) {
        guard peripheral === manager, characteristic.uuid == indicative.uuid,
              clients[central.identifier] == nil, clients.count < 2 else { return }
        let clientID = central.identifier
        let client = LinkBluetoothStream { [weak self, weak peripheral] data in
            guard let self, let peripheral, peripheral === self.manager,
                  peripheral.state == .poweredOn else { return false }
            return peripheral.updateValue(data, for: self.indicative, onSubscribedCentrals: [central])
        } didClose: { [weak self] in
            self?.clients.removeValue(forKey: clientID)
        }
        clients[clientID] = client
        onClient?(client)
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral,
                           didUnsubscribeFrom characteristic: CBCharacteristic) {
        guard peripheral === manager, characteristic.uuid == indicative.uuid else { return }
        clients[central.identifier]?.close()
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveWrite requests: [CBATTRequest]) {
        guard let first = requests.first else { return }
        guard peripheral === manager, let client = clients[first.central.identifier],
              requests.count <= 8 else {
            peripheral.respond(to: first, withResult: .writeNotPermitted)
            return
        }
        var data = Data()
        for request in requests {
            guard request.central.identifier == first.central.identifier, request.characteristic.uuid == writable.uuid,
                  request.offset == 0, let value = request.value, !value.isEmpty,
                  value.count <= LinkBluetoothStream.chunkSize else {
                peripheral.respond(to: first, withResult: .invalidAttributeValueLength)
                return
            }
            data.append(value)
        }
        peripheral.respond(to: first, withResult: .success)
        client.receive(data)
    }

    func peripheralManagerIsReady(toUpdateSubscribers peripheral: CBPeripheralManager) {
        guard peripheral === manager else { return }
        Array(clients.values).forEach { $0.flushWrites() }
    }
}
