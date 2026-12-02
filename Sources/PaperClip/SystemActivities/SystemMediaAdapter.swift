import AppKit
import Foundation
import ImageIO

@MainActor
final class SystemMediaAdapter {
    enum Update: Sendable {
        case starting
        case snapshot(SystemMediaState?)
        case unavailable
    }

    var onUpdate: ((Update) -> Void)?
    private var stream: Process?
    private var reader: FileHandle?
    private var command: Process?
    private var pending: Task<Void, Never>?
    private var requested = false
    private var retries = 0
    private static let startupTime = Duration.seconds(3)
    private static let retryDelays = [Duration.milliseconds(300), .seconds(1), .seconds(2)]

    func start() {
        guard !requested else { return }
        requested = true
        retries = 0
        onUpdate?(.starting)
        beginStream()
    }

    private func beginStream() {
        guard requested else { return }
        guard let process = makeProcess(arguments: ["stream", "--micros", "--no-diff", "--debounce=35", "--allow-missing-title"]) else {
            onUpdate?(.unavailable)
            return
        }
        process.environment?["PAPERCLIP_STREAM_OWNER"] = String(ProcessInfo.processInfo.processIdentifier)
        let pipe = Pipe()
        let handle = pipe.fileHandleForReading
        let decoder = SystemMediaStreamDecoder()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { [weak self] process in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.stream === process else { return }
                self.clearStream()
                self.scheduleRetry()
            }
        }
        handle.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            guard let update = decoder.consume(data) else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.stream === process else { return }
                self.pending?.cancel()
                self.pending = nil
                self.onUpdate?(update)
            }
        }
        do {
            try process.run()
            stream = process
            reader = handle
            pending = Task { [weak self] in
                try? await Task.sleep(for: Self.startupTime)
                guard !Task.isCancelled, let self, self.stream === process else { return }
                self.pending = nil
                // A healthy stream can be silent while macOS has no active player.
                self.onUpdate?(.unavailable)
            }
        } catch {
            handle.readabilityHandler = nil
            scheduleRetry()
        }
    }

    private func scheduleRetry() {
        cancelCommand()
        guard requested else { return }
        guard retries < Self.retryDelays.count else {
            onUpdate?(.unavailable)
            return
        }
        let delay = Self.retryDelays[retries]
        retries += 1
        pending = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            self.pending = nil
            self.beginStream()
        }
        onUpdate?(.starting)
    }

    func stop() {
        requested = false
        let process = stream
        clearStream()
        if process?.isRunning == true { process?.terminate() }
        cancelCommand()
    }

    deinit {
        pending?.cancel()
        reader?.readabilityHandler = nil
        if stream?.isRunning == true { stream?.terminate() }
        if command?.isRunning == true { command?.terminate() }
    }

    func cancelCommand() {
        if command?.isRunning == true { command?.terminate() }
        command = nil
    }

    func perform(_ arguments: [String]) {
        guard let process = makeProcess(arguments: arguments) else { return }
        cancelCommand()
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { [weak self] process in
            DispatchQueue.main.async { [weak self] in
                if self?.command === process { self?.command = nil }
            }
        }
        do {
            try process.run()
            command = process
        } catch {
            command = nil
        }
    }

    private func clearStream() {
        pending?.cancel()
        pending = nil
        reader?.readabilityHandler = nil
        reader = nil
        stream = nil
    }

    private func makeProcess(arguments: [String]) -> Process? {
        guard let resources = Bundle.main.resourceURL, let frameworks = Bundle.main.privateFrameworksURL else { return nil }
        let script = resources.appendingPathComponent("MediaRemoteAdapter/mediaremote-adapter.pl")
        let framework = frameworks.appendingPathComponent("MediaRemoteAdapter.framework")
        let interpreter = "/usr/bin/perl"
        guard FileManager.default.fileExists(atPath: script.path),
              FileManager.default.fileExists(atPath: framework.path),
              FileManager.default.isExecutableFile(atPath: interpreter) else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: interpreter)
        process.arguments = [script.path, framework.path] + arguments
        process.environment = ["PATH": "/usr/bin:/bin", "LC_ALL": "C.UTF-8"]
        process.standardInput = FileHandle.nullDevice
        return process
    }
}

/// Frames whole JSON snapshots from a bounded subprocess pipe before publishing on the main actor.
final class SystemMediaStreamDecoder: @unchecked Sendable {
    private let lock = NSLock()
    private var pending = Data()
    private var dropping = false
    private static let maximumLineBytes = 6 * 1024 * 1024
    private static let maximumArtworkBytes = 4 * 1024 * 1024

    func consume(_ input: Data) -> SystemMediaAdapter.Update? {
        lock.withLock {
            var update: SystemMediaAdapter.Update?
            var start = input.startIndex
            while start < input.endIndex {
                let newline = input[start...].firstIndex(of: 0x0A)
                let end = newline ?? input.endIndex
                if !dropping {
                    if pending.count + end - start <= Self.maximumLineBytes {
                        pending.append(input[start..<end])
                    } else {
                        pending.removeAll()
                        dropping = true
                    }
                }
                guard let newline else { break }
                if !dropping, let decoded = Self.decode(pending) { update = decoded }
                if dropping { update = .snapshot(nil) }
                pending.removeAll(keepingCapacity: true)
                dropping = false
                start = newline + 1
            }
            return update
        }
    }

    private static func decode(_ line: Data) -> SystemMediaAdapter.Update? {
        guard let frame = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              frame["type"] as? String == "data", frame["diff"] as? Bool == false,
              let payload = frame["payload"] as? [String: Any] else { return nil }
        let parent = (payload["parentApplicationBundleIdentifier"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        guard let bundle = parent ?? (payload["bundleIdentifier"] as? String), !bundle.isEmpty,
              let playing = payload["playing"] as? Bool else { return .snapshot(nil) }

        let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first
        let source = app?.localizedName ?? bundle
        let title = String((payload["title"] as? String ?? "").prefix(512))
        let artist = String((payload["artist"] as? String ?? "").prefix(256))
        let album = String((payload["album"] as? String ?? "").prefix(256))
        let position = milliseconds(payload["elapsedTimeMicros"])
        let duration = milliseconds(payload["durationMicros"]).flatMap { $0 > 0 ? $0 : nil }
        let sampledAt: Date
        if let timestamp = payload["timestampEpochMicros"] as? Int64, timestamp > 0 {
            sampledAt = min(Date(), Date(timeIntervalSince1970: Double(timestamp) / 1_000_000))
        } else {
            sampledAt = Date()
        }

        let commands = payload["supportedCommands"] as? [[String: Any]]
        let enabled = Set((commands ?? []).compactMap { command in
            command["enabled"] as? Bool == true ? command["id"] as? Int : nil
        })
        let mapping = [(0, "play"), (1, "pause"), (2, "toggle"), (4, "next"), (5, "previous")]
        var actions = commands == nil ? ["toggle"] : mapping.compactMap { enabled.contains($0.0) ? $0.1 : nil }
        if enabled.contains(24), duration != nil, position != nil { actions.append("seek") }
        // MediaRemote's absolute repeat/shuffle commands follow SeekToPlaybackPosition.
        let shuffle = (enabled.contains(26) ? payload["shuffleMode"] as? Int : nil).flatMap { mode in
            switch mode { case 1: return false; case 2, 3: return true; default: return nil }
        }
        let repeatMode = (enabled.contains(25) ? payload["repeatMode"] as? Int : nil).flatMap { mode in
            switch mode { case 1: return "off"; case 2: return "one"; case 3: return "all"; default: return nil }
        }
        let artwork = validArtwork(payload["artworkData"] as? String)
        return .snapshot(SystemMediaState(
            title: title, artist: artist, album: album, source: source, sourceBundleIdentifier: bundle,
            playing: playing, position: position, duration: duration,
            actions: actions, artwork: artwork, sampledAt: sampledAt,
            shuffle: shuffle, repeatMode: repeatMode
        ))
    }

    private static func milliseconds(_ value: Any?) -> Int64? {
        guard let micros = value as? Int64, micros >= 0 else { return nil }
        return micros / 1000
    }

    private static func validArtwork(_ encoded: String?) -> Data? {
        guard let encoded, encoded.utf8.count <= ((maximumArtworkBytes + 2) / 3) * 4,
              let data = Data(base64Encoded: encoded), data.count <= maximumArtworkBytes,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int,
              (1...4096).contains(width), (1...4096).contains(height) else { return nil }
        return data
    }
}
