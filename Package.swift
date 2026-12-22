// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Unbound",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "UnboundCore", targets: ["UnboundCore"]),
        .executable(name: "unbound-driver", targets: ["UnboundDriver"]),
    ],
    targets: [
        .target(name: "UnboundCore"),
        .executableTarget(
            name: "UnboundDriver", dependencies: ["UnboundCore"], resources: [.copy("Scenarios")]
        ),
        .testTarget(name: "UnboundCoreTests", dependencies: ["UnboundCore"]),
    ],
    swiftLanguageModes: [.v6]
)
