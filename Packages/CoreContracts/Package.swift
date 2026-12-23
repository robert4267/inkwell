// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CoreContracts",
    platforms: [.iOS(.v18)],
    products: [.library(name: "CoreContracts", targets: ["CoreContracts"])],
    dependencies: [
    ],
    targets: [.target(name: "CoreContracts", dependencies: [])],
    swiftLanguageModes: [.v6]
)
