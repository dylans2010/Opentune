// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ListenifyManagement",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "ListenifyManagement", targets: ["ListenifyManagement"]),
    ],
    targets: [
        .executableTarget(
            name: "ListenifyManagement",
            path: "Sources/ListenifyManagement",
            swiftSettings: [
                .swiftLanguageMode(.v6),
            ]
        ),
    ]
)
