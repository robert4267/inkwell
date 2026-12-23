// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PDFEngine",
    platforms: [.iOS(.v18)],
    products: [.library(name: "PDFEngine", targets: ["PDFEngine"])],
    dependencies: [
        .package(path: "../CoreContracts"),
    ],
    targets: [.target(name: "PDFEngine", dependencies: ["CoreContracts"])],
    swiftLanguageModes: [.v6]
)
