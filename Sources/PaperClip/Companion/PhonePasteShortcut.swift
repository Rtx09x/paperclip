import AppKit
import Carbon

@MainActor
final class PhonePasteShortcut {
    private let model: CompanionModel
    private let showPhoneSettings: () -> Void
    private var pasteRequest: (id: String, app: NSRunningApplication, count: Int)?
    private var clipboardHotKey: EventHotKeyRef?
    private var clipboardHotKeyHandler: EventHandlerRef?

    init(model: CompanionModel, showPhoneSettings: @escaping () -> Void) {
        self.model = model
        self.showPhoneSettings = showPhoneSettings
    }

    func start() {
        model.clipboard.acceptRequest = { [weak self] id in
            guard let request = self?.pasteRequest, request.id == id else { return false }
            return request.app.isActive && NSPasteboard.general.changeCount == request.count
        }
        model.clipboard.didReceiveRequest = { [weak self] id in
            guard let self, let request = pasteRequest, request.id == id else { return }
            pasteRequest = nil
            guard request.app.isActive, let source = CGEventSource(stateID: .privateState),
                  let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false)
            else { return }
            for event in [down, up] {
                event.flags = .maskCommand
                event.postToPid(request.app.processIdentifier)
            }
        }
        installClipboardHotKey()
    }

    func stop() {
        if let clipboardHotKey { UnregisterEventHotKey(clipboardHotKey) }
        if let clipboardHotKeyHandler { RemoveEventHandler(clipboardHotKeyHandler) }
        clipboardHotKey = nil
        clipboardHotKeyHandler = nil
        pasteRequest = nil
        model.clipboard.acceptRequest = nil
        model.clipboard.didReceiveRequest = nil
    }

    private func installClipboardHotKey() {
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let target = GetApplicationEventTarget()
        let context = Unmanaged.passUnretained(self).toOpaque()
        let installed = InstallEventHandler(target, { _, _, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            MainActor.assumeIsolated {
                Unmanaged<PhonePasteShortcut>.fromOpaque(context).takeUnretainedValue().getPhoneClipboard()
            }
            return noErr
        }, 1, &event, context, &clipboardHotKeyHandler)
        guard installed == noErr else { return }
        let id = EventHotKeyID(signature: OSType(0x50434C50), id: 1)
        RegisterEventHotKey(UInt32(kVK_ANSI_V), UInt32(cmdKey | controlKey), id, target, 0, &clipboardHotKey)
    }

    func getPhoneClipboard() {
        pasteRequest = nil
        guard model.preferences.clipboard, model.link.canSend(type: "getClipboard"),
              let app = NSWorkspace.shared.frontmostApplication else { NSSound.beep(); return }
        guard CGPreflightPostEventAccess() || CGRequestPostEventAccess() else {
            model.feedback = "Allow PaperClip in Accessibility to paste into other apps."
            showPhoneSettings()
            return
        }
        let id = UUID().uuidString
        pasteRequest = (id, app, NSPasteboard.general.changeCount)
        guard model.post(["type": "getClipboard", "requestId": id]) else {
            pasteRequest = nil
            NSSound.beep()
            return
        }
        let timeout = model.link.route == .bluetooth ? 90 : 8
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(timeout)) { [weak self] in
            guard let self, pasteRequest?.id == id else { return }
            pasteRequest = nil
            NSSound.beep()
        }
    }
}
