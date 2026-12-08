// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "OpenTuneCore",
    platforms: [.iOS(.v26), .macOS(.v13)],
    products: [
        .library(name: "OpenTuneCore", targets: ["OpenTuneCore"]),
    ],
    dependencies: [
        .package(url: "https://github.com/weichsel/ZIPFoundation.git", .upToNextMinor(from: "0.9.21")),
    ],
    targets: [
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
