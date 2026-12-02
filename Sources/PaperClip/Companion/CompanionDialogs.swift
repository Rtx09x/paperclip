import AppKit
import UniformTypeIdentifiers

extension CompanionModel {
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
}
