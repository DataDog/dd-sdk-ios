/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

// This file was generated from JSON Schema. Do not modify it directly.

// swiftlint:disable all

public protocol RUMDataModel: Codable {}

/// Profiling context
public struct DDProfiling: Codable, Equatable {
    /// The reason the Profiler encountered an error. This attribute is only present if the status is `error`.
    ///
    /// Possible values:
    /// - `not-supported-by-browser`: The browser does not support the Profiler (i.e., `window.Profiler` is not available).
    /// - `failed-to-lazy-load`: The Profiler script failed to be loaded by the browser (may be a connection issue or the chunk was not found).
    /// - `missing-document-policy-header`: The Profiler failed to start because its missing `Document-Policy: js-profiling` HTTP response header.
    /// - `unexpected-exception`: An exception occurred when starting the Profiler.
    public let errorReason: ErrorReason?

    /// The reason provided by the profiling quota admission API. This attribute is only present if the status is `stopped` due to quota.
    ///
    /// Possible values:
    /// - `quota_ok`: Quota check passed.
    /// - `quota_exceeded`: The organization has exceeded its profiling quota.
    /// - `org_disabled`: The organization has profiling disabled.
    /// - `backend_unavailable`: The quota admission API is unavailable or not initialized.
    /// - `undefined`: The quota reason is undefined.
    /// - `timeout`: The quota check timed out on the client side.
    /// - `api-error`: An API error occurred on the client side.
    public let quotaReason: QuotaReason?

    /// Used to track the status of the RUM Profiler.
    ///
    /// They are defined in order of when they can happen, from the moment the SDK is initialized to the moment the Profiler is actually running.
    ///
    /// - `starting`: The Profiler is starting (i.e., when the SDK just started). This is the initial status.
    /// - `running`: The Profiler is running.
    /// - `stopped`: The Profiler is stopped.
    /// - `error`: The Profiler encountered an error. See `error_reason` for more details.
    public let status: Status?

    public enum CodingKeys: String, CodingKey {
        case errorReason = "error_reason"
        case quotaReason = "quota_reason"
        case status = "status"
    }

    /// Profiling context
    ///
    /// - Parameters:
    ///   - errorReason: The reason the Profiler encountered an error. This attribute is only present if the status is `error`.
    ///
    /// Possible values:
    /// - `not-supported-by-browser`: The browser does not support the Profiler (i.e., `window.Profiler` is not available).
    /// - `failed-to-lazy-load`: The Profiler script failed to be loaded by the browser (may be a connection issue or the chunk was not found).
    /// - `missing-document-policy-header`: The Profiler failed to start because its missing `Document-Policy: js-profiling` HTTP response header.
    /// - `unexpected-exception`: An exception occurred when starting the Profiler.
    ///   - quotaReason: The reason provided by the profiling quota admission API. This attribute is only present if the status is `stopped` due to quota.
    ///
    /// Possible values:
    /// - `quota_ok`: Quota check passed.
    /// - `quota_exceeded`: The organization has exceeded its profiling quota.
    /// - `org_disabled`: The organization has profiling disabled.
    /// - `backend_unavailable`: The quota admission API is unavailable or not initialized.
    /// - `undefined`: The quota reason is undefined.
    /// - `timeout`: The quota check timed out on the client side.
    /// - `api-error`: An API error occurred on the client side.
    ///   - status: Used to track the status of the RUM Profiler.
    ///
    /// They are defined in order of when they can happen, from the moment the SDK is initialized to the moment the Profiler is actually running.
    ///
    /// - `starting`: The Profiler is starting (i.e., when the SDK just started). This is the initial status.
    /// - `running`: The Profiler is running.
    /// - `stopped`: The Profiler is stopped.
    /// - `error`: The Profiler encountered an error. See `error_reason` for more details.
    public init(
        errorReason: ErrorReason? = nil,
        quotaReason: QuotaReason? = nil,
        status: Status? = nil
    ) {
        self.errorReason = errorReason
        self.quotaReason = quotaReason
        self.status = status
    }

    /// The reason the Profiler encountered an error. This attribute is only present if the status is `error`.
    ///
    /// Possible values:
    /// - `not-supported-by-browser`: The browser does not support the Profiler (i.e., `window.Profiler` is not available).
    /// - `failed-to-lazy-load`: The Profiler script failed to be loaded by the browser (may be a connection issue or the chunk was not found).
    /// - `missing-document-policy-header`: The Profiler failed to start because its missing `Document-Policy: js-profiling` HTTP response header.
    /// - `unexpected-exception`: An exception occurred when starting the Profiler.
    public enum ErrorReason: String, Codable {
        case notSupportedByBrowser = "not-supported-by-browser"
        case failedToLazyLoad = "failed-to-lazy-load"
        case missingDocumentPolicyHeader = "missing-document-policy-header"
        case unexpectedException = "unexpected-exception"
    }

    /// The reason provided by the profiling quota admission API. This attribute is only present if the status is `stopped` due to quota.
    ///
    /// Possible values:
    /// - `quota_ok`: Quota check passed.
    /// - `quota_exceeded`: The organization has exceeded its profiling quota.
    /// - `org_disabled`: The organization has profiling disabled.
    /// - `backend_unavailable`: The quota admission API is unavailable or not initialized.
    /// - `undefined`: The quota reason is undefined.
    /// - `timeout`: The quota check timed out on the client side.
    /// - `api-error`: An API error occurred on the client side.
    public enum QuotaReason: String, Codable {
        case quotaOk = "quota_ok"
        case quotaExceeded = "quota_exceeded"
        case orgDisabled = "org_disabled"
        case backendUnavailable = "backend_unavailable"
        case undefined = "undefined"
        case timeout = "timeout"
        case apiError = "api-error"
    }

    /// Used to track the status of the RUM Profiler.
    ///
    /// They are defined in order of when they can happen, from the moment the SDK is initialized to the moment the Profiler is actually running.
    ///
    /// - `starting`: The Profiler is starting (i.e., when the SDK just started). This is the initial status.
    /// - `running`: The Profiler is running.
    /// - `stopped`: The Profiler is stopped.
    /// - `error`: The Profiler encountered an error. See `error_reason` for more details.
    public enum Status: String, Codable {
        case starting = "starting"
        case running = "running"
        case stopped = "stopped"
        case error = "error"
    }
}

/// Device properties
public struct Device: Codable, Equatable {
    /// The CPU architecture of the device that is reporting the error
    public let architecture: String?

    /// Current battery level of the device (0.0 to 1.0).
    public let batteryLevel: Double?

    /// Device marketing brand, e.g. Apple, OPPO, Xiaomi, etc.
    public let brand: String?

    /// Current screen brightness level (0.0 to 1.0).
    public let brightnessLevel: Double?

    /// Whether the device is considered a low RAM device (Android)
    public let isLowRam: Bool?

    /// The user’s locale as a language tag combining language and region, e.g. 'en-US'.
    public let locale: String?

    /// Ordered list of the user’s preferred system languages as IETF language tags.
    public let locales: [String]?

    /// Number of logical CPU cores available for scheduling on the device at runtime, as reported by the operating system.
    public let logicalCpuCount: Double?

    /// Device SKU model, e.g. Samsung SM-988GN, etc. Quite often name and model can be the same.
    public let model: String?

    /// Device marketing name, e.g. Xiaomi Redmi Note 8 Pro, Pixel 5, etc.
    public let name: String?

    /// Whether the device is in power saving mode.
    public let powerSavingMode: Bool?

    /// The device’s current time zone identifier, e.g. 'Europe/Berlin'.
    public let timeZone: String?

    /// Total RAM in megabytes
    public let totalRam: Double?

    /// Device type info
    public let type: DeviceType?

    public enum CodingKeys: String, CodingKey {
        case architecture = "architecture"
        case batteryLevel = "battery_level"
        case brand = "brand"
        case brightnessLevel = "brightness_level"
        case isLowRam = "is_low_ram"
        case locale = "locale"
        case locales = "locales"
        case logicalCpuCount = "logical_cpu_count"
        case model = "model"
        case name = "name"
        case powerSavingMode = "power_saving_mode"
        case timeZone = "time_zone"
        case totalRam = "total_ram"
        case type = "type"
    }

    /// Device properties
    ///
    /// - Parameters:
    ///   - architecture: The CPU architecture of the device that is reporting the error
    ///   - batteryLevel: Current battery level of the device (0.0 to 1.0).
    ///   - brand: Device marketing brand, e.g. Apple, OPPO, Xiaomi, etc.
    ///   - brightnessLevel: Current screen brightness level (0.0 to 1.0).
    ///   - isLowRam: Whether the device is considered a low RAM device (Android)
    ///   - locale: The user’s locale as a language tag combining language and region, e.g. 'en-US'.
    ///   - locales: Ordered list of the user’s preferred system languages as IETF language tags.
    ///   - logicalCpuCount: Number of logical CPU cores available for scheduling on the device at runtime, as reported by the operating system.
    ///   - model: Device SKU model, e.g. Samsung SM-988GN, etc. Quite often name and model can be the same.
    ///   - name: Device marketing name, e.g. Xiaomi Redmi Note 8 Pro, Pixel 5, etc.
    ///   - powerSavingMode: Whether the device is in power saving mode.
    ///   - timeZone: The device’s current time zone identifier, e.g. 'Europe/Berlin'.
    ///   - totalRam: Total RAM in megabytes
    ///   - type: Device type info
    public init(
        architecture: String? = nil,
        batteryLevel: Double? = nil,
        brand: String? = nil,
        brightnessLevel: Double? = nil,
        isLowRam: Bool? = nil,
        locale: String? = nil,
        locales: [String]? = nil,
        logicalCpuCount: Double? = nil,
        model: String? = nil,
        name: String? = nil,
        powerSavingMode: Bool? = nil,
        timeZone: String? = nil,
        totalRam: Double? = nil,
        type: DeviceType? = nil
    ) {
        self.architecture = architecture
        self.batteryLevel = batteryLevel
        self.brand = brand
        self.brightnessLevel = brightnessLevel
        self.isLowRam = isLowRam
        self.locale = locale
        self.locales = locales
        self.logicalCpuCount = logicalCpuCount
        self.model = model
        self.name = name
        self.powerSavingMode = powerSavingMode
        self.timeZone = timeZone
        self.totalRam = totalRam
        self.type = type
    }

    /// Device type info
    public enum DeviceType: String, Codable {
        case mobile = "mobile"
        case desktop = "desktop"
        case tablet = "tablet"
        case tv = "tv"
        case gamingConsole = "gaming_console"
        case bot = "bot"
        case other = "other"
    }
}

/// Operating system properties
public struct OperatingSystem: Codable, Equatable {
    /// Operating system build number, e.g. 15D21
    public let build: String?

    /// Operating system name, e.g. Android, iOS
    public let name: String

    /// Full operating system version, e.g. 8.1.1
    public let version: String

    /// Major operating system version, e.g. 8
    public let versionMajor: String

    public enum CodingKeys: String, CodingKey {
        case build = "build"
        case name = "name"
        case version = "version"
        case versionMajor = "version_major"
    }

    /// Operating system properties
    ///
    /// - Parameters:
    ///   - build: Operating system build number, e.g. 15D21
    ///   - name: Operating system name, e.g. Android, iOS
    ///   - version: Full operating system version, e.g. 8.1.1
    ///   - versionMajor: Major operating system version, e.g. 8
    public init(
        build: String? = nil,
        name: String,
        version: String,
        versionMajor: String
    ) {
        self.build = build
        self.name = name
        self.version = version
        self.versionMajor = versionMajor
    }
}

/// User provided context
public struct RUMEventAttributes: Codable, Equatable {
    public var contextInfo: [String: Encodable]

    /// User provided context
    ///
    /// - Parameters:
    ///   - contextInfo:
    public init(
        contextInfo: [String: Encodable]
    ) {
        self.contextInfo = contextInfo
    }
}

extension RUMEventAttributes {
    public func encode(to encoder: Encoder) throws {
        // Encode dynamic properties:
        var dynamicContainer = encoder.container(keyedBy: DynamicCodingKey.self)
        let shouldRecover = encoder.shouldRecoverAttributeFailures
        try contextInfo.forEach { name, value in
            try dynamicContainer.encodeAttribute(
                AnyEncodable(value),
                forKey: DynamicCodingKey(name),
                attributeName: name,
                context: .custom,
                shouldRecover: shouldRecover
            )
        }
    }

    public init(from decoder: Decoder) throws {
        // Decode other properties into [String: AnyCodable] dictionary:
        let dynamicContainer = try decoder.container(keyedBy: DynamicCodingKey.self)
        self.contextInfo = [:]

        try dynamicContainer.allKeys.forEach {
            self.contextInfo[$0.stringValue] = try dynamicContainer.decode(AnyCodable.self, forKey: $0)
        }
    }

    public static func == (lhs: RUMEventAttributes, rhs: RUMEventAttributes) -> Bool {
        lhs.contextInfo.dd == rhs.contextInfo.dd
    }
}

// Generated from https://github.com/DataDog/rum-events-format/tree/fd2e0202814580d211866a6f3c42cb5e9db075a9
