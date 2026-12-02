import AppKit
import Combine
import SwiftUI

@main
@MainActor
enum PaperClipApp {
    static func main() {
        let app = NSApplication.shared
        if Bundle.main.object(forInfoDictionaryKey: "PaperClipNotchPrototype") as? Bool == true {
            let delegate = NotchPrototype()
            app.delegate = delegate
            withExtendedLifetime(delegate) { app.run() }
            return
        }
        let delegate = PaperClipDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class PaperClipDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    private let model = CompanionModel()
    private var pendingCompanionDestination: CompanionDestination?
    private let navigation = SettingsNavigation()
    private var welcome: NSWindow?
    private var settings: NSWindow?
    private var status: NSStatusItem?
    private lazy var phonePaste = PhonePasteShortcut(model: model) { [weak self] in self?.showSettings(.phone) }
    private var notch: NotchController!
    private let lockScreen = LockScreenOverlay()
    private var lockScreenVisible = false
    private var muteObservation: AnyCancellable?
    private var lastMute: Bool?
    private var didCompleteWelcome: Bool { UserDefaults.standard.bool(forKey: "didCompleteWelcome") }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        installMenu()
        NSApp.servicesProvider = self

        var actions = NotchActions()
        actions.openLink = { [weak model] url in
            model?.post(["type": "link", "url": url.absoluteString], reportFailure: false) == true
        }
        actions.startWelcome = { [weak self] in self?.showWelcomePermissions() }
        actions.settings = { [weak self] in self?.showSettings(.general) }
        actions.devices = { [weak self] in
            guard let self else { return }
            self.notch.collapse()
            self.showSettings(.phone)
            if self.model.link.peerName == nil && !self.model.link.pairingCredentialLocked {
                self.model.link.setPairingVisible(true)
            }
        }
        actions.history = { [weak self] in self?.showSettings(.history) }
        actions.quit = { NSApp.terminate(nil) }
        actions.ring = { [weak self] in self?.ringAction() }
        actions.link = { [weak self] in self?.model.showLinkPrompt() }
        actions.photo = { [weak self] in self?.postPhotoRequest() }
        actions.toggleKeepAwake = { [weak self] in self?.model.preferences.keepAwake.toggle() }
        actions.openDownloads = { NSWorkspace.shared.open(.downloadsDirectory) }
        actions.openMedia = { [weak self] in self?.model.system.openMusic() }
        actions.requestCalendarAccess = { [weak self] in
            Task { await self?.model.system.requestCalendarAccess() }
        }
        actions.chooseFiles = { [weak self] in self?.model.chooseFiles() }
        actions.files = { [weak self] urls in self?.model.transfers.offer(urls) }
        actions.transfer = { [weak self] id, action in self?.transferAction(id: id, action: action) }
        actions.call = { [weak self] id, action in self?.model.callAction(id: id, action: action) }
        actions.media = { [weak self] phone, action, position, volume in
            self?.model.mediaAction(phone: phone, action, position: position, volume: volume)
        }
        actions.calendarVisibility = { [weak self] visible in
            guard let self else { return }
            self.model.weather.setCalendarVisible(visible && self.model.preferences.calendarWeather)
        }
        actions.calendarDay = { [weak self] date in self?.model.system.selectCalendarDay(date) }

        notch = NotchController(actions: actions)
        model.transfers.onCompleted = { [weak self] item in
            self?.notch.showCompletedTransfer(.init(id: item.id, name: item.name, fraction: 1,
                                                    state: .completed, incoming: item.direction == .incoming,
                                                    transferredBytes: item.size, totalBytes: item.size))
        }
        lockScreen.onVisibilityChanged = { [weak self] visible in
            guard let self else { return }
            self.lockScreenVisible = visible
            self.updateLockScreenWeatherVisibility()
        }
        model.snapshotChanged = { [weak self] in self?.updatePresentation() }
        model.callPresentationAvailable = { [weak self] in self?.notch.isAvailable == true }
        notch.apply(model.notchPreferences)
        notch.start()
        model.system.nativeHUDPresentationAvailable = { [weak self] in self?.notch.isAvailable == true }
        model.system.onHardwareMute = { [weak self] in self?.notch.silenceRinging() }
        muteObservation = model.system.$audio.sink { [weak self] state in
            guard let self else { return }
            if self.model.system.nativeHUDKeyAccess != .active && self.lastMute == false && state?.muted == true {
                self.notch.silenceRinging()
            }
            self.lastMute = state?.muted
        }
        model.start()
        phonePaste.start()
        CompanionIntentContext.model = model
        updatePresentation()
        if !didCompleteWelcome { beginWelcome() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        phonePaste.stop()
        CompanionIntentContext.model = nil
        lockScreen.stop()
        notch?.stop()
        model.stop()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let destination = urls.lazy.compactMap(CompanionDestination.init(url:)).first else { return }
        pendingCompanionDestination = destination
        openPendingCompanionDestination()
    }

    private func openPendingCompanionDestination() {
        guard notch != nil, model.link.pairingResolved, let destination = pendingCompanionDestination else { return }
        pendingCompanionDestination = nil
        if destination == .devices || model.link.peerName == nil {
            showSettings(.phone)
            return
        }
        switch destination {
        case .devices: break
        case .files: model.chooseFiles()
        case .link: model.showLinkPrompt()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if welcome != nil || !didCompleteWelcome || notch.welcomeScreen != nil {
            beginWelcome()
        } else {
            showSettings()
        }
        return false
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === welcome {
            welcome = nil
            if !didCompleteWelcome { notch.presentWelcome() }
        } else if window === settings {
            model.link.setPairingVisible(false)
            settings = nil
        }
    }

    private func beginWelcome() {
        if welcome != nil || !notch.presentWelcome() { showWelcomePermissions() }
    }

    private func showWelcomePermissions() {
        notch.dismissWelcome()
        if welcome == nil {
            let root = WelcomeView(
                model: model,
                link: model.link,
                preferences: model.preferences,
                system: model.system,
                finish: { [weak self] in self?.finishWelcome() },
                pair: { [weak self] in self?.finishWelcome(pairPhone: true) }
            )
            let window = NSWindow(contentViewController: NSHostingController(rootView: root))
            window.identifier = NSUserInterfaceItemIdentifier("paperclip.welcome")
            window.title = "Set Up PaperClip"
            window.styleMask = [.titled, .closable, .fullSizeContentView]
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.setContentSize(WelcomeView.windowSize)
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            welcome = window
        }
        NSApp.activate(ignoringOtherApps: true)
        welcome?.makeKeyAndOrderFront(nil)
    }

    private func finishWelcome(pairPhone: Bool = false) {
        UserDefaults.standard.set(true, forKey: "didCompleteWelcome")
        welcome?.close()
        if pairPhone {
            showSettings(.phone)
            if model.link.peerName == nil && !model.link.pairingCredentialLocked {
                model.link.setPairingVisible(true)
            }
        }
    }

    private func showSettings(_ section: SettingsSection? = nil) {
        if let section { navigation.selection = section }
        if settings == nil {
            let root = SettingsWindowHost(navigation: navigation, model: model) { [weak self] in
                self?.settings?.close()
                self?.beginWelcome()
            }
            let window = NSWindow(contentViewController: NSHostingController(rootView: root))
            window.identifier = NSUserInterfaceItemIdentifier("paperclip.settings")
            window.title = (navigation.selection ?? .general).title
            window.styleMask.insert([.titled, .closable, .miniaturizable, .resizable])
            window.styleMask.remove(.fullSizeContentView)
            window.toolbarStyle = .unified
            window.titlebarSeparatorStyle = .line
            window.isOpaque = false
            window.backgroundColor = .clear
            window.minSize = NSSize(width: 730, height: 510)
            window.setContentSize(NSSize(width: 780, height: 590))
            window.isReleasedWhenClosed = false
            window.delegate = self
            if !window.setFrameUsingName("PaperClipSettings") { window.center() }
            window.setFrameAutosaveName("PaperClipSettings")
            settings = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settings?.makeKeyAndOrderFront(nil)
    }

    private func ringAction() {
        if !model.togglePhoneRing() { showSettings(.phone) }
    }

    private func postPhotoRequest() {
        if model.requestPhonePhoto() {
            model.notices.sendPrompt(title: "Take a photo", body: "Open the request on your phone, take a photo, then send it to this Mac.", id: "photo-request")
        } else {
            showSettings(.phone)
        }
    }

    private func transferAction(id: String, action: NotchTransferAction) {
        switch action {
        case .accept: model.transfers.accept(id)
        case .reject: model.transfers.reject(id)
        case .pause: model.transfers.pause(id)
        case .resume: model.transfers.resume(id)
        case .cancel: model.transfers.cancel(id)
        }
    }

    private func updatePresentation() {
        openPendingCompanionDestination()
        notch.apply(model.notchPreferences)
        notch.update(model.makeNotchSnapshot())
        lockScreen.present(
            locked: model.system.screenLocked && !model.system.systemSleeping,
            media: model.preferences.lockScreenMedia ? model.system.media : nil,
            weather: model.preferences.lockScreenWeather ? model.weather.display : nil,
            style: model.preferences.lockScreenStyle
        )
        updateLockScreenWeatherVisibility()
        if model.preferences.statusItem && status == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item.button?.image = PaperClipMark.template
            item.button?.image?.isTemplate = true
            item.menu = makeMenu(includePhoneActions: true)
            status = item
        } else if !model.preferences.statusItem, let status {
            NSStatusBar.system.removeStatusItem(status)
            self.status = nil
        }
    }

    private func installMenu() {
        let main = NSMenu()
        let top = NSMenuItem()
        main.addItem(top)
        top.submenu = makeMenu()
        NSApp.mainMenu = main
    }

    private func updateLockScreenWeatherVisibility() {
        model.weather.setLockScreenVisible(
            lockScreenVisible && model.preferences.lockScreenWeather
        )
    }

    private func makeMenu(includePhoneActions: Bool = false) -> NSMenu {
        let menu = NSMenu(title: "PaperClip")
        if includePhoneActions {
            menu.addItem(withTitle: "Ring Phone", action: #selector(toggleRing), keyEquivalent: "").target = self
            menu.addItem(withTitle: "Open Link on Phone…", action: #selector(openPhoneLink), keyEquivalent: "").target = self
            menu.addItem(withTitle: "Take Photo", action: #selector(takePhoto), keyEquivalent: "").target = self
            menu.addItem(withTitle: "Paste from Phone", action: #selector(getPhoneClipboard), keyEquivalent: "").target = self
            menu.addItem(withTitle: "Send Clipboard", action: #selector(sendClipboard), keyEquivalent: "").target = self
            menu.addItem(.separator())
        }
        let settingsItem = menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        let historyItem = menu.addItem(withTitle: "History", action: #selector(openHistory), keyEquivalent: "")
        historyItem.target = self
        let notchItem = menu.addItem(withTitle: "Show Notch", action: #selector(openNotch), keyEquivalent: "")
        notchItem.target = self
        let welcomeItem = menu.addItem(withTitle: "Show Welcome", action: #selector(openWelcome), keyEquivalent: "")
        welcomeItem.target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit PaperClip", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        return menu
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(toggleRing):
            menuItem.title = model.phoneRinging || model.ringingLocally ? "Stop Ringing" : "Ring Phone"
            return model.link.isConnected || model.ringingLocally
        case #selector(openPhoneLink): return model.link.isConnected
        case #selector(takePhoto): return model.link.canSend(type: "photoRequest")
        case #selector(sendClipboard): return model.link.canSend(type: "clipboard")
        case #selector(getPhoneClipboard): return model.link.canSend(type: "getClipboard")
        default: return true
        }
    }

    @objc func openSelectedLinkOnPhone(
        _ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>
    ) {
        let selection = pasteboard.string(forType: .URL) ?? pasteboard.string(forType: .string) ?? ""
        guard let url = CompanionModel.selectedWebURL(selection) else {
            error.pointee = "Select a complete HTTP or HTTPS link."
            return
        }
        if !model.post(["type": "link", "url": url.absoluteString], reportFailure: false) {
            error.pointee = "Connect your paired phone to open the link."
        }
    }

    @objc func sendFilesToPhone(
        _ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>
    ) {
        guard model.link.peerName != nil else {
            error.pointee = "Pair PaperClip with your phone in Settings first."
            return
        }
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard !urls.isEmpty else {
            error.pointee = "Select at least one file in Finder."
            return
        }
        model.transfers.offer(urls)
    }

    @objc private func openSettings() { showSettings() }
    @objc private func openHistory() { showSettings(.history) }
    @objc private func openNotch() { notch.show() }
    @objc private func openWelcome() { beginWelcome() }
    @objc private func toggleRing() { ringAction() }
    @objc private func getPhoneClipboard() { phonePaste.getPhoneClipboard() }
    @objc private func openPhoneLink() { model.showLinkPrompt() }
    @objc private func takePhoto() { postPhotoRequest() }
    @objc private func sendClipboard() {
        model.sendClipboardNow()
        if model.feedback != nil { showSettings(.phone) }
    }
}

@MainActor
private final class SettingsNavigation: ObservableObject {
    @Published var selection: SettingsSection? = .general
}

private struct SettingsWindowHost: View {
    @ObservedObject var navigation: SettingsNavigation
    let model: CompanionModel
    let showWelcome: () -> Void

    var body: some View {
        SettingsWindow(model: model, link: model.link, prefs: model.preferences,
                       system: model.system, transfers: model.transfers, selection: $navigation.selection,
                       showWelcome: showWelcome)
    }
}
