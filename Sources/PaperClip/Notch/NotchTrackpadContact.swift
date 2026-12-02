import CoreFoundation
import Darwin
import Foundation
import os

/// Observes the built-in trackpad when explicitly enabled. AppKit latches a touch to
/// its original view, so a passively hovered panel can miss an ongoing contact.
@MainActor
final class NotchTrackpadContact {
    private var enabled = false
    private var observation: TrackpadObservation?

    var isObserving: Bool { observation != nil }

    var hasCurrentContact: Bool {
        guard let token = observation?.token else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        return trackpadFrames.withLockUnchecked { frames in
            guard frames.token == token, let time = frames.contactTime else { return false }
            return now >= time && now - time <= 0.12
        }
    }

    func hasRecentMotion(at eventTime: TimeInterval, within tolerance: TimeInterval = 0.08) -> Bool {
        guard let token = observation?.token else { return false }
        return trackpadFrames.withLockUnchecked { frames in
            guard frames.token == token, let time = frames.motionTime else { return false }
            return abs(eventTime - time) <= tolerance
        }
    }

    func setEnabled(_ value: Bool) {
        guard enabled != value else { return }
        enabled = value
        observation = value ? TrackpadObservation() : nil
    }
}

private struct TrackpadFrames {
    var nextToken: UInt = 0
    var token: UInt?
    var finger: Int32?
    var movementAnchor: SIMD2<Float>?
    var contactTime: TimeInterval?
    var motionTime: TimeInterval?

    mutating func resetContact() {
        finger = nil
        movementAnchor = nil
        contactTime = nil
        motionTime = nil
    }

    mutating func update(finger: Int32, point: SIMD2<Float>, time: TimeInterval) {
        contactTime = time
        guard self.finger == finger, let movementAnchor else {
            self.finger = finger
            self.movementAnchor = point
            motionTime = nil
            return
        }
        let delta = point - movementAnchor
        if delta.x * delta.x + delta.y * delta.y >= 0.002 * 0.002 {
            self.movementAnchor = point
            motionTime = time
        }
    }
}

// The native callback runs off the main thread. The slot stores only an active
// generation and the latest single-finger sample. Its integer refcon is never dereferenced.
private let trackpadFrames = OSAllocatedUnfairLock(uncheckedState: TrackpadFrames())

private typealias TrackpadCallback = @convention(c) (
    UnsafeRawPointer?, UnsafeRawPointer?, Int32, Double, Int32, UnsafeMutableRawPointer?
) -> Int32

private let receiveTrackpadFrame: TrackpadCallback = { _, contacts, count, _, _, context in
    guard let context else { return 0 }
    let token = UInt(bitPattern: context)
    let time = ProcessInfo.processInfo.systemUptime
    trackpadFrames.withLockUnchecked { frames in
        guard frames.token == token else { return }
        guard let contacts, (1...16).contains(count) else {
            frames.resetContact()
            return
        }

        // The classic LP64 MTContact record has a 96-byte stride. Read only
        // identifier, phase and normalized position. Never persist or log samples.
        var sample: (finger: Int32, point: SIMD2<Float>)?
        for index in 0..<Int(count) {
            let contact = contacts.advanced(by: index * 96)
            let phase = contact.loadUnaligned(fromByteOffset: 20, as: Int32.self)
            guard (0...7).contains(phase) else {
                frames.resetContact()
                return
            }
            guard phase == 3 || phase == 4 else { continue }
            let finger = contact.loadUnaligned(fromByteOffset: 16, as: Int32.self)
            let x = contact.loadUnaligned(fromByteOffset: 32, as: Float.self)
            let y = contact.loadUnaligned(fromByteOffset: 36, as: Float.self)
            guard sample == nil, (0...1).contains(x), (0...1).contains(y) else {
                frames.resetContact()
                return
            }
            sample = (finger, SIMD2(x, y))
        }
        if let sample {
            frames.update(finger: sample.finger, point: sample.point, time: time)
        } else {
            frames.resetContact()
        }
    }
    return 0 // Pass every frame through to the system's gesture recognizer.
}

private final class TrackpadObservation {
    let token: UInt
    private let api: MultitouchAPI
    private let devices: CFArray
    private let device: UnsafeRawPointer
    private let startedDevice: Bool

    init?() {
        guard let api = multitouchAPI, let devices = api.deviceList()?.takeRetainedValue() else { return nil }
        let builtIn = (0..<CFArrayGetCount(devices)).compactMap { CFArrayGetValueAtIndex(devices, $0) }
            .filter { api.isBuiltIn($0) }
        guard builtIn.count == 1, let device = builtIn.first else { return nil }

        guard let token = trackpadFrames.withLockUnchecked({ frames -> UInt? in
            guard frames.token == nil else { return nil }
            frames.nextToken &+= 1
            frames.token = frames.nextToken
            return frames.nextToken
        }) else { return nil }

        let wasRunning = api.isRunning(device)
        api.register(device, receiveTrackpadFrame, UnsafeMutableRawPointer(bitPattern: token))
        guard wasRunning || api.start(device, 0) == 0 else {
            Self.clear(token: token)
            api.unregister(device, receiveTrackpadFrame)
            return nil
        }
        self.api = api
        self.devices = devices
        self.device = device
        self.token = token
        startedDevice = !wasRunning
    }

    deinit {
        Self.clear(token: token)
        api.unregister(device, receiveTrackpadFrame)
        if startedDevice { _ = api.stop(device) }
    }

    private static func clear(token: UInt) {
        trackpadFrames.withLockUnchecked { frames in
            guard frames.token == token else { return }
            frames.token = nil
            frames.resetContact()
        }
    }
}

private struct MultitouchAPI {
    let deviceList: @convention(c) () -> Unmanaged<CFArray>?
    let isBuiltIn: @convention(c) (UnsafeRawPointer) -> Bool
    let isRunning: @convention(c) (UnsafeRawPointer) -> Bool
    let register: @convention(c) (UnsafeRawPointer, TrackpadCallback, UnsafeMutableRawPointer?) -> Void
    let unregister: @convention(c) (UnsafeRawPointer, TrackpadCallback) -> Void
    let start: @convention(c) (UnsafeRawPointer, Int32) -> Int32
    let stop: @convention(c) (UnsafeRawPointer) -> Int32

    init?() {
        let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
        guard let framework = dlopen(path, RTLD_NOW | RTLD_LOCAL) else { return nil }
        func function<T>(_ name: String, _ type: T.Type) -> T? {
            dlsym(framework, name).map { unsafeBitCast($0, to: type) }
        }
        guard let list = function("MTDeviceCreateList", type(of: deviceList)),
              let builtIn = function("MTDeviceIsBuiltIn", type(of: isBuiltIn)),
              let running = function("MTDeviceIsRunning", type(of: isRunning)),
              let add = function("MTRegisterContactFrameCallbackWithRefcon", type(of: register)),
              let remove = function("MTUnregisterContactFrameCallback", type(of: unregister)),
              let enable = function("MTDeviceStart", type(of: start)),
              let disable = function("MTDeviceStop", type(of: stop)) else {
            dlclose(framework)
            return nil
        }
        deviceList = list
        isBuiltIn = builtIn
        isRunning = running
        register = add
        unregister = remove
        start = enable
        stop = disable
        // Keep the system library loaded for process lifetime. Device ownership
        // and callbacks are released independently on every disable.
    }
}

private let multitouchAPI = MultitouchAPI()
