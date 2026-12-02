import AppKit
import ImageIO
import UniformTypeIdentifiers

@MainActor
final class PhonePhotoRequest {
    private struct Pending {
        let id: UUID
        let expires: ContinuousClock.Instant
        var transferID: String?
    }

    private var pending: Pending?
    private var opening: Task<Void, Never>?
    var copyPhoto: ((URL) -> Void)?
    var copyBluetoothPhoto: ((Data) -> Void)?

    func begin(now: ContinuousClock.Instant = .now) -> String {
        clear()
        let id = UUID()
        pending = Pending(id: id, expires: now.advanced(by: .seconds(300)))
        return id.uuidString.lowercased()
    }

    func claim(transferID: String, requestID: UUID, now: ContinuousClock.Instant = .now) {
        guard let pending, pending.id == requestID, pending.transferID == nil,
              now < pending.expires else { return }
        self.pending?.transferID = transferID
    }

    func finish(_ item: TransferItem, now: ContinuousClock.Instant = .now) {
        guard let pending, pending.transferID == item.id else { return }
        self.pending = nil
        guard now < pending.expires, item.status == .completed, let url = item.fileURL else { return }
        let size = item.size
        opening = Task { [weak self] in
            let matches = await Task.detached(priority: .utility) { Self.isPhoto(url, size: size) }.value
            guard !Task.isCancelled, let self else { return }
            opening = nil
            if matches { copyPhoto?(url) }
        }
    }

    func finishBluetoothPhoto(_ message: [String: Any], now: ContinuousClock.Instant = .now) {
        guard let pending, pending.transferID == nil, now < pending.expires,
              let request = message["requestId"] as? String, request.utf8.count == 36,
              UUID(uuidString: request) == pending.id,
              message["mime"] as? String == "image/jpeg",
              let image = message["image"] as? String, image.utf8.count <= 466_668,
              let data = Data(base64Encoded: image), (8...350_000).contains(data.count),
              data.starts(with: [0xff, 0xd8, 0xff]) else { return }
        self.pending = nil
        opening = Task { [weak self] in
            let matches = await Task.detached(priority: .utility) {
                let options = [kCGImageSourceShouldCache: false] as CFDictionary
                guard let source = CGImageSourceCreateWithData(data as CFData, options) else { return false }
                return Self.matchesImage(source, type: .jpeg, options: options)
            }.value
            guard !Task.isCancelled, let self else { return }
            opening = nil
            if matches { copyBluetoothPhoto?(data) }
        }
    }

    func clear() {
        pending = nil
        opening?.cancel()
        opening = nil
    }

    func cancel(id: UUID) {
        if pending?.id == id { clear() }
    }

    nonisolated private static func isPhoto(_ url: URL, size: Int64) -> Bool {
        guard (8...32 * 1024 * 1024).contains(size), (try? TransferDisk.fileSize(url)) == size,
              let input = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? input.close() }
        guard let header = try? input.read(upToCount: 8), header.count == 8 else { return false }
        let type: UTType
        switch url.pathExtension.lowercased() {
        case "jpg", "jpeg":
            guard header.starts(with: [0xff, 0xd8, 0xff]) else { return false }
            type = .jpeg
        case "png" where header == Data([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]): type = .png
        default: return false
        }
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options) else { return false }
        return matchesImage(source, type: type, options: options)
    }

    nonisolated private static func matchesImage(_ source: CGImageSource, type: UTType, options: CFDictionary) -> Bool {
        guard CGImageSourceGetType(source) as String? == type.identifier,
              CGImageSourceGetStatus(source) == .statusComplete,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              (1...12_000).contains(width), (1...12_000).contains(height) else { return false }
        return width * height <= 48_000_000
    }
}
