// swift-tools-version: 6.0
import PackageDescription

// WatchFaceKitCore carries every platform-independent piece of Create Watch
// Face: models, validation, compatibility, recommendations, package
// validation, timeline planning and storage codecs. It stays Foundation-only
// so it builds and tests on macOS, iOS, watchOS and Linux.
//
// The Apple-framework code (SwiftUI editors, WidgetKit complications, ClockKit
// installation, WatchConnectivity adapters) lives in `Platform/` and is added
// to the app, watch app and watch widget targets through `project.yml`.
let package = Package(
    name: "WatchFaceKit",
    platforms: [.macOS(.v14), .iOS(.v17), .watchOS(.v9)],
    products: [
        .library(name: "WatchFaceKitCore", targets: ["WatchFaceKitCore"]),
    ],
    targets: [
        .target(
            name: "WatchFaceKitCore",
            path: "Sources/WatchFaceKitCore"
        ),
        .testTarget(
            name: "WatchFaceKitCoreTests",
            dependencies: ["WatchFaceKitCore"],
            path: "Tests/WatchFaceKitCoreTests"
        ),
    ]
)
