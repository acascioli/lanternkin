// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PorchlightKit",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "PorchlightKit", targets: ["PorchlightKit"])],
    dependencies: [
        .package(path: "../EngineCore"),
        .package(path: "../SealedMessage"),
    ],
    targets: [
        .target(name: "PorchlightKit", dependencies: ["EngineCore", "SealedMessage"]),
        .testTarget(name: "PorchlightKitTests", dependencies: ["PorchlightKit"]),
    ]
)
