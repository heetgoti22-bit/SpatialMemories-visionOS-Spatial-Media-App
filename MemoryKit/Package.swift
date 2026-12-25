// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MemoryKit",
    platforms: [.visionOS(.v2), .macOS(.v15)],
    products: [
        .library(name: "MemoryCore", targets: ["MemoryCore"]),
        .library(name: "PlaybackKit", targets: ["PlaybackKit"]),
        .library(name: "LayoutKit", targets: ["LayoutKit"]),
        .library(name: "VantageKit", targets: ["VantageKit"]),
    ],
    targets: [
        .target(name: "MemoryCore"),
        .target(name: "PlaybackKit"),
        .target(name: "LayoutKit"),
        .target(name: "VantageKit"),
        .testTarget(name: "MemoryCoreTests", dependencies: ["MemoryCore"]),
        .testTarget(name: "LayoutKitTests", dependencies: ["LayoutKit"]),
        .testTarget(name: "PlaybackKitTests", dependencies: ["PlaybackKit"]),
        .testTarget(name: "VantageKitTests", dependencies: ["VantageKit"]),
    ]
)
