// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AudioEngine",
    platforms: [.iOS(.v18)],
    products: [.library(name: "AudioEngine", targets: ["AudioEngine"])],
    dependencies: [
        .package(path: "../CoreContracts"),
    ],
    targets: [.target(name: "AudioEngine", dependencies: ["CoreContracts"])],
    swiftLanguageModes: [.v6]
)
