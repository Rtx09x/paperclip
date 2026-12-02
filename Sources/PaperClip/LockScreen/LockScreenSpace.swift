import AppKit
import Darwin

/// Hosts only PaperClip's own window in a temporary WindowServer space.
final class LockScreenSpace {
    private typealias Connection = @convention(c) () -> Int32
    private typealias Create = @convention(c) (Int32, Int32, Int32) -> UInt64
    private typealias Destroy = @convention(c) (Int32, UInt64) -> Void
    private typealias SetLevel = @convention(c) (Int32, UInt64, Int32) -> Int32
    private typealias Show = @convention(c) (Int32, CFArray) -> Void
    private typealias Attach = @convention(c) (Int32, UInt64, CFArray, Int32) -> Void
    private typealias WindowSpaces = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?

    private final class Functions {
        let library: UnsafeMutableRawPointer
        let connection: Connection
        let create: Create
        let destroy: Destroy
        let setLevel: SetLevel
        let show: Show
        let attach: Attach
        let windowSpaces: WindowSpaces

        init?() {
            let path = "/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight"
            guard let library = dlopen(path, RTLD_NOW | RTLD_LOCAL) else { return nil }
            guard let connection = dlsym(library, "SLSMainConnectionID"),
                  let create = dlsym(library, "SLSSpaceCreate"),
                  let destroy = dlsym(library, "SLSSpaceDestroy"),
                  let setLevel = dlsym(library, "SLSSpaceSetAbsoluteLevel"),
                  let show = dlsym(library, "SLSShowSpaces"),
                  let attach = dlsym(library, "SLSSpaceAddWindowsAndRemoveFromSpaces"),
                  let windowSpaces = dlsym(library, "SLSCopySpacesForWindows") else {
                dlclose(library)
                return nil
            }
            self.library = library
            self.connection = unsafeBitCast(connection, to: Connection.self)
            self.create = unsafeBitCast(create, to: Create.self)
            self.destroy = unsafeBitCast(destroy, to: Destroy.self)
            self.setLevel = unsafeBitCast(setLevel, to: SetLevel.self)
            self.show = unsafeBitCast(show, to: Show.self)
            self.attach = unsafeBitCast(attach, to: Attach.self)
            self.windowSpaces = unsafeBitCast(windowSpaces, to: WindowSpaces.self)
        }

        deinit { dlclose(library) }
    }

    private static let availableFunctions = Functions()
    static var isSupported: Bool { availableFunctions != nil }

    private let functions: Functions
    private let connection: Int32
    private let id: UInt64

    @MainActor
    init?() {
        guard let functions = Self.availableFunctions else { return nil }
        let connection = functions.connection()
        guard connection > 0 else { return nil }
        let id = functions.create(connection, 1, 0)
        guard id != 0 else { return nil }
        // 400 is the absolute space level used by macOS lock-screen notifications.
        guard functions.setLevel(connection, id, 400) == 0 else {
            functions.destroy(connection, id)
            return nil
        }
        self.functions = functions
        self.connection = connection
        self.id = id
    }

    @MainActor
    func show(_ window: NSWindow) -> Bool {
        guard window.windowNumber > 0 else { return false }
        let windows = [window.windowNumber] as CFArray
        functions.show(connection, [NSNumber(value: id)] as CFArray)
        // 7 removes previous desktop associations from this owned window.
        functions.attach(connection, id, windows, 7)
        // The commands above can change the window's space even when their
        // legacy return values are nonzero. Check the actual membership.
        let spaces = functions.windowSpaces(connection, 15, windows)?.takeRetainedValue() as? [NSNumber]
        return spaces?.contains(NSNumber(value: id)) == true
    }

    deinit { functions.destroy(connection, id) }
}
