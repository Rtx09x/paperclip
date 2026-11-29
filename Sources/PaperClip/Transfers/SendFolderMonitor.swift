import Darwin
import Foundation

@MainActor
final class SendFolderMonitor {
    private struct Observation {
        let fingerprint: String
        let firstSeen: ContinuousClock.Instant
    }

    private let clock = ContinuousClock()
    private var watcher: DispatchSourceFileSystemObject?
    private var nextScan: Task<Void, Never>?
    private var observations: [URL: Observation] = [:]
    private var delivered: [URL: String] = [:]
    private var directory: URL?
    private var generation = 0
    private var onReady: ((URL, String) -> Bool)?

    deinit {
        watcher?.cancel()
        nextScan?.cancel()
    }

    func start(directory: URL, onReady: @escaping (URL, String) -> Bool) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var info = stat()
        guard lstat(directory.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else {
            throw CocoaError(.fileReadNoPermission)
        }
        let fd = open(directory.path, O_EVTONLY | O_NOFOLLOW)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        self.directory = directory
        self.onReady = onReady
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .delete, .rename], queue: .main
        )
        let generation = self.generation
        source.setEventHandler { [weak self] in
            Task { @MainActor in
                guard let self, self.generation == generation else { return }
                self.scan()
            }
        }
        source.setCancelHandler { close(fd) }
        watcher = source
        source.resume()
        scan()
    }

    func stop() {
        generation += 1
        watcher?.cancel()
        watcher = nil
        nextScan?.cancel()
        nextScan = nil
        observations.removeAll()
        delivered.removeAll()
        directory = nil
        onReady = nil
    }

    private func scan() {
        nextScan?.cancel()
        nextScan = nil
        guard let directory, let contents = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        ) else { return }
        let present = Set(contents)
        delivered = delivered.filter { present.contains($0.key) }
        observations = observations.filter { present.contains($0.key) }
        let now = clock.now
        for url in contents {
            guard let fingerprint = try? TransferDisk.fingerprint(url), delivered[url] != fingerprint else {
                observations[url] = nil
                continue
            }
            if let existing = observations[url], existing.fingerprint == fingerprint {
                if existing.firstSeen.duration(to: now) >= .seconds(3) {
                    observations[url] = nil
                    if onReady?(url, fingerprint) == true { delivered[url] = fingerprint }
                }
            } else {
                observations[url] = Observation(fingerprint: fingerprint, firstSeen: now)
            }
        }
        guard !observations.isEmpty else { return }
        nextScan = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.scan()
        }
    }
}
