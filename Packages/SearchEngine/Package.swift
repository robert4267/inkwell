// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SearchEngine",
    platforms: [.iOS(.v18)],
    products: [.library(name: "SearchEngine", targets: ["SearchEngine"])],
    dependencies: [
        .package(path: "../CoreContracts"),
    ],
    targets: [.target(name: "SearchEngine", dependencies: ["CoreContracts"])],
    swiftLanguageModes: [.v6]
)
