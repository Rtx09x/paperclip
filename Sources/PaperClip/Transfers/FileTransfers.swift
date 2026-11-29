import Combine
import CryptoKit
import Foundation

@MainActor
final class FileTransfers: ObservableObject {
    typealias Send = TransferChannel.Send

    @Published private(set) var items: [TransferItem]
    @Published private(set) var lastError: String?
    @Published var destination: URL {
        didSet {
            defaults.set(destination.path, forKey: "transferDestination")
            configureOutbox()
        }
    }
    @Published var autoAccept: Bool {
        didSet { defaults.set(autoAccept, forKey: "transferAutoAccept") }
    }
    @Published var watchSendFolder: Bool {
        didSet {
            defaults.set(watchSendFolder, forKey: "transferWatchSendFolder")
            configureOutbox()
        }
    }

    private let channel: TransferChannel
    private let defaults: UserDefaults
    private let storage: URL
    private var connected = false
    private var peerGeneration = 0
    private var writers: [String: FileHandle] = [:]
    private var writingChunk = false
    private var deferredReceptions: [String] = []
    private var outgoing: [String: OutgoingStream] = [:]
    private var pendingStreams: [String] = []
    private var bulkFramePending = false
    private var bulkRead: Task<Void, Never>?
    private var accepting: [String: Task<Void, Never>] = [:]
    private var verifying: [String: Task<Void, Never>] = [:]
    private let outbox = SendFolderMonitor()

    init(
        send: @escaping Send,
        defaults: UserDefaults = .standard,
        storage: URL? = nil
    ) {
        channel = TransferChannel(send: send)
        self.defaults = defaults
        self.storage = storage ?? URL.applicationSupportDirectory.appendingPathComponent("PaperClip/Transfers")
        destination = defaults.string(forKey: "transferDestination").map {
            URL(fileURLWithPath: $0, isDirectory: true)
        } ?? URL.downloadsDirectory.appendingPathComponent("PaperClip", isDirectory: true)
        autoAccept = defaults.object(forKey: "transferAutoAccept") == nil || defaults.bool(forKey: "transferAutoAccept")
        watchSendFolder = defaults.bool(forKey: "transferWatchSendFolder")
        let history = self.storage.appendingPathComponent("history.json")
        do {
            items = try JSONDecoder().decode([TransferItem].self, from: Data(contentsOf: history))
        } catch let error as NSError where error.domain == NSCocoaErrorDomain
            && error.code == NSFileReadNoSuchFileError {
            items = []
        } catch {
            items = []
            lastError = "Couldn’t load transfer history: \(error.localizedDescription)"
        }
        restore()
        configureOutbox()
    }

    func setConnected(_ value: Bool) {
        guard connected != value else { return }
        connected = value
        if value {
            for item in items.reversed() {
                if item.pendingCancellation { sendCancellation(item.id) }
                if item.direction == .outgoing, !item.status.isFinished, !item.locallyPaused {
                    sendOffer(item.id)
                }
            }
        } else {
            channel.reset()
            pendingStreams.removeAll()
            bulkRead?.cancel()
            bulkRead = nil
            bulkFramePending = false
            for index in items.indices where !items[index].status.isFinished {
                let item = items[index]
                stopIO(item.id)
                if item.locallyPaused || item.status == .paused { continue }
                if item.direction == .outgoing {
                    items[index].status = .queued
                } else if item.approved {
                    items[index].status = .paused
                }
            }
            save()
        }
    }

    func resetPeer() {
        setConnected(false)
        peerGeneration += 1
        for index in items.indices {
            items[index].pendingCancellation = false
            items[index].retired = true
            if !items[index].status.isFinished { finish(index, status: .canceled) }
        }
        save()
    }

    func offer(_ urls: [URL]) {
        for url in urls {
            do {
                let resources = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                if resources.isDirectory == true, resources.isSymbolicLink != true {
                    archiveAndOffer(url)
                } else {
                    try enqueue(url, name: url.lastPathComponent)
                }
            } catch {
                lastError = "Couldn’t queue \(url.lastPathComponent): \(error.localizedDescription)"
            }
        }
    }

    func accept(_ id: String) {
        guard let index = index(for: id), items[index].direction == .incoming,
              items[index].status == .awaitingAcceptance else { return }
        if connected {
            beginReception(index)
        } else {
            items[index].approved = true
            items[index].status = .paused
            save()
        }
    }

    func reject(_ id: String) {
        guard let index = index(for: id), items[index].direction == .incoming,
              items[index].status == .awaitingAcceptance else { return }
        finish(index, status: .rejected)
        emit("fileReject", id: id)
    }

    func pause(_ id: String) {
        guard let index = index(for: id),
              [.queued, .offered, .transferring].contains(items[index].status) else { return }
        stopIO(id)
        items[index].locallyPaused = true
        items[index].status = .paused
        save()
        emit("filePause", id: id)
    }

    func resume(_ id: String) {
        guard let index = index(for: id), items[index].status == .paused else { return }
        items[index].locallyPaused = false
        if items[index].direction == .outgoing {
            items[index].status = .queued
            save()
            sendOffer(id)
        } else {
            if items[index].approved {
                if connected { beginReception(index) }
                else { save() }
            } else {
                items[index].status = .awaitingAcceptance
                save()
            }
        }
    }

    func cancel(_ id: String) {
        guard let index = index(for: id), !items[index].status.isFinished else { return }
        items[index].pendingCancellation = true
        finish(index, status: .canceled)
        sendCancellation(id)
    }

    func receive(_ message: [String: Any], completion: @escaping () -> Void) {
        var waitsForWrite = false
        defer { if !waitsForWrite { completion() } }
        guard connected, let type = message["type"] as? String, let id = message["id"] as? String,
              !id.isEmpty, id.utf8.count <= 128 else { return }

        if type == "fileOffer" {
            receiveOffer(id, message)
            return
        }
        guard let index = index(for: id) else { return }
        switch type {
        case "fileAccept":
            guard items[index].direction == .outgoing, !items[index].status.isFinished,
                  !items[index].locallyPaused else { return }
            guard let offset = TransferDisk.integer(message["offset"]), offset <= items[index].size else {
                fail(index, "The device sent an invalid resume offset.")
                return
            }
            beginSending(index, offset: offset)
        case "fileReject":
            guard items[index].direction == .outgoing, !items[index].status.isFinished else { return }
            finish(index, status: .rejected)
        case "fileChunk":
            waitsForWrite = receiveChunk(index, message, completion: completion)
        case "fileEnd":
            receiveEnd(index, message)
        case "fileComplete":
            guard items[index].direction == .outgoing, !items[index].status.isFinished else { return }
            finish(index, status: .completed)
        case "filePause":
            guard !items[index].status.isFinished, items[index].status != .awaitingAcceptance else { return }
            stopIO(id)
            items[index].status = .paused
            save()
        case "fileCancel":
            guard !items[index].status.isFinished else { return }
            finish(index, status: .canceled)
        default:
            break
        }
    }

    private func receiveOffer(_ id: String, _ message: [String: Any]) {
        guard let name = message["name"] as? String, !name.isEmpty, name.utf8.count <= 1024,
              let size = TransferDisk.integer(message["size"]) else {
            emit("fileReject", id: id)
            return
        }
        if let index = items.firstIndex(where: { $0.id == id }) {
            let item = items[index]
            guard !item.retired, item.direction == .incoming, item.name == name, item.size == size else {
                emit("fileReject", id: id)
                return
            }
            switch item.status {
            case .completed: emit("fileComplete", id: id)
            case .rejected, .failed: emit("fileReject", id: id)
            case .canceled: emit("fileCancel", id: id)
            default:
                if item.locallyPaused {
                    emit("filePause", id: id)
                } else if item.approved {
                    beginReception(index)
                } else if autoAccept {
                    accept(id)
                }
            }
            return
        }

        items.insert(.init(id: id, name: name, size: size, direction: .incoming, status: .awaitingAcceptance), at: 0)
        save()
        if autoAccept { accept(id) }
    }

    private func beginReception(_ index: Int) {
        let item = items[index]
        if verifying[item.id] != nil { return }
        if writingChunk {
            // A pause or session change can retire a writer before its last write returns.
            // Wait before reading the partial's size or accepting bytes on a new session.
            if !deferredReceptions.contains(item.id) { deferredReceptions.append(item.id) }
            if !item.approved {
                items[index].approved = true
                items[index].status = .paused
                save()
            }
            return
        }
        do {
            let partial = try item.partialURL ?? TransferDisk.partial(in: destination)
            items[index].partialURL = partial
            let offset = try TransferDisk.fileSize(partial)
            guard offset <= item.size else { throw CocoaError(.fileReadCorruptFile) }
            closeWriter(item.id)
            let writer = try FileHandle(forWritingTo: partial)
            writers[item.id] = writer
            try writer.seek(toOffset: UInt64(offset))
            items[index].bytesTransferred = offset
            items[index].approved = true
            items[index].status = .transferring
            try persist()
            emit("fileAccept", id: item.id, fields: ["offset": offset])
        } catch {
            fail(index, error.localizedDescription)
        }
    }

    private func receiveChunk(_ index: Int, _ message: [String: Any], completion: @escaping () -> Void) -> Bool {
        let item = items[index]
        guard !writingChunk, item.direction == .incoming, item.status == .transferring,
              let writer = writers[item.id] else { return false }
        guard let offset = TransferDisk.integer(message["offset"]),
              let encoded = message["data"] as? String,
              encoded.utf8.count <= ((TransferDisk.maxChunk + 2) / 3) * 4,
              let data = Data(base64Encoded: encoded), !data.isEmpty, data.count <= TransferDisk.maxChunk,
              offset <= item.size, Int64(data.count) <= item.size - offset else {
            fail(index, "The device sent an invalid file chunk.")
            return false
        }
        let end = offset + Int64(data.count)
        if end <= item.bytesTransferred { return false }
        guard offset == item.bytesTransferred else {
            fail(index, "A file chunk arrived out of order.")
            return false
        }
        writingChunk = true
        TransferDisk.writeChunk(data, to: writer) { [weak self] result in
            defer { completion() }
            guard let self else { return }
            self.writingChunk = false
            if self.writers[item.id] === writer, let index = self.index(for: item.id) {
                switch result {
                case .success: self.items[index].bytesTransferred = end
                case .failure(let error): self.fail(index, error.localizedDescription)
                }
            }
            let deferred = self.deferredReceptions
            self.deferredReceptions.removeAll()
            if self.connected {
                for id in deferred {
                    if let index = self.index(for: id) { self.beginReception(index) }
                }
            }
        }
        return true
    }

    private func receiveEnd(_ index: Int, _ message: [String: Any]) {
        let item = items[index]
        guard item.direction == .incoming else { return }
        let suppliedHash = message["sha256"] as? String
        if item.status == .completed {
            if let suppliedHash, suppliedHash == item.sha256 { emit("fileComplete", id: item.id) }
            return
        }
        guard item.status == .transferring, verifying[item.id] == nil else { return }
        guard let suppliedHash, suppliedHash.utf8.count == 64,
              suppliedHash.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              item.bytesTransferred == item.size, let partial = item.partialURL else {
            fail(index, "The file ended before it could be verified.")
            return
        }
        do {
            try writers[item.id]?.synchronize()
        } catch {
            fail(index, error.localizedDescription)
            return
        }
        closeWriter(item.id)
        verifying[item.id] = Task {
            let worker = Task.detached(priority: .utility) {
                let hash = try TransferDisk.prefixHash(partial, byteCount: item.size)
                return TransferDisk.hex(hash.finalize())
            }
            let result = await withTaskCancellationHandler {
                await worker.result
            } onCancel: { worker.cancel() }
            guard !Task.isCancelled, let index = self.index(for: item.id) else { return }
            verifying[item.id] = nil
            do {
                guard try result.get() == suppliedHash else {
                    self.fail(index, "The received file didn’t match its checksum.")
                    return
                }
                self.items[index].sha256 = suppliedHash
                try self.commit(index, partial: partial)
            } catch {
                self.fail(index, error.localizedDescription)
            }
        }
    }

    private func commit(_ index: Int, partial: URL) throws {
        for attempt in 0..<10_000 {
            let target = try TransferDisk.commitTarget(partial, name: items[index].name, attempt: attempt)
            items[index].pendingCommit = target
            try persist()
            if try TransferDisk.moveExclusively(partial, to: target.url) {
                let id = items[index].id
                items[index].fileURL = target.url
                items[index].partialURL = nil
                // The journal can resolve a crash after the move using the file's identity.
                finish(index, status: .completed)
                emit("fileComplete", id: id)
                return
            }
        }
        throw CocoaError(.fileWriteFileExists)
    }

    private func archiveAndOffer(_ url: URL) {
        let generation = peerGeneration
        let target = storage.appendingPathComponent("Outgoing/\(UUID().uuidString).zip")
        let task = Task.detached(priority: .utility) {
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try TransferDisk.archiveFolder(url, to: target)
        }
        Task {
            do {
                try await task.value
                guard generation == peerGeneration else {
                    try? FileManager.default.removeItem(at: target)
                    return
                }
                try enqueue(target, name: url.lastPathComponent + ".zip", managed: true)
            } catch {
                try? FileManager.default.removeItem(at: target)
                lastError = "Couldn’t package \(url.lastPathComponent): \(error.localizedDescription)"
            }
        }
    }

    private func enqueue(_ url: URL, name: String, managed: Bool = false, outboxFingerprint: String? = nil) throws {
        let size = try TransferDisk.fileSize(url)
        var item = TransferItem(id: UUID().uuidString, name: name, size: size, direction: .outgoing, status: .queued, fileURL: url)
        item.managedSource = managed
        item.outboxFingerprint = outboxFingerprint
        item.sourceFingerprint = try TransferDisk.fingerprint(url)
        items.insert(item, at: 0)
        do {
            try persist()
        } catch {
            items.remove(at: 0)
            throw error
        }
        sendOffer(item.id)
    }

    private func sendOffer(_ id: String) {
        guard connected, let index = index(for: id) else { return }
        let item = items[index]
        items[index].status = .offered
        emit("fileOffer", id: id, fields: ["name": item.name, "size": item.size])
    }

    private func beginSending(_ index: Int, offset: Int64) {
        let item = items[index]
        guard let source = item.fileURL else { return }
        stopIO(item.id)
        items[index].bytesTransferred = offset
        items[index].status = .transferring
        let worker = Task.detached(priority: .utility) {
            try TransferDisk.prefixHash(source, byteCount: offset)
        }
        accepting[item.id] = Task {
            let result = await withTaskCancellationHandler {
                await worker.result
            } onCancel: { worker.cancel() }
            guard !Task.isCancelled, let index = self.index(for: item.id) else { return }
            accepting[item.id] = nil
            do {
                guard try TransferDisk.fingerprint(source) == item.sourceFingerprint else {
                    self.fail(index, "The source file changed before it could be sent.")
                    return
                }
                let stream = try OutgoingStream(url: source, offset: offset, hash: result.get())
                outgoing[item.id] = stream
                pendingStreams.append(item.id)
                pumpNext()
            } catch {
                self.fail(index, error.localizedDescription)
            }
        }
    }

    private func pumpNext() {
        guard connected, !bulkFramePending, !pendingStreams.isEmpty else { return }
        let id = pendingStreams.removeFirst()
        guard let stream = outgoing[id], let index = index(for: id) else {
            pumpNext()
            return
        }
        let item = items[index]
        do {
            if stream.offset == item.size {
                guard let source = item.fileURL, try TransferDisk.fingerprint(source) == item.sourceFingerprint else {
                    fail(index, "The source file changed during transfer.")
                    pumpNext()
                    return
                }
                outgoing[id] = nil
                TransferDisk.closeChunkHandle(stream.reader)
                emit("fileEnd", id: id, fields: ["sha256": TransferDisk.hex(stream.hash.finalize())])
                pumpNext()
                return
            }
            let count = Int(min(Int64(TransferDisk.maxChunk), item.size - stream.offset))
            bulkFramePending = true
            bulkRead = Task { [weak self] in
                let result: Result<Data?, any Error>
                do { result = .success(try await TransferDisk.readChunk(from: stream.reader, count: count)) }
                catch { result = .failure(error) }
                guard !Task.isCancelled, let self else { return }
                self.finishReadingChunk(result, id: id, stream: stream)
            }
        } catch {
            fail(index, error.localizedDescription)
            pumpNext()
        }
    }

    private func finishReadingChunk(_ result: Result<Data?, any Error>, id: String, stream: OutgoingStream) {
        bulkRead = nil
        guard outgoing[id] === stream, let index = index(for: id) else {
            bulkFramePending = false
            pumpNext()
            return
        }
        switch result {
        case .success(let data?) where !data.isEmpty:
            let offset = stream.offset
            stream.hash.update(data: data)
            stream.offset += Int64(data.count)
            emit("fileChunk", id: id, fields: ["offset": offset, "data": data.base64EncodedString()]) { [weak self] _ in
                guard let self else { return }
                self.bulkFramePending = false
                if self.outgoing[id] === stream, let index = self.index(for: id) {
                    self.items[index].bytesTransferred = stream.offset
                    self.pendingStreams.append(id)
                }
                self.pumpNext()
            }
            return
        case .success:
            fail(index, "The source file ended unexpectedly.")
        case .failure(let error):
            fail(index, error.localizedDescription)
        }
        bulkFramePending = false
        pumpNext()
    }

    private func configureOutbox() {
        outbox.stop()
        guard watchSendFolder else { return }
        do {
            try outbox.start(directory: destination.appendingPathComponent("Send", isDirectory: true)) { [weak self] url, fingerprint in
                guard let self else { return false }
                if self.items.contains(where: {
                    $0.outboxFingerprint == fingerprint && $0.fileURL == url
                }) { return true }
                do {
                    try self.enqueue(url, name: url.lastPathComponent, outboxFingerprint: fingerprint)
                    return true
                } catch {
                    self.lastError = "Couldn’t queue \(url.lastPathComponent): \(error.localizedDescription)"
                    return false
                }
            }
        } catch {
            lastError = "Couldn’t watch the Send folder: \(error.localizedDescription)"
        }
    }

    private func index(for id: String) -> Int? {
        items.firstIndex { $0.id == id && !$0.retired }
    }

    private func closeWriter(_ id: String) {
        if let writer = writers.removeValue(forKey: id) { TransferDisk.closeChunkHandle(writer) }
    }

    private func stopIO(_ id: String) {
        deferredReceptions.removeAll { $0 == id }
        closeWriter(id)
        if let stream = outgoing.removeValue(forKey: id) { TransferDisk.closeChunkHandle(stream.reader) }
        pendingStreams.removeAll { $0 == id }
        accepting.removeValue(forKey: id)?.cancel()
        verifying.removeValue(forKey: id)?.cancel()
    }

    private func finish(_ index: Int, status: TransferItem.Status, error: String? = nil) {
        let item = items[index]
        stopIO(item.id)
        if let partial = item.partialURL { try? FileManager.default.removeItem(at: partial) }
        if item.managedSource, let source = item.fileURL {
            try? FileManager.default.removeItem(at: source)
            items[index].fileURL = nil
        }
        items[index].partialURL = nil
        items[index].pendingCommit = nil
        items[index].status = status
        items[index].error = error
        if status == .completed { items[index].bytesTransferred = item.size }
        save()
    }

    private func fail(_ index: Int, _ message: String) {
        let id = items[index].id
        lastError = "\(items[index].name) · \(message)"
        finish(index, status: .failed, error: message)
        emit("fileCancel", id: id)
    }

    private func emit(
        _ type: String,
        id: String,
        fields: [String: Any] = [:],
        completion: ((Bool) -> Void)? = nil
    ) {
        guard connected else { return }
        var message = fields
        message["type"] = type
        message["id"] = id
        channel.enqueue(message, completion: completion)
    }

    private func sendCancellation(_ id: String) {
        emit("fileCancel", id: id) { [weak self] sent in
            guard sent, let self, let index = self.index(for: id) else { return }
            self.items[index].pendingCancellation = false
            self.save()
        }
    }

    private func save() {
        do { try persist() }
        catch { lastError = "Couldn’t save transfer history: \(error.localizedDescription)" }
    }

    private func persist() throws {
        try FileManager.default.createDirectory(at: storage, withIntermediateDirectories: true)
        try JSONEncoder().encode(items).write(to: storage.appendingPathComponent("history.json"), options: .atomic)
    }

    private func restore() {
        var changed = false
        for index in items.indices where !items[index].status.isFinished {
            let item = items[index]
            if let commit = item.pendingCommit, TransferDisk.matches(commit) {
                items[index].fileURL = commit.url
                items[index].bytesTransferred = item.size
                items[index].status = .completed
                items[index].partialURL = nil
                items[index].pendingCommit = nil
            } else if item.direction == .incoming, let partial = item.partialURL {
                if let size = try? TransferDisk.fileSize(partial), size <= item.size {
                    items[index].bytesTransferred = size
                    items[index].status = .paused
                    items[index].pendingCommit = nil
                } else {
                    items[index].error = "The partial file is unavailable."
                    items[index].status = .failed
                    items[index].partialURL = nil
                    items[index].pendingCommit = nil
                }
            } else if item.direction == .outgoing, !item.locallyPaused {
                items[index].status = .queued
            }
            changed = true
        }
        if changed { save() }
    }

    private final class OutgoingStream {
        let reader: FileHandle
        var offset: Int64
        var hash: SHA256

        init(url: URL, offset: Int64, hash: SHA256) throws {
            reader = try FileHandle(forReadingFrom: url)
            try reader.seek(toOffset: UInt64(offset))
            self.offset = offset
            self.hash = hash
        }
    }
}
