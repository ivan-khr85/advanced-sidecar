// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "AdvancedSidecar",
    platforms: [.macOS(.v26)],
    targets: [
        .systemLibrary(name: "PrivateAPI"),
        .executableTarget(name: "AdvancedSidecar", dependencies: ["PrivateAPI"]),
        .testTarget(name: "AdvancedSidecarTests", dependencies: ["AdvancedSidecar"]),
    ]
)
