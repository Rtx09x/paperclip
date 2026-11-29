import AppKit
import CoreServices
import Foundation

@MainActor
final class SystemMusicMonitor {
    var onChange: ((SystemMediaState?, SystemMusicAccess) -> Void)?

    nonisolated private static let bundleID = "com.apple.Music"
    private let automationQueue = DispatchQueue(label: "PaperClip.MusicAutomation", qos: .utility)
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var activationObserver: NSObjectProtocol?
    private var reportingTask: Task<Void, Never>?
    private var cachedArtwork: Artwork?
    private var allowed = false
    private var sleeping = false

    private struct Artwork: Sendable {
        let id: String
        let data: Data?
    }

    func start() {
        guard !allowed else { return }
        allowed = true

        let center = NSWorkspace.shared.notificationCenter
        observers = [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification]
            .map { name in
                center.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                    guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                          app.bundleIdentifier == Self.bundleID else { return }
                    MainActor.assumeIsolated { self?.refreshNow() }
                }
            }
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshNow() }
        }
        refreshNow()
    }

    func stop() {
        allowed = false
        reportingTask?.cancel()
        reportingTask = nil
        timer?.invalidate()
        timer = nil
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        observers.removeAll()
        if let activationObserver {
            NotificationCenter.default.removeObserver(activationObserver)
            self.activationObserver = nil
        }
        cachedArtwork = nil
        onChange?(nil, .disabled)
    }

    deinit {
        reportingTask?.cancel()
        timer?.invalidate()
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        if let activationObserver { NotificationCenter.default.removeObserver(activationObserver) }
    }

    func setSleeping(_ value: Bool) {
        sleeping = value
        if value {
            reportingTask?.cancel()
            reportingTask = nil
            timer?.invalidate()
            timer = nil
        } else {
            refreshNow()
        }
    }

    func requestAccess() async {
        guard allowed, let pid = musicProcessID(),
              Bundle.main.object(forInfoDictionaryKey: "NSAppleEventsUsageDescription") is String else {
            refreshNow()
            return
        }

        _ = await onAutomationQueue { MusicEvents(processID: pid).access(ask: true) }
        refreshNow()
    }

    func open() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleID) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    func perform(_ action: String, position: Int64?) {
        guard allowed, !sleeping, let pid = musicProcessID() else { return }
        Task { [weak self] in
            guard let self else { return }
            await onAutomationQueue { MusicEvents(processID: pid).perform(action, position: position) }
            refreshNow()
        }
    }

    private func musicProcessID() -> pid_t? {
        NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).first?.processIdentifier
    }

    private func scheduleRefresh(after interval: TimeInterval) {
        let timer = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshNow() }
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func refreshNow() {
        timer?.invalidate()
        timer = nil
        reportingTask?.cancel()
        reportingTask = nil
        guard allowed, !sleeping else { return }
        guard let pid = musicProcessID() else {
            cachedArtwork = nil
            onChange?(nil, .appNotRunning)
            return
        }

        let artwork = cachedArtwork
        reportingTask = Task { [weak self] in
            guard let self else { return }
            let result = await onAutomationQueue {
                MusicEvents(processID: pid).read(cachedArtwork: artwork)
            }
            guard !Task.isCancelled, allowed, !sleeping, musicProcessID() == pid else { return }
            cachedArtwork = result.artwork
            onChange?(result.state, result.access)
            if result.access == .available || result.access == .unavailable {
                scheduleRefresh(after: result.state?.playing == true ? 3 : 12)
            }
        }
    }

    private func onAutomationQueue<Value: Sendable>(_ operation: @escaping @Sendable () -> Value) async -> Value {
        await withCheckedContinuation { continuation in
            automationQueue.async {
                continuation.resume(returning: operation())
            }
        }
    }

    // The four-character identifiers are declared in Music.app's public scripting dictionary.
    private struct MusicEvents {
        let processID: pid_t
        private var target: NSAppleEventDescriptor { NSAppleEventDescriptor(processIdentifier: processID) }
        private var track: NSAppleEventDescriptor { property("pTrk") }

        func access(ask: Bool = false) -> SystemMusicAccess {
            let descriptor = target
            guard let pointer = descriptor.aeDesc else { return .unavailable }
            switch AEDeterminePermissionToAutomateTarget(pointer, AEEventClass(kAECoreSuite), AEEventID(kAEGetData), ask) {
            case noErr: return .available
            case OSStatus(errAEEventWouldRequireUserConsent): return .permissionRequired
            case OSStatus(errAEEventNotPermitted): return .denied
            default: return .unavailable
            }
        }

        func read(cachedArtwork: Artwork?) -> (state: SystemMediaState?, access: SystemMusicAccess, artwork: Artwork?) {
            let access = access()
            guard access == .available else { return (nil, access, nil) }

            guard let playerState = get(property("pPlS"))?.enumCodeValue else { return (nil, .unavailable, cachedArtwork) }
            guard playerState != code("kPSS") else { return (nil, .available, cachedArtwork) }
            let playing = playerState == code("kPSP")
            let title = get(property("pnam", of: track))?.stringValue ??
                get(property("pStT"))?.stringValue
            guard let title, !title.isEmpty else { return (nil, .available, nil) }

            let artist = get(property("pArt", of: track))?.stringValue ?? ""
            let duration = milliseconds(get(property("pDur", of: track))?.doubleValue)
                .flatMap { $0 > 0 ? $0 : nil }
            let position = duration == nil ? nil : milliseconds(get(property("pPos"))?.doubleValue)
            let sampledAt = Date()
            var actions = ["play", "pause", "next", "previous"]
            if duration != nil, position != nil { actions.append("seek") }

            let shuffle = get(property("pShE"))?.booleanValue
            let repeatMode = get(property("pRpt")).flatMap { descriptor in
                switch descriptor.enumCodeValue {
                case code("kRpO"): return "off"
                case code("kRp1"): return "one"
                case code("kAll"): return "all"
                default: return nil
                }
            } as String?
            let favorite = get(property("pLov", of: track))?.booleanValue
            let trackID = get(property("pPIS", of: track))?.stringValue ?? "\(title)\t\(artist)"
            let artwork: Artwork
            if let cachedArtwork, cachedArtwork.id == trackID {
                artwork = cachedArtwork
            } else {
                let data = get(property("pRaw", of: object("cArt", form: DescType(formAbsolutePosition),
                    key: NSAppleEventDescriptor(int32: 1), container: track)))?.data
                artwork = Artwork(id: trackID, data: data.flatMap { $0.count <= 4 * 1024 * 1024 ? $0 : nil })
            }
            let state = SystemMediaState(
                title: title,
                artist: artist,
                source: "Music",
                playing: playing,
                position: position,
                duration: duration,
                actions: actions,
                artwork: artwork.data,
                sampledAt: sampledAt,
                shuffle: shuffle,
                repeatMode: repeatMode,
                favorite: favorite
            )
            return (state, .available, artwork)
        }

        func perform(_ action: String, position: Int64?) {
            guard access() == .available else { return }
            switch action {
            case "play": _ = send(code("hook"), code("Play"))
            case "pause": _ = send(code("hook"), code("Paus"))
            case "next": _ = send(code("hook"), code("Next"))
            case "previous": _ = send(code("hook"), code("Prev"))
            case "seek":
                guard let position, position >= 0 else { return }
                set(property("pPos"), to: NSAppleEventDescriptor(double: Double(position) / 1000))
            case "shuffle":
                guard let value = get(property("pShE"))?.booleanValue else { return }
                set(property("pShE"), to: NSAppleEventDescriptor(boolean: !value))
            case "repeat":
                guard let value = get(property("pRpt"))?.enumCodeValue else { return }
                let next: OSType
                switch value {
                case code("kRpO"): next = code("kAll")
                case code("kAll"): next = code("kRp1")
                default: next = code("kRpO")
                }
                set(property("pRpt"), to: NSAppleEventDescriptor(enumCode: next))
            case "favorite":
                let property = property("pLov", of: track)
                guard let value = get(property)?.booleanValue else { return }
                set(property, to: NSAppleEventDescriptor(boolean: !value))
            default: return
            }
        }

        private func milliseconds(_ seconds: Double?) -> Int64? {
            guard let seconds, seconds.isFinite, seconds >= 0, seconds < Double(Int64.max / 1000) else { return nil }
            return Int64((seconds * 1000).rounded())
        }

        private func property(_ name: String, of container: NSAppleEventDescriptor = .null()) -> NSAppleEventDescriptor {
            object("prop", form: DescType(formPropertyID),
                key: NSAppleEventDescriptor(typeCode: code(name)), container: container)
        }

        private func object(
            _ desiredClass: String,
            form: DescType,
            key: NSAppleEventDescriptor,
            container: NSAppleEventDescriptor
        ) -> NSAppleEventDescriptor {
            let record = NSAppleEventDescriptor.record()
            record.setDescriptor(NSAppleEventDescriptor(typeCode: code(desiredClass)), forKeyword: AEKeyword(keyAEDesiredClass))
            record.setDescriptor(NSAppleEventDescriptor(enumCode: form), forKeyword: AEKeyword(keyAEKeyForm))
            record.setDescriptor(key, forKeyword: AEKeyword(keyAEKeyData))
            record.setDescriptor(container, forKeyword: AEKeyword(keyAEContainer))
            return record.coerce(toDescriptorType: DescType(typeObjectSpecifier)) ?? .null()
        }

        private func get(_ object: NSAppleEventDescriptor) -> NSAppleEventDescriptor? {
            send(AEEventClass(kAECoreSuite), AEEventID(kAEGetData), object: object)?
                .paramDescriptor(forKeyword: AEKeyword(keyDirectObject))
        }

        private func set(_ object: NSAppleEventDescriptor, to value: NSAppleEventDescriptor) {
            _ = send(AEEventClass(kAECoreSuite), AEEventID(kAESetData), object: object, value: value)
        }

        private func send(
            _ eventClass: AEEventClass,
            _ eventID: AEEventID,
            object: NSAppleEventDescriptor? = nil,
            value: NSAppleEventDescriptor? = nil
        ) -> NSAppleEventDescriptor? {
            let event = NSAppleEventDescriptor(
                eventClass: eventClass, eventID: eventID, targetDescriptor: target,
                returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID)
            )
            if let object { event.setParam(object, forKeyword: AEKeyword(keyDirectObject)) }
            if let value { event.setParam(value, forKeyword: AEKeyword(keyAEData)) }
            let options: NSAppleEventDescriptor.SendOptions = [.waitForReply, .neverInteract]
            guard let reply = try? event.sendEvent(options: options, timeout: 1),
                  reply.paramDescriptor(forKeyword: AEKeyword(keyErrorNumber))?.int32Value ?? 0 == 0 else { return nil }
            return reply
        }

        private func code(_ label: String) -> OSType {
            label.utf8.reduce(0) { ($0 << 8) | OSType($1) }
        }
    }
}
