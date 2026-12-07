// swift-tools-version: 6.2
import PackageDescription

// AudioExperienceKit — 7-tier DAG.
//
// Tier 0: CAERuntime, CAEDSP, CAECodec      (C17 / C++20, real-time safe)
// Tier 1: AEFoundation, AEFormat, AECodec   (portable Swift)
// Tier 2: AEDSP, AEIntelligence, AEOptimization
// Tier 3: AEHardware, AESpatial, AEStudio, AEStreaming, AEPlayback
// Tier 4: AEPersistence, AEScheduler, AEDiagnostics, AEHostAdapters
// Tier 5: AudioExperienceKit                (public facade)
// Tier 6: AEUI, AECLI
//
// A target may only depend on targets in a strictly lower tier.

var cliDependencies: [Target.Dependency] = [
    "AEFoundation", "AEFormat", "AECodec", "AEDSP", "AEIntelligence", "AEOptimization",
]
var cliSwiftSettings: [SwiftSetting] = []
#if os(macOS)
cliDependencies.append(contentsOf: ["AEPlayback", "AESpatial", "AEStudio", "AEPersistence", "AEDiagnostics", "AEHardware"])
cliSwiftSettings.append(.define("AE_MACOS_CLI"))
#endif

let package = Package(
    name: "AudioExperienceKit",
    platforms: [
        .iOS("26.0"),
        .macOS(.v13),
    ],
    products: [
        .library(name: "AudioExperienceKit", targets: ["AudioExperienceKit"]),
        .library(
            name: "AudioExperienceCore",
            targets: ["AEFoundation", "AEFormat", "AECodec", "AEDSP", "AEIntelligence", "AEOptimization"]
        ),
        .library(name: "AudioExperienceUI", targets: ["AEUI"]),
        .executable(name: "ae", targets: ["AECLI"]),
    ],
    targets: [
        // ── Tier 0 ───────────────────────────────────────────────────────────
        .target(
            name: "CAERuntime",
            path: "Sources/CAERuntime",
            publicHeadersPath: "include",
            cSettings: [.headerSearchPath("include")],
            cxxSettings: [.headerSearchPath("include")]
        ),
        .target(
            name: "CAEDSP",
            dependencies: ["CAERuntime"],
            path: "Sources/CAEDSP",
            publicHeadersPath: "include",
            cSettings: [.headerSearchPath("include")],
            cxxSettings: [.headerSearchPath("include"), .headerSearchPath("../CAERuntime/include")]
        ),
        .target(
            name: "CAECodec",
            dependencies: ["CAERuntime"],
            path: "Sources/CAECodec",
            publicHeadersPath: "include",
            cSettings: [.headerSearchPath("include")],
            cxxSettings: [.headerSearchPath("include"), .headerSearchPath("../CAERuntime/include")]
        ),

        // ── Tier 1 ───────────────────────────────────────────────────────────
        .target(name: "AEFoundation", path: "Sources/AEFoundation"),
        .target(
            name: "AEFormat",
            dependencies: ["AEFoundation", "CAERuntime", "CAECodec"],
            path: "Sources/AEFormat"
        ),
        .target(
            name: "AECodec",
            dependencies: ["AEFoundation", "AEFormat", "CAERuntime", "CAECodec"],
            path: "Sources/AECodec"
        ),

        // ── Tier 2 ───────────────────────────────────────────────────────────
        .target(
            name: "AEDSP",
            dependencies: ["AEFoundation", "CAERuntime", "CAEDSP"],
            path: "Sources/AEDSP"
        ),
        .target(
            name: "AEIntelligence",
            dependencies: ["AEFoundation", "CAERuntime", "CAEDSP", "AEDSP"],
            path: "Sources/AEIntelligence"
        ),
        .target(
            name: "AEOptimization",
            dependencies: ["AEFoundation", "AEFormat", "AECodec", "AEDSP", "AEIntelligence"],
            path: "Sources/AEOptimization"
        ),

        // ── Tier 3 ───────────────────────────────────────────────────────────
        .target(name: "AEHardware", dependencies: ["AEFoundation"], path: "Sources/AEHardware"),
        .target(
            name: "AESpatial",
            dependencies: ["AEFoundation", "AEFormat", "AEDSP", "AEHardware", "CAERuntime", "CAEDSP"],
            path: "Sources/AESpatial"
        ),
        .target(
            name: "AEStudio",
            dependencies: ["AEFoundation", "AEFormat", "AECodec", "AEDSP", "AEIntelligence", "AESpatial", "CAERuntime", "CAEDSP"],
            path: "Sources/AEStudio"
        ),
        .target(
            name: "AEStreaming",
            dependencies: ["AEFoundation", "AEFormat", "AECodec", "AEIntelligence", "CAERuntime"],
            path: "Sources/AEStreaming"
        ),
        .target(
            name: "AEPlayback",
            dependencies: [
                "AEFoundation", "AEFormat", "AECodec", "AEDSP", "AEOptimization",
                "AEHardware", "AESpatial", "AEStudio", "AEStreaming", "CAERuntime", "CAEDSP",
            ],
            path: "Sources/AEPlayback"
        ),

        // ── Tier 4 ───────────────────────────────────────────────────────────
        .target(
            name: "AEPersistence",
            dependencies: ["AEFoundation", "AEFormat", "AEIntelligence", "AEOptimization"],
            path: "Sources/AEPersistence",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .target(
            name: "AEScheduler",
            dependencies: ["AEFoundation", "AEOptimization", "AEIntelligence", "AEStudio", "AEPersistence"],
            path: "Sources/AEScheduler"
        ),
        .target(
            name: "AEDiagnostics",
            dependencies: ["AEFoundation", "AEHardware", "AEPlayback", "AEPersistence", "AEScheduler", "CAERuntime"],
            path: "Sources/AEDiagnostics"
        ),
        .target(
            name: "AEHostAdapters",
            dependencies: [
                "AEFoundation", "AEPlayback", "AEStudio", "AEIntelligence",
                "AEOptimization", "AEPersistence", "AEScheduler",
            ],
            path: "Sources/AEHostAdapters"
        ),

        // ── Tier 5 ───────────────────────────────────────────────────────────
        .target(
            name: "AudioExperienceKit",
            dependencies: [
                "AEFoundation", "AEFormat", "AECodec", "AEDSP", "AEIntelligence", "AEOptimization",
                "AEHardware", "AESpatial", "AEStudio", "AEStreaming", "AEPlayback",
                "AEPersistence", "AEScheduler", "AEDiagnostics", "AEHostAdapters",
            ],
            path: "Sources/AudioExperienceKit"
        ),

        // ── Tier 6 ───────────────────────────────────────────────────────────
        .target(name: "AEUI", dependencies: ["AudioExperienceKit"], path: "Sources/AEUI"),
        .executableTarget(
            name: "AECLI",
            dependencies: cliDependencies,
            path: "Sources/AECLI",
            swiftSettings: cliSwiftSettings
        ),

        // ── Tests ────────────────────────────────────────────────────────────
        .testTarget(name: "CAERuntimeTests", dependencies: ["CAERuntime"], path: "Tests/CAERuntimeTests"),
        .testTarget(name: "AEFormatTests", dependencies: ["AEFormat", "AEFoundation"], path: "Tests/AEFormatTests"),
        .testTarget(
            name: "AECodecTests",
            dependencies: ["AECodec", "AEFormat"],
            path: "Tests/AECodecTests",
            resources: [.copy("Fixtures")]
        ),
        .testTarget(
            name: "AEDSPTests",
            dependencies: ["AEDSP", "AEFoundation", "CAEDSP"],
            path: "Tests/AEDSPTests"
        ),
        .testTarget(
            name: "AEIntelligenceTests",
            dependencies: ["AEIntelligence", "AEFoundation"],
            path: "Tests/AEIntelligenceTests"
        ),
        .testTarget(
            name: "AESpatialAcousticsTests",
            dependencies: ["AESpatial", "AEDSP", "AEFoundation"],
            path: "Tests/AESpatialAcousticsTests",
            resources: [.copy("Fixtures")]
        ),
        .testTarget(
            name: "AEPlaybackIntegrationTests",
            dependencies: [
                "AEPlayback", "AEStudio", "AEOptimization", "AEFoundation", "AEHardware", "AEStreaming", "AESpatial",
                "AEScheduler", "AEPersistence", "AEDiagnostics", "AEHostAdapters", "AEIntelligence",
            ],
            path: "Tests/AEPlaybackIntegrationTests"
        ),
        .testTarget(name: "AEUITests", dependencies: ["AEUI", "AudioExperienceKit"], path: "Tests/AEUITests"),
        .testTarget(
            name: "AEOptimizationTests",
            dependencies: ["AEOptimization", "AEFoundation", "AEDSP", "AEIntelligence"],
            path: "Tests/AEOptimizationTests"
        ),
        .testTarget(
            name: "AEStudioTests",
            dependencies: ["AEStudio", "AEFoundation", "AEDSP", "AEIntelligence"],
            path: "Tests/AEStudioTests"
        ),
        .testTarget(
            name: "AEPersistenceTests",
            dependencies: ["AEPersistence", "AEFoundation"],
            path: "Tests/AEPersistenceTests"
        ),
    ],
    swiftLanguageModes: [.v6],
    cLanguageStandard: .c17,
    cxxLanguageStandard: .cxx20
)
