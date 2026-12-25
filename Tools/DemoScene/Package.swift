// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DemoScene",
    platforms: [.macOS(.v15)],
    dependencies: [.package(path: "../../MemoryKit")],
    targets: [
        .executableTarget(name: "DemoScene", dependencies: [.product(name: "VantageKit", package: "MemoryKit")]),
    ]
)
