// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "PaperClip",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "PaperClip", targets: ["PaperClip"])],
    targets: [.executableTarget(name: "PaperClip")]
)
