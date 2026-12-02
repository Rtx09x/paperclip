import Foundation
import IOKit.ps

@MainActor
final class SystemPowerMonitor {
    var onChange: (() -> Void)?

    private var runLoopSource: CFRunLoopSource?
    private var powerModeObserver: NSObjectProtocol?
    private var refreshTask: Task<Void, Never>?
    // The callback refcon owns neither the monitor nor the source.
    private var callbackContext: UnsafeMutableRawPointer?

    private final class CallbackContext {
        weak var monitor: SystemPowerMonitor?
        init(_ monitor: SystemPowerMonitor) { self.monitor = monitor }
    }

    func start() {
        guard powerModeObserver == nil else { return }
        let context = Unmanaged.passRetained(CallbackContext(self)).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let monitor = Unmanaged<CallbackContext>.fromOpaque(context).takeUnretainedValue().monitor
            MainActor.assumeIsolated { monitor?.scheduleRefresh() }
        }, context)?.takeRetainedValue() {
            callbackContext = context
            runLoopSource = source
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        } else {
            Unmanaged<CallbackContext>.fromOpaque(context).release()
        }
        powerModeObserver = NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange, object: ProcessInfo.processInfo, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleRefresh() }
        }
    }

    func stop() {
        refreshTask?.cancel()
        refreshTask = nil
        if let runLoopSource {
            CFRunLoopSourceInvalidate(runLoopSource)
            self.runLoopSource = nil
        }
        if let callbackContext {
            Unmanaged<CallbackContext>.fromOpaque(callbackContext).release()
            self.callbackContext = nil
        }
        if let powerModeObserver {
            NotificationCenter.default.removeObserver(powerModeObserver)
            self.powerModeObserver = nil
        }
    }

    private func scheduleRefresh() {
        // Power-source and Low Power Mode notifications can describe the same adapter change.
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(240)) } catch { return }
            guard let self else { return }
            self.refreshTask = nil
            self.onChange?()
        }
    }

    func read() -> SystemPowerState? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return nil }

        for source in sources {
            guard let values = IOPSGetPowerSourceDescription(info, source)?
                .takeUnretainedValue() as? [String: Any],
                values[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                values[kIOPSIsPresentKey] as? Bool != false,
                let current = values[kIOPSCurrentCapacityKey] as? Int,
                let maximum = values[kIOPSMaxCapacityKey] as? Int, maximum > 0
            else { continue }
            let percentage = Int((Double(current) / Double(maximum) * 100).rounded())
            return SystemPowerState(
                level: min(100, max(0, percentage)),
                charging: values[kIOPSIsChargingKey] as? Bool ?? false,
                onACPower: values[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue,
                lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled
            )
        }
        return nil
    }

    deinit {
        refreshTask?.cancel()
        if let runLoopSource { CFRunLoopSourceInvalidate(runLoopSource) }
        if let callbackContext { Unmanaged<CallbackContext>.fromOpaque(callbackContext).release() }
        if let powerModeObserver { NotificationCenter.default.removeObserver(powerModeObserver) }
    }
}
