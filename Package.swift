// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Unbound",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "UnboundCore", targets: ["UnboundCore"]),
        .library(name: "UnboundRendering", targets: ["UnboundRendering"]),
        .library(name: "UnboundFixtures", targets: ["UnboundFixtures"]),
        .executable(name: "unbound-lab", targets: ["UnboundLab"]),
        .executable(name: "unbound-driver", targets: ["UnboundDriver"]),
    ],
    targets: [
        .target(name: "UnboundCore"),
        .target(name: "UnboundRendering", dependencies: ["UnboundCore"]),
        // The Xcode target compiles these same view files with its app entry point.
        .target(
            name: "UnboundViews", dependencies: ["UnboundCore", "UnboundRendering"],
            path: "App", exclude: ["UnboundApp.swift"]
        ),
        .target(name: "UnboundFixtures", dependencies: ["UnboundCore"]),
        .target(name: "RenderComparison", dependencies: ["UnboundCore", "UnboundRendering"]),
        .executableTarget(
            name: "UnboundLab",
            dependencies: ["RenderComparison", "UnboundRendering", "UnboundCore", "UnboundFixtures"]
        ),
        .executableTarget(
            name: "UnboundDriver", dependencies: ["UnboundCore", "UnboundFixtures"],
            resources: [.copy("Scenarios")]
        ),
        .testTarget(
            name: "UnboundRenderingTests",
            dependencies: ["UnboundRendering", "UnboundCore", "UnboundFixtures"]
        ),
        .testTarget(
            name: "UnboundSceneTests",
            dependencies: ["UnboundViews", "UnboundRendering", "UnboundCore", "UnboundFixtures"],
            resources: [.copy("LibrarySamples")]
        ),
        .testTarget(
            name: "RenderComparisonTests",
            dependencies: ["RenderComparison", "UnboundCore", "UnboundFixtures"]
        ),
        .testTarget(name: "UnboundCoreTests", dependencies: ["UnboundCore", "UnboundFixtures"]),
    ],
    swiftLanguageModes: [.v6]
)
