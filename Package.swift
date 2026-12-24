// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Sidestick",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "SidestickCore"),
        .executableTarget(name: "Sidestick", dependencies: ["SidestickCore"]),
        .testTarget(name: "SidestickCoreTests", dependencies: ["SidestickCore"]),
        .testTarget(name: "SidestickTests", dependencies: ["Sidestick"]),
    ],
    swiftLanguageModes: [.v5]
)
