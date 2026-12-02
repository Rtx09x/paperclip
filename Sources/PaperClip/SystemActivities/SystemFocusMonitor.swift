import Darwin
import Foundation
import OSLog

enum SystemFocusAccess: Equatable, Sendable {
    case disabled, available, accessRequired, unavailable
}

struct SystemFocusMode: Equatable, Sendable {
    let id: String
    let name: String?
    let symbolName: String?
}

@MainActor
final class SystemFocusMonitor {
    private(set) var access: SystemFocusAccess = .disabled
    private(set) var currentMode: SystemFocusMode?
    var onAccessChange: ((SystemFocusAccess) -> Void)?
    var onModeChange: ((SystemFocusMode?, SystemFocusMode?) -> Void)?

    private let directory: URL
    private let assertions: URL
    private let configurations: URL
    private var enabled = false
    private var watches: [URL: FocusFileWatch] = [:]
    private var refreshTask: Task<Void, Never>?

    init(directory: URL = URL.homeDirectory.appendingPathComponent("Library/DoNotDisturb/DB", isDirectory: true)) {
        self.directory = directory
        assertions = directory.appendingPathComponent("Assertions.json")
        configurations = directory.appendingPathComponent("ModeConfigurations.json")
    }

    func setEnabled(_ value: Bool) {
        guard enabled != value else { return }
        enabled = value
        if value {
            refresh()
        } else {
            refreshTask?.cancel()
            refreshTask = nil
            watches.removeAll()
            currentMode = nil
            updateAccess(.disabled)
        }
    }

    /// Retrying is explicit while access is denied. No watch or timer stays active.
    func refresh() {
        guard enabled else { return }
        refreshTask?.cancel()
        refreshTask = nil

        // Watch before the first read so a replacement during a refresh is observed.
        for url in [directory, assertions, configurations] where watches[url] == nil {
            watches[url] = FocusFileWatch(url: url) { [weak self] flags in
                self?.fileChanged(at: url, flags: flags)
            }
        }

        let mode: SystemFocusMode?
        do {
            let id = try Self.activeIdentifier(in: Data(contentsOf: assertions))
            mode = id.map { Self.mode(id: $0, configurations: try? Data(contentsOf: configurations)) }
        } catch {
            currentMode = nil
            if Self.isAccessDenied(error) {
                watches.removeAll()
                updateAccess(.accessRequired)
            } else {
                updateAccess(.unavailable)
            }
            return
        }

        let hadBaseline = access == .available
        let previous = currentMode
        currentMode = mode
        updateAccess(.available)
        if hadBaseline, previous?.id != mode?.id { onModeChange?(previous, mode) }
    }

    private func fileChanged(at url: URL, flags: DispatchSource.FileSystemEvent) {
        guard enabled else { return }
        if !flags.intersection([.delete, .rename, .revoke]).isEmpty {
            if url == directory { watches.removeAll() }
            else { watches.removeValue(forKey: url) }
        }
        refreshTask?.cancel()
        refreshTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(75))
            guard !Task.isCancelled else { return }
            self?.refresh()
        }
    }

    private func updateAccess(_ value: SystemFocusAccess) {
        guard access != value else { return }
        access = value
        Logger(subsystem: "dev.paperclip.companion", category: "Focus").notice("Focus observer: \(String(describing: value), privacy: .public)")
        onAccessChange?(value)
    }

    private enum StoreError: Error { case unknownActiveMode }

    private struct Database<Content: Decodable>: Decodable {
        let data: [Content]
    }

    private struct Assertions: Decodable {
        struct Record: Decodable {
            struct Details: Decodable {
                let assertionDetailsModeIdentifier: String?
            }

            let assertionDetails: Details?
            let assertionStartDateTimestamp: Double?
        }

        let storeAssertionRecords: [Record]?
    }

    private struct Configurations: Decodable {
        struct Entry: Decodable {
            struct Mode: Decodable {
                let modeIdentifier: String?
                let name: String?
                let symbolImageName: String?
            }

            let mode: Mode
        }

        let modeConfigurations: [String: Entry]
    }

    private static func activeIdentifier(in data: Data) throws -> String? {
        let database = try JSONDecoder().decode(Database<Assertions>.self, from: data)
        let records = database.data.flatMap { $0.storeAssertionRecords ?? [] }
        guard !records.isEmpty else { return nil }

        let modes = try records.map { record in
            guard let id = nonEmpty(record.assertionDetails?.assertionDetailsModeIdentifier) else {
                throw StoreError.unknownActiveMode
            }
            return (id: id, date: record.assertionStartDateTimestamp)
        }
        if Set(modes.map(\.id)).count == 1 { return modes[0].id }

        let dates = modes.compactMap(\.date)
        guard dates.count == modes.count, let latest = dates.max() else { throw StoreError.unknownActiveMode }
        let latestIDs = Set(modes.filter { $0.date == latest }.map(\.id))
        guard latestIDs.count == 1 else { throw StoreError.unknownActiveMode }
        return latestIDs.first
    }

    private static func mode(id: String, configurations: Data?) -> SystemFocusMode {
        let database = configurations.flatMap { try? JSONDecoder().decode(Database<Configurations>.self, from: $0) }
        let storedMode = database?.data.lazy.compactMap { entry in
            let keyed = entry.modeConfigurations[id]?.mode
            if let keyed, keyed.modeIdentifier == nil || keyed.modeIdentifier == id { return keyed }
            return entry.modeConfigurations.values.first(where: { $0.mode.modeIdentifier == id })?.mode
        }.first
        return SystemFocusMode(id: id, name: nonEmpty(storedMode?.name), symbolName: nonEmpty(storedMode?.symbolImageName))
    }

    private static func nonEmpty(_ string: String?) -> String? {
        guard let value = string?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }

    private static func isAccessDenied(_ error: Error) -> Bool {
        let detail = error as NSError
        switch detail.domain {
        case NSCocoaErrorDomain where detail.code == CocoaError.fileReadNoPermission.rawValue:
            return true
        case NSPOSIXErrorDomain where detail.code == Int(EPERM) || detail.code == Int(EACCES):
            return true
        default:
            return false
        }
    }
}

private final class FocusFileWatch {
    private let source: DispatchSourceFileSystemObject

    init?(url: URL, onEvent: @escaping @MainActor (DispatchSource.FileSystemEvent) -> Void) {
        let descriptor = open(url.path, O_EVTONLY | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: [.write, .extend, .attrib, .rename, .delete, .revoke],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            guard let self else { return }
            MainActor.assumeIsolated { onEvent(self.source.data) }
        }
        source.setCancelHandler { _ = close(descriptor) }
        source.resume()
    }

    deinit { source.cancel() }
}
