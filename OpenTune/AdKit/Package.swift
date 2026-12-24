// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "AdKit",
    platforms: [
        .iOS(.v26),
        .macOS(.v14),
        .tvOS(.v18),
        .watchOS(.v11),
        .visionOS(.v2),
    ],
    products: [
        .library(name: "AdKit", targets: ["AdKit"]),
    ],
    dependencies: [
        .package(
            url: "https://github.com/googleads/swift-package-manager-google-mobile-ads.git",
            from: "13.13.0"
        ),
    ],
    targets: [
        .target(
            name: "AdKit",
            dependencies: [
                .product(
                    name: "GoogleMobileAds",
                    package: "swift-package-manager-google-mobile-ads",
                    condition: .when(platforms: [.iOS])
                ),
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6),
                // Guarantees the DEBUG-only management controller, mock
                // provider and override store exist only in debug builds.
                .define("DEBUG", .when(configuration: .debug)),
            ]
        ),
        .testTarget(
            name: "AdKitTests",
            dependencies: ["AdKit"],
            swiftSettings: [
                .swiftLanguageMode(.v6),
                // Debug tests exercise the DEBUG-only mock provider and
                // override store. Release builds keep those types out.
                .define("DEBUG", .when(configuration: .debug)),
            ]
        ),
    ]
)
