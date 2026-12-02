import SwiftUI

enum PaperClipMark {
    static let template: NSImage = {
        let image = Bundle.main.image(forResource: "PaperClipMark") ?? NSImage()
        image.size = NSSize(width: 18, height: 18)
        image.isTemplate = true
        return image
    }()

    @ViewBuilder static func symbol(_ name: String, size: CGFloat) -> some View {
        if name == "paperclip" {
            Image(nsImage: template).resizable().frame(width: size, height: size)
        } else {
            Image(systemName: name)
        }
    }
}
