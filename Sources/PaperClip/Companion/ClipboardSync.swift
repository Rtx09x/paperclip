import AppKit
import Foundation
import ImageIO

@MainActor
final class ClipboardSync {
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

    func receive(_ message: [String: Any]) {
        guard send != nil else { return }
        if protect && message["sensitive"] as? Bool == true && message["explicit"] as? Bool != true { return }
        let pasteboard = NSPasteboard.general
        if let text = message["text"] as? String, text.utf8.count <= 240_000 {
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
        } else if let payload = message["image"] as? String,
                  let bytes = Data(base64Encoded: payload), bytes.count <= 350_000,
                  let png = Self.safePNG(bytes) {
            pasteboard.clearContents()
            pasteboard.setData(png, forType: .png)
        } else {
            return
        }
        lastCount = pasteboard.changeCount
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
        let marked = pasteboard.types?.contains { type in
            ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType"].contains(type.rawValue)
        } == true
        if marked && protect { return }
        if let text = pasteboard.string(forType: .string), !text.isEmpty, text.utf8.count <= 240_000 {
            send(["type": "clipboard", "text": text, "sensitive": marked])
        } else if let original = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff),
                  original.count <= 16 * 1024 * 1024,
                  let png = Self.safePNG(original), png.count <= 350_000 {
            send(["type": "clipboard", "image": png.base64EncodedString(), "sensitive": marked, "mime": "image/png"])
        }
    }
}
