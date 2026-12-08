// swift-tools-version: 6.2
import PackageDescription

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
