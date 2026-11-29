import CoreGraphics
import Darwin
import Foundation

@MainActor
final class SystemBrightnessMonitor {
    private typealias Reader = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Writer = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private var library: UnsafeMutableRawPointer?
    private var read: Reader?
    private var write: Writer?
    private var attemptedLoad = false

    func stop() {
        read = nil
        write = nil
        if let library { dlclose(library) }
        library = nil
        attemptedLoad = false
    }

    func adjust(increasing: Bool, fineStep: Bool) -> Double? {
        guard loadIfAvailable(), let write, let display = builtInDisplay(),
              let before = brightness(of: display) else { return nil }

        let target = Float(SystemHUDKeys.steppedLevel(Double(before), increasing: increasing, fineStep: fineStep))
        if target == before { return Double(before) }
        guard write(display, target) == 0 else { return nil }
        guard let actual = brightness(of: display),
              increasing ? actual > before : actual < before else {
            _ = write(display, before)
            return nil
        }
        return Double(actual)
    }

    private func loadIfAvailable() -> Bool {
        if attemptedLoad { return library != nil }
        attemptedLoad = true
        let path = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"
        guard let handle = dlopen(path, RTLD_LAZY | RTLD_LOCAL) else { return false }
        guard let readSymbol = dlsym(handle, "DisplayServicesGetBrightness"),
              let writeSymbol = dlsym(handle, "DisplayServicesSetBrightness") else {
            dlclose(handle)
            return false
        }
        library = handle
        read = unsafeBitCast(readSymbol, to: Reader.self)
        write = unsafeBitCast(writeSymbol, to: Writer.self)
        return true
    }

    private func builtInDisplay() -> CGDirectDisplayID? {
        let main = CGMainDisplayID()
        if CGDisplayIsBuiltin(main) != 0 { return main }
        var displays = [CGDirectDisplayID](repeating: 0, count: 32)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(UInt32(displays.count), &displays, &count) == .success else { return nil }
        return displays.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 }
    }

    private func brightness(of display: CGDirectDisplayID) -> Float? {
        var value: Float = 0
        guard let read, read(display, &value) == 0, (0...1).contains(value) else { return nil }
        return value
    }

    deinit {
        if let library { dlclose(library) }
    }
}
