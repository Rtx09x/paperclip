import Foundation

struct TransferItem: Identifiable, Codable {
    enum Direction: String, Codable {
        case incoming, outgoing
    }

    enum Status: String, Codable {
        case queued, offered, awaitingAcceptance, transferring, paused
        case completed, rejected, canceled, failed

        var isFinished: Bool {
            switch self {
            case .completed, .rejected, .canceled, .failed: return true
            default: return false
            }
        }
    }

    let id: String
    let name: String
    let size: Int64
    let direction: Direction
    let date: Date
    var status: Status
    var bytesTransferred: Int64 = 0
    var fileURL: URL?
    var error: String?
    var sha256: String?

    var fractionCompleted: Double {
        guard size > 0 else { return status == .completed ? 1 : 0 }
        return Double(bytesTransferred) / Double(size)
    }

    var approved = false
    var retired = false
    var locallyPaused = false
    var remotelyPaused: Bool?
    var partialURL: URL?
    var pendingCommit: PendingCommit?
    var pendingCancellation = false
    var managedSource = false
    var outboxFingerprint: String?
    var sourceFingerprint: String?

    enum CodingKeys: String, CodingKey {
        case id, name, size, direction, date, status, bytesTransferred, fileURL, error, sha256
        case approved, retired, locallyPaused, remotelyPaused, partialURL, pendingCommit, pendingCancellation
        case managedSource, outboxFingerprint, sourceFingerprint
    }

    var canResume: Bool { status == .paused && (locallyPaused || remotelyPaused != true) }

    init(id: String, name: String, size: Int64, direction: Direction, status: Status, fileURL: URL? = nil) {
        self.id = id
        self.name = name
        self.size = size
        self.direction = direction
        self.date = .now
        self.status = status
        self.fileURL = fileURL
    }

    struct PendingCommit: Codable {
        let url: URL
        let device: Int32
        let inode: UInt64
    }
}
