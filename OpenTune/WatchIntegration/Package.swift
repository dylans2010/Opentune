// swift-tools-version: 6.0
import PackageDescription

// WatchIntegration and WatchSyncEngine are compiled directly into the iOS app
// and the watch app, and through this package into the macOS test runner. They
// stay Foundation / CryptoKit / Compression only so every platform can build
// them.
let package = Package(
    name: "WatchIntegration",
    platforms: [.macOS(.v14), .iOS(.v17), .watchOS(.v9)],
    products: [
        .library(name: "WatchIntegration", targets: ["WatchIntegration"]),
        .library(name: "WatchSyncEngine", targets: ["WatchSyncEngine"]),
    ],
    targets: [
        .target(
            name: "WatchIntegration",
            path: "Sources/WatchIntegration"
        ),
        .target(
            name: "WatchSyncEngine",
            path: "Sources/WatchSyncEngine"
        ),
        .testTarget(
            name: "WatchIntegrationTests",
            dependencies: ["WatchIntegration"],
            path: "Tests/WatchIntegrationTests"
        ),
        .testTarget(
            name: "WatchSyncEngineTests",
            dependencies: ["WatchSyncEngine"],
            path: "Tests/WatchSyncEngineTests"
        ),
    ]
)
