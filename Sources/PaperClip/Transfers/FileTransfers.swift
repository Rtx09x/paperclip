import Combine
import Foundation

@MainActor
final class FileTransfers: ObservableObject {
    typealias Send = TransferChannel.Send

    @Published private(set) var items: [TransferItem]
    @Published private(set) var lastError: String?
    var onPhotoOffer: ((String, UUID) -> Void)?
    var onIncomingFinished: ((TransferItem) -> Void)?
    var onCompleted: ((TransferItem) -> Void)?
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
    private let history: TransferHistory
    private var previousOutboxFingerprints: Set<String>
    private var paired = false
    private var connected = false
    private var peerGeneration = 0
    private var binaryOffers: Set<String> = []
    private var writers: [String: FileHandle] = [:]
    private var writingChunk = false
    private var deferredReceptions: [String] = []
    private lazy var sender = TransferSender(
        channel: channel,
        item: { [weak self] id in
            guard let self, let index = self.index(for: id) else { return nil }
            return self.items[index]
        },
        recordProgress: { [weak self] id, bytes in
            guard let self, let index = self.index(for: id) else { return }
            self.items[index].bytesTransferred = bytes
        },
        fail: { [weak self] id, message in
            guard let self, let index = self.index(for: id) else { return }
            self.fail(index, message)
        }
    )
    private var verifying: [String: Task<Void, Never>] = [:]
    private let outbox = SendFolderMonitor()

    init(
        send: @escaping Send,
        defaults: UserDefaults = .standard,
        storage: URL? = nil
    ) {
        channel = TransferChannel(send: send)
        self.defaults = defaults
        let history = TransferHistory(
            directory: storage ?? URL.applicationSupportDirectory.appendingPathComponent("PaperClip/Transfers")
        )
        self.history = history
        previousOutboxFingerprints = Set(defaults.stringArray(forKey: "transferPreviousOutboxFingerprints") ?? [])
        destination = defaults.string(forKey: "transferDestination").map {
            URL(fileURLWithPath: $0, isDirectory: true)
        } ?? URL.downloadsDirectory.appendingPathComponent("PaperClip", isDirectory: true)
        autoAccept = defaults.object(forKey: "transferAutoAccept") == nil || defaults.bool(forKey: "transferAutoAccept")
        watchSendFolder = defaults.bool(forKey: "transferWatchSendFolder")
        do {
            items = try history.load()
        } catch {
            items = []
            lastError = "Couldn’t load transfer history: \(error.localizedDescription)"
        }
        if items.contains(where: \.retired) { discardRetiredHistory() }
        if history.recover(&items) { save() }
    }

    func setPaired(_ value: Bool) {
        guard paired != value else { return }
        paired = value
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
            binaryOffers.removeAll()
            sender.reset()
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
            let item = items[index]
            stopIO(item.id)
            items[index].retired = true
        }
        lastError = nil
        // Journal retirement before removing any staged files or clearing the history.
        save()
        discardRetiredHistory()
    }

    private func discardRetiredHistory() {
        // Existing files in Send belonged to the old pairing. Keep only their fingerprints.
        let retired = items.filter(\.retired)
        previousOutboxFingerprints.formUnion(retired.compactMap(\.outboxFingerprint))
        for item in retired {
            if let partial = item.partialURL { try? FileManager.default.removeItem(at: partial) }
            if item.managedSource, let source = item.fileURL { try? FileManager.default.removeItem(at: source) }
        }
        defaults.set(Array(previousOutboxFingerprints), forKey: "transferPreviousOutboxFingerprints")
        items.removeAll(where: \.retired)
        save()
    }

    func offer(_ urls: [URL]) {
        guard paired else { return }
        lastError = nil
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
        if connected && items[index].remotelyPaused != true {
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
        guard let index = index(for: id), items[index].canResume else { return }
        items[index].locallyPaused = false
        items[index].remotelyPaused = nil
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
            if sender.contains(id), offset <= items[index].bytesTransferred { return }
            items[index].remotelyPaused = nil
            beginSending(index, offset: offset, binaryChunks: message["binaryChunks"] as? Bool == true)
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
            guard !items[index].status.isFinished else { return }
            stopIO(id)
            items[index].remotelyPaused = true
            if items[index].status != .awaitingAcceptance { items[index].status = .paused }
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
            if !item.status.isFinished, writers[id] == nil {
                rememberChunkEncoding(id, offer: message)
            }
            switch item.status {
            case .completed: emit("fileComplete", id: id)
            case .rejected, .failed: emit("fileReject", id: id)
            case .canceled: emit("fileCancel", id: id)
            default:
                if item.locallyPaused {
                    emit("filePause", id: id)
                } else {
                    if item.remotelyPaused == true {
                        items[index].remotelyPaused = nil
                        save()
                    }
                    if item.approved { beginReception(index) }
                    else if autoAccept { accept(id) }
                }
            }
            return
        }

        items.insert(.init(id: id, name: name, size: size, direction: .incoming, status: .awaitingAcceptance), at: 0)
        rememberChunkEncoding(id, offer: message)
        if let request = message["photoRequestId"] as? String, request.utf8.count == 36,
           let requestID = UUID(uuidString: request) {
            onPhotoOffer?(id, requestID)
        }
        save()
        if autoAccept { accept(id) }
    }

    private func rememberChunkEncoding(_ id: String, offer: [String: Any]) {
        if offer["binaryChunks"] as? Bool == true { binaryOffers.insert(id) }
        else { binaryOffers.remove(id) }
    }

    private func beginReception(_ index: Int) {
        let item = items[index]
        guard writers[item.id] == nil, verifying[item.id] == nil else { return }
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
            var acceptance: [String: Any] = ["offset": offset]
            if binaryOffers.contains(item.id) { acceptance["binaryChunks"] = true }
            emit("fileAccept", id: item.id, fields: acceptance)
        } catch {
            fail(index, error.localizedDescription)
        }
    }

    private func receiveChunk(_ index: Int, _ message: [String: Any], completion: @escaping () -> Void) -> Bool {
        let item = items[index]
        guard !writingChunk, item.direction == .incoming, item.status == .transferring,
              let writer = writers[item.id] else { return false }
        let data: Data?
        if let raw = message["data"] as? Data, binaryOffers.contains(item.id), raw.count <= LinkWire.binaryChunkSize {
            data = raw
        } else if let encoded = message["data"] as? String,
                  encoded.utf8.count <= ((TransferDisk.maxChunk + 2) / 3) * 4,
                  let legacy = Data(base64Encoded: encoded), legacy.count <= TransferDisk.maxChunk {
            data = legacy
        } else {
            data = nil
        }
        guard let offset = TransferDisk.integer(message["offset"]),
              let data, !data.isEmpty, offset <= item.size, Int64(data.count) <= item.size - offset else {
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

    /// The system can remove a Shortcuts input as soon as its action returns.
    func offerTemporaryFile(
        from url: URL?, name: String, authorize: () throws -> Void, data: @escaping @Sendable () -> Data
    ) async throws {
        guard paired else { throw CocoaError(.userCancelled) }
        let generation = peerGeneration
        let directory = history.directory.appendingPathComponent("Outgoing", isDirectory: true)
        let target = directory.appendingPathComponent(UUID().uuidString)
        let worker = Task.detached(priority: .utility) {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if let url {
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                _ = try TransferDisk.fileSize(url)
                try FileManager.default.copyItem(at: url, to: target)
            } else {
                try data().write(to: target, options: .atomic)
            }
        }
        do {
            try await worker.value
            try Task.checkCancellation()
            guard paired, generation == peerGeneration else { throw CocoaError(.userCancelled) }
            try authorize()
            try enqueue(target, name: TransferDisk.safeName(name), managed: true)
        } catch {
            try? FileManager.default.removeItem(at: target)
            throw error
        }
    }

    private func archiveAndOffer(_ url: URL) {
        let generation = peerGeneration
        let target = history.directory.appendingPathComponent("Outgoing/\(UUID().uuidString).zip")
        let task = Task.detached(priority: .utility) {
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try TransferDisk.archiveFolder(url, to: target)
        }
        Task {
            do {
                try await task.value
                guard paired, generation == peerGeneration else {
                    try? FileManager.default.removeItem(at: target)
                    return
                }
                try enqueue(target, name: url.lastPathComponent + ".zip", managed: true)
            } catch {
                try? FileManager.default.removeItem(at: target)
                guard paired, generation == peerGeneration else { return }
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
        // Reoffer after reconnect in case the receiver resumed while offline.
        // A fresh fileAccept, rather than the offer itself, releases its pause.
        if item.remotelyPaused != true { items[index].status = .offered }
        emit("fileOffer", id: id, fields: ["name": item.name, "size": item.size, "binaryChunks": true])
    }

    private func beginSending(_ index: Int, offset: Int64, binaryChunks: Bool) {
        let item = items[index]
        guard let source = item.fileURL else {
            fail(index, "The source file is unavailable.")
            return
        }
        stopIO(item.id)
        items[index].bytesTransferred = offset
        items[index].status = .transferring
        sender.start(item, source: source, offset: offset, binaryChunks: binaryChunks)
    }

    private func configureOutbox() {
        outbox.stop()
        guard paired, watchSendFolder else { return }
        do {
            try outbox.start(directory: destination.appendingPathComponent("Send", isDirectory: true)) { [weak self] url, fingerprint in
                guard let self else { return false }
                if self.previousOutboxFingerprints.contains(fingerprint) { return true }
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
        sender.stop(id)
        verifying.removeValue(forKey: id)?.cancel()
    }

    private func finish(_ index: Int, status: TransferItem.Status, error: String? = nil) {
        let item = items[index]
        binaryOffers.remove(item.id)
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
        let finished = items[index]
        if item.direction == .incoming { onIncomingFinished?(finished) }
        if status == .completed { onCompleted?(finished) }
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
        try history.save(items)
    }
}
