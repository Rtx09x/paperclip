import AppKit
import Foundation
import ImageIO

@MainActor
final class ClipboardSync {
    private static let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    private static let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

    private var timer: Timer?
    private var lastCount = 0
    private var send: (([String: Any]) -> Void)?
    private var protect = true

    func configure(active: Bool, protect: Bool, send: @escaping ([String: Any]) -> Void) {
        self.protect = protect
        self.send = active ? send : nil
        if !active {
            timer?.invalidate()
            timer = nil
        } else if timer == nil {
            lastCount = NSPasteboard.general.changeCount
            let ticker = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.poll() }
            }
            ticker.tolerance = 0.5
            RunLoop.main.add(ticker, forMode: .common)
            timer = ticker
        }
    }

    func copyCapturedPhoto(_ url: URL) {
        guard let image = NSImage(contentsOf: url) else { return }
        writeCapturedPhoto(image)
    }

    func copyCapturedPhoto(_ data: Data) {
        guard let image = NSImage(data: data) else { return }
        writeCapturedPhoto(image)
    }

    private func writeCapturedPhoto(_ image: NSImage) {
        let board = NSPasteboard.general
        board.clearContents()
        board.writeObjects([image])
        lastCount = board.changeCount
    }

    var acceptRequest: ((String) -> Bool)?
    var didReceiveRequest: ((String) -> Void)?

    func receive(_ message: [String: Any], in pasteboard: NSPasteboard = .general) {
        let request = message["requestId"] as? String
        if let request, acceptRequest?(request) != true { return }
        let marked = message["sensitive"] as? Bool == true
        guard send != nil, !protect || !marked || message["explicit"] as? Bool == true else { return }
        let item = NSPasteboardItem()
        if let text = message["text"] as? String, text.utf8.count <= 240_000 {
            item.setString(text, forType: .string)
        } else if let payload = message["image"] as? String,
                  let bytes = Data(base64Encoded: payload), bytes.count <= 350_000,
                  let png = Self.safePNG(bytes) {
            item.setData(png, forType: .png)
        } else {
            return
        }
        if marked { item.setData(Data(), forType: Self.concealed) }
        pasteboard.clearContents()
        guard pasteboard.writeObjects([item]) else { return }
        lastCount = pasteboard.changeCount
        if let request { didReceiveRequest?(request) }
    }

    private static func safePNG(_ bytes: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              (1...8192).contains(width), (1...8192).contains(height), width * height <= 16_000_000,
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    private func poll() {
        let pasteboard = NSPasteboard.general
        guard let send, pasteboard.changeCount != lastCount else { return }
        lastCount = pasteboard.changeCount
        if let message = currentItem(explicit: false) { send(message) }
    }

    func currentItem(explicit: Bool, in pasteboard: NSPasteboard = .general) -> [String: Any]? {
        let marked = pasteboard.pasteboardItems?.contains { item in
            item.types.contains(Self.concealed) || item.types.contains(Self.transient)
        } == true
        guard explicit || !marked || !protect else { return nil }
        var message: [String: Any] = ["type": "clipboard", "sensitive": marked, "explicit": explicit]
        if let text = pasteboard.string(forType: .string), !text.isEmpty, text.utf8.count <= 240_000 {
            message["text"] = text
        } else if let original = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff),
                  original.count <= 16 * 1024 * 1024,
                  let png = Self.safePNG(original), png.count <= 350_000 {
            message["image"] = png.base64EncodedString()
            message["mime"] = "image/png"
        } else {
            return nil
        }
        guard let encoded = try? JSONSerialization.data(withJSONObject: message, options: .withoutEscapingSlashes),
              encoded.count <= LinkRoute.wifi.maximumRecordSize - LinkWire.tagSize else { return nil }
        return message
    }
}
