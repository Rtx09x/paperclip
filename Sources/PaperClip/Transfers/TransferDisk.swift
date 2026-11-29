import CoreFoundation
import CryptoKit
import Darwin
import Foundation

enum TransferDisk {
    static let maxChunk = 128 * 1024
    static let maxInteger: Int64 = (1 << 53) - 1
    private static let chunkQueue = DispatchQueue(label: "PaperClip.TransferChunks", qos: .utility)

    static func readChunk(from reader: FileHandle, count: Int) async throws -> Data? {
        try await withCheckedThrowingContinuation { continuation in
            chunkQueue.async {
                continuation.resume(with: Result { try reader.read(upToCount: count) })
            }
        }
    }

    static func writeChunk(
        _ data: Data, to writer: FileHandle, completion: @escaping @MainActor (Result<Void, Error>) -> Void
    ) {
        chunkQueue.async {
            let result = Result { try writer.write(contentsOf: data) }
            DispatchQueue.main.async { completion(result) }
        }
    }

    static func closeChunkHandle(_ handle: FileHandle) {
        chunkQueue.async { try? handle.close() }
    }

    static func integer(_ raw: Any?) -> Int64? {
        guard let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let value = number.doubleValue
        guard value.isFinite, value >= 0, value <= Double(maxInteger), value.rounded() == value else { return nil }
        return Int64(value)
    }

    static func fileSize(_ url: URL) throws -> Int64 {
        try fileInfo(url).st_size
    }

    static func fingerprint(_ url: URL) throws -> String {
        let info = try fileInfo(url)
        return "\(info.st_dev):\(info.st_ino):\(info.st_size):\(info.st_mtimespec.tv_sec):\(info.st_mtimespec.tv_nsec)"
    }

    private static func fileInfo(_ url: URL) throws -> stat {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { throw posixError() }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_size >= 0, info.st_size <= maxInteger else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        return info
    }

    static func prefixHash(_ url: URL, byteCount: Int64) throws -> SHA256 {
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        var remaining = byteCount
        var hash = SHA256()
        while remaining > 0 {
            try Task.checkCancellation()
            let count = min(Int(remaining), maxChunk)
            guard let data = try input.read(upToCount: count), !data.isEmpty else {
                throw CocoaError(.fileReadCorruptFile)
            }
            hash.update(data: data)
            remaining -= Int64(data.count)
        }
        return hash
    }

    static func hex(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    static func partial(in directory: URL) throws -> URL {
        let staging = directory.appendingPathComponent(".paperclip-partials", isDirectory: true)
        try FileManager.default.createDirectory(
            at: staging, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        var info = stat()
        guard lstat(staging.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
              info.st_uid == geteuid(), info.st_mode & 0o022 == 0 else {
            throw CocoaError(.fileWriteNoPermission)
        }
        let url = staging.appendingPathComponent(UUID().uuidString)
        let fd = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd != -1 else { throw posixError() }
        close(fd)
        return url
    }

    static func commitTarget(_ partial: URL, name: String, attempt: Int) throws -> TransferItem.PendingCommit {
        var info = stat()
        guard lstat(partial.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let directory = partial.deletingLastPathComponent().deletingLastPathComponent()
        let safe = safeName(name)
        let url = directory.appendingPathComponent(attempt == 0 ? safe : collisionName(safe, attempt: attempt))
        return .init(url: url, device: info.st_dev, inode: info.st_ino)
    }

    static func matches(_ commit: TransferItem.PendingCommit) -> Bool {
        var info = stat()
        return lstat(commit.url.path, &info) == 0 && info.st_mode & S_IFMT == S_IFREG
            && info.st_dev == commit.device && info.st_ino == commit.inode
    }

    static func moveExclusively(_ partial: URL, to target: URL) throws -> Bool {
        if renamex_np(partial.path, target.path, UInt32(RENAME_EXCL)) == 0 { return true }
        if errno == EEXIST { return false }
        throw posixError()
    }

    static func archiveFolder(_ source: URL, to target: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", "--keepParent", source.path, target.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw CocoaError(.fileReadUnknown) }
    }

    private static func safeName(_ original: String) -> String {
        let prohibited = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/\\:"))
        let cleaned = original.unicodeScalars.map { prohibited.contains($0) ? "_" : String($0) }.joined()
        let trimmed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        guard !trimmed.isEmpty else { return "Received File" }
        guard trimmed.utf8.count > 240 else { return trimmed }
        let path = trimmed as NSString
        let suffix = path.pathExtension
        guard !suffix.isEmpty, suffix.utf8.count <= 48 else { return truncate(trimmed, to: 240) }
        return truncate(path.deletingPathExtension, to: 239 - suffix.utf8.count) + "." + suffix
    }

    private static func collisionName(_ name: String, attempt: Int) -> String {
        let path = name as NSString
        let suffix = path.pathExtension
        let ending = suffix.isEmpty ? " (\(attempt + 1))" : " (\(attempt + 1)).\(suffix)"
        if ending.utf8.count >= 240 { return "\(attempt + 1)-\(name)" }
        return truncate(path.deletingPathExtension, to: 250 - ending.utf8.count) + ending
    }

    private static func truncate(_ value: String, to maxBytes: Int) -> String {
        var result = ""
        var remaining = maxBytes
        for character in value {
            let bytes = String(character).utf8.count
            guard bytes <= remaining else { break }
            result.append(character)
            remaining -= bytes
        }
        return result.isEmpty ? "File" : result
    }

    private static func posixError() -> Error {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}
