// swift-tools-version: 6.2
import PackageDescription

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
