#if canImport(PaperClipCore)
import Foundation
import Security
import UniformTypeIdentifiers
import SwiftUI
import PaperClipCore

struct FilePeer: Decodable, Identifiable, Equatable {
    let id: String
    let name: String
    let textToken: String?
    let receiveFiles: Bool
}

struct PendingFile: Decodable, Identifiable, Equatable {
    let id, name, peer: String
}

struct FileProgress: Decodable {
    let id, name, peer: String
    let size, sent: Int64
}

private struct DeviceReply: Decodable {
    var pending: [PendingFile]?
    var outgoing: [FileProgress]?
    var error: String?
    var text: String?
    var code: String?
    var inviting: Bool?
    var peers: [FilePeer]?
    var notice: String?
}

private enum DeviceBridge {
    static func key() throws -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "dev.paperclip.file-devices",
            kSecAttrAccount as String: "storage-key-v1"
        ]
        var item: CFTypeRef?
        var read = query
        read[kSecReturnData as String] = true
        let result = SecItemCopyMatching(read as CFDictionary, &item)
        if result == errSecSuccess, let data = item as? Data, data.count == 32 {
            return data.base64EncodedString()
        }
        guard result == errSecItemNotFound else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(result)) }
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw CocoaError(.fileWriteUnknown) }
        var insert = query
        insert[kSecValueData as String] = Data(bytes)
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(insert as CFDictionary, nil)
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        return Data(bytes).base64EncodedString()
    }

    static func call(_ action: String, _ fields: [String: String]) throws -> DeviceReply {
        var input = fields
        input["action"] = action
        if action == "start" { input["key"] = try key() }
        let json = try JSONEncoder().encode(input)
        guard let output = String(decoding: json, as: UTF8.self).withCString({ paperclip_request($0) }) else {
            throw CocoaError(.fileReadUnknown)
        }
        defer { paperclip_free(output) }
        let response = try JSONDecoder().decode(DeviceReply.self, from: Data(bytes: output, count: strlen(output)))
        if let message = response.error {
            throw NSError(domain: "PaperClip", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
        }
        return response
    }
}

@MainActor
final class FileDevices: ObservableObject {
    @Published private(set) var sending: FileProgress?
    @Published private(set) var pending: [PendingFile] = []
    @Published private(set) var peers: [FilePeer] = []
    @Published var sharedFile: URL?
    @Published private(set) var invitation = ""
    @Published private(set) var running = false
    @Published private(set) var busy = false
    @Published private(set) var status = ""
    private var notice = ""

    func label(for peer: FilePeer) -> String {
        if peers.contains(where: { $0.id != peer.id && $0.name == peer.name }) {
            return "\(peer.name) · \(peer.id.prefix(5))"
        }
        return peer.name
    }

    var onProgress: (FileProgress?) -> Void = { _ in }

    func cancel(_ id: String) {
        Task.detached { _ = try? DeviceBridge.call("cancel", ["id": id]) }
    }
    private var generation = 0

    #if os(iOS)
    let inbox = URL.documentsDirectory.appendingPathComponent("Received", isDirectory: true)
    #else
    let inbox = URL.downloadsDirectory.appendingPathComponent("PaperClip/Devices", isDirectory: true)
    #endif

    func start() async {
        guard !running, !busy else { return }
        #if os(iOS)
        let name = UIDevice.current.name
        #else
        let name = Host.current().localizedName ?? "Mac"
        #endif
        let storage = URL.applicationSupportDirectory.appendingPathComponent("PaperClip/Devices")
        await perform("start", ["name": name, "storage": storage.path, "inbox": inbox.path])
    }

    func stop() {
        generation += 1
        running = false
        invitation = ""
        pending = []
        peers = []
        sending = nil
        onProgress(nil)
        status = ""
        busy = false
        _ = try? DeviceBridge.call("stop", [:])
    }

    @discardableResult
    func send(_ urls: [URL], to peer: FilePeer) async -> Bool {
        guard !busy, running else { return false }
        let token = generation
        let progress = Task {
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(200)) } catch { break }
                let info = await Task.detached { try? DeviceBridge.call("status", [:]) }.value
                if !Task.isCancelled && token == generation {
                    sending = info?.outgoing?.first
                    onProgress(sending)
                }
            }
        }
        defer {
            progress.cancel()
            if token == generation { sending = nil; onProgress(nil) }
        }
        for url in urls {
            guard running, !busy else { return false }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            status = "Sending \(url.lastPathComponent) to \(peer.name)…"
            #if os(macOS)
            let action = "sendDesktop"
            #else
            let action = "send"
            #endif
            guard await perform(action, ["id": peer.id, "path": url.path]) else { return false }
            if sharedFile == url { sharedFile = nil }
            status = "Delivered \(url.lastPathComponent) to \(peer.name)"
        }
        return true
    }

    @discardableResult
    func perform(_ action: String, _ fields: [String: String] = [:]) async -> Bool {
        guard !busy else { return false }
        let token = generation
        if action != "status" { busy = true }
        defer { if token == generation && action != "status" { busy = false } }
        do {
            let reply = try await Task.detached { try DeviceBridge.call(action, fields) }.value
            guard token == generation else {
                if action == "start" && !running { _ = try? DeviceBridge.call("stop", [:]) }
                return false
            }
            if action == "status" && busy { return false }
            if action == "start" {
                running = true
                #if os(macOS)
                UserDefaults.standard.set(true, forKey: "fileDevicesEnabled")
                #endif
            }
            if action != "status" { status = "" }
            if action == "retry" { status = "Delivered" }
            if let list = reply.pending, pending != list { pending = list }
            if action == "shareText" { status = "Text available for two minutes on the other device" }
            if action == "takeText", let text = reply.text {
                #if os(macOS)
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                #else
                UIPasteboard.general.setItems([[UTType.plainText.identifier: text]], options: [.localOnly: true])
                #endif
                status = "Copied text"
            }
            if let code = reply.code { invitation = code }
            if reply.inviting == false { invitation = "" }
            if let list = reply.peers, peers != list { peers = list }
            if let message = reply.notice, message != notice {
                notice = message
                status = message
            }
            return true
        } catch {
            if token == generation { status = error.localizedDescription }
            return false
        }
    }
}
#endif
