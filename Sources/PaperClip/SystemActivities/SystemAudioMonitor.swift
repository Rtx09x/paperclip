import AudioToolbox
import CoreAudio
import Foundation
import IOKit.audio

@MainActor
final class SystemAudioMonitor {
    var onChange: (() -> Void)?

    private struct Registration {
        let object: AudioObjectID
        let address: AudioObjectPropertyAddress
        let callback: AudioObjectPropertyListenerBlock

        func remove() {
            var address = address
            AudioObjectRemovePropertyListenerBlock(object, &address, .main, callback)
        }
    }

    private let system = AudioObjectID(kAudioObjectSystemObject)
    private var listening = false
    private var defaultOutputListener: Registration?
    private var deviceListeners: [Registration] = []
    private var device: AudioObjectID = kAudioObjectUnknown
    private var channels: [UInt32] = []
    private var outputRoute: SystemAudioOutput?

    func start() {
        guard !listening else { return }
        listening = true
        defaultOutputListener = observe(system, address(kAudioHardwarePropertyDefaultOutputDevice)) { [weak self] in
            self?.readDefaultOutput()
            self?.notifyChange()
        }
        readDefaultOutput()
    }

    func stop() {
        listening = false
        defaultOutputListener?.remove()
        defaultOutputListener = nil
        deviceListeners.forEach { $0.remove() }
        deviceListeners.removeAll()
        device = kAudioObjectUnknown
        channels.removeAll()
        outputRoute = nil
    }

    deinit {
        defaultOutputListener?.remove()
        deviceListeners.forEach { $0.remove() }
    }

    func read() -> SystemAudioState? {
        guard let outputRoute else { return nil }

        let volumeAddresses = availableVolumeAddresses()
        var values = [Float32]()
        for property in volumeAddresses {
            var value: Float32 = 0
            if read(&value, from: device, property), value.isFinite {
                values.append(value)
            }
        }
        let volume = values.isEmpty ? nil : Double(values.reduce(0, +) / Float32(values.count))
        let masterMute = output(kAudioDevicePropertyMute)
        var mute: UInt32 = 0
        let muted: Bool?
        if read(&mute, from: device, masterMute) {
            muted = mute != 0
        } else {
            let muteValues = channels.compactMap { channel -> Bool? in
                var mute: UInt32 = 0
                guard read(&mute, from: device, output(kAudioDevicePropertyMute, channel: channel)) else { return nil }
                return mute != 0
            }
            muted = muteValues.isEmpty ? nil : muteValues.allSatisfy { $0 }
        }
        return SystemAudioState(
            output: outputRoute,
            volume: volume.map { min(1, max(0, $0)) },
            muted: muted,
            canSetVolume: !writableVolumeAddresses().isEmpty
        )
    }

    @discardableResult
    func setVolume(_ fraction: Double) -> Bool {
        guard device != kAudioObjectUnknown, fraction.isFinite, (0...1).contains(fraction) else { return false }
        let properties = writableVolumeAddresses()
        guard !properties.isEmpty else { return false }
        var succeeded = true
        for property in properties {
            var value = Float32(fraction)
            if !write(&value, to: device, property) { succeeded = false }
        }
        return succeeded
    }

    func setVerifiedVolume(_ fraction: Double, from before: SystemAudioState) -> SystemAudioState? {
        guard (0...1).contains(fraction), let original = before.volume, before.canSetVolume else { return nil }
        let addresses = writableVolumeAddresses()
        guard !addresses.isEmpty else { return nil }

        var previousValues: [Float32] = []
        for address in addresses {
            var value: Float32 = 0
            guard read(&value, from: device, address), value.isFinite else { return nil }
            previousValues.append(value)
        }

        if before.muted == true, !canWriteMasterMute { return nil }
        if abs(original - fraction) < 0.0001, before.muted != true { return before }

        var applied = Float32(fraction)
        let volumeWritten = addresses.allSatisfy { write(&applied, to: device, $0) }
        let mutedChanged = volumeWritten && before.muted == true && setMute(false)
        if volumeWritten, before.muted != true || mutedChanged,
           let actual = read(), let actualVolume = actual.volume,
           abs(actualVolume - fraction) < 0.012,
           before.muted != true || actual.muted == false {
            return actual
        }

        for (address, previousValue) in zip(addresses, previousValues) {
            var previousValue = previousValue
            _ = write(&previousValue, to: device, address)
        }
        if mutedChanged { _ = setMute(true) }
        return nil
    }

    func toggleVerifiedMute() -> SystemAudioState? {
        guard canWriteMasterMute, let previous = read()?.muted else { return nil }
        guard setMute(!previous) else { return nil }
        if let actual = read(), actual.muted == !previous { return actual }
        _ = setMute(previous)
        return nil
    }

    private var canWriteMasterMute: Bool {
        device != kAudioObjectUnknown && isSettable(device, output(kAudioDevicePropertyMute))
    }

    private func setMute(_ muted: Bool) -> Bool {
        var value: UInt32 = muted ? 1 : 0
        return write(&value, to: device, output(kAudioDevicePropertyMute))
    }

    private func readDefaultOutput(refreshListeners: Bool = false) {
        guard listening else { return }
        var next: AudioObjectID = kAudioObjectUnknown
        _ = read(&next, from: system, address(kAudioHardwarePropertyDefaultOutputDevice))
        guard refreshListeners || next != device || outputRoute == nil else { return }

        deviceListeners.forEach { $0.remove() }
        deviceListeners.removeAll()
        device = next
        channels.removeAll()
        outputRoute = nil
        guard device != kAudioObjectUnknown else { return }

        let configuration = output(kAudioDevicePropertyStreamConfiguration)
        channels = outputChannels()
        outputRoute = readOutputRoute()
        let routeProperties = [
            address(kAudioObjectPropertyName),
            address(kAudioDevicePropertyTransportType),
            output(kAudioDevicePropertyDataSource),
            output(kAudioDevicePropertyJackIsConnected)
        ]
        for property in routeProperties {
            if let registration = observe(device, property, { [weak self] in
                guard let self, device == next else { return }
                outputRoute = readOutputRoute()
                notifyChange()
            }) {
                deviceListeners.append(registration)
            }
        }
        let relevant = [
            output(kAudioHardwareServiceDeviceProperty_VirtualMainVolume),
            output(kAudioDevicePropertyVolumeScalar),
            output(kAudioDevicePropertyMute)
        ] + channels.flatMap { channel in
            [output(kAudioDevicePropertyVolumeScalar, channel: channel), output(kAudioDevicePropertyMute, channel: channel)]
        }
        for property in relevant {
            if let registration = observe(device, property, { [weak self] in self?.notifyChange() }) {
                deviceListeners.append(registration)
            }
        }
        if let registration = observe(device, configuration, { [weak self] in self?.rebuildDeviceListeners() }) {
            deviceListeners.append(registration)
        }
    }

    private func rebuildDeviceListeners() {
        readDefaultOutput(refreshListeners: true)
        notifyChange()
    }

    private func readOutputRoute() -> SystemAudioOutput? {
        guard let name = readString(address(kAudioObjectPropertyName)) else { return nil }
        let uid = readString(address(kAudioDevicePropertyDeviceUID)) ?? "\(device)"
        var transport: UInt32 = kAudioDeviceTransportTypeUnknown
        _ = read(&transport, from: device, address(kAudioDevicePropertyTransportType))
        var selectedSource: UInt32 = 0
        let source = read(&selectedSource, from: device, output(kAudioDevicePropertyDataSource)) ? selectedSource : nil
        let headphones = source == UInt32(kIOAudioSelectorControlSelectionValueHeadphones) ||
            outputTerminalTypes().contains(where: {
                $0 == kAudioStreamTerminalTypeHeadphones || $0 == UInt32(OUTPUT_HEADPHONES)
            })

        let kind: SystemAudioOutput.Kind
        switch transport {
        case kAudioDeviceTransportTypeBuiltIn:
            kind = headphones ? .headphoneJack : .builtIn
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: kind = .bluetooth
        case kAudioDeviceTransportTypeAirPlay: kind = .airPlay
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: kind = .display
        case kAudioDeviceTransportTypeUSB: kind = .usb
        default: kind = .other
        }
        let currentName = kind == .headphoneJack ? source.flatMap(dataSourceName) ?? "Headphones" : name
        return SystemAudioOutput(deviceUID: uid, dataSource: source, name: currentName, kind: kind,
                                 isHeadphones: headphones)
    }

    private func outputTerminalTypes() -> [UInt32] {
        var property = output(kAudioDevicePropertyStreams)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &property, 0, nil, &size) == noErr,
              size > 0, size % UInt32(MemoryLayout<AudioStreamID>.stride) == 0 else { return [] }
        var streams = [AudioStreamID](repeating: kAudioObjectUnknown,
                                     count: Int(size) / MemoryLayout<AudioStreamID>.stride)
        guard AudioObjectGetPropertyData(device, &property, 0, nil, &size, &streams) == noErr else { return [] }
        return streams.compactMap { stream in
            var terminalType: UInt32 = kAudioStreamTerminalTypeUnknown
            return read(&terminalType, from: stream, address(kAudioStreamPropertyTerminalType)) ? terminalType : nil
        }
    }

    private func readString(_ property: AudioObjectPropertyAddress) -> String? {
        var value: Unmanaged<CFString>?
        guard read(&value, from: device, property) else { return nil }
        return value?.takeRetainedValue() as String?
    }

    private func dataSourceName(_ id: UInt32) -> String? {
        var id = id
        var value: Unmanaged<CFString>?
        let success = withUnsafeMutablePointer(to: &id) { input in
            withUnsafeMutablePointer(to: &value) { outputName in
                var translation = AudioValueTranslation(
                    mInputData: input,
                    mInputDataSize: UInt32(MemoryLayout<UInt32>.size),
                    mOutputData: outputName,
                    mOutputDataSize: UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
                )
                return read(&translation, from: device, output(kAudioDevicePropertyDataSourceNameForIDCFString))
            }
        }
        return success ? value?.takeRetainedValue() as String? : nil
    }

    private func notifyChange() {
        if listening { onChange?() }
    }

    private func outputChannels() -> [UInt32] {
        var property = output(kAudioDevicePropertyStreamConfiguration)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &property, 0, nil, &size) == noErr,
              size >= MemoryLayout<AudioBufferList>.size else { return [] }

        let memory = UnsafeMutableRawPointer.allocate(
            byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { memory.deallocate() }
        guard AudioObjectGetPropertyData(device, &property, 0, nil, &size, memory) == noErr else { return [] }
        let buffers = UnsafeMutableAudioBufferListPointer(memory.assumingMemoryBound(to: AudioBufferList.self))
        let count = buffers.reduce(UInt32(0)) { $0 + $1.mNumberChannels }
        return count == 0 ? [] : Array(1...count)
    }

    private func volumeChoices() -> ([AudioObjectPropertyAddress], [AudioObjectPropertyAddress]) {
        let master = [
            output(kAudioHardwareServiceDeviceProperty_VirtualMainVolume),
            output(kAudioDevicePropertyVolumeScalar)
        ]
        let individual = channels.map { output(kAudioDevicePropertyVolumeScalar, channel: $0) }
        return (master, individual)
    }

    private func availableVolumeAddresses() -> [AudioObjectPropertyAddress] {
        let (master, individual) = volumeChoices()
        if let property = master.first(where: { hasProperty(device, $0) }) { return [property] }
        return individual.filter { hasProperty(device, $0) }
    }

    private func writableVolumeAddresses() -> [AudioObjectPropertyAddress] {
        let (master, individual) = volumeChoices()
        if let property = master.first(where: { isSettable(device, $0) }) { return [property] }
        return individual.filter { isSettable(device, $0) }
    }

    private func observe(
        _ object: AudioObjectID,
        _ property: AudioObjectPropertyAddress,
        _ callback: @escaping () -> Void
    ) -> Registration? {
        var address = property
        guard AudioObjectHasProperty(object, &address) else { return nil }
        let block: AudioObjectPropertyListenerBlock = { _, _ in
            MainActor.assumeIsolated { callback() }
        }
        guard AudioObjectAddPropertyListenerBlock(object, &address, .main, block) == noErr else { return nil }
        return Registration(object: object, address: property, callback: block)
    }

    private func address(
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    private func output(
        _ selector: AudioObjectPropertySelector,
        channel: AudioObjectPropertyElement = kAudioObjectPropertyElementMain
    ) -> AudioObjectPropertyAddress {
        address(selector, scope: kAudioObjectPropertyScopeOutput, element: channel)
    }

    private func hasProperty(_ object: AudioObjectID, _ property: AudioObjectPropertyAddress) -> Bool {
        var property = property
        return AudioObjectHasProperty(object, &property)
    }

    private func isSettable(_ object: AudioObjectID, _ property: AudioObjectPropertyAddress) -> Bool {
        var property = property
        var result: DarwinBoolean = false
        return AudioObjectIsPropertySettable(object, &property, &result) == noErr && result.boolValue
    }

    private func read<T>(_ value: inout T, from object: AudioObjectID, _ property: AudioObjectPropertyAddress) -> Bool {
        var property = property
        guard AudioObjectHasProperty(object, &property) else { return false }
        var size = UInt32(MemoryLayout<T>.size)
        return withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(object, &property, 0, nil, &size, $0) == noErr
        }
    }

    private func write<T>(_ value: inout T, to object: AudioObjectID, _ property: AudioObjectPropertyAddress) -> Bool {
        var property = property
        return withUnsafePointer(to: &value) {
            AudioObjectSetPropertyData(object, &property, 0, nil, UInt32(MemoryLayout<T>.size), $0) == noErr
        }
    }
}
