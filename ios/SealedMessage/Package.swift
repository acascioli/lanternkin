// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SealedMessage",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "SealedMessage", targets: ["SealedMessage"])],
    dependencies: [
        .package(url: "https://github.com/jedisct1/swift-sodium.git", exact: "0.12.0"),
    ],
    targets: [
        .target(name: "SealedMessage", dependencies: [.product(name: "Sodium", package: "swift-sodium")]),
        .testTarget(name: "SealedMessageTests", dependencies: ["SealedMessage"]),
    ]
)
