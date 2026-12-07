// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "AIPacebar",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "UsageCore"),
        .executableTarget(name: "AIPacebar", dependencies: ["UsageCore"]),
        .testTarget(name: "UsageCoreTests", dependencies: ["UsageCore"]),
        .testTarget(name: "AIPacebarTests", dependencies: ["AIPacebar"]),
    ],
    swiftLanguageModes: [.v5]
)
