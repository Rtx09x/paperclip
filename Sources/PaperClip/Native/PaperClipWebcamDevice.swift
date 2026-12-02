import CoreMedia
import CoreMediaIO
import CoreVideo
import Foundation
import SystemExtensions

@MainActor
final class PaperClipWebcamDevice: NSObject, @preconcurrency OSSystemExtensionRequestDelegate {
    private static let extensionID = "dev.paperclip.companion.camera"
    private static let deviceID = "C6A83E0B-FB93-4F69-AFAE-4BB8922B8907"
    private static let demandSelector: CMIOObjectPropertySelector = 0x7063646D // pcdm
    private static let systemObject = CMIOObjectID(kCMIOObjectSystemObject)

    var onDemandChanged: ((Bool) -> Void)?
    var onActivationMessage: ((String) -> Void)?
    var isPackaged: Bool {
        let path = "Contents/Library/SystemExtensions/\(Self.extensionID).systemextension"
        return Bundle(url: Bundle.main.bundleURL.appendingPathComponent(path))?.bundleIdentifier == Self.extensionID
    }

    private var activationRequest: OSSystemExtensionRequest?
    private var systemListener: CMIOObjectPropertyListenerBlock?
    private var demandListener: CMIOObjectPropertyListenerBlock?
    private var device: CMIODeviceID?
    private var source: CMIOStreamID?
    private var sink: CMIOStreamID?
    private var queue: CMSimpleQueue?
    private var format: CMVideoFormatDescription?
    private var isPrepared = false
    private var isDemanded = false

    func prepare() {
        guard isPackaged else { return }
        isPrepared = true
        if systemListener == nil {
            let listener: CMIOObjectPropertyListenerBlock = { [weak self] _, _ in
                MainActor.assumeIsolated { self?.updateDevice() }
            }
            var address = Self.address(kCMIOHardwarePropertyDevices)
            if CMIOObjectAddPropertyListenerBlock(Self.systemObject, &address, DispatchQueue.main, listener) == noErr {
                systemListener = listener
            }
        }
        updateDevice()
    }

    func activate() {
        guard isPackaged else {
            onActivationMessage?("Camera installation requires the Apple-signed PaperClip build.")
            return
        }
        guard activationRequest == nil else { return }
        prepare()
        let request = OSSystemExtensionRequest.activationRequest(forExtensionWithIdentifier: Self.extensionID, queue: .main)
        request.delegate = self
        activationRequest = request
        OSSystemExtensionManager.shared.submitRequest(request)
    }

    func stop() {
        isPrepared = false
        if let systemListener {
            var address = Self.address(kCMIOHardwarePropertyDevices)
            CMIOObjectRemovePropertyListenerBlock(Self.systemObject, &address, DispatchQueue.main, systemListener)
            self.systemListener = nil
        }
        removeDevice()
    }

    func submit(_ pixelBuffer: CVPixelBuffer) {
        guard let queue, isDemanded, CMSimpleQueueGetCount(queue) < CMSimpleQueueGetCapacity(queue),
              CVPixelBufferGetPixelFormatType(pixelBuffer) == kCVPixelFormatType_32BGRA,
              CVPixelBufferGetWidth(pixelBuffer) == 1280, CVPixelBufferGetHeight(pixelBuffer) == 720 else { return }
        if format == nil {
            CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault,
                imageBuffer: pixelBuffer, formatDescriptionOut: &format)
        }
        guard let format else { return }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: CMClockGetHostTimeClock().time, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer, formatDescription: format, sampleTiming: &timing, sampleBufferOut: &sample) == noErr,
            let sample else { return }
        let ownedSample = Unmanaged.passRetained(sample)
        if CMSimpleQueueEnqueue(queue, element: ownedSample.toOpaque()) != noErr { ownedSample.release() }
    }

    private func updateDevice() {
        guard isPrepared else { return }
        let devices = Self.list(Self.systemObject, selector: kCMIOHardwarePropertyDevices)
        let present = devices.first { candidate in
            Self.string(candidate, selector: kCMIODevicePropertyDeviceUID)?.caseInsensitiveCompare(Self.deviceID) == .orderedSame
        }
        guard let present else {
            removeDevice()
            return
        }
        if device == present, demandListener != nil {
            refreshDemand()
            return
        }
        removeDevice()
        let streams = Self.list(present, selector: kCMIODevicePropertyStreams)
        let source = streams.first(where: { Self.number($0, selector: kCMIOStreamPropertyDirection) == 1 })
        let sink = streams.first(where: { Self.number($0, selector: kCMIOStreamPropertyDirection) == 0 })
        guard let source, let sink else { return }

        let listener: CMIOObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.refreshDemand() }
        }
        var address = Self.address(Self.demandSelector)
        guard CMIOObjectAddPropertyListenerBlock(source, &address, DispatchQueue.main, listener) == noErr else { return }
        demandListener = listener
        self.device = present
        self.source = source
        self.sink = sink
        refreshDemand()
    }

    private func removeDevice() {
        setDemand(false)
        if let source, let demandListener {
            var address = Self.address(Self.demandSelector)
            CMIOObjectRemovePropertyListenerBlock(source, &address, DispatchQueue.main, demandListener)
        }
        demandListener = nil
        source = nil
        sink = nil
        device = nil
    }

    private func refreshDemand() {
        guard let source else { return }
        setDemand(Self.string(source, selector: Self.demandSelector) == "active")
    }

    private func setDemand(_ demanded: Bool) {
        guard demanded != isDemanded else { return }
        if demanded {
            guard let device, let sink else { return }
            var output: Unmanaged<CMSimpleQueue>?
            guard CMIOStreamCopyBufferQueue(sink, nil, nil, &output) == noErr, let output else {
                onActivationMessage?("PaperClip couldn’t open the camera input.")
                return
            }
            guard CMIODeviceStartStream(device, sink) == noErr else {
                output.release()
                onActivationMessage?("PaperClip couldn’t start the camera input.")
                return
            }
            queue = output.takeRetainedValue()
        } else {
            if let device, let sink { CMIODeviceStopStream(device, sink) }
            if let queue {
                while let sample = CMSimpleQueueDequeue(queue) {
                    Unmanaged<CMSampleBuffer>.fromOpaque(sample).release()
                }
            }
            queue = nil
            format = nil
        }
        isDemanded = demanded
        onDemandChanged?(demanded)
    }

    private static func address(_ selector: Int) -> CMIOObjectPropertyAddress {
        address(CMIOObjectPropertySelector(selector))
    }

    private static func address(_ selector: CMIOObjectPropertySelector) -> CMIOObjectPropertyAddress {
        CMIOObjectPropertyAddress(mSelector: selector, mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
    }

    private static func list(_ object: CMIOObjectID, selector: Int) -> [CMIOObjectID] {
        var address = address(selector)
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        let stride = MemoryLayout<CMIOObjectID>.stride
        guard Int(size).isMultiple(of: stride) else { return [] }
        var values = [CMIOObjectID](repeating: 0, count: Int(size) / stride)
        var used: UInt32 = 0
        let status = values.withUnsafeMutableBytes { bytes in
            CMIOObjectGetPropertyData(object, &address, 0, nil, size, &used, bytes.baseAddress)
        }
        return status == noErr ? Array(values.prefix(Int(used) / stride)) : []
    }

    private static func string(_ object: CMIOObjectID, selector: Int) -> String? {
        string(object, selector: CMIOObjectPropertySelector(selector))
    }

    private static func string(_ object: CMIOObjectID, selector: CMIOObjectPropertySelector) -> String? {
        var address = address(selector)
        var value: Unmanaged<CFString>?
        var used: UInt32 = 0
        let status = CMIOObjectGetPropertyData(object, &address, 0, nil, UInt32(MemoryLayout.size(ofValue: value)), &used, &value)
        guard status == noErr else { return nil }
        return value.map { $0.takeRetainedValue() as String }
    }

    private static func number(_ object: CMIOObjectID, selector: Int) -> UInt32? {
        var address = address(selector)
        var value: UInt32 = 0
        var used: UInt32 = 0
        let status = CMIOObjectGetPropertyData(object, &address, 0, nil, UInt32(MemoryLayout.size(ofValue: value)), &used, &value)
        return status == noErr ? value : nil
    }

    func request(_ request: OSSystemExtensionRequest, actionForReplacingExtension existing: OSSystemExtensionProperties,
                 withExtension extensionProperties: OSSystemExtensionProperties) -> OSSystemExtensionRequest.ReplacementAction {
        .replace
    }

    func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
        onActivationMessage?("Allow PaperClip Camera in System Settings → General → Login Items & Extensions → Camera Extensions.")
    }

    func request(_ request: OSSystemExtensionRequest, didFinishWithResult result: OSSystemExtensionRequest.Result) {
        activationRequest = nil
        if result == .willCompleteAfterReboot {
            onActivationMessage?("Restart your Mac to finish installing PaperClip Camera.")
        } else {
            onActivationMessage?("Choose PaperClip Camera in the app you want to use.")
            prepare()
        }
    }

    func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) {
        activationRequest = nil
        onActivationMessage?("Camera installation failed. \(error.localizedDescription)")
    }
}
