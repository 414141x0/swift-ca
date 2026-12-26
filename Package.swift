// swift-tools-version: 6.4

import PackageDescription

let safe: [SwiftSetting] = [.enableExperimentalFeature("Lifetimes"), .swiftLanguageMode(.v6), .strictMemorySafety()]
/// Layers belong to the main actor, unless something says otherwise.
let main = safe + [.defaultIsolation(MainActor.self)]
let cg: [Target.Dependency] = [.product(name: "CG", package: "swift-cg"), .product(name: "Raster", package: "swift-cg")]

let package = Package(
    name: "swift-ca",
    platforms: [.macOS("27.0"), .iOS("27.0"), .tvOS("27.0"), .visionOS("27.0")],
    products: [
        .library(name: "Timing", targets: ["Timing"]),
        .library(name: "CA", targets: ["CA"]),
        .library(name: "CARendering", targets: ["CARendering"]),
    ],
    dependencies: [
        .package(url: "https://github.com/414141x0/swift-cg.git", from: "0.1.0"),
        .package(url: "https://github.com/414141x0/swift-gpu.git", from: "0.2.1"),
    ],
    targets: [
        .target(name: "Timing", swiftSettings: safe),
        .target(name: "CA", dependencies: ["Timing"] + cg, swiftSettings: main),
        .target(name: "CARendering", dependencies: ["CA", "Timing", .product(name: "GPU", package: "swift-gpu")] + cg, swiftSettings: safe),
        .executableTarget(name: "Bench", dependencies: ["CA", "CARendering", .product(name: "GPUMetal", package: "swift-gpu")] + cg, swiftSettings: main),
        // The same file twice: once with Apple's Core Animation, and once with this.
        .target(name: "AppleScenes", path: "Tests/AppleScenes", swiftSettings: [.define("APPLE"), .swiftLanguageMode(.v5)]),
        .target(name: "OwnScenes", dependencies: ["CA"] + cg, path: "Tests/OwnScenes", swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "CATests", dependencies: ["CA", "CARendering", "Timing", "AppleScenes", "OwnScenes", .product(name: "GPUMetal", package: "swift-gpu")] + cg, swiftSettings: safe),
    ]
)
