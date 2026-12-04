// swift-tools-version: 6.2
import PackageDescription

// RecommendationKit — the on-device music learning, personalization and
// recommendation framework. It is self-contained: it imports neither
// OpenTuneCore nor any application target, and the app/Core depend on it,
// never the other way round.
//
// Native targets:
//   RecommendationNative     — C11 numerical / audio-analysis kernels.
//   RecommendationRankingCXX — C++17 ranking, similarity, clustering and
//                              pairwise training kernels.
// The public API is Swift-native; no pointer or C++ type crosses it.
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
            publicHeadersPath: "include",
            cxxSettings: [.unsafeFlags(["-std=c++17", "-fno-exceptions"])]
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
