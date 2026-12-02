import AppKit

@MainActor
final class NotchPanel: NSPanel {
    weak var controller: NotchController?
    var displayID: CGDirectDisplayID = 0
    private var scrollGesture = NotchScrollGesture()

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if controller?.welcomeScreen == displayID {
            if event.type != .rightMouseDown && event.type != .scrollWheel {
                super.sendEvent(event)
            }
            return
        }
        if event.type == .rightMouseDown, let view = contentView {
            controller?.contextMenuWillOpen(on: displayID)
            let menu = NSMenu()
            if controller?.snapshot.call?.state != .ringing {
                addMenuItem("Main", action: #selector(openMain), to: menu)
            }
            addMenuItem("Settings…", action: #selector(openSettings), to: menu)
            addMenuItem("History", action: #selector(openHistory), to: menu)
            menu.addItem(.separator())
            addMenuItem("Quit PaperClip", action: #selector(quit), to: menu)
            NSMenu.popUpContextMenu(menu, with: event, for: view)
            controller?.contextMenuDidClose()
            return
        }
        if event.type == .keyDown && event.keyCode == 53 {
            controller?.collapse()
            return
        }
        if event.type == .scrollWheel && handleScroll(event) { return }
        super.sendEvent(event)
    }

    private func addMenuItem(_ title: String, action: Selector, to menu: NSMenu) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        menu.addItem(item)
    }

    @objc private func openSettings() {
        controller?.collapse()
        controller?.actions.settings()
    }

    @objc private func openMain() {
        controller?.showPage(.main, on: displayID)
    }

    @objc private func openHistory() {
        controller?.collapse()
        controller?.actions.history()
    }

    @objc private func quit() { controller?.actions.quit() }

    private func handleScroll(_ event: NSEvent) -> Bool {
        guard event.hasPreciseScrollingDeltas, let controller else { return false }
        let result = scrollGesture.handle(
            x: event.scrollingDeltaX, y: event.scrollingDeltaY,
            phase: event.phase, momentum: event.momentumPhase,
            natural: event.isDirectionInvertedFromDevice,
            scrollsContent: controller.canScrollContent(on: displayID),
            overRuler: controller.isOverTimerRuler(on: displayID),
            deferDownward: controller.isExpanded(on: displayID)
        )
        if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
            controller.pull(0, on: displayID, released: true)
        } else if event.momentumPhase.isEmpty && result == .consume {
            controller.pull(scrollGesture.downwardPull, on: displayID, released: false)
        }
        switch result {
        case .passThrough:
            return false
        case .consume:
            break
        case .up:
            controller.dismissBySwipe(on: displayID)
        case .down:
            controller.advance(screen: displayID)
        case .left:
            controller.performHorizontalSwipe(left: true, on: displayID)
        case .right:
            controller.performHorizontalSwipe(left: false, on: displayID)
        }
        return true
    }
}
