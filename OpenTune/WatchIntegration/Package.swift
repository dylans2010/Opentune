// swift-tools-version: 6.0
import PackageDescription

// WatchIntegration, WatchSyncEngine and WatchLibraryReplication are compiled
// directly into the iOS app and the watch app, and through this package into
// the macOS test runner. They stay Foundation / CryptoKit / SQLite3 /
// Compression only so every platform can build them.
let package = Package(
    name: "WatchIntegration",
    platforms: [.macOS(.v14), .iOS(.v17), .watchOS(.v9)],
    products: [
        .library(name: "WatchIntegration", targets: ["WatchIntegration"]),
        .library(name: "WatchSyncEngine", targets: ["WatchSyncEngine"]),
        .library(name: "WatchLibraryReplication", targets: ["WatchLibraryReplication"]),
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
        .target(
            name: "WatchLibraryReplication",
            path: "Sources/WatchLibraryReplication"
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
        .testTarget(
            name: "WatchLibraryReplicationTests",
            dependencies: ["WatchLibraryReplication"],
            path: "Tests/WatchLibraryReplicationTests"
        ),
    ]
)
