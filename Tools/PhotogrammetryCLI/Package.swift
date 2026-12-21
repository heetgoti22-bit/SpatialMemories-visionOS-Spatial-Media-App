// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PhotogrammetryCLI",
    platforms: [.macOS(.v15)],
    targets: [.executableTarget(name: "PhotogrammetryCLI")]
)
