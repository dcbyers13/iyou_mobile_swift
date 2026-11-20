// swift-tools-version: 6.0
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "iyou_mobile_swift",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "IYouEnclaveCore",
            targets: ["IYouEnclaveCore"]
        )
    ],
    targets: [
        .target(
            name: "IYouEnclaveCore",
            dependencies: [],
            path: "Sources/IYouEnclaveCore",
            swiftSettings: [
                .enableUpcomingFeature("StrictConcurrency"),
                .unsafeFlags(["-strict-concurrency=complete"])
            ]
        ),
        .testTarget(
            name: "IYouEnclaveCoreTests",
            dependencies: ["IYouEnclaveCore"],
            path: "Tests/IYouEnclaveCoreTests",
            swiftSettings: [
                .enableUpcomingFeature("StrictConcurrency"),
                .unsafeFlags(["-strict-concurrency=complete"])
            ]
        )
    ]
)
