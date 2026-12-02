import CoreImage.CIFilterBuiltins
import SwiftUI

struct PairingCard: View {
    @ObservedObject var link: MacLink
    @ViewState private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let url = link.pairingURL, let image = Self.image(for: url) {
                HStack(alignment: .center, spacing: 22) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Scan with PaperClip")
                            .font(.headline)
                        Text("Connect both devices to the same Wi‑Fi or hotspot. Open PaperClip on your Android phone and scan this code.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button(copied ? "Code Copied" : "Copy Pairing Code") {
                            copy(url)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Image(decorative: image, scale: 1)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 152, height: 152)
                        .padding(12)
                        .background(.white, in: RoundedRectangle(cornerRadius: 12))
                        .accessibilityLabel("Pairing QR code")
                }
                .padding(16)
                SettingsRule()
                SettingsRow("Code refreshes every 3 minutes") {
                    Button("New Code") { link.refreshPairingCode() }
                    cancelButton
                }
            } else {
                if let error = link.statusMessage {
                    SettingsRow("Pairing code unavailable", detail: error, symbol: "wifi.exclamationmark") {
                        Button("Try Again") {
                            link.checkNow()
                            link.refreshPairingCode()
                        }
                    }
                } else {
                    ProgressView("Preparing pairing code…")
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                SettingsRule()
                SettingsRow("Pairing") {
                    cancelButton
                }
            }
        }
        .onChange(of: link.pairingURL) { _, _ in copied = false }
    }

    private var cancelButton: some View {
        Button("Cancel Pairing") { link.setPairingVisible(false) }
    }

    private func copy(_ url: URL) {
        NSPasteboard.general.clearContents()
        let item = NSPasteboardItem()
        item.setString(url.absoluteString, forType: .string)
        item.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        copied = NSPasteboard.general.writeObjects([item])
    }

    private static let context = CIContext()

    private static func image(for url: URL) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(url.absoluteString.utf8)
        filter.correctionLevel = "M"
        return filter.outputImage.flatMap { context.createCGImage($0, from: $0.extent) }
    }
}
