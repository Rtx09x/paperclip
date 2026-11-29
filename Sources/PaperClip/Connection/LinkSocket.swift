import Foundation

@MainActor
final class LinkSocket {
    private struct Outgoing {
        let data: Data
        let completion: ((Bool) -> Void)?
    }

    private let stream: any LinkByteStream
    let route: LinkRoute
    private let secret: Data
    private let computerName: String
    private var handshakeDeadline: DispatchWorkItem?
    private var receiver: LinkWire.Cipher?
    private var sender: LinkWire.Cipher?
    private var outgoing: [Outgoing] = []
    private var queuedBytes = 0
    private var isAuthenticated = false
    private var isClosed = false

    var authorize: ((LinkSocket, String) -> Bool)?
    var onReady: ((LinkSocket) -> Void)?
    var onMessage: ((LinkSocket, [String: Any], @escaping () -> Void) -> Void)?
    var onClose: ((LinkSocket) -> Void)?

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
        guard isAuthenticated, !isClosed, outgoing.count < 16,
              JSONSerialization.isValidJSONObject(message),
              let encoded = try? JSONSerialization.data(withJSONObject: message),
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

    func close() {
        guard !isClosed else { return }
        isClosed = true
        handshakeDeadline?.cancel()
        handshakeDeadline = nil
        stream.close()

        let abandoned = outgoing
        outgoing.removeAll()
        queuedBytes = 0
        onClose?(self)
        for frame in abandoned { frame.completion?(false) }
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
        guard let message = try? receiver?.open(record) else {
            close()
            return
        }

        if isAuthenticated {
            guard message["type"] as? String != "hello" else {
                close()
                return
            }
            if let onMessage {
                // Hold the next network read until the consumer releases this record.
                onMessage(self, message) { [weak self] in self?.readRecord() }
                return
            }
        } else {
            guard message["type"] as? String == "hello",
                  let name = message["name"] as? String, name.utf8.count <= 1024,
                  !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  authorize?(self, String(name.prefix(128))) == true else {
                close()
                return
            }
            isAuthenticated = true
            handshakeDeadline?.cancel()
            handshakeDeadline = nil
            guard send(["type": "hello", "name": computerName]) else {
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
        }
    }
}
