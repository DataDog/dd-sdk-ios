/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import CodeGeneration
import CodeDecoration

/// RUM model types that are defined in `DatadogInternal`, so that other modules can use them without `DatadogRUM`.
/// All other RUM models are defined in `DatadogRUM`.
internal let rumInternalTypeNames: Set<String> = [
    "DDProfiling",
    "Device",
    "OperatingSystem",
    "RUMEventAttributes",
]

/// RUM model types that only the SDK uses. They are defined in `DatadogRUM` with `internal` access level,
/// so they are not part of the public API. They have no Objective-C interop code.
internal let rumInternalAccessTypeNames: Set<String> = [
    "RUMTelemetryDevice",
    "RUMTelemetryOperatingSystem",
    "RUMTimeseriesCpuEvent",
    "RUMTimeseriesMemoryEvent",
    "RUMViewUpdateEvent",
    "RUMVitalAppLaunchEvent",
    "RUMVitalDurationEvent",
    "RUMVitalOperationStepEvent",
    "TelemetryConfigurationEvent",
    "TelemetryDebugEvent",
    "TelemetryErrorEvent",
    "TelemetryUsageEvent",
]

/// Generates the RUM models that are defined in `DatadogInternal`.
internal func generateRUMInternalSwiftModels(from schema: URL) throws -> String {
    let generator = ModelsGenerator()

    let template = OutputTemplate(
        header: """
            /*
             * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
             * This product includes software developed at Datadog (https://www.datadoghq.com/).
             * Copyright 2019-Present Datadog, Inc.
             */

            // This file was generated from JSON Schema. Do not modify it directly.

            // swiftlint:disable all

            public protocol RUMDataModel: Codable {}

            """,
        footer: ""
    )
    let printer = SwiftPrinter(
        configuration: .init(
            accessLevel: .public
        )
    )

    return try generator
        .generateCode(from: schema)
        .decorate(using: RUMCodeDecorator())
        .sortTypes()
        .keep(types: rumInternalTypeNames)
        .print(using: template, and: printer)
}

/// Generates the public RUM models that are defined in `DatadogRUM`.
internal func generateRUMSwiftModels(from schema: URL) throws -> String {
    return try generateRUMSwiftModels(
        from: schema,
        accessLevel: .public,
        filter: { $0.skip(types: rumInternalTypeNames.union(rumInternalAccessTypeNames)) }
    )
}

/// Generates the internal RUM models that are defined in `DatadogRUM`.
internal func generateRUMInternalAccessSwiftModels(from schema: URL) throws -> String {
    return try generateRUMSwiftModels(
        from: schema,
        accessLevel: .internal,
        filter: { $0.keep(types: rumInternalAccessTypeNames) }
    )
}

private func generateRUMSwiftModels(
    from schema: URL,
    accessLevel: SwiftPrinter.Configuration.AccessLevel,
    filter: (GeneratedCode) -> GeneratedCode
) throws -> String {
    let generator = ModelsGenerator()

    let template = OutputTemplate(
        header: """
            /*
             * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
             * This product includes software developed at Datadog (https://www.datadoghq.com/).
             * Copyright 2019-Present Datadog, Inc.
             */

            // This file was generated from JSON Schema. Do not modify it directly.

            // swiftlint:disable all

            import Foundation
            @_spi(Internal) import DatadogInternal

            """,
        footer: ""
    )
    let printer = SwiftPrinter(
        configuration: .init(
            accessLevel: accessLevel
        )
    )

    let code = try generator
        .generateCode(from: schema)
        .decorate(using: RUMCodeDecorator())
        .sortTypes()

    return try filter(code)
        .print(using: template, and: printer)
}

internal func generateRUMObjcInteropModels(from schema: URL, skip typesToSkip: Set<String>) throws -> String {
    let generator = ModelsGenerator()
    let objcRuntimeNameOverrides = [
        "objc_RUMErrorEventErrorMeta": "DDRUMErrorEventErrorMetaInfo"
    ]

    let template = OutputTemplate(
        header: """
            /*
             * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
             * This product includes software developed at Datadog (https://www.datadoghq.com/).
             * Copyright 2019-Present Datadog, Inc.
             */

            import Foundation
            import DatadogInternal

            // This file was generated from JSON Schema. Do not modify it directly.

            // swiftlint:disable force_unwrapping

            """,
        footer: """

            // swiftlint:enable force_unwrapping

            """
    )
    let printer = ObjcInteropPrinter(
        objcTypeNamesPrefix: "objc_",
        objcRuntimeNameOverrides: objcRuntimeNameOverrides
    )

    return try generator
        .generateCode(from: schema)
        .skip(types: typesToSkip)
        .decorate(using: RUMCodeDecorator())
        .skip(types: rumInternalAccessTypeNames)
        .sortTypes()
        .print(using: template, and: printer)
}
