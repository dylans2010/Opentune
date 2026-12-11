// swift-tools-version: 6.2
import PackageDescription

// MusicIntelligenceKit is the shared, on-device intelligence foundation for
// Listenify: behavioural events, preference modelling, retrieval and ranking.
// It has no network code and never imports a cloud SDK, by design.
let package = Package(
    name: "MusicIntelligenceKit",
    platforms: [.iOS(.v26), .macOS(.v13)],
    products: [
        .library(name: "MusicIntelligenceKit", targets: ["MusicIntelligenceKit"]),
    ],
    targets: [
        // Apple-platform glue: file protection, backup exclusion, Keychain key.
        // Objective-C++ so it can mix Foundation and C atomically.
        .target(
            name: "MusicIntelligencePlatform",
            path: "Sources/MusicIntelligencePlatform",
            publicHeadersPath: "include",
            linkerSettings: [
                .linkedFramework("Foundation"),
                .linkedFramework("Security"),
            ]
        ),
        // C numeric kernels plus the C++ ranking/preference engines behind one C ABI.
        .target(
            name: "MusicIntelligenceCXX",
            path: "Sources/MusicIntelligenceCXX",
            publicHeadersPath: "include"
        ),
        .target(
            name: "MusicIntelligenceKit",
            dependencies: ["MusicIntelligenceCXX", "MusicIntelligencePlatform"],
            path: "Sources/MusicIntelligenceKit"
        ),
        .testTarget(
            name: "MusicIntelligenceKitTests",
            dependencies: ["MusicIntelligenceKit", "MusicIntelligenceCXX", "MusicIntelligencePlatform"],
            path: "Tests/MusicIntelligenceKitTests"
        ),
    ],
    cxxLanguageStandard: .cxx17
)
