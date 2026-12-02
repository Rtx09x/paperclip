import AppKit
import CoreServices
import Foundation

final class PlaybackRequest: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool { lock.withLock { cancelled } }

    func cancel() { lock.withLock { cancelled = true } }
}

struct PlaybackAppleEvents {
    let processID: pid_t
    let request: PlaybackRequest
    private var target: NSAppleEventDescriptor { NSAppleEventDescriptor(processIdentifier: processID) }

    func access(ask: Bool = false) -> SystemMusicAccess {
        guard !request.isCancelled else { return .disabled }
        let descriptor = target
        guard let pointer = descriptor.aeDesc else { return .unavailable }
        switch AEDeterminePermissionToAutomateTarget(pointer, AEEventClass(kAECoreSuite), AEEventID(kAEGetData), ask) {
        case noErr: return .available
        case OSStatus(errAEEventWouldRequireUserConsent): return .permissionRequired
        case OSStatus(errAEEventNotPermitted): return .denied
        default: return .unavailable
        }
    }

    func property(_ name: String, of container: NSAppleEventDescriptor = .null()) -> NSAppleEventDescriptor {
        object("prop", form: DescType(formPropertyID),
               key: NSAppleEventDescriptor(typeCode: Self.code(name)), in: container)
    }

    func element(
        _ name: String, index: Int32, in container: NSAppleEventDescriptor = .null()
    ) -> NSAppleEventDescriptor {
        object(name, form: DescType(formAbsolutePosition),
               key: NSAppleEventDescriptor(int32: index), in: container)
    }

    func get(_ object: NSAppleEventDescriptor) -> NSAppleEventDescriptor? {
        send("core", "getd", object: object)?.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))
    }

    func set(_ object: NSAppleEventDescriptor, to value: NSAppleEventDescriptor) {
        _ = send("core", "setd", object: object, parameter: (AEKeyword(keyAEData), value))
    }

    func send(
        _ suite: String,
        _ command: String,
        object: NSAppleEventDescriptor? = nil,
        parameter: (AEKeyword, NSAppleEventDescriptor)? = nil
    ) -> NSAppleEventDescriptor? {
        guard !request.isCancelled else { return nil }
        let event = NSAppleEventDescriptor(
            eventClass: Self.code(suite), eventID: Self.code(command), targetDescriptor: target,
            returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID)
        )
        if let object { event.setParam(object, forKeyword: AEKeyword(keyDirectObject)) }
        if let (keyword, value) = parameter { event.setParam(value, forKeyword: keyword) }
        let options: NSAppleEventDescriptor.SendOptions = [.waitForReply, .neverInteract]
        guard let reply = try? event.sendEvent(options: options, timeout: 1),
              reply.paramDescriptor(forKeyword: AEKeyword(keyErrorNumber))?.int32Value ?? 0 == 0 else { return nil }
        return reply
    }

    private func object(
        _ name: String, form: DescType, key: NSAppleEventDescriptor, in container: NSAppleEventDescriptor
    ) -> NSAppleEventDescriptor {
        let record = NSAppleEventDescriptor.record()
        record.setDescriptor(NSAppleEventDescriptor(typeCode: Self.code(name)), forKeyword: AEKeyword(keyAEDesiredClass))
        record.setDescriptor(NSAppleEventDescriptor(enumCode: form), forKeyword: AEKeyword(keyAEKeyForm))
        record.setDescriptor(key, forKeyword: AEKeyword(keyAEKeyData))
        record.setDescriptor(container, forKeyword: AEKeyword(keyAEContainer))
        return record.coerce(toDescriptorType: DescType(typeObjectSpecifier)) ?? .null()
    }

    static func code(_ label: String) -> OSType {
        label.utf8.reduce(0) { ($0 << 8) | OSType($1) }
    }
}

func playbackMilliseconds(_ seconds: Double?) -> Int64? {
    guard let seconds, seconds.isFinite, seconds >= 0, seconds < Double(Int64.max / 1000) else { return nil }
    return Int64((seconds * 1000).rounded())
}
