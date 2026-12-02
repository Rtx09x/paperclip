import CryptoKit
import Foundation

@MainActor
final class TransferSender {
    private final class Stream {
        let reader: FileHandle
        var offset: Int64
        var hash: SHA256
        let binaryChunks: Bool
        var inFlight = 0
        var chunkSize: Int { binaryChunks ? LinkWire.binaryChunkSize : TransferDisk.maxChunk }

        init(url: URL, offset: Int64, hash: SHA256, binaryChunks: Bool) throws {
            reader = try FileHandle(forReadingFrom: url)
            try reader.seek(toOffset: UInt64(offset))
            self.offset = offset
            self.hash = hash
            self.binaryChunks = binaryChunks
        }
    }

    private let channel: TransferChannel
    private let item: (String) -> TransferItem?
    private let recordProgress: (String, Int64) -> Void
    private let fail: (String, String) -> Void
    private var preparing: [String: Task<Void, Never>] = [:]
    private var streams: [String: Stream] = [:]
    private var ready: [String] = []
    private var framesPending = 0
    private var read: Task<Void, Never>?

    init(
        channel: TransferChannel,
        item: @escaping (String) -> TransferItem?,
        recordProgress: @escaping (String, Int64) -> Void,
        fail: @escaping (String, String) -> Void
    ) {
        self.channel = channel
        self.item = item
        self.recordProgress = recordProgress
        self.fail = fail
    }

    func contains(_ id: String) -> Bool { preparing[id] != nil || streams[id] != nil }

    func start(_ item: TransferItem, source: URL, offset: Int64, binaryChunks: Bool) {
        let id = item.id
        let worker = Task.detached(priority: .utility) {
            try TransferDisk.prefixHash(source, byteCount: offset)
        }
        preparing[id] = Task { [weak self] in
            let result = await withTaskCancellationHandler {
                await worker.result
            } onCancel: { worker.cancel() }
            guard !Task.isCancelled, let self else { return }
            self.preparing[id] = nil
            do {
                guard try TransferDisk.fingerprint(source) == item.sourceFingerprint else {
                    self.fail(id, "The source file changed before it could be sent.")
                    return
                }
                self.streams[id] = try Stream(url: source, offset: offset, hash: result.get(), binaryChunks: binaryChunks)
                self.ready.append(id)
                self.pump()
            } catch {
                self.fail(id, error.localizedDescription)
            }
        }
    }

    func stop(_ id: String) {
        preparing.removeValue(forKey: id)?.cancel()
        if let stream = streams.removeValue(forKey: id) {
            TransferDisk.closeChunkHandle(stream.reader)
        }
        ready.removeAll { $0 == id }
    }

    func reset() {
        for task in preparing.values { task.cancel() }
        preparing.removeAll()
        for stream in streams.values { TransferDisk.closeChunkHandle(stream.reader) }
        streams.removeAll()
        ready.removeAll()
        read?.cancel()
        read = nil
        framesPending = 0
    }

    private func pump() {
        // One disk read can run while the prior chunk clears the ordered link.
        guard read == nil else { return }
        while framesPending < 2, !ready.isEmpty {
            let id = ready.removeFirst()
            guard let stream = streams[id], let item = item(id) else { continue }
            if stream.offset == item.size {
                // The final chunk completion puts this stream back on the queue.
                guard stream.inFlight == 0 else { continue }
                finish(item, stream: stream)
                continue
            }
            let count = Int(min(Int64(stream.chunkSize), item.size - stream.offset))
            read = Task { [weak self] in
                let result: Result<Data?, any Error>
                do { result = .success(try await TransferDisk.readChunk(from: stream.reader, count: count)) }
                catch { result = .failure(error) }
                guard !Task.isCancelled else { return }
                self?.finishRead(result, id: id, stream: stream)
            }
            return
        }
    }

    private func finish(_ item: TransferItem, stream: Stream) {
        do {
            guard let source = item.fileURL, try TransferDisk.fingerprint(source) == item.sourceFingerprint else {
                fail(item.id, "The source file changed during transfer.")
                return
            }
            stop(item.id)
            channel.enqueue([
                "type": "fileEnd", "id": item.id, "sha256": TransferDisk.hex(stream.hash.finalize())
            ], completion: nil)
        } catch {
            fail(item.id, error.localizedDescription)
        }
    }

    private func finishRead(_ result: Result<Data?, any Error>, id: String, stream: Stream) {
        read = nil
        defer { pump() }
        guard streams[id] === stream, let item = item(id) else { return }
        switch result {
        case .success(let data?) where !data.isEmpty:
            let offset = stream.offset
            stream.hash.update(data: data)
            stream.offset += Int64(data.count)
            let end = stream.offset
            let payload: Any = stream.binaryChunks ? data : data.base64EncodedString()
            framesPending += 1
            stream.inFlight += 1
            channel.enqueue(["type": "fileChunk", "id": id, "offset": offset, "data": payload]) { [weak self] _ in
                guard let self else { return }
                self.framesPending -= 1
                if self.streams[id] === stream, let item = self.item(id) {
                    stream.inFlight -= 1
                    self.recordProgress(id, end)
                    if stream.inFlight == 0 && stream.offset == item.size && !self.ready.contains(id) {
                        self.ready.append(id)
                    }
                }
                self.pump()
            }
            if end < item.size { ready.append(id) }
        case .success:
            fail(id, "The source file ended unexpectedly.")
        case .failure(let error):
            fail(id, error.localizedDescription)
        }
    }
}
