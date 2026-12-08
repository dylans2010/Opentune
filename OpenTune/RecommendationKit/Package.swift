// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "RecommendationKit",
    platforms: [.iOS(.v26), .macOS(.v13)],
    products: [
        .library(name: "RecommendationKit", targets: ["RecommendationKit"]),
    ],
    targets: [
        .target(
            name: "RecommendationNative",
            path: "Sources/RecommendationNative",
            publicHeadersPath: "include"
        ),
        .target(
            name: "RecommendationRankingCXX",
            path: "Sources/RecommendationRankingCXX",
            publicHeadersPath: "include"
        ),
        .target(
            name: "RecommendationKit",
            dependencies: ["RecommendationNative", "RecommendationRankingCXX"],
            path: "Sources/RecommendationKit"
        ),
        .testTarget(
            name: "RecommendationKitTests",
            dependencies: ["RecommendationKit", "RecommendationNative", "RecommendationRankingCXX"],
            path: "Tests/RecommendationKitTests"
        ),
    ],
    cxxLanguageStandard: .cxx17
)
