// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "OpenAuthKit",
    platforms: [
        .iOS(.v26),
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "OpenAuthKit",
            targets: ["OpenAuthKit"]
        )
    ],
    dependencies: [
        .package(url: "https://github.com/auth0/Auth0.swift.git", from: "2.18.0")
    ],
    targets: [
        .target(
            name: "OpenAuthKit",
            dependencies: [
                .product(name: "Auth0", package: "Auth0.swift")
            ]
        ),
        .testTarget(
            name: "OpenAuthKitTests",
            dependencies: ["OpenAuthKit"]
        )
    ]
)
