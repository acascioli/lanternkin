// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "EngineCore",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "EngineCore", targets: ["EngineCore"])],
    targets: [
        .target(name: "EngineCore"),
        .testTarget(name: "EngineCoreTests", dependencies: ["EngineCore"]),
    ]
)
