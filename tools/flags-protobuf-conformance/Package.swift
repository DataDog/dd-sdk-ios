// swift-tools-version: 5.9

import PackageDescription

// Test-only tool: compares the `DatadogFlags` rules decoder with SwiftProtobuf. The SDK does not depend on it.
let package = Package(
    name: "flags-protobuf-conformance",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "flags-protobuf-conformance", targets: ["flags-protobuf-conformance"])
    ],
    dependencies: [
        // The reference decoder. `DatadogFlags/Sources/Rules` follows the rules of this exact version.
        .package(url: "https://github.com/apple/swift-protobuf", exact: "1.41.0"),
        .package(name: "Datadog", path: "../.."),
    ],
    targets: [
        .executableTarget(
            name: "flags-protobuf-conformance",
            dependencies: ["FlagsProtobufConformance"]
        ),
        .target(
            name: "FlagsProtobufConformance",
            dependencies: [
                .product(name: "SwiftProtobuf", package: "swift-protobuf"),
                .product(name: "DatadogFlags", package: "Datadog"),
            ]
        ),
        .testTarget(
            name: "FlagsProtobufConformanceTests",
            dependencies: ["FlagsProtobufConformance"]
        ),
    ]
)
