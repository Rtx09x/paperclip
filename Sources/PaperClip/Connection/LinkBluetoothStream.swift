import Foundation

@MainActor
final class LinkBluetoothStream: LinkByteStream {
    static let defaultPacketSize = 20
    static let maximumPacketSize = 512
    private static let maximumFrameSize = LinkWire.maximumBluetoothRecordSize + 4
    private static let maximumBufferedBytes = 2 * maximumFrameSize + maximumPacketSize

    private let negotiatedPacketSize: () -> Int
    var usesExtendedPackets = false

    private struct Read {
        let count: Int
        let receive: (Data?) -> Void
    }

    private struct Write {
        let data: Data
        var offset = 0
        let completion: (Bool) -> Void
    }

    private let indicate: (Data) -> Bool
    private let didClose: () -> Void
    private var onClose: (() -> Void)?
    private var incoming = Data()
    private var read: Read?
    private var write: Write?
    private var isClosed = false
    private var readScheduled = false
    private var writeScheduled = false

    init(packetSize: @escaping () -> Int, indicate: @escaping (Data) -> Bool, didClose: @escaping () -> Void) {
        negotiatedPacketSize = packetSize
        self.indicate = indicate
        self.didClose = didClose
    }

    func start(whenReady: @escaping () -> Void, onClose: @escaping () -> Void) {
        self.onClose = onClose
        whenReady()
    }

    func readExactly(_ count: Int, receive: @escaping (Data?) -> Void) {
        guard !isClosed, read == nil, (1...Self.maximumFrameSize).contains(count) else {
            receive(nil)
            return
        }
        read = Read(count: count, receive: receive)
        scheduleRead()
    }

    func write(_ data: Data, completion: @escaping (Bool) -> Void) {
        guard !isClosed, write == nil, (1...Self.maximumFrameSize).contains(data.count) else {
            completion(false)
            return
        }
        write = Write(data: data, completion: completion)
        scheduleWrite()
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        incoming.removeAll()
        read = nil
        write = nil
        didClose()
        onClose?()
        onClose = nil
    }

    func receive(_ data: Data) {
        guard !isClosed else { return }
        guard incoming.count + data.count <= Self.maximumBufferedBytes else {
            close()
            return
        }
        incoming.append(data)
        scheduleRead()
    }

    private func scheduleRead() {
        guard !readScheduled, let read, incoming.count >= read.count else { return }
        readScheduled = true
        DispatchQueue.main.async { [weak self] in self?.completeRead() }
    }

    private func completeRead() {
        readScheduled = false
        guard let read, !isClosed else { return }
        self.read = nil
        let data = Data(incoming.prefix(read.count))
        incoming.removeFirst(read.count)
        read.receive(data)
    }

    private func scheduleWrite() {
        guard !writeScheduled, write != nil else { return }
        writeScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.writeScheduled = false
            self?.flushWrites()
        }
    }

    func flushWrites() {
        guard !isClosed, var write else { return }
        let limit = usesExtendedPackets ? min(negotiatedPacketSize(), Self.maximumPacketSize) : Self.defaultPacketSize
        let packetSize = max(limit, Self.defaultPacketSize)
        // Yield after submitting a few chunks if the Bluetooth queue has more room.
        for _ in 0..<8 {
            let end = min(write.offset + packetSize, write.data.count)
            let chunk = Data(write.data[write.offset..<end])
            guard indicate(chunk) else { return }
            write.offset = end
            self.write = write
            if end == write.data.count {
                self.write = nil
                write.completion(true)
                return
            }
        }
        scheduleWrite()
    }
}
