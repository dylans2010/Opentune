// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "AppPerformance",
    platforms: [.iOS(.v26), .macOS(.v15)],
    products: [
        .library(name: "AppPerformance", targets: ["AppPerformance"]),
    ],
    targets: [
        .target(
            name: "AppPerformance",
            path: ".",
            exclude: ["Integration", "Tests", "Diagnostics/MetricKitSubscriber.swift"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "AppPerformanceTests",
            dependencies: ["AppPerformance"],
            path: "Tests/AppPerformanceTests",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
