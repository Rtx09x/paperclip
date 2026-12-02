import AppKit
import Combine
import CoreImage
import CoreVideo
import ImageIO
import SwiftUI

@MainActor
final class PhoneWebcam: ObservableObject {
    @Published private(set) var status = "Select PaperClip Camera in a Mac app or start a preview here."
    @Published private(set) var image: CGImage?
    @Published private(set) var previewRequested = false
    @Published private(set) var canStart = false
    let device = PaperClipWebcamDevice()

    var send: ([String: Any]) -> Bool = { _ in false }
    var reportError: (String) -> Void = { _ in }
    private var cameraAvailable = false
    private var linkReady = false
    private var sleeping = false
    private let screenLock = SystemScreenLockMonitor()
    private var deviceRequested = false
    private var sessionID: String?
    private var watchdog: Task<Void, Never>?
    private var frameInFlight = false
    private var previewWindow: NSWindow?
    private var closeObserver: AnyCancellable?
    private let clock = ContinuousClock()
    private var deadline: ContinuousClock.Instant?
    private var lastKeepAlive: ContinuousClock.Instant?
    private let decoder = WebcamFrameDecoder()

    func start() {
        device.onDemandChanged = { [weak self] demanded in
            guard let self, deviceRequested != demanded else { return }
            deviceRequested = demanded
            if demanded { startIfNeeded() } else { stopIfUnused() }
        }
        device.onActivationMessage = { [weak self] message in self?.status = message }
        screenLock.onChange = { [weak self] _ in self?.refreshAvailability() }
        device.prepare()
    }

    func stop() {
        previewWindow?.close()
        deviceRequested = false
        screenLock.setEnabled(false)
        device.stop()
        stopSession()
    }

    func setAvailability(wifi: Bool, sleeping: Bool) {
        if !wifi { cameraAvailable = false }
        linkReady = wifi
        self.sleeping = sleeping
        screenLock.setEnabled(wifi)
        refreshAvailability()
    }

    func setCapability(_ available: Bool) {
        cameraAvailable = available
        refreshAvailability()
    }

    private func refreshAvailability() {
        let wasReady = canStart
        let ready = cameraAvailable && linkReady && !sleeping && !SystemActivities.isScreenLocked
        if canStart != ready { canStart = ready }
        if canStart && !wasReady {
            status = "Select PaperClip Camera in a Mac app or start a preview here."
            startIfNeeded()
        }
        if !canStart && wasReady {
            previewRequested = false
            stopSession(message: "The camera stopped. Check that both devices are unlocked and connected over Wi-Fi.")
        }
    }

    func showPreview() {
        if let previewWindow {
            previewWindow.makeKeyAndOrderFront(nil)
        } else {
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: CGSize(width: 560, height: 410)),
                styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false
            )
            window.title = "PaperClip Camera"
            window.isReleasedWhenClosed = false
            window.minSize = CGSize(width: 390, height: 350)
            window.contentView = NSHostingView(rootView: PhoneWebcamPreview(webcam: self))
            closeObserver = NotificationCenter.default.publisher(for: NSWindow.willCloseNotification, object: window)
                .sink { [weak self] _ in
                    MainActor.assumeIsolated { self?.closePreview() }
                }
            previewWindow = window
            window.center()
            window.makeKeyAndOrderFront(nil)
        }
        if !canStart && sessionID == nil {
            status = linkReady ? "Update PaperClip on your phone and check that both devices are unlocked."
                : "Connect your paired phone over Wi-Fi to use its camera."
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    private func closePreview() {
        previewWindow = nil
        closeObserver = nil
        previewRequested = false
        image = nil
        stopIfUnused()
    }

    func togglePreview() {
        if previewRequested {
            previewRequested = false
            image = nil
            stopIfUnused()
        } else if canStart {
            previewRequested = true
            startIfNeeded()
        }
    }

    private func startIfNeeded() {
        guard canStart, sessionID == nil, deviceRequested || previewRequested else { return }
        let id = UUID().uuidString
        guard send(["type": "cameraStart", "id": id]) else {
            fail("PaperClip couldn’t reach your phone camera.")
            return
        }
        sessionID = id
        status = "Approve the camera request on your phone."
        deadline = clock.now + .seconds(60)
        lastKeepAlive = clock.now
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled, sessionID == id else { return }
                tick(id: id)
            }
        }
    }

    private func stopIfUnused() {
        if !previewRequested && !deviceRequested { stopSession() }
    }

    private func fail(_ message: String) {
        previewRequested = false
        stopSession(message: message)
        if deviceRequested && previewWindow == nil { reportError(message) }
    }

    private func stopSession(message: String = "Select PaperClip Camera in a Mac app or start a preview here.") {
        if let sessionID { _ = send(["type": "cameraStop", "id": sessionID]) }
        sessionID = nil
        watchdog?.cancel()
        watchdog = nil
        deadline = nil
        lastKeepAlive = nil
        image = nil
        status = message
    }

    private func tick(id: String) {
        refreshAvailability()
        guard sessionID == id else { return }
        let now = clock.now
        if let deadline, now >= deadline {
            fail("The phone camera stopped responding.")
        } else if let lastKeepAlive, now >= lastKeepAlive + .seconds(5) {
            if send(["type": "cameraKeepAlive", "id": id]) { self.lastKeepAlive = now }
        }
    }

    func receive(_ message: [String: Any], type: String) {
        guard let id = message["id"] as? String, id == sessionID else { return }
        if type == "cameraState" {
            switch message["state"] as? String {
            case "streaming":
                status = "Waiting for video from your phone…"
                deadline = clock.now + .seconds(10)
            case "ended", "error":
                let detail = (message["detail"] as? String).map { String($0.prefix(180)) }
                fail(detail ?? "The phone camera ended.")
            default:
                break
            }
        } else if !frameInFlight, let jpeg = message["jpeg"] as? String, jpeg.utf8.count <= 160_000 {
            frameInFlight = true
            let rotation = message["rotation"] as? Int ?? 0
            let needsDeviceFrame = deviceRequested
            decoder.decode(jpeg, rotation: rotation, deviceFrame: needsDeviceFrame) { [weak self] result in
                guard let self else { return }
                frameInFlight = false
                guard sessionID == id, let result else { return }
                deadline = clock.now + .seconds(10)
                if status != "Phone camera is live." { status = "Phone camera is live." }
                if previewRequested { image = result.image }
                if deviceRequested, let frame = result.buffer { device.submit(frame) }
            }
        }
    }
}

private final class WebcamFrameDecoder {
    struct Frame {
        let image: CGImage
        let buffer: CVPixelBuffer?
    }

    private let queue = DispatchQueue(label: "PaperClip.PhoneCamera.Decode", qos: .userInteractive)
    private lazy var ci = CIContext(options: [.cacheIntermediates: false])

    func decode(_ encoded: String, rotation: Int, deviceFrame: Bool,
                completion: @MainActor @escaping (Frame?) -> Void) {
        queue.async {
            let result = autoreleasepool { self.makeFrame(encoded, rotation: rotation, deviceFrame: deviceFrame) }
            DispatchQueue.main.async { completion(result) }
        }
    }

    private func makeFrame(_ encoded: String, rotation: Int, deviceFrame: Bool) -> Frame? {
        guard let data = Data(base64Encoded: encoded), data.count <= 120_000,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(source) as String? == "public.jpeg",
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              (1...1920).contains(width), (1...1920).contains(height), width * height <= 2_100_000,
              let decoded = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }

        let orientation: CGImagePropertyOrientation
        switch rotation {
        case 90: orientation = .right
        case 180: orientation = .down
        case 270: orientation = .left
        default: orientation = .up
        }
        let oriented = CIImage(cgImage: decoded).oriented(orientation)
        let image = orientation == .up ? decoded : ci.createCGImage(oriented, from: oriented.extent)
        guard let image else { return nil }
        return Frame(image: image, buffer: deviceFrame ? makePixelBuffer(image) : nil)
    }

    private func makePixelBuffer(_ image: CGImage) -> CVPixelBuffer? {
        let width = 1280
        let height = 720
        var output: CVPixelBuffer?
        let attributes = [
            kCVPixelBufferIOSurfacePropertiesKey: [:],
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true,
        ] as CFDictionary
        guard CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
                                  attributes, &output) == kCVReturnSuccess, let output,
              CVPixelBufferLockBaseAddress(output, []) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(output, []) }
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: CVPixelBufferGetBaseAddress(output), width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(output),
                                      space: colorSpace, bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue
                                        | CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let scale = min(CGFloat(width) / CGFloat(image.width), CGFloat(height) / CGFloat(image.height))
        let fitted = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        context.draw(image, in: CGRect(x: (CGFloat(width) - fitted.width) / 2,
                                       y: (CGFloat(height) - fitted.height) / 2,
                                       width: fitted.width, height: fitted.height))
        return output
    }
}

private struct PhoneWebcamPreview: View {
    @ObservedObject var webcam: PhoneWebcam

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack {
                Color.black
                if let image = webcam.image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .scaledToFit()
                } else {
                    Image(systemName: "video")
                        .font(.system(size: 28, weight: .light))
                        .foregroundStyle(.white.opacity(0.55))
                        .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(.rect(cornerRadius: 12))

            Text(webcam.status)
                .font(.callout)
                .foregroundStyle(.secondary)
            if !webcam.device.isPackaged {
                Text("This build supports the preview. A signed camera extension is needed for other apps.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button(webcam.previewRequested ? "Stop Preview" : "Start Preview", action: webcam.togglePreview)
                    .disabled(!webcam.previewRequested && !webcam.canStart)
                Spacer()
                if webcam.device.isPackaged {
                    Button("Enable in Mac Apps", action: webcam.device.activate)
                }
            }
        }
        .padding(20)
    }
}
