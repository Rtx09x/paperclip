import AppKit
import Foundation

enum SystemMediaSource: String, CaseIterable, Sendable {
    case music = "com.apple.Music"
    case spotify = "com.spotify.client"

    var title: String {
        switch self {
        case .music: return "Music"
        case .spotify: return "Spotify"
        }
    }
}

@MainActor
final class SystemMusicMonitor {
    var onChange: ((SystemMediaState?, [SystemMediaSource: SystemMusicAccess]) -> Void)?

    private struct Player {
        let source: SystemMediaSource
        let pid: pid_t
        let queue: DispatchQueue
    }

    private struct Sample {
        let player: Player
        let state: SystemMediaState?
        let access: SystemMusicAccess
        var artwork: NativePlaybackEvents.Artwork? = nil
    }

    private struct SpotifyArtworkKey: Equatable {
        let trackID: String
        let url: URL
    }

    private struct SpotifyArtworkRequest: Equatable {
        let key: SpotifyArtworkKey
        let pid: pid_t
    }

    private let queues = Dictionary(uniqueKeysWithValues: SystemMediaSource.allCases.map {
        ($0, DispatchQueue(label: "PaperClip.Playback.\($0.rawValue)", qos: .utility))
    })
    private let systemQueue = DispatchQueue(label: "PaperClip.Playback.System", qos: .utility)
    private let mediaAdapter = SystemMediaAdapter()
    private let mediaContinuity = SystemMediaContinuity()
    private var waitingForMediaAdapter = false
    private var usingMediaAdapter = false
    private var adapterState: SystemMediaState?
    private var accessStates: [SystemMediaSource: SystemMusicAccess] = [:]
    private var systemRemote: SystemMediaRemote?
    private var systemState: SystemMediaState?
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var activationObserver: NSObjectProtocol?
    private var polling: PlaybackRequest?
    private var actions: [PlaybackRequest] = []
    private var samples: [SystemMediaSource: Sample] = [:]
    private var playbackBegan: [SystemMediaSource: Date] = [:]
    private var selected: Sample?
    private var spotifyArtworkRequest: SpotifyArtworkRequest?
    private var spotifyArtworkTask: Task<Void, Never>?
    private var spotifyArtworkCache: (key: SpotifyArtworkKey, data: Data?)?
    private var allowed = false
    private var sleeping = false

    func start() {
        guard !allowed else { return }
        allowed = true
        systemRemote = SystemMediaRemote()
        mediaAdapter.onUpdate = { [weak self] update in self?.handleMediaAdapter(update) }
        mediaContinuity.onChange = { [weak self] state in
            guard let self, self.allowed, !self.sleeping, self.usingMediaAdapter else { return }
            self.onChange?(state, self.accessStates)
        }

        let center = NSWorkspace.shared.notificationCenter
        observers = [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification]
            .map { name in
                center.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                    guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                          let bundle = app.bundleIdentifier, SystemMediaSource(rawValue: bundle) != nil else { return }
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        if name == NSWorkspace.didTerminateApplicationNotification,
                           app.processIdentifier == self.spotifyArtworkRequest?.pid {
                            self.cancelSpotifyArtworkRequest()
                        }
                        self.refreshNow(refreshPermissions: true)
                    }
                }
            }
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshNow(refreshPermissions: true) }
        }
        if !sleeping { mediaAdapter.start() }
    }

    func stop() {
        allowed = false
        cancelWork()
        stopMediaAdapter()
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        observers.removeAll()
        if let activationObserver {
            NotificationCenter.default.removeObserver(activationObserver)
            self.activationObserver = nil
        }
        samples.removeAll()
        playbackBegan.removeAll()
        selected = nil
        systemRemote = nil
        systemState = nil
        accessStates.removeAll()
        spotifyArtworkCache = nil
        onChange?(nil, [:])
    }

    deinit {
        polling?.cancel()
        actions.forEach { $0.cancel() }
        spotifyArtworkTask?.cancel()
        timer?.invalidate()
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        if let activationObserver { NotificationCenter.default.removeObserver(activationObserver) }
    }

    func setSleeping(_ value: Bool) {
        guard sleeping != value else { return }
        sleeping = value
        if value {
            cancelWork()
            stopMediaAdapter()
        } else if allowed {
            mediaAdapter.start()
        }
    }

    func requestAccess(for source: SystemMediaSource) async {
        guard allowed, !sleeping, let player = player(for: source),
              Bundle.main.object(forInfoDictionaryKey: "NSAppleEventsUsageDescription") is String else {
            refreshNow()
            return
        }
        let request = PlaybackRequest()
        actions.append(request)
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            player.queue.async {
                let events = PlaybackAppleEvents(processID: player.pid, request: request)
                _ = events.access(ask: true)
                continuation.resume()
            }
        }
        finishAction(request, refreshPermissions: true)
    }

    func open() {
        guard allowed, !sleeping else { return }
        if let source = (adapterState ?? systemState)?.sourceBundleIdentifier,
           let app = NSRunningApplication.runningApplications(withBundleIdentifier: source).first {
            app.activate(options: [])
        } else if let selected, let app = runningApp(for: selected.player.source),
                  app.processIdentifier == selected.player.pid {
            app.activate(options: [])
        }
    }

    func perform(_ action: String, position: Int64?) {
        guard allowed, !sleeping else { return }
        if usingMediaAdapter {
            performMediaAdapterAction(action, position: position)
            return
        }
        if let systemRemote, let systemState, let source = systemState.sourceBundleIdentifier {
            guard systemState.actions.contains(action) else { return }
            let request = PlaybackRequest()
            actions.append(request)
            systemQueue.async { [weak self] in
                if !request.isCancelled { _ = systemRemote.perform(action, expectedBundle: source) }
                DispatchQueue.main.async { [weak self] in self?.finishAction(request) }
            }
            return
        }

        guard let selected, runningApp(for: selected.player.source)?.processIdentifier == selected.player.pid else { return }
        enqueue(for: selected.player) { events in
            NativePlaybackEvents(events: events, source: selected.player.source).perform(action, position: position)
        }
    }

    private func handleMediaAdapter(_ update: SystemMediaAdapter.Update) {
        guard allowed, !sleeping else { return }
        switch update {
        case .starting:
            waitingForMediaAdapter = true
            // Restarting the transport does not mean the player stopped. Keep
            // the last real session visible until new evidence or the deadline.
            cancelWork()
        case .snapshot(let state):
            let starting = !usingMediaAdapter
            waitingForMediaAdapter = false
            if starting {
                cancelWork()
                usingMediaAdapter = true
                systemState = nil
                selected = nil
            }
            if adapterState?.sourceBundleIdentifier != state?.sourceBundleIdentifier {
                mediaAdapter.cancelCommand()
            }
            adapterState = state
            mediaContinuity.accept(state)
            if starting { refreshNow(refreshPermissions: true) }
        case .unavailable:
            waitingForMediaAdapter = false
            usingMediaAdapter = false
            adapterState = nil
            mediaContinuity.reset()
            refreshNow()
        }
    }

    private func stopMediaAdapter() {
        mediaAdapter.stop()
        waitingForMediaAdapter = false
        usingMediaAdapter = false
        adapterState = nil
        mediaContinuity.reset()
    }

    private func performMediaAdapterAction(_ action: String, position: Int64?) {
        guard let state = adapterState, let bundle = state.sourceBundleIdentifier else { return }
        let command: [String]
        switch action {
        case "seek":
            guard state.actions.contains(action), let position, position >= 0, position <= Int64.max / 1000 else { return }
            command = ["seek", String(position * 1000)]
        case "shuffle":
            guard let shuffle = state.shuffle else { return }
            command = ["shuffle", shuffle ? "1" : "3"]
        case "repeat":
            guard let repeatMode = state.repeatMode else { return }
            command = ["repeat", repeatMode == "off" ? "3" : repeatMode == "all" ? "2" : "1"]
        default:
            let transport = ["play": "0", "pause": "1", "toggle": "2", "next": "4", "previous": "5"]
            guard state.actions.contains(action), let id = transport[action] else { return }
            command = ["send", id]
        }

        let request = PlaybackRequest()
        actions.append(request)
        let remote = systemRemote
        systemQueue.async { [weak self] in
            let matches = !request.isCancelled && (remote == nil || remote?.activeBundleIdentifier() == bundle)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.actions.removeAll { $0 === request }
                guard matches, !request.isCancelled, self.usingMediaAdapter,
                      self.adapterState?.sourceBundleIdentifier == bundle,
                      self.adapterState?.title == state.title else { return }
                self.mediaAdapter.perform(command)
            }
        }
    }

    private func runningApp(for source: SystemMediaSource) -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: source.rawValue).first
    }

    private func player(for source: SystemMediaSource) -> Player? {
        guard let app = runningApp(for: source), let queue = queues[source] else { return nil }
        return Player(source: source, pid: app.processIdentifier, queue: queue)
    }

    private func cancelWork() {
        polling?.cancel()
        polling = nil
        actions.forEach { $0.cancel() }
        actions.removeAll()
        cancelSpotifyArtworkRequest()
        timer?.invalidate()
        timer = nil
    }

    private func cancelSpotifyArtworkRequest() {
        spotifyArtworkTask?.cancel()
        spotifyArtworkTask = nil
        spotifyArtworkRequest = nil
    }

    private func spotifyArtwork(for sample: Sample?) -> Data? {
        guard allowed, !sleeping, let sample, sample.player.source == .spotify, sample.state != nil,
              let artwork = sample.artwork, let url = artwork.url else {
            cancelSpotifyArtworkRequest()
            return nil
        }

        let key = SpotifyArtworkKey(trackID: artwork.id, url: url)
        let request = SpotifyArtworkRequest(key: key, pid: sample.player.pid)
        if spotifyArtworkRequest == request { return nil }
        cancelSpotifyArtworkRequest()
        if spotifyArtworkCache?.key == key { return spotifyArtworkCache?.data }

        spotifyArtworkRequest = request
        spotifyArtworkTask = Task { [weak self] in
            let data = await SpotifyArtworkDownload.fetch(url)
            guard !Task.isCancelled, let self, spotifyArtworkRequest == request else { return }
            spotifyArtworkTask = nil
            spotifyArtworkRequest = nil
            guard runningApp(for: .spotify)?.processIdentifier == request.pid else { return }
            spotifyArtworkCache = (key, data)
            if data != nil { refreshNow() }
        }
        return nil
    }

    private func enqueue(for player: Player, operation: @escaping @Sendable (PlaybackAppleEvents) -> Void) {
        let request = PlaybackRequest()
        actions.append(request)
        player.queue.async { [weak self] in
            operation(PlaybackAppleEvents(processID: player.pid, request: request))
            DispatchQueue.main.async { [weak self] in self?.finishAction(request) }
        }
    }

    private func finishAction(_ request: PlaybackRequest, refreshPermissions: Bool = false) {
        actions.removeAll { $0 === request }
        guard !request.isCancelled else { return }
        refreshNow(refreshPermissions: refreshPermissions)
    }

    private func scheduleRefresh(after interval: TimeInterval) {
        let timer = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshNow() }
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func refreshNow(refreshPermissions: Bool = false) {
        timer?.invalidate()
        timer = nil
        polling?.cancel()
        polling = nil
        guard allowed, !sleeping else { return }
        let permissionsOnly = usingMediaAdapter || waitingForMediaAdapter
        guard !permissionsOnly || refreshPermissions else { return }

        let players = SystemMediaSource.allCases.compactMap { player(for: $0) }
        guard !players.isEmpty || systemRemote != nil else {
            accept([], activeBundleIdentifier: nil)
            return
        }
        let request = PlaybackRequest()
        polling = request
        let cached = samples
        let remote = permissionsOnly ? nil : systemRemote
        let systemQueue = systemQueue

        Task { [weak self] in
            let origin: String?
            if let remote {
                origin = await withCheckedContinuation { continuation in
                    systemQueue.async {
                        continuation.resume(returning: request.isCancelled ? nil : remote.activeBundleIdentifier())
                    }
                }
            } else {
                origin = nil
            }
            guard !request.isCancelled else { return }
            let activeBundleIdentifier = origin.flatMap { bundle in
                let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first
                return app?.localizedName?.isEmpty == false ? bundle : nil
            }
            if let activeBundleIdentifier, activeBundleIdentifier != SystemMediaSource.spotify.rawValue {
                self?.cancelSpotifyArtworkRequest()
            }
            let incoming = await withTaskGroup(of: Sample.self) { group in
                for player in players {
                    let prior = cached[player.source].flatMap { $0.player.pid == player.pid ? $0 : nil }
                    let isActive = !permissionsOnly && (activeBundleIdentifier == nil || activeBundleIdentifier == player.source.rawValue)
                    group.addTask {
                        if !isActive, !refreshPermissions, let prior {
                            return Sample(player: player, state: nil, access: prior.access, artwork: prior.artwork)
                        }
                        return await withCheckedContinuation { continuation in
                            player.queue.async {
                                let events = PlaybackAppleEvents(processID: player.pid, request: request)
                                guard isActive else {
                                    continuation.resume(returning: Sample(player: player, state: nil,
                                                                          access: events.access(), artwork: prior?.artwork))
                                    return
                                }
                                let result = NativePlaybackEvents(events: events, source: player.source)
                                    .read(cachedArtwork: prior?.artwork)
                                continuation.resume(returning: Sample(player: player, state: result.state,
                                                                      access: result.access, artwork: result.artwork))
                            }
                        }
                    }
                }
                var result: [Sample] = []
                for await sample in group { result.append(sample) }
                return result
            }
            guard let self, !request.isCancelled, polling === request else { return }
            polling = nil
            accept(incoming, activeBundleIdentifier: activeBundleIdentifier)
        }
    }

    private func accept(_ incoming: [Sample], activeBundleIdentifier: String?) {
        let now = Date()
        let frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier.flatMap(SystemMediaSource.init(rawValue:))
        let valid = incoming.filter { runningApp(for: $0.player.source)?.processIdentifier == $0.player.pid }
        var access = [SystemMediaSource: SystemMusicAccess]()
        var current = [SystemMediaSource: Sample]()
        for source in SystemMediaSource.allCases { access[source] = .appNotRunning }

        for sample in valid {
            let source = sample.player.source
            if let state = sample.state, state.playing {
                let before = samples[source]
                if before?.state?.playing != true || before?.player.pid != sample.player.pid {
                    playbackBegan[source] = now
                }
            }
            access[source] = sample.access
            current[source] = sample
        }
        playbackBegan = playbackBegan.filter { current[$0.key]?.state != nil }
        samples = current
        accessStates = access
        if usingMediaAdapter || waitingForMediaAdapter {
            onChange?(mediaContinuity.value, access)
            return
        }

        let priorSource = selected?.player.source
        let candidates = SystemMediaSource.allCases.compactMap { current[$0] }.filter { $0.state != nil }
        selected = candidates.sorted { left, right in
            let leftPlaying = left.state?.playing == true
            let rightPlaying = right.state?.playing == true
            if leftPlaying != rightPlaying { return leftPlaying }
            let leftSource = left.player.source
            let rightSource = right.player.source
            let leftBegan = playbackBegan[leftSource] ?? .distantPast
            let rightBegan = playbackBegan[rightSource] ?? .distantPast
            if leftBegan != rightBegan { return leftBegan > rightBegan }
            if (leftSource == priorSource) != (rightSource == priorSource) { return leftSource == priorSource }
            if (leftSource == frontmost) != (rightSource == frontmost) { return leftSource == frontmost }
            return leftSource.rawValue < rightSource.rawValue
        }.first
        if let activeBundleIdentifier,
           let app = NSRunningApplication.runningApplications(withBundleIdentifier: activeBundleIdentifier).first,
           let name = app.localizedName, !name.isEmpty {
            let native = SystemMediaSource(rawValue: activeBundleIdentifier).flatMap { current[$0] }
            if let native, native.state != nil {
                selected = native
                systemState = nil
            } else {
                selected = nil
                systemState = SystemMediaState(
                    title: "", artist: "", source: name, sourceBundleIdentifier: activeBundleIdentifier,
                    playing: false, playbackStateKnown: false,
                    position: nil, duration: nil,
                    actions: systemRemote?.supportsCommands == true ? ["toggle", "play", "pause", "previous", "next"] : []
                )
            }
        } else {
            systemState = nil
        }
        var state = systemState ?? selected?.state
        let downloadedArtwork = spotifyArtwork(for: selected)
        if selected?.player.source == .spotify { state?.artwork = downloadedArtwork }
        onChange?(state, access)

        guard allowed, !sleeping else { return }
        if systemRemote != nil {
            scheduleRefresh(after: state == nil ? 5 : 2)
        } else if valid.contains(where: { $0.access == .available || $0.access == .unavailable }) {
            scheduleRefresh(after: state?.playing == true ? 3 : 12)
        }
    }
}
