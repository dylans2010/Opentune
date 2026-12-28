// swift-tools-version: 6.0
import PackageDescription

// The WatchIntegration folder is compiled directly into the iOS app, the watch
// app and (through this package) the macOS test runner. It must stay
// Foundation/CryptoKit only so every platform can build it.
let package = Package(
    name: "WatchIntegration",
    platforms: [.macOS(.v14), .iOS(.v17), .watchOS(.v9)],
    products: [
        .library(name: "WatchIntegration", targets: ["WatchIntegration"]),
    ],
    targets: [
        .target(
            name: "WatchIntegration",
            path: "Sources/WatchIntegration"
        ),
        .testTarget(
            name: "WatchIntegrationTests",
            dependencies: ["WatchIntegration"],
            path: "Tests/WatchIntegrationTests"
        ),
    ]
)
