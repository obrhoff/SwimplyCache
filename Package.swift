// swift-tools-version:6.2
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "SwimplyCache",
    platforms: [
        .iOS(.v16), .watchOS(.v9), .macOS(.v13), .tvOS(.v16),
    ],
    products: [
        .library(
            name: "SwimplyCache",
            targets: ["SwimplyCache"]
        ),
    ],
    targets: [
        .target(
            name: "SwimplyCache",
            dependencies: []
        ),
        .testTarget(
            name: "SwimplyCacheTests",
            dependencies: ["SwimplyCache"]
        ),
    ]
)
