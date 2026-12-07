// swift-tools-version: 6.2
import PackageDescription

// Scratch package for the deterministic fuzz harnesses. It depends on the SDK by path so the
// harnesses exercise the real parser and decoder without modifying the SDK manifest.
let package = Package(
    name: "AudioExperienceFuzzers",
    platforms: [.macOS(.v13)],
    dependencies: [
        .package(path: "../..")
    ],
    targets: [
        .executableTarget(
            name: "aebf-fuzz",
            dependencies: [.product(name: "AudioExperienceCore", package: "AudioExperienceKit")],
            path: "AEBFParser"
        ),
        .executableTarget(
            name: "aelc-fuzz",
            dependencies: [.product(name: "AudioExperienceCore", package: "AudioExperienceKit")],
            path: "AELCDecode"
        ),
    ],
    swiftLanguageModes: [.v6]
)
