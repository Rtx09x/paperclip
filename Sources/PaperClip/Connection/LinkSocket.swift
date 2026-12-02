import Foundation

@MainActor
final class LinkSocket {
    private struct Outgoing {
        let data: Data
        let completion: ((Bool) -> Void)?
    }

    private struct BluetoothTransfer {
        let type: String
        let data: Data
        let completion: ((Bool) -> Void)?
        var offset = 0
    }

    private let stream: any LinkByteStream
    let route: LinkRoute
    var localIPv4Address: String? { (stream as? LinkTCPStream)?.localIPv4Address }
    private let secret: Data
    private let computerName: String
    private var handshakeDeadline: DispatchWorkItem?
    private var receiver: LinkWire.Cipher?
    private var sender: LinkWire.Cipher?
    private var outgoing: [Outgoing] = []
    private var queuedBytes = 0
    private var isAuthenticated = false
    private var isClosed = false
    private var bluetoothPayload = LinkBluetoothPayload()
    private var bluetoothTransfers: [BluetoothTransfer] = []
    private var writingBluetoothTransfer = false

    private(set) var isProximity = false
    private(set) var supportsBluetoothPayloads = false

    var authorize: ((LinkSocket, String) -> Bool)?
    var onReady: ((LinkSocket) -> Void)?
    var onMessage: ((LinkSocket, [String: Any], @escaping () -> Void) -> Void)?
    var onClose: ((LinkSocket) -> Void)?
    var onPayloadProgress: ((LinkSocket) -> Void)?

    init(_ stream: any LinkByteStream, route: LinkRoute, secret: Data, computerName: String) {
        self.stream = stream
        self.route = route
        self.secret = secret
        self.computerName = computerName
    }

    func start() {
        let deadline = DispatchWorkItem { [weak self] in self?.close() }
        handshakeDeadline = deadline
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(8), execute: deadline)

        stream.start(whenReady: { [weak self] in self?.readPreamble() }, onClose: { [weak self] in self?.close() })
    }

    @discardableResult
    func send(_ message: [String: Any], completion: ((Bool) -> Void)? = nil) -> Bool {
        guard isAuthenticated, !isClosed, let encoded = try? LinkWire.encode(message) else { return false }
        let recordLimit = route.maximumRecordSize - LinkWire.tagSize
        if supportsBluetoothPayloads, let type = message["type"] as? String,
           LinkBluetoothPayload.supportedTypes.contains(type),
           encoded.count > recordLimit || !bluetoothTransfers.isEmpty {
            guard encoded.count <= LinkBluetoothPayload.maximumSize else { return false }
            let transfer = BluetoothTransfer(type: type, data: encoded, completion: completion)
            let firstPending = writingBluetoothTransfer ? 1 : 0
            if type == "mediaState", let index = bluetoothTransfers.indices.dropFirst(firstPending).last,
               bluetoothTransfers[index].type == type, bluetoothTransfers[index].offset == 0 {
                let replaced = bluetoothTransfers[index]
                bluetoothTransfers[index] = transfer
                replaced.completion?(false)
            } else {
                guard bluetoothTransfers.count < 4 else { return false }
                bluetoothTransfers.append(transfer)
            }
            writeBluetoothTransfer()
            return true
        }
        return sendRecord(encoded, completion: completion)
    }

    private func sendRecord(_ encoded: Data, completion: ((Bool) -> Void)?) -> Bool {
        guard !isClosed, outgoing.count < 16,
              encoded.count <= route.maximumRecordSize - LinkWire.tagSize,
              queuedBytes + encoded.count + LinkWire.tagSize + 4 <= 2 * 1024 * 1024 else { return false }
        do {
            guard let frame = try sender?.seal(encoded) else { return false }
            enqueue(frame, completion: completion)
            return true
        } catch {
            close()
            return false
        }
    }

    private func writeBluetoothTransfer() {
        guard !isClosed, !writingBluetoothTransfer, outgoing.count < 16,
              let transfer = bluetoothTransfers.first else { return }
        let encoded: Data
        let nextOffset: Int
        if transfer.data.count <= route.maximumRecordSize - LinkWire.tagSize {
            encoded = transfer.data
            nextOffset = transfer.data.count
        } else {
            let chunk = LinkBluetoothPayload.chunk(transfer.data, at: transfer.offset)
            guard let frame = try? LinkWire.encode(chunk.message) else { close(); return }
            encoded = frame
            nextOffset = chunk.nextOffset
        }
        writingBluetoothTransfer = true
        let accepted = sendRecord(encoded) { [weak self] succeeded in
            guard let self, succeeded, !isClosed else { return }
            if nextOffset == transfer.data.count {
                bluetoothTransfers.removeFirst()
                writingBluetoothTransfer = false
                transfer.completion?(true)
            } else {
                bluetoothTransfers[0].offset = nextOffset
                writingBluetoothTransfer = false
            }
        }
        if !accepted { close() }
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        handshakeDeadline?.cancel()
        handshakeDeadline = nil
        stream.close()

        let abandoned = outgoing
        let abandonedTransfers = bluetoothTransfers
        outgoing.removeAll()
        bluetoothTransfers.removeAll()
        bluetoothPayload = LinkBluetoothPayload()
        queuedBytes = 0
        onClose?(self)
        for frame in abandoned { frame.completion?(false) }
        for transfer in abandonedTransfers { transfer.completion?(false) }
    }

    private func readPreamble() {
        readExactly(LinkWire.preamble.count + LinkWire.randomSize) { socket, data in
            guard data.starts(with: LinkWire.preamble) else {
                socket.close()
                return
            }
            let clientRandom = Data(data.suffix(LinkWire.randomSize))
            let serverRandom = LinkWire.random()
            socket.receiver = LinkWire.Cipher(
                secret: socket.secret, clientRandom: clientRandom, serverRandom: serverRandom, direction: socket.route.wireDirection("c2s")
            )
            socket.sender = LinkWire.Cipher(
                secret: socket.secret, clientRandom: clientRandom, serverRandom: serverRandom, direction: socket.route.wireDirection("s2c")
            )
            socket.enqueue(serverRandom)
            socket.readRecord()
        }
    }

    private func readRecord() {
        readExactly(4) { socket, header in
            guard let size = try? LinkWire.recordSize(header, maximum: socket.route.maximumRecordSize) else {
                socket.close()
                return
            }
            socket.readExactly(size) { socket, record in
                socket.handleRecord(record)
            }
        }
    }

    private func handleRecord(_ record: Data) {
        guard var message = try? receiver?.open(record) else {
            close()
            return
        }

        if isAuthenticated {
            guard message["type"] as? String != "hello" else {
                close()
                return
            }
            if message["type"] as? String == LinkBluetoothPayload.chunkType {
                guard supportsBluetoothPayloads else { close(); return }
                do {
                    guard let reassembled = try bluetoothPayload.receive(message) else {
                        onPayloadProgress?(self)
                        readRecord()
                        return
                    }
                    message = reassembled
                } catch {
                    close()
                    return
                }
            }
            if let onMessage {
                // Hold the next network read until the consumer releases this record.
                onMessage(self, message) { [weak self] in self?.readRecord() }
                return
            }
        } else {
            guard message["type"] as? String == "hello",
                  let name = message["name"] as? String, name.utf8.count <= 1024,
                  !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                close()
                return
            }
            if let purpose = message["purpose"] {
                guard route == .bluetooth, purpose as? String == "proximity" else { close(); return }
                isProximity = true
            }
            let advertisesPayloads = route == .bluetooth && !isProximity
            supportsBluetoothPayloads = advertisesPayloads &&
                (message["bluetoothPayloads"] as? Int) == LinkBluetoothPayload.version
            guard authorize?(self, String(name.prefix(128))) == true else { close(); return }
            isAuthenticated = true
            handshakeDeadline?.cancel()
            handshakeDeadline = nil
            var hello: [String: Any] = ["type": "hello", "name": computerName]
            if isProximity { hello["purpose"] = "proximity" }
            if advertisesPayloads { hello["bluetoothPayloads"] = LinkBluetoothPayload.version }
            guard send(hello, completion: { [weak self] succeeded in
                guard let self, succeeded, self.supportsBluetoothPayloads else { return }
                (self.stream as? LinkBluetoothStream)?.usesExtendedPackets = true
            }) else {
                close()
                return
            }
            onReady?(self)
        }
        readRecord()
    }

    private func readExactly(_ count: Int, receive: @escaping (LinkSocket, Data) -> Void) {
        guard !isClosed else { return }
        stream.readExactly(count) { [weak self] data in
            guard let self, !self.isClosed else { return }
            guard let data else {
                self.close()
                return
            }
            receive(self, data)
        }
    }

    private func enqueue(_ data: Data, completion: ((Bool) -> Void)? = nil) {
        outgoing.append(Outgoing(data: data, completion: completion))
        queuedBytes += data.count
        if outgoing.count == 1 { writeNext() }
    }

    private func writeNext() {
        guard let frame = outgoing.first else { return }
        stream.write(frame.data) { [weak self] succeeded in
            guard let self, !self.isClosed else { return }
            guard succeeded else {
                self.close()
                return
            }

            self.outgoing.removeFirst()
            self.queuedBytes -= frame.data.count
            self.writeNext()
            frame.completion?(true)
            self.writeBluetoothTransfer()
        }
    }
}
