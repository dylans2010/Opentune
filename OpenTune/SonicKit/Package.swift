// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SonicKit",
    platforms: [
        .iOS(.v18),
        .macOS(.v15),
    ],
    products: [
        .library(name: "SonicKit", targets: ["SonicKit"]),
    ],
    targets: [
        .target(name: "SonicKit", path: "Sources/SonicKit"),
        .testTarget(name: "SonicKitTests", dependencies: ["SonicKit"], path: "Tests/SonicKitTests"),
    ],
    swiftLanguageModes: [.v6]
)
