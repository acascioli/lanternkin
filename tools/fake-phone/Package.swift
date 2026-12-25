// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FakePhone",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(path: "../../ios/EngineCore"), .package(path: "../../ios/SealedMessage"), .package(path: "../../ios/PorchlightKit"),
    ],
    targets: [.executableTarget(name: "FakePhone", dependencies: ["EngineCore", "SealedMessage", "PorchlightKit"])]
)
