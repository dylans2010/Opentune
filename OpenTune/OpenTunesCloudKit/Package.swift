// swift-tools-version: 6.2
import PackageDescription

// OpenTunesCloudKit — the account, device, synchronization and continuity
// infrastructure shared by the iOS and macOS applications.
//
// The package is deliberately dependency-light (Foundation, CryptoKit, Security
// and SwiftUI). Cloud persistence is reached through the trusted Vercel API
// (Firestore via the Admin SDK) and through a direct, authenticated Firebase
// Realtime Database client for presence and live playback. Protocols at the
// edges keep every system testable without a live backend.
let package = Package(
    name: "OpenTunesCloudKit",
    platforms: [
        .iOS(.v26),
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "OpenTunesCloudKit",
            targets: ["OpenTunesCloudKit"]
        ),
    ],
    targets: [
        .target(
            name: "OpenTunesCloudKit"
        ),
        .testTarget(
            name: "OpenTunesCloudKitTests",
            dependencies: ["OpenTunesCloudKit"]
        ),
    ]
)
