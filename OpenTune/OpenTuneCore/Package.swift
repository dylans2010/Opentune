// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "OpenTuneCore",
    platforms: [.iOS(.v26), .macOS(.v13)],
    products: [
        .library(name: "OpenTuneCore", targets: ["OpenTuneCore"]),
    ],
    dependencies: [
        // ZIP audio import (Library slice F+G): ZIPFoundation 0.9.21, MIT licence,
        // https://github.com/weichsel/ZIPFoundation — pure-Swift ZIP reading on top of
        // libcompression, no transitive dependencies. Used only by ZipAudioArchive.
        // Package resolution is a Mac-gate step (no Swift toolchain on the build VM):
        //   cd OpenTune/OpenTuneCore && swift package resolve
        .package(url: "https://github.com/weichsel/ZIPFoundation.git", .upToNextMinor(from: "0.9.21")),
    ],
    targets: [
        // Native C recommendation scorer (no dependencies, no I/O — see
        // Sources/CNativeRecommendations). SwiftPM C-target layout:
        // sources in Sources/CNativeRecommendations, public headers in
        // Sources/CNativeRecommendations/include/CNativeRecommendations.
        .target(name: "CNativeRecommendations", path: "Sources/CNativeRecommendations", publicHeadersPath: "include"),
        .target(
            name: "OpenTuneCore",
            dependencies: [
                "CNativeRecommendations",
                .product(name: "ZIPFoundation", package: "ZIPFoundation"),
            ]
        ),
        .testTarget(name: "OpenTuneCoreTests", dependencies: ["OpenTuneCore", "CNativeRecommendations"]),
    ]
)
