// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AdvancedSidecar",
    platforms: [.macOS(.v15)],
    targets: [
        .systemLibrary(name: "PrivateAPI"),
        .executableTarget(name: "AdvancedSidecar", dependencies: ["PrivateAPI"]),
        .testTarget(name: "AdvancedSidecarTests", dependencies: ["AdvancedSidecar"]),
    ]
)
