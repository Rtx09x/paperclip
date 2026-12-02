import Foundation

struct TransferHistory {
    let directory: URL
    private var file: URL { directory.appendingPathComponent("history.json") }

    func load() throws -> [TransferItem] {
        do {
            return try JSONDecoder().decode([TransferItem].self, from: Data(contentsOf: file))
        } catch let error as NSError where error.domain == NSCocoaErrorDomain
            && error.code == NSFileReadNoSuchFileError {
            return []
        }
    }

    func save(_ items: [TransferItem]) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(items).write(to: file, options: .atomic)
    }

    func recover(_ items: inout [TransferItem]) -> Bool {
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
            } else if item.direction == .outgoing, !item.locallyPaused, item.remotelyPaused != true {
                items[index].status = .queued
            }
            changed = true
        }
        return changed
    }
}
