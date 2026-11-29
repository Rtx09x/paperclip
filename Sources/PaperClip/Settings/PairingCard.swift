import CoreImage.CIFilterBuiltins
import SwiftUI

struct PairingCard: View {
    @ObservedObject var link: MacLink

    var body: some View {
        VStack(spacing: 16) {
            if let url = link.pairingURL, let image = Self.image(for: url) {
                Image(decorative: image, scale: 1)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 184, height: 184)
                    .padding(12)
                    .background(.white, in: RoundedRectangle(cornerRadius: 13))
                    .accessibilityLabel("Pairing QR code")
                HStack {
                    Button("Copy Pairing Code") {
                        NSPasteboard.general.clearContents()
                        let item = NSPasteboardItem()
                        item.setString(url.absoluteString, forType: .string)
                        item.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
                        NSPasteboard.general.writeObjects([item])
                    }
                    Button("New Code") { link.refreshPairingCode() }
                }
            } else {
                ProgressView("Preparing a local pairing code")
                    .padding(32)
            }
            Text("Open PaperClip on your Android phone and scan this code. Connect both devices to the same Wi‑Fi or hotspot first.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 350)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .onAppear { link.setPairingVisible(true) }
        .onDisappear { link.setPairingVisible(false) }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            if (note.object as? NSWindow)?.identifier?.rawValue == "paperclip.settings" {
                link.setPairingVisible(false)
            }
        }
    }

    private static let context = CIContext()

    private static func image(for url: URL) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(url.absoluteString.utf8)
        filter.correctionLevel = "M"
        return filter.outputImage.flatMap { context.createCGImage($0, from: $0.extent) }
    }
}
