import AppKit
import Combine
import Foundation
import ServiceManagement
import UniformTypeIdentifiers

@MainActor
final class CompanionModel: ObservableObject {
    let link = MacLink()
    let preferences = Preferences()
    let system = SystemActivities()
    let weather = WeatherStore()
    let handsFree = HandsFreeAudio()
    let notices = PhoneNotifications()
    let ringSound = FindSound()
    let ringtone = FindSound()
    let clipboard = ClipboardSync()
    lazy var transfers = FileTransfers { [weak self] message, completion in
        if self?.link.send(message, completion: completion) != true { completion(false) }
    }

    @Published var notchPreferences: NotchPreferences
    @Published var phoneBattery: Int?
    @Published var phoneCharging = false
    @Published var phoneMedia: NotchMedia?
    @Published var call: NotchCall?
    @Published var knownNotificationApps: [String: String] = [:]
    @Published var feedback: String?
    @Published var ringingLocally = false
    @Published private(set) var phoneRinging = false
    private var phoneRingTimer: Task<Void, Never>?
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled

    var displayedPhoneName: String? {
        guard let peerName = link.peerName else { return nil }
        let name = preferences.phoneName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? peerName : String(name.prefix(80))
    }

    var snapshotChanged: () -> Void = {}
    var callPresentationAvailable: () -> Bool = { false }
    private var appliedMedia: Bool?
    private var cancellables = Set<AnyCancellable>()

    init() {
        if let data = UserDefaults.standard.data(forKey: "notchPreferences"),
           let saved = try? JSONDecoder().decode(NotchPreferences.self, from: data) {
            notchPreferences = saved
        } else {
            notchPreferences = NotchPreferences()
        }
        link.onMessage = { [weak self] message, completion in
            guard let self, let type = message["type"] as? String else {
                completion()
                return
            }
            if type.hasPrefix("file") {
                self.transfers.receive(message, completion: completion)
            } else {
                self.receive(message, type: type)
                completion()
            }
        }
        link.onConnectionChanged = { [weak self] connected in self?.connectionChanged(connected) }
        ringSound.onStopped = { [weak self] in self?.ringingLocally = false }
        notices.callAction = { [weak self] id, action in self?.callAction(id: id, action: action) }
        notices.send = { [weak self] message in self?.post(message) }

        $notchPreferences.dropFirst().sink { [weak self] preferences in
            UserDefaults.standard.set(try? JSONEncoder().encode(preferences), forKey: "notchPreferences")
            Task { @MainActor [weak self] in self?.snapshotChanged() }
        }.store(in: &cancellables)

        for publisher in [transfers.objectWillChange, link.objectWillChange, system.objectWillChange,
                          weather.objectWillChange, preferences.objectWillChange, objectWillChange] {
            publisher.sink { [weak self] _ in
                Task { @MainActor [weak self] in self?.snapshotChanged() }
            }.store(in: &cancellables)
        }
        preferences.objectWillChange.sink { [weak self] _ in
            Task { @MainActor [weak self] in self?.applyPreferences() }
        }.store(in: &cancellables)
    }

    func start() {
        configureSystem()
        applyPreferences()
        link.start()
    }

    func stop() {
        system.stop()
        handsFree.disconnect()
        link.stop()
        ringSound.stop()
        ringtone.stop()
    }

    func unpair() {
        guard link.unpair() else { return }
        transfers.resetPeer()
        notices.clear()
        preferences.phoneName = ""
        knownNotificationApps = [:]
        phoneBattery = nil
        phoneCharging = false
        phoneMedia = nil
        if let call { notices.remove("call.\(call.id)") }
        call = nil
        refreshAudioObservation()
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            feedback = error.localizedDescription
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    @discardableResult
    func post(_ message: [String: Any], reportFailure: Bool = true) -> Bool {
        let accepted = link.send(message)
        if reportFailure && !accepted { feedback = "Your phone is unreachable. Check the connection and try again." }
        return accepted
    }

    func showLinkPrompt() {
        let alert = NSAlert()
        alert.messageText = "Open a link on your phone"
        alert.informativeText = "The link will open on your paired phone when Android allows it."
        alert.addButton(withTitle: "Send Link")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        field.placeholderString = "https://"
        if let value = NSPasteboard.general.string(forType: .string), Self.webURL(value) != nil {
            field.stringValue = value
        }
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        guard let url = Self.webURL(field.stringValue) else {
            feedback = "Enter a complete web address that starts with https:// or http://."
            return
        }
        post(["type": "link", "url": url.absoluteString])
    }

    func chooseFiles() {
        let panel = NSOpenPanel()
        panel.message = "Select files to send to your phone."
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.prompt = "Send"
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { [weak self] response in
            if response == .OK { self?.transfers.offer(panel.urls) }
        }
    }

    func chooseDestination() {
        let panel = NSOpenPanel()
        panel.message = "Choose a folder for files from your phone."
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = transfers.destination
        panel.prompt = "Choose"
        panel.begin { [weak self] response in
            if response == .OK, let url = panel.url { self?.transfers.destination = url }
        }
    }

    func chooseSound(call: Bool) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.canChooseDirectories = false
        panel.prompt = "Choose Sound"
        panel.begin { [weak self] response in
            guard response == .OK, let path = panel.url?.path else { return }
            if call { self?.preferences.ringtonePath = path }
            else { self?.preferences.findSoundPath = path }
        }
    }

    @discardableResult
    func togglePhoneRing() -> Bool {
        if ringingLocally {
            stopLocalRing()
            return true
        }
        let start = !phoneRinging
        guard post(["type": start ? "ring" : "stopRing"]) else { return false }
        setPhoneRinging(start)
        return true
    }

    private func setPhoneRinging(_ active: Bool) {
        phoneRinging = active
        phoneRingTimer?.cancel()
        guard active else { return }
        phoneRingTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(46))
            if !Task.isCancelled { self?.phoneRinging = false }
        }
    }

    func stopLocalRing() {
        ringSound.stop()
        ringingLocally = false
    }

    func callAction(id: String, action: String) {
        guard call?.id == id else { return }
        if action == "silence" { ringtone.stop() }
        guard call?.actions.contains(action) == true else { return }
        post(["type": "callCommand", "id": id, "action": action])
    }

    private func connectionChanged(_ connected: Bool) {
        transfers.setConnected(connected && link.route == .wifi)
        if connected {
            feedback = nil
            post(["type": "ping", "id": UUID().uuidString], reportFailure: false)
            sendPower()
            sendMedia()
            if preferences.media { post(["type": "mediaRequest"], reportFailure: false) }
        } else {
            setPhoneRinging(false)
            phoneMedia = nil
            if let call { notices.remove("call.\(call.id)") }
            call = nil
            refreshAudioObservation()
            handsFree.disconnect()
            ringtone.stop()
            stopLocalRing()
        }
        refreshClipboard()
    }

    private func applyPreferences() {
        link.setBluetoothEnabled(preferences.bluetooth)
        handsFree.setEnabled(preferences.handsFreeAudio)
        system.setPowerEnabled(true)
        refreshAudioObservation()
        system.setHUDEnabled(preferences.systemFeedback)
        system.setNativeHUDKeysEnabled(preferences.systemFeedback && preferences.replaceSystemHUDs)
        system.setMediaEnabled(preferences.localMusic || preferences.media)
        system.setCalendarEnabled(preferences.calendar)
        system.setCalendarRemindersEnabled(preferences.calendar)
        if appliedMedia != preferences.media {
            appliedMedia = preferences.media
            if preferences.media && link.isConnected {
                post(["type": "mediaRequest"], reportFailure: false)
            } else if !preferences.media {
                phoneMedia = nil
                sendMedia()
            }
        }
        refreshClipboard()
    }

    private func refreshAudioObservation() {
        system.setAudioEnabled(preferences.systemFeedback || preferences.localMusic || preferences.media || call?.state == .ringing)
    }

    func refreshClipboard() {
        clipboard.configure(active: preferences.clipboard && link.route == .wifi && !system.systemSleeping,
                            protect: preferences.protectClipboard) { [weak self] message in
            self?.post(message, reportFailure: false)
        }
    }

    private func receive(_ message: [String: Any], type: String) {
        switch type {
        case "battery":
            if let level = message["level"] as? Int, (0...100).contains(level) {
                let prior = phoneBattery
                let charging = message["charging"] as? Bool ?? false
                phoneBattery = level
                phoneCharging = charging
                let threshold = preferences.lowBatteryThreshold
                if preferences.lowBatteryAlert && !charging && level <= threshold && (prior ?? 101) > threshold {
                    notices.sendPrompt(title: "Phone battery is low", body: "Your phone is at \(level)%.", id: "phone-battery")
                }
            }
        case "ring":
            ringSound.start(path: preferences.findSoundPath)
            ringingLocally = true
            notices.sendPrompt(title: "Finding this Mac", body: "Open PaperClip to stop ringing.", id: "localRing")
        case "stopRing":
            stopLocalRing()
        case "ringState":
            if let active = message["active"] as? Bool { setPhoneRinging(active) }
        case "link":
            if let text = message["url"] as? String, let url = Self.webURL(text) { NSWorkspace.shared.open(url) }
        case "clipboard":
            clipboard.receive(message)
        case "notification":
            guard preferences.notifications, let notice = PhoneNotice(message) else { return }
            knownNotificationApps[notice.package] = notice.app
            if !preferences.mutedApps.contains(notice.package) { notices.receive(notice) }
        case "notificationRemoved":
            if let id = message["id"] as? String { notices.remove(id) }
        case "mediaState":
            guard preferences.media else { return }
            phoneMedia = Self.parseMedia(message, defaultSource: link.peerName ?? "Phone")
        case "mediaRequest":
            sendMedia()
        case "mediaCommand":
            if preferences.media, let action = message["action"] as? String {
                system.performMediaAction(action, position: message["position"] as? Int64,
                                          volume: message["volume"] as? Int)
            }
        case "callState":
            receiveCall(message)
        case "error":
            feedback = (message["message"] as? String).map { String($0.prefix(250)) }
        default:
            break
        }
    }

    private func receiveCall(_ message: [String: Any]) {
        guard let id = message["id"] as? String else { return }
        switch message["state"] as? String {
        case "ringing", "active":
            let state: NotchCall.State = message["state"] as? String == "ringing" ? .ringing : .active
            let startedAt = (message["startedAt"] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) }
            let item = NotchCall(id: id, name: message["name"] as? String,
                                 number: message["number"] as? String, state: state,
                                 startedAt: startedAt, actions: message["actions"] as? [String] ?? [])
            if item.state == .ringing && (call?.id != id || call?.state != .ringing) {
                if preferences.ringtonePath != nil { ringtone.start(path: preferences.ringtonePath) }
                if !callPresentationAvailable() {
                    notices.presentCall(item)
                }
            } else if state == .active {
                ringtone.stop()
                notices.remove("call.\(id)")
            }
            call = item
            refreshAudioObservation()
        case "ended":
            if call?.id == id {
                call = nil
                refreshAudioObservation()
                ringtone.stop()
                handsFree.disconnect()
            }
            notices.remove("call.\(id)")
        default:
            break
        }
    }

    private static func webURL(_ input: String) -> URL? {
        guard let url = URL(string: input.trimmingCharacters(in: .whitespacesAndNewlines)),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.host?.isEmpty == false else { return nil }
        return url
    }

    static func parseMedia(_ message: [String: Any], defaultSource: String) -> NotchMedia? {
        guard message["available"] as? Bool == true, let title = message["title"] as? String else { return nil }
        return NotchMedia(title: title, artist: message["artist"] as? String ?? "",
                          source: message["source"] as? String ?? defaultSource,
                          playing: message["playing"] as? Bool ?? false,
                          position: message["position"] as? Int64, duration: message["duration"] as? Int64,
                          actions: message["actions"] as? [String] ?? [], output: nil,
                          volume: (message["volume"] as? Int).map { Double($0) / 100 }, artwork: (message["artwork"] as? String).flatMap { Data(base64Encoded: $0) })
    }
}
