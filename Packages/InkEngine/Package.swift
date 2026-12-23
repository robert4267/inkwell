// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "InkEngine",
    platforms: [.iOS(.v18)],
    products: [.library(name: "InkEngine", targets: ["InkEngine"])],
    dependencies: [
        .package(path: "../CoreContracts"),
    ],
    targets: [.target(name: "InkEngine", dependencies: ["CoreContracts"],
                      resources: [.process("Metal/Shaders")])],
    swiftLanguageModes: [.v6]
)
