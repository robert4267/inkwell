// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DocumentStore",
    platforms: [.iOS(.v18)],
    products: [.library(name: "DocumentStore", targets: ["DocumentStore"])],
    dependencies: [
        .package(path: "../CoreContracts"),
    ],
    targets: [.target(name: "DocumentStore", dependencies: ["CoreContracts"])],
    swiftLanguageModes: [.v6]
)
