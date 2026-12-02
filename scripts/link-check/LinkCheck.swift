import AppKit
import Combine
import Foundation
import Darwin
import Network

@main
@MainActor
struct LinkCheck {
    static func main() {
        setbuf(stdout, nil)
        if CommandLine.arguments.contains("--check-bluetooth-stream") {
            checkBluetoothStream()
            exit(0)
        }
        let link = MacLink()
        let scratch = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let suite = "PaperClip.LinkCheck.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let transfers = FileTransfers(send: { message, completion in
            if !link.send(message, completion: completion) { completion(false) }
        }, defaults: defaults, storage: scratch.appendingPathComponent("Transfers"))
        transfers.destination = scratch.appendingPathComponent("Received")
        try! FileManager.default.createDirectory(at: transfers.destination, withIntermediateDirectories: true)
        let fixture = scratch.appendingPathComponent("swift-fixture.bin")
        let fixtureSize = 965 * 1024
        try! Data((0..<fixtureSize).map { UInt8(truncatingIfNeeded: $0 * 31 + 19) }).write(to: fixture)
        transfers.setPaired(true)
        let bluetoothPeer = BluetoothProtocolHarness()
        let observer = link.$pairingURL.compactMap { $0 }.sink {
            print($0.absoluteString)
        }
        link.onConnectionChanged = { connected in
            transfers.setConnected(connected)
            print(connected ? "connected" : "disconnected")
        }
        link.onMessage = { message, completion in
            if let type = message["type"] as? String, type.hasPrefix("file") {
                transfers.receive(message, completion: completion)
                return
            }
            if message["type"] as? String == "testFileSend" {
                transfers.offer([fixture])
                completion()
                return
            }
            if let event = message["event"] as? String, message["type"] as? String == "testLifecycle" {
                let center = NSWorkspace.shared.notificationCenter
                center.post(name: event == "sleep" ? NSWorkspace.willSleepNotification : NSWorkspace.didWakeNotification, object: nil)
                completion()
                return
            }
            guard message["type"] as? String == "test" else {
                completion()
                return
            }
            let value = message["value"] as? String ?? ""
            // Simulate a consumer that finishes after another record reaches the socket.
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(100)) {
                link.send(["type": "echo", "value": value])
                completion()
            }
        }
        link.start()
        link.setPairingVisible(true)
        DispatchQueue.global().async {
            while let command = readLine() {
                DispatchQueue.main.async {
                    switch command {
                    case "hide": link.setPairingVisible(false); print("hidden")
                    case "show": link.setPairingVisible(true)
                    case "restart": link.stop(); link.start(); print("restarted")
                    case "ble": bluetoothPeer.start()
                    default: break
                    }
                }
            }
            DispatchQueue.main.async {
                link.setPairingVisible(false)
                link.unpair()
                link.stop()
                UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
                exit(0)
            }
        }
        withExtendedLifetime(observer) { RunLoop.main.run() }
    }

    private static func checkBluetoothStream() {
        let payload = Data(0..<47)
        var chunks: [Data] = []
        var writable = false
        var finished = false
        let stream = LinkBluetoothStream(packetSize: { 20 }) { chunk in
            if chunks.count == 1 && !writable { return false }
            chunks.append(chunk)
            return true
        } didClose: {}
        stream.start(whenReady: {}, onClose: {})
        stream.write(payload) { finished = $0 }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        precondition(!finished && chunks.map(\.count) == [20])
        writable = true
        stream.flushWrites()
        precondition(finished && chunks.map(\.count) == [20, 20, 7])
        precondition(chunks.reduce(into: Data()) { $0.append($1) } == payload)

        var received: [Data] = []
        stream.readExactly(36) { data in
            if let data { received.append(data) }
            stream.readExactly(11) { if let data = $0 { received.append(data) } }
        }
        stream.receive(chunks[0])
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        precondition(received.isEmpty)
        stream.receive(chunks[1])
        stream.receive(chunks[2])
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        precondition(received.map(\.count) == [36, 11])
        precondition(received.reduce(into: Data()) { $0.append($1) } == payload)
        stream.close()
        precondition(!MacLink.Route.bluetooth.allows(["type": "fileOffer"]))
        print("Bluetooth stream chunking, backpressure and reassembly passed")
    }
}

// Run the BLE framing over loopback so host testing needs no Bluetooth hardware.
@MainActor
private final class BluetoothProtocolHarness {
    private var listener: NWListener?
    private var socket: LinkSocket?

    func start() {
        guard let secret = (try? LinkIdentity.loadCredential())?.secret,
              let listener = try? NWListener(using: .tcp) else {
            print("Bluetooth protocol harness failed to start")
            return
        }
        self.listener = listener
        listener.stateUpdateHandler = { [weak listener] state in
            if case .ready = state, let port = listener?.port {
                print(port.rawValue)
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            MainActor.assumeIsolated {
                self?.serve(LinkTCPStream(connection), secret: secret)
            }
        }
        listener.start(queue: .main)
    }

    private func serve(_ stream: any LinkByteStream, secret: Data) {
        socket?.close()
        let socket = LinkSocket(stream, route: .bluetooth, secret: secret, computerName: "Mac")
        self.socket = socket
        socket.authorize = { _, _ in true }
        socket.onReady = {
            if !$0.isProximity { $0.send(["type": "presence", "state": "awake"]) }
        }
        socket.onMessage = { socket, message, completion in
            defer { completion() }
            switch message["type"] as? String {
            case "ping": socket.send(["type": "pong", "id": message["id"] as? String ?? ""])
            case "battery", "clipboard": socket.send(message)
            case "proximitySample" where socket.isProximity: socket.send(message)
            case "testLANHint":
                for host in ["192.168.1.42", "192.168.1.42", "192.168.160.58"] {
                    socket.send(["type": "presence", "state": "awake", "lan": ["host": host, "port": 33110]])
                }
            default: break
            }
        }
        socket.start()
    }
}
