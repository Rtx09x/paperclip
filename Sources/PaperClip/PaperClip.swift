import AppKit
import Combine
import SwiftUI

@main
@MainActor
enum PaperClipApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = PaperClipDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class PaperClipDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let model = CompanionModel()
    private let navigation = SettingsNavigation()
    private var settings: NSWindow?
    private var status: NSStatusItem?
    private var notch: NotchController!
    private var pairingObservation: AnyCancellable?
    private var muteObservation: AnyCancellable?
    private var lastMute: Bool?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        installMenu()
        NSApp.servicesProvider = self

        var actions = NotchActions()
        actions.settings = { [weak self] in self?.showSettings(.devices) }
        actions.history = { [weak self] in self?.showSettings(.history) }
        actions.quit = { NSApp.terminate(nil) }
        actions.ring = { [weak self] in self?.ringAction() }
        actions.link = { [weak self] in self?.model.showLinkPrompt() }
        actions.photo = { [weak self] in self?.postPhotoRequest() }
        actions.camera = { [weak self] in self?.explainCamera() }
        actions.openMedia = { [weak self] in self?.model.system.openMusic() }
        actions.requestCalendarAccess = { [weak self] in
            Task { await self?.model.system.requestCalendarAccess() }
        }
        actions.chooseFiles = { [weak self] in self?.model.chooseFiles() }
        actions.files = { [weak self] urls in self?.model.transfers.offer(urls) }
        actions.transfer = { [weak self] id, action in self?.transferAction(id: id, action: action) }
        actions.call = { [weak self] id, action in self?.model.callAction(id: id, action: action) }
        actions.media = { [weak self] action, position, volume in
            self?.model.mediaAction(action, position: position, volume: volume)
        }
        actions.calendarVisibility = { [weak self] visible in
            guard let self else { return }
            self.model.weather.setCalendarVisible(visible && !self.model.system.systemSleeping)
        }
        actions.calendarDay = { [weak self] date in self?.model.system.selectCalendarDay(date) }

        notch = NotchController(actions: actions)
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
        pairingObservation = model.link.$pairingResolved.filter { $0 }.prefix(1).sink { [weak self] _ in
            guard let self, self.model.link.peerName == nil else { return }
            self.showSettings(.devices)
        }
        model.start()
        updatePresentation()
    }

    func applicationWillTerminate(_ notification: Notification) {
        notch?.stop()
        model.stop()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return false
    }

    func windowWillClose(_ notification: Notification) {
        model.link.setPairingVisible(false)
    }

    private func showSettings(_ section: SettingsSection? = nil) {
        if let section { navigation.selection = section }
        if settings == nil {
            let root = SettingsWindowHost(navigation: navigation, model: model)
            let window = NSWindow(contentViewController: NSHostingController(rootView: root))
            window.identifier = NSUserInterfaceItemIdentifier("paperclip.settings")
            window.title = "PaperClip"
            window.styleMask.insert([.titled, .closable, .miniaturizable, .resizable])
            window.minSize = NSSize(width: 670, height: 490)
            window.setContentSize(NSSize(width: 710, height: 530))
            window.isReleasedWhenClosed = false
            window.delegate = self
            if !window.setFrameUsingName("PaperClipSettings") { window.center() }
            window.setFrameAutosaveName("PaperClipSettings")
            settings = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settings?.makeKeyAndOrderFront(nil)
        if navigation.selection == .devices && model.link.peerName == nil {
            model.link.setPairingVisible(true)
        }
    }

    private func ringAction() {
        if !model.togglePhoneRing() { showSettings(.devices) }
    }

    private func postPhotoRequest() {
        if model.post(["type": "photoRequest"]) {
            model.notices.sendPrompt(title: "Take a photo", body: "Open the request on your phone to take a photo.", id: "photo-request")
        } else {
            showSettings(.devices)
        }
    }

    private func explainCamera() {
        let alert = NSAlert()
        alert.messageText = "Webcam integration is unavailable"
        alert.informativeText = "A signed camera extension is needed to make the phone camera available to Mac apps."
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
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
        notch.apply(model.notchPreferences)
        notch.update(model.makeNotchSnapshot())
        if model.preferences.statusItem && status == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item.button?.image = NSImage(systemSymbolName: "paperclip", accessibilityDescription: "PaperClip")
            item.button?.image?.isTemplate = true
            item.menu = makeMenu()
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

    private func makeMenu() -> NSMenu {
        let menu = NSMenu(title: "PaperClip")
        let settingsItem = menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        let historyItem = menu.addItem(withTitle: "History", action: #selector(openHistory), keyEquivalent: "")
        historyItem.target = self
        let notchItem = menu.addItem(withTitle: "Show Notch", action: #selector(openNotch), keyEquivalent: "")
        notchItem.target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit PaperClip", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        return menu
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
}

@MainActor
private final class SettingsNavigation: ObservableObject {
    @Published var selection: SettingsSection? = .devices
}

private struct SettingsWindowHost: View {
    @ObservedObject var navigation: SettingsNavigation
    let model: CompanionModel

    var body: some View {
        SettingsWindow(model: model, link: model.link, prefs: model.preferences,
                       system: model.system, transfers: model.transfers, selection: $navigation.selection)
    }
}
