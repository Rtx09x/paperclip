import AppKit
import Combine
import Foundation
import ServiceManagement

@MainActor
final class CompanionModel: ObservableObject {
    let link = MacLink()
    let preferences = Preferences()
    let system = SystemActivities()
    let weather = WeatherStore()
    let notices = PhoneNotifications()
    let ringSound = FindSound()
    let ringtone = FindSound()
    let clipboard = ClipboardSync()
    let walkAwayLock = WalkAwayLock()
    private let phonePhoto = PhonePhotoRequest()
    lazy var transfers = FileTransfers { [weak self] message, completion in
        if self?.link.send(message, completion: completion) != true { completion(false) }
    }

    @Published var notchPreferences: NotchPreferences
    @Published var phoneBattery: Int?
    @Published var phoneCharging = false
    @Published var phoneMedia: NotchMedia?
    var silencedCallID: String?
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
    var appliedMedia: Bool?
    var bluetoothMediaArtwork = BluetoothMediaArtwork()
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
        link.onProximitySample = { [weak self] strength in self?.walkAwayLock.receive(strength) }
        link.onProximityEnded = { [weak self] in self?.walkAwayLock.resetSignal() }
        walkAwayLock.onChange = { [weak self] in
            guard let self else { return }
            self.link.setProximityEnabled(self.walkAwayLock.shouldSample)
        }
        link.onConnectionChanged = { [weak self] connected in self?.connectionChanged(connected) }
        phonePhoto.copyPhoto = { [weak self] url in self?.clipboard.copyCapturedPhoto(url) }
        phonePhoto.copyBluetoothPhoto = { [weak self] data in self?.clipboard.copyCapturedPhoto(data) }
        transfers.onPhotoOffer = { [weak self] id, request in self?.phonePhoto.claim(transferID: id, requestID: request) }
        transfers.onIncomingFinished = { [weak self] item in self?.phonePhoto.finish(item) }
        ringSound.onStopped = { [weak self] in
            guard let self, self.ringingLocally else { return }
            self.ringingLocally = false
            self.notices.remove("localRing")
            self.post(["type": "ringState", "active": false], reportFailure: false)
        }
        notices.callAction = { [weak self] id, action in self?.callAction(id: id, action: action) }
        notices.send = { [weak self] message in self?.post(message) }

        $notchPreferences.dropFirst().sink { [weak self] preferences in
            UserDefaults.standard.set(try? JSONEncoder().encode(preferences), forKey: "notchPreferences")
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.refreshMacMediaObservation()
                self.refreshCalendarObservation()
                self.updateNotchSystemFeedback()
                self.snapshotChanged()
            }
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
        link.$peerName.removeDuplicates().dropFirst().sink { [weak self] _ in
            Task { @MainActor [weak self] in self?.applyPreferences() }
        }.store(in: &cancellables)
    }

    func start() {
        configureSystem()
        applyPreferences()
        link.setProximityEnabled(walkAwayLock.shouldSample)
        system.start()
        link.start()
    }

    func stop() {
        phonePhoto.clear()
        weather.setCalendarVisible(false)
        weather.setLockScreenVisible(false)
        walkAwayLock.stop()
        system.stop()
        link.stop()
        transfers.setPaired(false)
        ringSound.stop()
        ringtone.stop()
    }

    func unpair() {
        guard link.unpair() else { return }
        walkAwayLock.forgetPhone()
        phonePhoto.clear()
        transfers.setPaired(false)
        transfers.resetPeer()
        notices.clearPeer()
        preferences.phoneName = ""
        preferences.mutedApps = []
        knownNotificationApps = [:]
        phoneBattery = nil
        phoneCharging = false
        phoneMedia = nil
        if let call { notices.remove("call.\(call.id)") }
        silencedCallID = nil
        call = nil
        ringtone.stop()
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

    func setCalendarAlerts(_ enabled: Bool) {
        preferences.calendarAlerts = enabled
        if enabled { notices.askPermission() }
    }

    @discardableResult
    func post(_ message: [String: Any], reportFailure: Bool = true) -> Bool {
        let accepted = link.send(message)
        if reportFailure && accepted {
            feedback = nil
        } else if reportFailure {
            if link.route == .bluetooth, let type = message["type"] as? String, !link.canSend(type: type) {
                feedback = "Connect your phone over Wi‑Fi to use this action."
            } else if link.isConnected {
                feedback = "PaperClip couldn’t send the request. Try again."
            } else {
                link.checkNow()
                feedback = "PaperClip is waiting for your phone to connect. Try again when it’s reachable."
            }
        }
        return accepted
    }

    func sendClipboardNow() {
        guard let item = clipboard.currentItem(explicit: true) else {
            feedback = "Copy text or a smaller image, then try again."
            return
        }
        post(item)
    }

    func requestPhonePhoto() -> Bool {
        let id = phonePhoto.begin()
        if post(["type": "photoRequest", "requestId": id]) { return true }
        phonePhoto.clear()
        return false
    }

    @discardableResult
    func preparePhoneDial(_ number: PhoneDialNumber, reportFailure: Bool = true) -> Bool {
        post(["type": "dial", "number": number.value], reportFailure: reportFailure)
    }

    @discardableResult
    func togglePhoneRing() -> Bool {
        if ringingLocally {
            stopLocalRing()
            return true
        }
        return setPhoneRing(!phoneRinging)
    }

    @discardableResult
    func setPhoneRing(_ active: Bool, reportFailure: Bool = true) -> Bool {
        guard post(["type": active ? "ring" : "stopRing"], reportFailure: reportFailure) else { return false }
        setPhoneRinging(active)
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
        if action == "silence", call?.state == .ringing {
            silencedCallID = id
            ringtone.stop()
            notices.remove("call.\(id)")
            snapshotChanged()
            return
        }
        guard call?.actions.contains(action) == true else { return }
        post(["type": "callCommand", "id": id, "action": action])
    }

    private func connectionChanged(_ connected: Bool) {
        transfers.setConnected(connected && link.route == .wifi)
        if connected {
            feedback = nil
            post(["type": "ping", "id": UUID().uuidString], reportFailure: false)
            post(["type": "callRefresh", "id": call?.id ?? ""], reportFailure: false)
            sendPower()
            sendMedia()
            if preferences.media { post(["type": "mediaRequest"], reportFailure: false) }
        } else {
            setPhoneRinging(false)
            phoneMedia = nil
            if let call { notices.remove("call.\(call.id)") }
            if call?.state == .ringing { call = nil }
            refreshAudioObservation()
            ringtone.stop()
            stopLocalRing()
        }
        refreshClipboard()
    }

    func refreshClipboard() {
        clipboard.configure(active: preferences.clipboard && link.canSend(type: "clipboard") && !system.systemSleeping,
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
            guard !ringingLocally else { return }
            ringSound.start(path: preferences.findSoundPath, volume: preferences.findVolume)
            ringingLocally = true
            post(["type": "ringState", "active": true], reportFailure: false)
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
        case "photoResult":
            if link.route == .bluetooth { phonePhoto.finishBluetoothPhoto(message) }
        case "photoCanceled":
            if let request = message["requestId"] as? String, request.utf8.count == 36,
               let id = UUID(uuidString: request) { phonePhoto.cancel(id: id) }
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
            let offeredActions = message["actions"] as? [String] ?? []
            let allowedActions = state == .ringing ? ["answer", "decline"] : ["end"]
            let item = NotchCall(id: id, name: message["name"] as? String, photo: (message["photo"] as? String).flatMap { $0.count <= 6200 ? Data(base64Encoded: $0) : nil },
                                 sourceApp: message["app"] as? String, number: message["number"] as? String, state: state,
                                 startedAt: startedAt, actions: allowedActions.filter(offeredActions.contains))
            if let previous = call, previous.id != id { notices.remove("call.\(previous.id)") }
            if item.state == .ringing && (call?.id != id || call?.state != .ringing) {
                if silencedCallID != id {
                    ringtone.start(path: preferences.ringtonePath, volume: preferences.callVolume, untilStopped: true)
                    if !callPresentationAvailable() { notices.presentCall(item) }
                }
            } else if state == .active {
                ringtone.stop()
                notices.remove("call.\(id)")
            }
            call = item
            refreshAudioObservation()
        case "ended":
            if silencedCallID == id { silencedCallID = nil }
            if call?.id == id {
                call = nil
                refreshAudioObservation()
                ringtone.stop()
            }
            notices.remove("call.\(id)")
        default:
            break
        }
    }

    static func selectedWebURL(_ input: String) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf8.count <= 8_000,
              !text.contains(where: { $0.isWhitespace || $0.isNewline || $0 == "\\" }) else { return nil }
        if let url = webURL(text), url.user == nil, url.password == nil { return url }
        guard !text.contains("://"), let url = webURL("https://" + text),
              url.host?.contains(".") == true, url.user == nil, url.password == nil else { return nil }
        return url
    }

    static func webURL(_ input: String) -> URL? {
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
                          volume: (message["volume"] as? Int).map { Double($0) / 100 }, artwork: (message["artwork"] as? String).flatMap { Data(base64Encoded: $0) },
                          sampledAt: .now, isPhone: true)
    }
}
