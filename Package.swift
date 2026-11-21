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
            name: "iyou_enclave_core",
            targets: ["iyou_enclave_core"]
        )
    ],
    targets: [
        .binaryTarget(
            name: "did_rust_uniffiFFI",
            path: "Frameworks/DidRust.xcframework"
        ),
        .target(
            name: "iyou_enclave_core",
            dependencies: [
                "did_rust_uniffiFFI"
            ],
            path: "Sources/iyou_enclave_core",
            swiftSettings: [
                .enableUpcomingFeature("StrictConcurrency"),
                .unsafeFlags(["-strict-concurrency=complete"])
            ]
        ),
        .testTarget(
            name: "iyou_enclave_core_tests",
            dependencies: ["iyou_enclave_core"],
            path: "Tests/iyou_enclave_core_tests",
            swiftSettings: [
                .enableUpcomingFeature("StrictConcurrency"),
                .unsafeFlags(["-strict-concurrency=complete"])
            ]
        )
    ]
)
