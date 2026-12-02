import AppKit
import CoreFoundation
import Foundation
import ObjectiveC

// Query the local player through PaperClip's own process identity. A system may permit the
// player path while reserving track metadata and reliable playback state for system clients.
final class SystemMediaRemote: @unchecked Sendable {
    private typealias ObjectGetter = @convention(c) (AnyObject, Selector) -> Unmanaged<AnyObject>?
    private typealias SendCommand = @convention(c) (Int32, AnyObject?) -> DarwinBoolean

    private let framework: CFBundle
    private let requestClass: NSObject.Type
    private let pathSelector = NSSelectorFromString("localNowPlayingPlayerPath")
    private let clientSelector = NSSelectorFromString("client")
    private let bundleSelector = NSSelectorFromString("bundleIdentifier")
    private let parentBundleSelector = NSSelectorFromString("parentApplicationBundleIdentifier")
    private let sendCommand: SendCommand?

    init?() {
        let url = URL(fileURLWithPath: "/System/Library/PrivateFrameworks/MediaRemote.framework", isDirectory: true)
        guard let framework = CFBundleCreate(kCFAllocatorDefault, url as CFURL),
              CFBundleLoadExecutable(framework),
              let requestClass = NSClassFromString("MRNowPlayingRequest") as? NSObject.Type,
              class_getClassMethod(requestClass, pathSelector) != nil else { return nil }
        self.framework = framework
        self.requestClass = requestClass
        sendCommand = CFBundleGetFunctionPointerForName(framework, "MRMediaRemoteSendCommand" as CFString)
            .map { unsafeBitCast($0, to: SendCommand.self) }
    }

    var supportsCommands: Bool { sendCommand != nil }

    func activeBundleIdentifier() -> String? {
        currentPath().flatMap { bundleIdentifier(for: $0) }
    }

    func perform(_ action: String, expectedBundle: String) -> Bool {
        guard let sendCommand, activeBundleIdentifier() == expectedBundle else { return false }
        let command: Int32
        switch action {
        case "play": command = 0
        case "pause": command = 1
        case "toggle": command = 2
        case "next": command = 4
        case "previous": command = 5
        default: return false
        }
        return sendCommand(command, nil).boolValue
    }

    private func currentPath() -> NSObject? {
        guard let method = class_getClassMethod(requestClass, pathSelector) else { return nil }
        let getPath = unsafeBitCast(method_getImplementation(method), to: ObjectGetter.self)
        return getPath(requestClass as AnyObject, pathSelector)?.takeUnretainedValue() as? NSObject
    }

    private func bundleIdentifier(for path: NSObject) -> String? {
        guard path.responds(to: clientSelector),
              let client = path.perform(clientSelector)?.takeUnretainedValue() as? NSObject else { return nil }
        if client.responds(to: parentBundleSelector),
           let parent = client.perform(parentBundleSelector)?.takeUnretainedValue() as? String, !parent.isEmpty {
            return parent
        }
        guard client.responds(to: bundleSelector),
              let bundle = client.perform(bundleSelector)?.takeUnretainedValue() as? String, !bundle.isEmpty else { return nil }
        return bundle
    }
}
