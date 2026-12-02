// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "PaperClip",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "PaperClip", targets: ["PaperClip"])],
    dependencies: [
        .package(path: "Vendor/DynamicLanding")
    ],
    targets: [
        .executableTarget(
            name: "PaperClip",
            dependencies: [.product(name: "DynamicLanding", package: "DynamicLanding")],
            // Deferred live camera and Bluetooth call audio stay outside the app target.
            exclude: ["Camera", "Native/PaperClipWebcamDevice.swift", "Settings/HandsFreeSettings.swift", "SystemActivities/HandsFreeAudio.swift"]
        )
    ]
)
