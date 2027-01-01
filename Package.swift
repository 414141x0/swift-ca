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
        .library(name: "CAText", targets: ["CAText"]),
    ],
    dependencies: [
        .package(url: "https://github.com/414141x0/swift-cg.git", from: "0.4.0"),
        .package(url: "https://github.com/414141x0/swift-font.git", .upToNextMinor(from: "0.7.0")),
        .package(url: "https://github.com/414141x0/swift-gpu.git", .upToNextMinor(from: "0.8.0")),
        .package(url: "https://github.com/414141x0/swift-shaders.git", .upToNextMinor(from: "0.2.0")),
    ],
    targets: [
        .target(name: "Timing", swiftSettings: safe),
        .target(name: "CA", dependencies: ["Timing"] + cg, swiftSettings: main),
        .target(name: "CARendering", dependencies: ["CA", "Timing", .product(name: "GPU", package: "swift-gpu")] + ["Shaders", "ShaderDialect", "ShaderShapes"].map { .product(name: $0, package: "swift-shaders") } + cg, swiftSettings: safe),
        .target(name: "CAText", dependencies: ["CA", "FontCore", "FontDrawing", "FontLayout", "FontText"].map { $0 == "CA" ? "CA" : .product(name: $0, package: "swift-font") } + cg, swiftSettings: main),
        .executableTarget(name: "Bench", dependencies: ["CA", "CARendering", .product(name: "GPUMetal", package: "swift-gpu")] + cg, swiftSettings: main),
        // The same file twice: once with Apple's Core Animation, and once with this.
        .target(name: "AppleScenes", path: "Tests/AppleScenes", swiftSettings: [.define("APPLE"), .swiftLanguageMode(.v5)]),
        .target(name: "OwnScenes", dependencies: ["CA"] + cg, path: "Tests/OwnScenes", swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "CATests", dependencies: ["CA", "CARendering", "CAText", "Timing", "AppleScenes", "OwnScenes", .product(name: "GPUMetal", package: "swift-gpu"), .product(name: "FontText", package: "swift-font")] + cg, swiftSettings: safe),
    ]
)
