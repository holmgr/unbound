// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Unbound",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "UnboundCore", targets: ["UnboundCore"])
    ],
    targets: [
        .target(name: "UnboundCore"),
        .testTarget(name: "UnboundCoreTests", dependencies: ["UnboundCore"]),
    ],
    swiftLanguageModes: [.v6]
)
