import CoreAudio
import CoreMedia
import CoreMediaIO
import CoreVideo
import Foundation
import OSLog
import Security

private let log = Logger(subsystem: "dev.paperclip.companion.camera", category: "Provider")
private let captureDemand = CMIOExtensionProperty(rawValue: "4cc_pcdm_glob_0000")
private let clock = CMClockGetHostTimeClock()
private let frameDuration = CMTime(value: 1, timescale: 30)
private let minimumFrameDuration = CMTime(value: 1, timescale: 30)
private let maximumFrameDuration = CMTime(value: 1, timescale: 10)

private final class CameraProvider: NSObject, CMIOExtensionProviderSource {
    private let queue = DispatchQueue(label: "dev.paperclip.companion.camera")
    private lazy var camera = CameraDevice(queue: queue)
    lazy var provider = CMIOExtensionProvider(source: self, clientQueue: queue)

    var availableProperties: Set<CMIOExtensionProperty> { [.providerManufacturer] }
    func connect(to client: CMIOExtensionClient) throws {}
    func disconnect(from client: CMIOExtensionClient) {
        camera.disconnected(client)
    }
    func providerProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionProviderProperties {
        let values = CMIOExtensionProviderProperties(dictionary: [:])
        if properties.contains(.providerManufacturer) { values.manufacturer = "PaperClip" }
        return values
    }
    func setProviderProperties(_ providerProperties: CMIOExtensionProviderProperties) throws {}

    func publish() throws {
        try camera.publish()
        try provider.addDevice(camera.device)
    }
}

private final class CameraDevice: NSObject, CMIOExtensionDeviceSource, @unchecked Sendable {
    let queue: DispatchQueue
    lazy var device = CMIOExtensionDevice(localizedName: "PaperClip Camera",
        deviceID: UUID(uuidString: "C6A83E0B-FB93-4F69-AFAE-4BB8922B8907")!, legacyDeviceID: nil, source: self)
    private lazy var capture = CameraStream(owner: self, isSink: false)
    private lazy var input = CameraStream(owner: self, isSink: true)
    private let width: Int32 = 1280
    private let height: Int32 = 720
    private(set) var format: CMIOExtensionStreamFormat!
    private var timer: DispatchSourceTimer?
    private var captureCount = 0
    private var sinkClient: CMIOExtensionClient?
    private var sinkGeneration: UInt64 = 0
    private var readingFrame = false
    private var lastFrameTime: CMTime?
    private var blankFrame: CVPixelBuffer?
    private lazy var hostRequirement: SecRequirement? = {
        guard let team = Bundle.main.object(forInfoDictionaryKey: "PaperClipCameraTeamID") as? String,
              team.count == 10, team.utf8.allSatisfy({ (65...90).contains($0) || (48...57).contains($0) }) else { return nil }
        let source = "anchor apple generic and identifier \"dev.paperclip.companion\" and certificate leaf[subject.OU] = \"\(team)\""
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(source as CFString, [], &requirement) == errSecSuccess else { return nil }
        return requirement
    }()

    init(queue: DispatchQueue) {
        self.queue = queue
    }

    func publish() throws {
        var video: CMVideoFormatDescription?
        let status = CMVideoFormatDescriptionCreate(allocator: kCFAllocatorDefault,
            codecType: kCVPixelFormatType_32BGRA, width: width, height: height, extensions: nil, formatDescriptionOut: &video)
        guard status == noErr, let video else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        format = CMIOExtensionStreamFormat(formatDescription: video,
            maxFrameDuration: maximumFrameDuration, minFrameDuration: minimumFrameDuration, validFrameDurations: nil)
        try device.addStream(capture.stream)
        try device.addStream(input.stream)
    }

    var availableProperties: Set<CMIOExtensionProperty> { [.deviceModel, .deviceTransportType] }
    func deviceProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionDeviceProperties {
        let values = CMIOExtensionDeviceProperties(dictionary: [:])
        if properties.contains(.deviceModel) { values.model = "PaperClip Camera" }
        if properties.contains(.deviceTransportType) { values.transportType = Int(kAudioDeviceTransportTypeVirtual) }
        return values
    }
    func setDeviceProperties(_ deviceProperties: CMIOExtensionDeviceProperties) throws {}

    func disconnected(_ client: CMIOExtensionClient) {
        if sinkClient?.clientID == client.clientID { stopSink() }
    }

    var demanded: Bool { captureCount > 0 }

    func setCapture(starting: Bool) {
        let before = demanded
        captureCount = max(0, captureCount + (starting ? 1 : -1))
        guard demanded != before else { return }
        capture.stream.notifyPropertiesChanged([captureDemand: demandState])
        if demanded {
            lastFrameTime = nil
            let source = DispatchSource.makeTimerSource(queue: queue)
            source.schedule(deadline: .now(), repeating: .nanoseconds(33_333_333), leeway: .milliseconds(2))
            source.setEventHandler { [weak self] in self?.tick() }
            timer = source
            source.resume()
        } else {
            timer?.cancel()
            timer = nil
            blankFrame = nil
            lastFrameTime = nil
        }
    }

    var demandState: CMIOExtensionPropertyState<AnyObject> {
        CMIOExtensionPropertyState(value: (demanded ? "active" : "idle") as NSString,
            attributes: .readOnlyPropertyAttribute)
    }

    func authorizeSink(_ client: CMIOExtensionClient) -> Bool {
        guard demanded, sinkClient == nil, client.signingID == "dev.paperclip.companion",
              let requirement = hostRequirement else { return false }
        var code: SecCode?
        let attributes = [kSecGuestAttributePid as String: NSNumber(value: client.pid)] as CFDictionary
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess, let code,
              SecCodeCheckValidity(code, [], requirement) == errSecSuccess else { return false }
        sinkClient = client
        sinkGeneration &+= 1
        return true
    }

    func stopSink() {
        sinkClient = nil
        readingFrame = false
        sinkGeneration &+= 1
    }

    private func tick() {
        guard demanded else { return }
        let now = clock.time
        if let client = sinkClient, !readingFrame {
            readingFrame = true
            let generation = sinkGeneration
            input.stream.consumeSampleBuffer(from: client) { [weak self] buffer, sequence, flags, _, _ in
                guard let self else { return }
                let sample = ConsumedFrame(buffer: buffer, sequence: sequence, flags: flags)
                self.queue.async { [weak self] in
                    self?.consume(sample, generation: generation)
                }
            }
        }
        if lastFrameTime.map({ (now - $0).seconds > 0.75 }) ?? true, let blank = makeBlankFrame() {
            var timing = CMSampleTimingInfo(duration: frameDuration, presentationTimeStamp: now, decodeTimeStamp: .invalid)
            var sample: CMSampleBuffer?
            if CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: blank,
                formatDescription: format.formatDescription, sampleTiming: &timing, sampleBufferOut: &sample) == noErr,
                let sample {
                capture.stream.send(sample, discontinuity: [], hostTimeInNanoseconds: nanoseconds(now))
            }
        }
    }

    private func consume(_ frame: ConsumedFrame, generation: UInt64) {
        guard generation == sinkGeneration else { return }
        readingFrame = false
        guard let buffer = frame.buffer else { return }
        let now = clock.time
        input.stream.notifyScheduledOutputChanged(CMIOExtensionScheduledOutput(
            sequenceNumber: frame.sequence, hostTimeInNanoseconds: nanoseconds(now)))
        guard demanded, let pixels = CMSampleBufferGetImageBuffer(buffer),
              CVPixelBufferGetPixelFormatType(pixels) == kCVPixelFormatType_32BGRA,
              CVPixelBufferGetWidth(pixels) == Int(width), CVPixelBufferGetHeight(pixels) == Int(height) else { return }
        lastFrameTime = now
        capture.stream.send(buffer, discontinuity: frame.flags, hostTimeInNanoseconds: nanoseconds(now))
    }

    private func nanoseconds(_ time: CMTime) -> UInt64 {
        UInt64(max(0, time.convertScale(1_000_000_000, method: .default).value))
    }

    private func makeBlankFrame() -> CVPixelBuffer? {
        if let blankFrame { return blankFrame }
        let options = [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary
        var buffer: CVPixelBuffer?
        guard CVPixelBufferCreate(kCFAllocatorDefault, Int(width), Int(height), kCVPixelFormatType_32BGRA,
                options, &buffer) == kCVReturnSuccess, let buffer,
              CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let count = CVPixelBufferGetBytesPerRow(buffer) * Int(height) / MemoryLayout<UInt32>.size
        base.assumingMemoryBound(to: UInt32.self).initialize(repeating: 0xff000000, count: count)
        blankFrame = buffer
        return buffer
    }
}

// The media objects are immutable for this handoff to the provider serial queue.
private struct ConsumedFrame: @unchecked Sendable {
    let buffer: CMSampleBuffer?
    let sequence: UInt64
    let flags: CMIOExtensionStream.DiscontinuityFlags
}

private final class CameraStream: NSObject, CMIOExtensionStreamSource {
    private unowned let owner: CameraDevice
    private let isSink: Bool
    lazy var stream = CMIOExtensionStream(localizedName: isSink ? "PaperClip Camera Input" : "PaperClip Camera",
        streamID: UUID(uuidString: isSink ? "4CF4A523-B50A-48D6-9F83-9436DF7C1C68" : "B9632078-28D1-414E-A359-641665D5607C")!,
        direction: isSink ? .sink : .source, clockType: .hostTime, source: self)

    init(owner: CameraDevice, isSink: Bool) {
        self.owner = owner
        self.isSink = isSink
    }

    var formats: [CMIOExtensionStreamFormat] { [owner.format] }
    var availableProperties: Set<CMIOExtensionProperty> {
        var values: Set<CMIOExtensionProperty> = [.streamActiveFormatIndex, .streamFrameDuration]
        if isSink {
            values.formUnion([.streamSinkBufferQueueSize, .streamSinkBuffersRequiredForStartup])
        } else {
            values.insert(captureDemand)
        }
        return values
    }

    func streamProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionStreamProperties {
        let values = CMIOExtensionStreamProperties(dictionary: [:])
        if properties.contains(.streamActiveFormatIndex) { values.activeFormatIndex = 0 }
        if properties.contains(.streamFrameDuration) { values.frameDuration = frameDuration }
        if properties.contains(.streamSinkBufferQueueSize) { values.sinkBufferQueueSize = 2 }
        if properties.contains(.streamSinkBuffersRequiredForStartup) { values.sinkBuffersRequiredForStartup = 1 }
        if !isSink, properties.contains(captureDemand) { values.setPropertyState(owner.demandState, forProperty: captureDemand) }
        return values
    }

    func setStreamProperties(_ streamProperties: CMIOExtensionStreamProperties) throws {
        if let index = streamProperties.activeFormatIndex, index != 0 { throw CocoaError(.featureUnsupported) }
    }

    func authorizedToStartStream(for client: CMIOExtensionClient) -> Bool {
        !isSink || owner.authorizeSink(client)
    }
    func startStream() throws {
        if !isSink { owner.setCapture(starting: true) }
    }
    func stopStream() throws {
        if isSink { owner.stopSink() }
        else { owner.setCapture(starting: false) }
    }
}

private let source = CameraProvider()
do {
    try source.publish()
    CMIOExtensionProvider.startService(provider: source.provider)
    CFRunLoopRun()
} catch {
    log.error("Could not publish camera: \(error.localizedDescription, privacy: .public)")
    exit(EXIT_FAILURE)
}
