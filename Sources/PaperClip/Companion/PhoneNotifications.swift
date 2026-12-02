import Foundation
import UserNotifications

struct PhoneNotice: Identifiable, Codable {
    let id: String
    let app: String
    let package: String
    let title: String
    let body: String
    let date: Date
    let canReply: Bool
    let icon: Data?
    let clearable: Bool

    init?(_ message: [String: Any]) {
        guard let id = message["id"] as? String, !id.isEmpty,
              let app = message["app"] as? String else { return nil }
        if let encoded = message["icon"] as? String, encoded.utf8.count <= 48_000,
           let data = Data(base64Encoded: encoded), data.starts(with: [137,80,78,71,13,10,26,10]) {
            icon = data
        } else { icon = nil }
        self.id = id
        self.app = app
        package = message["package"] as? String ?? app
        title = message["title"] as? String ?? ""
        body = message["body"] as? String ?? ""
        date = (message["time"] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) } ?? .now
        canReply = message["canReply"] as? Bool ?? false
        clearable = message["clearable"] as? Bool ?? false
    }
}

@MainActor
final class PhoneNotifications: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    @Published private(set) var history: [PhoneNotice] = []
    private let store = UserDefaults.standard
    private static let key = "notificationHistory"
    var callAction: ((String, String) -> Void)?
    var send: (([String: Any]) -> Void)?
    private var center: UNUserNotificationCenter?

    override init() {
        super.init()
        if let data = store.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode([PhoneNotice].self, from: data) {
            history = saved
        }
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        let center = UNUserNotificationCenter.current()
        self.center = center
        center.delegate = self
        let reply = UNTextInputNotificationAction(
            identifier: "reply", title: "Reply", options: [],
            textInputButtonTitle: "Send", textInputPlaceholder: "Reply"
        )
        let clear = UNNotificationAction(identifier: "clear", title: "Dismiss on phone")
        let answer = UNNotificationAction(identifier: "answerCall", title: "Answer", options: [])
        let decline = UNNotificationAction(identifier: "declineCall", title: "Decline", options: [.destructive])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: "incomingCall", actions: [answer, decline], intentIdentifiers: []),
            UNNotificationCategory(identifier: "incomingCall.answer", actions: [answer], intentIdentifiers: []),
            UNNotificationCategory(identifier: "incomingCall.decline", actions: [decline], intentIdentifiers: []),
            UNNotificationCategory(identifier: "phone", actions: [], intentIdentifiers: []),
            UNNotificationCategory(identifier: "phone.reply", actions: [reply], intentIdentifiers: []),
            UNNotificationCategory(identifier: "phone.clear", actions: [clear], intentIdentifiers: []),
            UNNotificationCategory(identifier: "phone.reply.clear", actions: [reply, clear], intentIdentifiers: [])
        ])
    }

    func askPermission() {
        center?.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func receive(_ item: PhoneNotice) {
        history.removeAll { $0.id == item.id }
        history.insert(item, at: 0)
        history = Array(history.prefix(200))
        persist()
        let content = UNMutableNotificationContent()
        content.title = item.app
        if item.title != item.app { content.subtitle = item.title }
        content.threadIdentifier = item.package
        content.body = item.body
        content.sound = .default
        content.categoryIdentifier = "phone" + (item.canReply ? ".reply" : "") + (item.clearable ? ".clear" : "")
        guard let center else { return }
        var temporaryIcon: URL?
        if let data = item.icon {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
            if (try? data.write(to: file)) != nil {
                temporaryIcon = file
                if let attachment = try? UNNotificationAttachment(identifier: "source", url: file) {
                    content.attachments = [attachment]
                }
            }
        }
        let cleanup = temporaryIcon
        center.add(UNNotificationRequest(identifier: item.id, content: content, trigger: nil)) { _ in
            if let cleanup { try? FileManager.default.removeItem(at: cleanup) }
        }
    }

    func sendPrompt(title: String, body: String, id: String, sound: Bool = true) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = sound ? .default : nil
        center?.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    func presentCall(_ call: NotchCall) {
        let content = UNMutableNotificationContent()
        content.title = call.sourceApp.map { "Incoming \($0) call" } ?? "Incoming call"
        content.body = call.title
        let controls = (call.actions.contains("answer"), call.actions.contains("decline"))
        switch controls {
        case (true, true): content.categoryIdentifier = "incomingCall"
        case (true, false): content.categoryIdentifier = "incomingCall.answer"
        case (false, true): content.categoryIdentifier = "incomingCall.decline"
        case (false, false): break
        }
        center?.add(UNNotificationRequest(identifier: "call.\(call.id)", content: content, trigger: nil))
    }

    func remove(_ id: String) {
        center?.removePendingNotificationRequests(withIdentifiers: [id])
        center?.removeDeliveredNotifications(withIdentifiers: [id])
    }

    func clear() {
        let ids = history.map(\.id)
        center?.removePendingNotificationRequests(withIdentifiers: ids)
        center?.removeDeliveredNotifications(withIdentifiers: ids)
        history.removeAll()
        persist()
    }

    func clearPeer() {
        clear()
        guard let center else { return }
        let prompts = ["phone-battery", "localRing", "photo-request"]
        center.removePendingNotificationRequests(withIdentifiers: prompts)
        center.removeDeliveredNotifications(withIdentifiers: prompts)
        center.getDeliveredNotifications { items in
            let ids = items.compactMap { item -> String? in
                let category = item.request.content.categoryIdentifier
                return category == "phone" || category.hasPrefix("phone.") || category.hasPrefix("incomingCall")
                    ? item.request.identifier : nil
            }
            Task { @MainActor in
                UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids)
            }
        }
    }

    private func persist() {
        store.set(try? JSONEncoder().encode(history), forKey: Self.key)
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        let id = response.notification.request.identifier
        let action = response.actionIdentifier
        let reply = (response as? UNTextInputNotificationResponse)?.userText
        await MainActor.run {
            if action == "reply", let reply, !reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                send?(["type": "notificationReply", "id": id, "text": reply])
            } else if action == "clear" {
                send?(["type": "notificationDismiss", "id": id])
            } else if id.hasPrefix("call.") && ["answerCall", "declineCall"].contains(action) {
                callAction?(String(id.dropFirst(5)), action == "answerCall" ? "answer" : "decline")
            }
        }
    }
}
