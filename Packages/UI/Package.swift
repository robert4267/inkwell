// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "UI",
    platforms: [.iOS(.v18)],
    products: [.library(name: "UI", targets: ["UI"])],
    dependencies: [
        .package(path: "../CoreContracts"),
        .package(path: "../InkEngine"),
        .package(path: "../DocumentStore"),
    ],
    targets: [.target(name: "UI", dependencies: ["CoreContracts", "InkEngine", "DocumentStore"])],
    swiftLanguageModes: [.v6]
)
