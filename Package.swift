// swift-tools-version: 6.2

import PackageDescription
import Foundation

var internalSwiftSettings: [SwiftSetting] = []
if ProcessInfo.processInfo.environment["DD_BENCHMARK"] != nil {
    internalSwiftSettings.append(.define("DD_BENCHMARK"))
}
// Enable integration testing hooks when consuming the SDK as a local package.
if ProcessInfo.processInfo.environment["DD_SDK_COMPILED_FOR_TESTING"] != nil {
    internalSwiftSettings.append(.define("DD_SDK_COMPILED_FOR_TESTING"))
}

let package = Package(
    name: "Datadog",
    platforms: [
        .iOS(.v15),
        .tvOS(.v15),
        .macOS("12.0"),
        .watchOS(.v9),
        .visionOS(.v1)
    ],
    products: [
        .library(
            name: "DatadogCore",
            targets: ["DatadogCore"]
        ),
        .library(
            name: "DatadogLogs",
            targets: ["DatadogLogs"]
        ),
        .library(
            name: "DatadogTrace",
            targets: ["DatadogTrace"]
        ),
        .library(
            name: "DatadogRUM",
            targets: ["DatadogRUM"]
        ),
        .library(
            name: "DatadogSessionReplay",
            targets: ["DatadogSessionReplay"]
        ),
        .library(
            name: "DatadogCrashReporting",
            targets: ["DatadogCrashReporting"]
        ),
        .library(
            name: "DatadogWebViewTracking",
            targets: ["DatadogWebViewTracking"]
        ),
        .library(
            name: "DatadogFlags",
            targets: ["DatadogFlags"]
        ),
        .library(
            name: "DatadogProfiling",
            targets: ["DatadogProfiling"]
        ),
    ],
    dependencies: [
        .package(url: "https://github.com/kstenerud/KSCrash.git", exact: "2.5.1"),
        .package(url: "https://github.com/open-telemetry/opentelemetry-swift-core", .upToNextMinor(from: "2.5.0")),
    ],
    targets: [
        .target(
            name: "DatadogCore",
            dependencies: [
                .target(name: "DatadogInternal"),
                .target(name: "DatadogPrivate"),
            ],
            path: "DatadogCore",
            sources: ["Sources"],
            resources: [
                .copy("Resources/PrivacyInfo.xcprivacy")
            ],
            swiftSettings: [.define("SPM_BUILD")] + internalSwiftSettings
        ),
        .target(
            name: "DatadogPrivate",
            path: "DatadogCore/Private"
        ),

        .target(
            name: "DatadogInternal",
            path: "DatadogInternal",
            sources: ["Sources"],
            resources: [
                .copy("Resources/PrivacyInfo.xcprivacy")
            ],
            swiftSettings: internalSwiftSettings
        ),
        .testTarget(
            name: "DatadogInternalTests",
            dependencies: [
                .target(name: "DatadogInternal"),
                .target(name: "TestUtilities"),
            ],
            path: "DatadogInternal/Tests"
        ),

        .target(
            name: "DatadogLogs",
            dependencies: [
                .target(name: "DatadogInternal"),
            ],
            path: "DatadogLogs/Sources"
        ),
        .testTarget(
            name: "DatadogLogsTests",
            dependencies: [
                .target(name: "DatadogLogs"),
                .target(name: "TestUtilities"),
            ],
            path: "DatadogLogs/Tests"
        ),

        .target(
            name: "DatadogTrace",
            dependencies: [
                .target(name: "DatadogInternal"),
                .product(name: "OpenTelemetryApi", package: "opentelemetry-swift-core")
            ],
            path: "DatadogTrace/Sources",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "DatadogTraceTests",
            dependencies: [
                .target(name: "DatadogTrace"),
                .target(name: "TestUtilities"),
            ],
            path: "DatadogTrace/Tests",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),

        .target(
            name: "DatadogRUM",
            dependencies: [
                .target(name: "DatadogInternal"),
                .target(name: "DatadogRUMPrivate"),
            ],
            path: "DatadogRUM",
            sources: ["Sources"],
            resources: [
                .copy("Resources/PrivacyInfo.xcprivacy")
            ],
            swiftSettings: [.define("SPM_BUILD")] + internalSwiftSettings
        ),
        .target(
            name: "DatadogRUMPrivate",
            path: "DatadogRUM/Private"
        ),
        .testTarget(
            name: "DatadogRUMTests",
            dependencies: [
                .target(name: "DatadogRUM"),
                .target(name: "TestUtilities"),
            ],
            path: "DatadogRUM/Tests"
        ),

        .target(
            name: "DatadogCrashReporting",
            dependencies: [
                .target(name: "DatadogInternal"),
                .product(name: "Recording", package: "KSCrash"),
                .product(name: "Filters", package: "KSCrash")
            ],
            path: "DatadogCrashReporting",
            sources: ["Sources"],
            resources: [
                .copy("Resources/PrivacyInfo.xcprivacy")
            ]
        ),
        .testTarget(
            name: "DatadogCrashReportingTests",
            dependencies: [
                .target(name: "DatadogCrashReporting"),
                .target(name: "TestUtilities"),
            ],
            path: "DatadogCrashReporting/Tests"
        ),

        .target(
            name: "DatadogWebViewTracking",
            dependencies: [
                .target(name: "DatadogInternal"),
            ],
            path: "DatadogWebViewTracking/Sources",
            swiftSettings: internalSwiftSettings
        ),
        .testTarget(
            name: "DatadogWebViewTrackingTests",
            dependencies: [
                .target(name: "DatadogWebViewTracking"),
                .target(name: "TestUtilities"),
            ],
            path: "DatadogWebViewTracking/Tests"
        ),

        .target(
            name: "DatadogSessionReplay",
            dependencies: [
                .target(name: "DatadogInternal"),
                .target(
                    name: "DatadogWebP",
                    condition: .when(platforms: [.iOS, .macCatalyst])
                ),
            ],
            path: "DatadogSessionReplay/Sources"
        ),
        .target(
            name: "DatadogWebP",
            path: "DatadogSessionReplay/WebP",
            cSettings: [.headerSearchPath(".")]
        ),
        .testTarget(
            name: "DatadogSessionReplayTests",
            dependencies: [
                .target(name: "DatadogSessionReplay"),
                .target(name: "TestUtilities"),
            ],
            path: "DatadogSessionReplay/Tests",
            resources: [
                .process("Resources/Assets.xcassets")
            ]
        ),
        
        .target(
            name: "DatadogProfiling",
            dependencies: [
                .target(name: "DatadogInternal"),
                .target(name: "DatadogMachProfiler")
            ],
            path: "DatadogProfiling",
            sources: ["Sources"],
            resources: [
                .copy("Resources/PrivacyInfo.xcprivacy")
            ],
            swiftSettings: [.swiftLanguageMode(.v6)] + internalSwiftSettings
        ),
        .target(
            name: "DatadogMachProfiler",
            path: "DatadogProfiling/Mach"
        ),
        .testTarget(
            name: "DatadogProfilingTests",
            dependencies: [
                .target(name: "DatadogMachProfiler"),
                .target(name: "DatadogProfiling"),
                .target(name: "TestUtilities"),
            ],
            path: "DatadogProfiling/Tests",
            swiftSettings: [.interoperabilityMode(.Cxx), .swiftLanguageMode(.v6)] + internalSwiftSettings
        ),

        .target(
            name: "DatadogFlags",
            dependencies: [
                .target(name: "DatadogInternal"),
            ],
            path: "DatadogFlags/Sources"
        ),
        .testTarget(
            name: "DatadogFlagsTests",
            dependencies: [
                .target(name: "DatadogFlags"),
                .target(name: "TestUtilities"),
            ],
            path: "DatadogFlags/Tests"
        ),

        .target(
            name: "TestUtilities",
            dependencies: [
                .target(name: "DatadogCore"),
                .target(name: "DatadogPrivate"),
                .target(name: "DatadogInternal"),
                .target(name: "DatadogLogs"),
                .target(name: "DatadogRUM"),
                .target(name: "DatadogSessionReplay"),
                .target(name: "DatadogTrace"),
                .target(name: "DatadogCrashReporting"),
                .target(name: "DatadogWebViewTracking"),
                .target(name: "DatadogFlags"),
            ],
            path: "TestUtilities/Sources",
            swiftSettings: [.define("SPM_BUILD")] + internalSwiftSettings
        )
    ],
    swiftLanguageModes: [.v5],
    cxxLanguageStandard: .cxx17
)

// If the `DD_TEST_UTILITIES_ENABLED` development ENV is set, export additional utility packages.
// To set this ENV for Xcode projects that fetch this package locally, use `open --env DD_TEST_UTILITIES_ENABLED path/to/<project or workspace>`.
if ProcessInfo.processInfo.environment["DD_TEST_UTILITIES_ENABLED"] != nil {
    package.products.append(
        .library(
            name: "TestUtilities",
            targets: ["TestUtilities"]
        )
    )
}

// PROTOTYPE: libdd-rc signed payload verification for DatadogFlags (iOS only).
// Build the XCFramework first with `DatadogFlags/LibddRC/build-xcframework.sh`. See DatadogFlags/LibddRC/README.md.
if ProcessInfo.processInfo.environment["DD_FLAGS_LIBDD_RC"] != nil {
    package.targets += [
        .binaryTarget(
            name: "DDRCVerifyFFI",
            path: "DatadogFlags/LibddRC/DDRCVerifyFFI.xcframework"
        ),
        .target(
            name: "DatadogFlagsLibddRC",
            dependencies: [
                .target(name: "DDRCVerifyFFI", condition: .when(platforms: [.iOS])),
            ],
            path: "DatadogFlags/LibddRC/Sources"
        ),
        .testTarget(
            name: "DatadogFlagsLibddRCTests",
            dependencies: [
                .target(name: "DatadogFlagsLibddRC"),
                .target(name: "DatadogFlags"),
                .target(name: "TestUtilities"),
            ],
            path: "DatadogFlags/LibddRC/Tests",
            resources: [.copy("Fixtures/libdd-rc-vectors")]
        ),
    ]
    package.products.append(
        .library(
            name: "DatadogFlagsLibddRC",
            targets: ["DatadogFlagsLibddRC"]
        )
    )
}
