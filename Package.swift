// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LyricLayer",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "LyricLayer", targets: ["LyricLayer"])],
    targets: [
        .target(name: "LyricLayerCore"),
        .executableTarget(name: "LyricLayer", dependencies: ["LyricLayerCore"]),
        .testTarget(name: "LyricLayerCoreTests", dependencies: ["LyricLayerCore", "LyricLayer"])
    ]
)
