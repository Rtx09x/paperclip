// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DynamicLanding",
    platforms: [.macOS(.v14)],
    products: [.library(name: "DynamicLanding", targets: ["DynamicLanding"])],
    targets: [.target(name: "DynamicLanding")],
    swiftLanguageModes: [.v5]
)
