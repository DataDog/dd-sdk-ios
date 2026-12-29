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
    /// How the current Profiler instance was started. This attribute is only present if the Profiler instance was not started by the SDK itself.
    ///
    /// Possible values:
    /// - `early`: The Profiler instance was started by the early collection package, a standalone snippet evaluated as the first script of the page, before the SDK bundle. Its first collected profile covers the pre-SDK window (from the snippet evaluation to the SDK takeover).
    public let collectionType: CollectionType?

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
        case collectionType = "collection_type"
        case errorReason = "error_reason"
        case quotaReason = "quota_reason"
        case status = "status"
    }

    /// Profiling context
    ///
    /// - Parameters:
    ///   - collectionType: How the current Profiler instance was started. This attribute is only present if the Profiler instance was not started by the SDK itself.
    ///
    /// Possible values:
    /// - `early`: The Profiler instance was started by the early collection package, a standalone snippet evaluated as the first script of the page, before the SDK bundle. Its first collected profile covers the pre-SDK window (from the snippet evaluation to the SDK takeover).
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
        collectionType: CollectionType? = nil,
        errorReason: ErrorReason? = nil,
        quotaReason: QuotaReason? = nil,
        status: Status? = nil
    ) {
        self.collectionType = collectionType
        self.errorReason = errorReason
        self.quotaReason = quotaReason
        self.status = status
    }

    /// How the current Profiler instance was started. This attribute is only present if the Profiler instance was not started by the SDK itself.
    ///
    /// Possible values:
    /// - `early`: The Profiler instance was started by the early collection package, a standalone snippet evaluated as the first script of the page, before the SDK bundle. Its first collected profile covers the pre-SDK window (from the snippet evaluation to the SDK takeover).
    public enum CollectionType: String, Codable {
        case early = "early"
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

/// Account properties
public struct RUMAccount: Codable, Equatable {
    /// Identifier of the account
    public let id: String

    /// Name of the account
    public let name: String?

    public var accountInfo: [String: Encodable]

    public enum StaticCodingKeys: String, CodingKey {
        case id = "id"
        case name = "name"
    }

    /// Account properties
    ///
    /// - Parameters:
    ///   - id: Identifier of the account
    ///   - name: Name of the account
    ///   - accountInfo:
    public init(
        id: String,
        name: String? = nil,
        accountInfo: [String: Encodable]
    ) {
        self.id = id
        self.name = name
        self.accountInfo = accountInfo
    }
}

extension RUMAccount {
    public func encode(to encoder: Encoder) throws {
        // Encode static properties:
        var staticContainer = encoder.container(keyedBy: StaticCodingKeys.self)
        try staticContainer.encodeIfPresent(id, forKey: .id)
        try staticContainer.encodeIfPresent(name, forKey: .name)

        // Encode dynamic properties:
        var dynamicContainer = encoder.container(keyedBy: DynamicCodingKey.self)
        let shouldRecover = encoder.shouldRecoverAttributeFailures
        try accountInfo.forEach { name, value in
            if shouldRecover, StaticCodingKeys(stringValue: name) != nil {
                return
            }

            try dynamicContainer.encodeAttribute(
                AnyEncodable(value),
                forKey: DynamicCodingKey(name),
                attributeName: name,
                context: .accountInfo,
                shouldRecover: shouldRecover
            )
        }
    }

    public init(from decoder: Decoder) throws {
        // Decode static properties:
        let staticContainer = try decoder.container(keyedBy: StaticCodingKeys.self)
        self.id = try staticContainer.decode(String.self, forKey: .id)
        self.name = try staticContainer.decodeIfPresent(String.self, forKey: .name)

        // Decode other properties into [String: AnyCodable] dictionary:
        let dynamicContainer = try decoder.container(keyedBy: DynamicCodingKey.self)
        self.accountInfo = [:]

        let allStaticKeys = Set(staticContainer.allKeys.map { $0.stringValue })
        try dynamicContainer.allKeys.filter { !allStaticKeys.contains($0.stringValue) }.forEach {
            self.accountInfo[$0.stringValue] = try dynamicContainer.decode(AnyCodable.self, forKey: $0)
        }
    }

    public static func == (lhs: RUMAccount, rhs: RUMAccount) -> Bool {
        lhs.id == rhs.id &&
        lhs.name == rhs.name &&
        lhs.accountInfo.dd == rhs.accountInfo.dd
    }
}

/// Schema of all properties of an Action event
public struct RUMActionEvent: RUMDataModel, Equatable {
    /// Internal properties
    public var dd: DD

    /// Account properties
    public var account: RUMAccount?

    /// Action properties
    public var action: Action

    /// Application properties
    public let application: Application

    /// Generated unique ID of the application build. Unlike version or build_version this field is not meant to be coming from the user, but rather generated by the tooling for each build.
    public let buildId: String?

    /// The build version for this application
    public let buildVersion: String?

    /// CI Visibility properties
    public let ciTest: RUMCITest?

    /// Device connectivity properties
    public let connectivity: RUMConnectivity?

    /// View Container properties (view wrapping the current view)
    public let container: Container?

    /// User provided context
    public var context: RUMEventAttributes?

    /// Start of the event in ms from epoch
    public let date: Int64

    /// Tags of the event in key:value format, separated by commas (e.g. 'env:prod,version:1.2.3')
    public let ddtags: String?

    /// Device properties
    public let device: Device?

    /// Display properties
    public let display: Display?

    /// Execution context properties
    public var executionContext: ExecutionContext?

    /// Operating system properties
    public let os: OperatingSystem?

    /// The service name for this application
    public let service: String?

    /// Session properties
    public let session: Session

    /// The source of this event
    public let source: Source?

    /// Stream properties
    public let stream: Stream?

    /// Synthetics properties
    public var synthetics: RUMSyntheticsTest?

    /// Tab properties
    public let tab: TAB?

    /// RUM event type
    public let type: String = "action"

    /// User properties
    public var usr: RUMUser?

    /// The version for this application
    public let version: String?

    /// View properties
    public var view: View

    public enum CodingKeys: String, CodingKey {
        case dd = "_dd"
        case account = "account"
        case action = "action"
        case application = "application"
        case buildId = "build_id"
        case buildVersion = "build_version"
        case ciTest = "ci_test"
        case connectivity = "connectivity"
        case container = "container"
        case context = "context"
        case date = "date"
        case ddtags = "ddtags"
        case device = "device"
        case display = "display"
        case executionContext = "execution_context"
        case os = "os"
        case service = "service"
        case session = "session"
        case source = "source"
        case stream = "stream"
        case synthetics = "synthetics"
        case tab = "tab"
        case type = "type"
        case usr = "usr"
        case version = "version"
        case view = "view"
    }

    /// Schema of all properties of an Action event
    ///
    /// - Parameters:
    ///   - dd: Internal properties
    ///   - account: Account properties
    ///   - action: Action properties
    ///   - application: Application properties
    ///   - buildId: Generated unique ID of the application build. Unlike version or build_version this field is not meant to be coming from the user, but rather generated by the tooling for each build.
    ///   - buildVersion: The build version for this application
    ///   - ciTest: CI Visibility properties
    ///   - connectivity: Device connectivity properties
    ///   - container: View Container properties (view wrapping the current view)
    ///   - context: User provided context
    ///   - date: Start of the event in ms from epoch
    ///   - ddtags: Tags of the event in key:value format, separated by commas (e.g. 'env:prod,version:1.2.3')
    ///   - device: Device properties
    ///   - display: Display properties
    ///   - executionContext: Execution context properties
    ///   - os: Operating system properties
    ///   - service: The service name for this application
    ///   - session: Session properties
    ///   - source: The source of this event
    ///   - stream: Stream properties
    ///   - synthetics: Synthetics properties
    ///   - tab: Tab properties
    ///   - usr: User properties
    ///   - version: The version for this application
    ///   - view: View properties
    public init(
        dd: DD,
        account: RUMAccount? = nil,
        action: Action,
        application: Application,
        buildId: String? = nil,
        buildVersion: String? = nil,
        ciTest: RUMCITest? = nil,
        connectivity: RUMConnectivity? = nil,
        container: Container? = nil,
        context: RUMEventAttributes? = nil,
        date: Int64,
        ddtags: String? = nil,
        device: Device? = nil,
        display: Display? = nil,
        executionContext: ExecutionContext? = nil,
        os: OperatingSystem? = nil,
        service: String? = nil,
        session: Session,
        source: Source? = nil,
        stream: Stream? = nil,
        synthetics: RUMSyntheticsTest? = nil,
        tab: TAB? = nil,
        usr: RUMUser? = nil,
        version: String? = nil,
        view: View
    ) {
        self.dd = dd
        self.account = account
        self.action = action
        self.application = application
        self.buildId = buildId
        self.buildVersion = buildVersion
        self.ciTest = ciTest
        self.connectivity = connectivity
        self.container = container
        self.context = context
        self.date = date
        self.ddtags = ddtags
        self.device = device
        self.display = display
        self.executionContext = executionContext
        self.os = os
        self.service = service
        self.session = session
        self.source = source
        self.stream = stream
        self.synthetics = synthetics
        self.tab = tab
        self.usr = usr
        self.version = version
        self.view = view
    }

    /// Internal properties
    public struct DD: Codable, Equatable {
        /// Action properties
        public var action: Action?

        /// Browser SDK version
        public let browserSdkVersion: String?

        /// Subset of the SDK configuration options in use during its execution
        public let configuration: Configuration?

        /// Version of the RUM event format
        public let formatVersion: Int64 = 2

        /// SDK name (e.g. 'logs', 'rum', 'rum-slim', etc.)
        public let sdkName: String?

        /// Session-related internal properties
        public let session: Session?

        public enum CodingKeys: String, CodingKey {
            case action = "action"
            case browserSdkVersion = "browser_sdk_version"
            case configuration = "configuration"
            case formatVersion = "format_version"
            case sdkName = "sdk_name"
            case session = "session"
        }

        /// Internal properties
        ///
        /// - Parameters:
        ///   - action: Action properties
        ///   - browserSdkVersion: Browser SDK version
        ///   - configuration: Subset of the SDK configuration options in use during its execution
        ///   - sdkName: SDK name (e.g. 'logs', 'rum', 'rum-slim', etc.)
        ///   - session: Session-related internal properties
        public init(
            action: Action? = nil,
            browserSdkVersion: String? = nil,
            configuration: Configuration? = nil,
            sdkName: String? = nil,
            session: Session? = nil
        ) {
            self.action = action
            self.browserSdkVersion = browserSdkVersion
            self.configuration = configuration
            self.sdkName = sdkName
            self.session = session
        }

        /// Action properties
        public struct Action: Codable, Equatable {
            /// The strategy of how the auto click action name is computed
            public var nameSource: NameSource?

            /// Action position properties
            public let position: Position?

            /// Target properties
            public let target: Target?

            public enum CodingKeys: String, CodingKey {
                case nameSource = "name_source"
                case position = "position"
                case target = "target"
            }

            /// Action properties
            ///
            /// - Parameters:
            ///   - nameSource: The strategy of how the auto click action name is computed
            ///   - position: Action position properties
            ///   - target: Target properties
            public init(
                nameSource: NameSource? = nil,
                position: Position? = nil,
                target: Target? = nil
            ) {
                self.nameSource = nameSource
                self.position = position
                self.target = target
            }

            /// The strategy of how the auto click action name is computed
            public enum NameSource: String, Codable {
                case customAttribute = "custom_attribute"
                case maskPlaceholder = "mask_placeholder"
                case standardAttribute = "standard_attribute"
                case textContent = "text_content"
                case maskDisallowed = "mask_disallowed"
                case blank = "blank"
            }

            /// Action position properties
            public struct Position: Codable, Equatable {
                /// X coordinate relative to the target element of the action (in pixels)
                public let x: Int64

                /// Y coordinate relative to the target element of the action (in pixels)
                public let y: Int64

                public enum CodingKeys: String, CodingKey {
                    case x = "x"
                    case y = "y"
                }

                /// Action position properties
                ///
                /// - Parameters:
                ///   - x: X coordinate relative to the target element of the action (in pixels)
                ///   - y: Y coordinate relative to the target element of the action (in pixels)
                public init(
                    x: Int64,
                    y: Int64
                ) {
                    self.x = x
                    self.y = y
                }
            }

            /// Target properties
            public struct Target: Codable, Equatable {
                /// Selector data based on the click event composed path
                public let composedPathSelector: String?

                /// Height of the target element (in pixels)
                public let height: Int64?

                /// Mobile-only: a globally unique and stable identifier for this UI element, computed as the hash of the element's path. Used to correlate actions with mobile session replay wireframes.
                public let permanentId: String?

                /// CSS selector path of the target element
                public let selector: String?

                /// Width of the target element (in pixels)
                public let width: Int64?

                public enum CodingKeys: String, CodingKey {
                    case composedPathSelector = "composed_path_selector"
                    case height = "height"
                    case permanentId = "permanent_id"
                    case selector = "selector"
                    case width = "width"
                }

                /// Target properties
                ///
                /// - Parameters:
                ///   - composedPathSelector: Selector data based on the click event composed path
                ///   - height: Height of the target element (in pixels)
                ///   - permanentId: Mobile-only: a globally unique and stable identifier for this UI element, computed as the hash of the element's path. Used to correlate actions with mobile session replay wireframes.
                ///   - selector: CSS selector path of the target element
                ///   - width: Width of the target element (in pixels)
                public init(
                    composedPathSelector: String? = nil,
                    height: Int64? = nil,
                    permanentId: String? = nil,
                    selector: String? = nil,
                    width: Int64? = nil
                ) {
                    self.composedPathSelector = composedPathSelector
                    self.height = height
                    self.permanentId = permanentId
                    self.selector = selector
                    self.width = width
                }
            }
        }

        /// Subset of the SDK configuration options in use during its execution
        public struct Configuration: Codable, Equatable {
            /// The percentage of sessions profiled
            public let profilingSampleRate: Double?

            /// Session Replay experimental features enabled in the SDK configuration
            public let sessionReplayExperimentalFeatures: [String]?

            /// The percentage of sessions with RUM & Session Replay pricing tracked
            public let sessionReplaySampleRate: Double?

            /// The percentage of sessions tracked
            public let sessionSampleRate: Double

            /// The percentage of sessions with traced resources
            public let traceSampleRate: Double?

            public enum CodingKeys: String, CodingKey {
                case profilingSampleRate = "profiling_sample_rate"
                case sessionReplayExperimentalFeatures = "session_replay_experimental_features"
                case sessionReplaySampleRate = "session_replay_sample_rate"
                case sessionSampleRate = "session_sample_rate"
                case traceSampleRate = "trace_sample_rate"
            }

            /// Subset of the SDK configuration options in use during its execution
            ///
            /// - Parameters:
            ///   - profilingSampleRate: The percentage of sessions profiled
            ///   - sessionReplayExperimentalFeatures: Session Replay experimental features enabled in the SDK configuration
            ///   - sessionReplaySampleRate: The percentage of sessions with RUM & Session Replay pricing tracked
            ///   - sessionSampleRate: The percentage of sessions tracked
            ///   - traceSampleRate: The percentage of sessions with traced resources
            public init(
                profilingSampleRate: Double? = nil,
                sessionReplayExperimentalFeatures: [String]? = nil,
                sessionReplaySampleRate: Double? = nil,
                sessionSampleRate: Double,
                traceSampleRate: Double? = nil
            ) {
                self.profilingSampleRate = profilingSampleRate
                self.sessionReplayExperimentalFeatures = sessionReplayExperimentalFeatures
                self.sessionReplaySampleRate = sessionReplaySampleRate
                self.sessionSampleRate = sessionSampleRate
                self.traceSampleRate = traceSampleRate
            }
        }

        /// Session-related internal properties
        public struct Session: Codable, Equatable {
            /// Session plan: 1 is the plan without replay, 2 is the plan with replay (deprecated)
            public let plan: Plan?

            /// The precondition that led to the creation of the session
            public let sessionPrecondition: RUMSessionPrecondition?

            public enum CodingKeys: String, CodingKey {
                case plan = "plan"
                case sessionPrecondition = "session_precondition"
            }

            /// Session-related internal properties
            ///
            /// - Parameters:
            ///   - plan: Session plan: 1 is the plan without replay, 2 is the plan with replay (deprecated)
            ///   - sessionPrecondition: The precondition that led to the creation of the session
            public init(
                plan: Plan? = nil,
                sessionPrecondition: RUMSessionPrecondition? = nil
            ) {
                self.plan = plan
                self.sessionPrecondition = sessionPrecondition
            }

            /// Session plan: 1 is the plan without replay, 2 is the plan with replay (deprecated)
            public enum Plan: Int, Codable {
                case plan1 = 1
                case plan2 = 2
            }
        }
    }

    /// Action properties
    public struct Action: Codable, Equatable {
        /// Properties of the crashes of the action
        public let crash: Crash?

        /// Properties of the errors of the action
        public let error: Error?

        /// Action frustration properties
        public let frustration: Frustration?

        /// UUID of the action
        public let id: String?

        /// Duration in ns to the action is considered loaded
        public let loadingTime: Int64?

        /// Properties of the long tasks of the action
        public let longTask: LongTask?

        /// Properties of the resources of the action
        public let resource: Resource?

        /// Action target properties
        public var target: Target?

        /// Type of the action
        public let type: ActionType

        public enum CodingKeys: String, CodingKey {
            case crash = "crash"
            case error = "error"
            case frustration = "frustration"
            case id = "id"
            case loadingTime = "loading_time"
            case longTask = "long_task"
            case resource = "resource"
            case target = "target"
            case type = "type"
        }

        /// Action properties
        ///
        /// - Parameters:
        ///   - crash: Properties of the crashes of the action
        ///   - error: Properties of the errors of the action
        ///   - frustration: Action frustration properties
        ///   - id: UUID of the action
        ///   - loadingTime: Duration in ns to the action is considered loaded
        ///   - longTask: Properties of the long tasks of the action
        ///   - resource: Properties of the resources of the action
        ///   - target: Action target properties
        ///   - type: Type of the action
        public init(
            crash: Crash? = nil,
            error: Error? = nil,
            frustration: Frustration? = nil,
            id: String? = nil,
            loadingTime: Int64? = nil,
            longTask: LongTask? = nil,
            resource: Resource? = nil,
            target: Target? = nil,
            type: ActionType
        ) {
            self.crash = crash
            self.error = error
            self.frustration = frustration
            self.id = id
            self.loadingTime = loadingTime
            self.longTask = longTask
            self.resource = resource
            self.target = target
            self.type = type
        }

        /// Properties of the crashes of the action
        public struct Crash: Codable, Equatable {
            /// Number of crashes that occurred on the action
            public let count: Int64

            public enum CodingKeys: String, CodingKey {
                case count = "count"
            }

            /// Properties of the crashes of the action
            ///
            /// - Parameters:
            ///   - count: Number of crashes that occurred on the action
            public init(
                count: Int64
            ) {
                self.count = count
            }
        }

        /// Properties of the errors of the action
        public struct Error: Codable, Equatable {
            /// Number of errors that occurred on the action
            public let count: Int64

            public enum CodingKeys: String, CodingKey {
                case count = "count"
            }

            /// Properties of the errors of the action
            ///
            /// - Parameters:
            ///   - count: Number of errors that occurred on the action
            public init(
                count: Int64
            ) {
                self.count = count
            }
        }

        /// Action frustration properties
        public struct Frustration: Codable, Equatable {
            /// Action frustration types
            public let type: [FrustrationType]

            public enum CodingKeys: String, CodingKey {
                case type = "type"
            }

            /// Action frustration properties
            ///
            /// - Parameters:
            ///   - type: Action frustration types
            public init(
                type: [FrustrationType]
            ) {
                self.type = type
            }

            public enum FrustrationType: String, Codable {
                case rageClick = "rage_click"
                case deadClick = "dead_click"
                case errorClick = "error_click"
                case rageTap = "rage_tap"
                case errorTap = "error_tap"
            }
        }

        /// Properties of the long tasks of the action
        public struct LongTask: Codable, Equatable {
            /// Number of long tasks that occurred on the action
            public let count: Int64

            public enum CodingKeys: String, CodingKey {
                case count = "count"
            }

            /// Properties of the long tasks of the action
            ///
            /// - Parameters:
            ///   - count: Number of long tasks that occurred on the action
            public init(
                count: Int64
            ) {
                self.count = count
            }
        }

        /// Properties of the resources of the action
        public struct Resource: Codable, Equatable {
            /// Number of resources that occurred on the action
            public let count: Int64

            public enum CodingKeys: String, CodingKey {
                case count = "count"
            }

            /// Properties of the resources of the action
            ///
            /// - Parameters:
            ///   - count: Number of resources that occurred on the action
            public init(
                count: Int64
            ) {
                self.count = count
            }
        }

        /// Action target properties
        public struct Target: Codable, Equatable {
            /// Target name
            public var name: String

            public enum CodingKeys: String, CodingKey {
                case name = "name"
            }

            /// Action target properties
            ///
            /// - Parameters:
            ///   - name: Target name
            public init(
                name: String
            ) {
                self.name = name
            }
        }

        /// Type of the action
        public enum ActionType: String, Codable {
            case custom = "custom"
            case click = "click"
            case tap = "tap"
            case scroll = "scroll"
            case swipe = "swipe"
            case applicationStart = "application_start"
            case back = "back"
        }
    }

    /// Application properties
    public struct Application: Codable, Equatable {
        /// The user's current locale as a language tag (language + region), computed from their preferences and the app's supported languages, e.g. 'es-FR'.
        public let currentLocale: String?

        /// UUID of the application
        public let id: String

        public enum CodingKeys: String, CodingKey {
            case currentLocale = "current_locale"
            case id = "id"
        }

        /// Application properties
        ///
        /// - Parameters:
        ///   - currentLocale: The user's current locale as a language tag (language + region), computed from their preferences and the app's supported languages, e.g. 'es-FR'.
        ///   - id: UUID of the application
        public init(
            currentLocale: String? = nil,
            id: String
        ) {
            self.currentLocale = currentLocale
            self.id = id
        }
    }

    /// View Container properties (view wrapping the current view)
    public struct Container: Codable, Equatable {
        /// Source of the parent view
        public let source: Source

        /// Attributes of the view's container
        public let view: View

        public enum CodingKeys: String, CodingKey {
            case source = "source"
            case view = "view"
        }

        /// View Container properties (view wrapping the current view)
        ///
        /// - Parameters:
        ///   - source: Source of the parent view
        ///   - view: Attributes of the view's container
        public init(
            source: Source,
            view: View
        ) {
            self.source = source
            self.view = view
        }

        /// Source of the parent view
        public enum Source: String, Codable {
            case android = "android"
            case ios = "ios"
            case browser = "browser"
            case flutter = "flutter"
            case reactNative = "react-native"
            case roku = "roku"
            case unity = "unity"
            case kotlinMultiplatform = "kotlin-multiplatform"
            case electron = "electron"
            case cpp = "cpp"
            case maui = "maui"
            case unreal = "unreal"
        }

        /// Attributes of the view's container
        public struct View: Codable, Equatable {
            /// ID of the parent view
            public let id: String

            public enum CodingKeys: String, CodingKey {
                case id = "id"
            }

            /// Attributes of the view's container
            ///
            /// - Parameters:
            ///   - id: ID of the parent view
            public init(
                id: String
            ) {
                self.id = id
            }
        }
    }

    /// Display properties
    public struct Display: Codable, Equatable {
        /// The viewport represents the rectangular area that is currently being viewed. Content outside the viewport is not visible onscreen until scrolled into view.
        public let viewport: Viewport?

        public enum CodingKeys: String, CodingKey {
            case viewport = "viewport"
        }

        /// Display properties
        ///
        /// - Parameters:
        ///   - viewport: The viewport represents the rectangular area that is currently being viewed. Content outside the viewport is not visible onscreen until scrolled into view.
        public init(
            viewport: Viewport? = nil
        ) {
            self.viewport = viewport
        }

        /// The viewport represents the rectangular area that is currently being viewed. Content outside the viewport is not visible onscreen until scrolled into view.
        public struct Viewport: Codable, Equatable {
            /// Height of the viewport (in pixels)
            public let height: Double

            /// Width of the viewport (in pixels)
            public let width: Double

            public enum CodingKeys: String, CodingKey {
                case height = "height"
                case width = "width"
            }

            /// The viewport represents the rectangular area that is currently being viewed. Content outside the viewport is not visible onscreen until scrolled into view.
            ///
            /// - Parameters:
            ///   - height: Height of the viewport (in pixels)
            ///   - width: Width of the viewport (in pixels)
            public init(
                height: Double,
                width: Double
            ) {
                self.height = height
                self.width = width
            }
        }
    }

    /// Execution context properties
    public struct ExecutionContext: Codable, Equatable {
        /// UUID of the execution context
        public let id: String

        /// Execution context name
        public var name: String?

        /// Type of the execution context
        public let type: ExecutionContextType

        public enum CodingKeys: String, CodingKey {
            case id = "id"
            case name = "name"
            case type = "type"
        }

        /// Execution context properties
        ///
        /// - Parameters:
        ///   - id: UUID of the execution context
        ///   - name: Execution context name
        ///   - type: Type of the execution context
        public init(
            id: String,
            name: String? = nil,
            type: ExecutionContextType
        ) {
            self.id = id
            self.name = name
            self.type = type
        }

        /// Type of the execution context
        public enum ExecutionContextType: String, Codable {
            case mainProcess = "main-process"
            case rendererProcess = "renderer-process"
            case utilityProcess = "utility-process"
        }
    }

    /// Session properties
    public struct Session: Codable, Equatable {
        /// Whether this session has a replay
        public let hasReplay: Bool?

        /// Whether this session has performance timeseries data
        public let hasTimeseries: Bool?

        /// UUID of the session
        public let id: String

        /// Whether the SDK is initialised on the application's main or a secondary process
        public let isMainProcess: Bool?

        /// Type of the session
        public let type: RUMSessionType

        public enum CodingKeys: String, CodingKey {
            case hasReplay = "has_replay"
            case hasTimeseries = "has_timeseries"
            case id = "id"
            case isMainProcess = "is_main_process"
            case type = "type"
        }

        /// Session properties
        ///
        /// - Parameters:
        ///   - hasReplay: Whether this session has a replay
        ///   - hasTimeseries: Whether this session has performance timeseries data
        ///   - id: UUID of the session
        ///   - isMainProcess: Whether the SDK is initialised on the application's main or a secondary process
        ///   - type: Type of the session
        public init(
            hasReplay: Bool? = nil,
            hasTimeseries: Bool? = nil,
            id: String,
            isMainProcess: Bool? = nil,
            type: RUMSessionType
        ) {
            self.hasReplay = hasReplay
            self.hasTimeseries = hasTimeseries
            self.id = id
            self.isMainProcess = isMainProcess
            self.type = type
        }
    }

    /// The source of this event
    public enum Source: String, Codable {
        case android = "android"
        case ios = "ios"
        case browser = "browser"
        case flutter = "flutter"
        case reactNative = "react-native"
        case roku = "roku"
        case unity = "unity"
        case kotlinMultiplatform = "kotlin-multiplatform"
        case electron = "electron"
        case cpp = "cpp"
        case maui = "maui"
        case unreal = "unreal"
    }

    /// Stream properties
    public struct Stream: Codable, Equatable {
        /// UUID of the stream
        public let id: String

        public enum CodingKeys: String, CodingKey {
            case id = "id"
        }

        /// Stream properties
        ///
        /// - Parameters:
        ///   - id: UUID of the stream
        public init(
            id: String
        ) {
            self.id = id
        }
    }

    /// Tab properties
    public struct TAB: Codable, Equatable {
        /// UUID of the browser tab
        public let id: String

        public enum CodingKeys: String, CodingKey {
            case id = "id"
        }

        /// Tab properties
        ///
        /// - Parameters:
        ///   - id: UUID of the browser tab
        public init(
            id: String
        ) {
            self.id = id
        }
    }

    /// View properties
    public struct View: Codable, Equatable {
        /// UUID of the view
        public let id: String

        /// Is the action starting in the foreground (focus in browser)
        public let inForeground: Bool?

        /// Whether this view was synthetically created to carry view-less events
        public let isFake: Bool?

        /// User defined name of the view
        public var name: String?

        /// URL that linked to the initial view of the page
        public var referrer: String?

        /// URL of the view
        public var url: String

        public enum CodingKeys: String, CodingKey {
            case id = "id"
            case inForeground = "in_foreground"
            case isFake = "is_fake"
            case name = "name"
            case referrer = "referrer"
            case url = "url"
        }

        /// View properties
        ///
        /// - Parameters:
        ///   - id: UUID of the view
        ///   - inForeground: Is the action starting in the foreground (focus in browser)
        ///   - isFake: Whether this view was synthetically created to carry view-less events
        ///   - name: User defined name of the view
        ///   - referrer: URL that linked to the initial view of the page
        ///   - url: URL of the view
        public init(
            id: String,
            inForeground: Bool? = nil,
            isFake: Bool? = nil,
            name: String? = nil,
            referrer: String? = nil,
            url: String
        ) {
            self.id = id
            self.inForeground = inForeground
            self.isFake = isFake
            self.name = name
            self.referrer = referrer
            self.url = url
        }
    }
}

/// UUID of the action
public enum RUMActionID: Codable, Equatable {
    case string(value: String)
    case stringsArray(value: [String])

    // MARK: - Codable

    public func encode(to encoder: Encoder) throws {
        // Encode only the associated value, without encoding enum case
        var container = encoder.singleValueContainer()

        switch self {
        case .string(let value):
            try container.encode(value)
        case .stringsArray(let value):
            try container.encode(value)
        }
    }

    public init(from decoder: Decoder) throws {
        // Decode enum case from associated value
        let container = try decoder.singleValueContainer()

        if let value = try? container.decode(String.self) {
            self = .string(value: value)
            return
        }
        if let value = try? container.decode([String].self) {
            self = .stringsArray(value: value)
            return
        }
        let error = DecodingError.Context(
            codingPath: container.codingPath,
            debugDescription: """
            Failed to decode `RUMActionID`.
            Ran out of possibilities when trying to decode the value of associated type.
            """
        )
        throw DecodingError.typeMismatch(RUMActionID.self, error)
    }
}

/// CI Visibility properties
public struct RUMCITest: Codable, Equatable {
    /// The identifier of the current CI Visibility test execution
    public let testExecutionId: String

    public enum CodingKeys: String, CodingKey {
        case testExecutionId = "test_execution_id"
    }

    /// CI Visibility properties
    ///
    /// - Parameters:
    ///   - testExecutionId: The identifier of the current CI Visibility test execution
    public init(
        testExecutionId: String
    ) {
        self.testExecutionId = testExecutionId
    }
}

/// Device connectivity properties
public struct RUMConnectivity: Codable, Equatable {
    /// Cellular connectivity properties
    public let cellular: Cellular?

    /// Cellular connection type reflecting the measured network performance
    public let effectiveType: EffectiveType?

    /// The list of available network interfaces
    public let interfaces: [Interfaces]?

    /// Status of the device connectivity
    public let status: Status

    public enum CodingKeys: String, CodingKey {
        case cellular = "cellular"
        case effectiveType = "effective_type"
        case interfaces = "interfaces"
        case status = "status"
    }

    /// Device connectivity properties
    ///
    /// - Parameters:
    ///   - cellular: Cellular connectivity properties
    ///   - effectiveType: Cellular connection type reflecting the measured network performance
    ///   - interfaces: The list of available network interfaces
    ///   - status: Status of the device connectivity
    public init(
        cellular: Cellular? = nil,
        effectiveType: EffectiveType? = nil,
        interfaces: [Interfaces]? = nil,
        status: Status
    ) {
        self.cellular = cellular
        self.effectiveType = effectiveType
        self.interfaces = interfaces
        self.status = status
    }

    /// Cellular connectivity properties
    public struct Cellular: Codable, Equatable {
        /// The name of the SIM carrier
        public let carrierName: String?

        /// The type of a radio technology used for cellular connection
        public let technology: String?

        public enum CodingKeys: String, CodingKey {
            case carrierName = "carrier_name"
            case technology = "technology"
        }

        /// Cellular connectivity properties
        ///
        /// - Parameters:
        ///   - carrierName: The name of the SIM carrier
        ///   - technology: The type of a radio technology used for cellular connection
        public init(
            carrierName: String? = nil,
            technology: String? = nil
        ) {
            self.carrierName = carrierName
            self.technology = technology
        }
    }

    /// Cellular connection type reflecting the measured network performance
    public enum EffectiveType: String, Codable {
        case slow2g = "slow-2g"
        case effectiveType2g = "2g"
        case effectiveType3g = "3g"
        case effectiveType4g = "4g"
    }

    public enum Interfaces: String, Codable {
        case bluetooth = "bluetooth"
        case cellular = "cellular"
        case ethernet = "ethernet"
        case wifi = "wifi"
        case wimax = "wimax"
        case mixed = "mixed"
        case other = "other"
        case unknown = "unknown"
        case interfacesNone = "none"
    }

    /// Status of the device connectivity
    public enum Status: String, Codable {
        case connected = "connected"
        case notConnected = "not_connected"
        case maybe = "maybe"
    }
}

/// Schema of all properties of an Error event
public struct RUMErrorEvent: RUMDataModel, Equatable {
    /// Internal properties
    public let dd: DD

    /// Account properties
    public var account: RUMAccount?

    /// Action properties
    public let action: Action?

    /// Application properties
    public let application: Application

    /// Generated unique ID of the application build. Unlike version or build_version this field is not meant to be coming from the user, but rather generated by the tooling for each build.
    public let buildId: String?

    /// The build version for this application
    public let buildVersion: String?

    /// CI Visibility properties
    public let ciTest: RUMCITest?

    /// Device connectivity properties
    public let connectivity: RUMConnectivity?

    /// View Container properties (view wrapping the current view)
    public let container: Container?

    /// User provided context
    public var context: RUMEventAttributes?

    /// Start of the event in ms from epoch
    public let date: Int64

    /// Tags of the event in key:value format, separated by commas (e.g. 'env:prod,version:1.2.3')
    public let ddtags: String?

    /// Device properties
    public let device: Device?

    /// Display properties
    public let display: Display?

    /// Error properties
    public var error: Error

    /// Execution context properties
    public var executionContext: ExecutionContext?

    /// Feature flags properties
    public var featureFlags: FeatureFlags?

    /// Properties of App Hang and ANR errors
    public let freeze: Freeze?

    /// Operating system properties
    public let os: OperatingSystem?

    /// The service name for this application
    public let service: String?

    /// Session properties
    public let session: Session

    /// The source of this event
    public let source: Source?

    /// Stream properties
    public let stream: Stream?

    /// Synthetics properties
    public var synthetics: RUMSyntheticsTest?

    /// Tab properties
    public let tab: TAB?

    /// RUM event type
    public let type: String = "error"

    /// User properties
    public var usr: RUMUser?

    /// The version for this application
    public let version: String?

    /// View properties
    public var view: View

    public enum CodingKeys: String, CodingKey {
        case dd = "_dd"
        case account = "account"
        case action = "action"
        case application = "application"
        case buildId = "build_id"
        case buildVersion = "build_version"
        case ciTest = "ci_test"
        case connectivity = "connectivity"
        case container = "container"
        case context = "context"
        case date = "date"
        case ddtags = "ddtags"
        case device = "device"
        case display = "display"
        case error = "error"
        case executionContext = "execution_context"
        case featureFlags = "feature_flags"
        case freeze = "freeze"
        case os = "os"
        case service = "service"
        case session = "session"
        case source = "source"
        case stream = "stream"
        case synthetics = "synthetics"
        case tab = "tab"
        case type = "type"
        case usr = "usr"
        case version = "version"
        case view = "view"
    }

    /// Schema of all properties of an Error event
    ///
    /// - Parameters:
    ///   - dd: Internal properties
    ///   - account: Account properties
    ///   - action: Action properties
    ///   - application: Application properties
    ///   - buildId: Generated unique ID of the application build. Unlike version or build_version this field is not meant to be coming from the user, but rather generated by the tooling for each build.
    ///   - buildVersion: The build version for this application
    ///   - ciTest: CI Visibility properties
    ///   - connectivity: Device connectivity properties
    ///   - container: View Container properties (view wrapping the current view)
    ///   - context: User provided context
    ///   - date: Start of the event in ms from epoch
    ///   - ddtags: Tags of the event in key:value format, separated by commas (e.g. 'env:prod,version:1.2.3')
    ///   - device: Device properties
    ///   - display: Display properties
    ///   - error: Error properties
    ///   - executionContext: Execution context properties
    ///   - featureFlags: Feature flags properties
    ///   - freeze: Properties of App Hang and ANR errors
    ///   - os: Operating system properties
    ///   - service: The service name for this application
    ///   - session: Session properties
    ///   - source: The source of this event
    ///   - stream: Stream properties
    ///   - synthetics: Synthetics properties
    ///   - tab: Tab properties
    ///   - usr: User properties
    ///   - version: The version for this application
    ///   - view: View properties
    public init(
        dd: DD,
        account: RUMAccount? = nil,
        action: Action? = nil,
        application: Application,
        buildId: String? = nil,
        buildVersion: String? = nil,
        ciTest: RUMCITest? = nil,
        connectivity: RUMConnectivity? = nil,
        container: Container? = nil,
        context: RUMEventAttributes? = nil,
        date: Int64,
        ddtags: String? = nil,
        device: Device? = nil,
        display: Display? = nil,
        error: Error,
        executionContext: ExecutionContext? = nil,
        featureFlags: FeatureFlags? = nil,
        freeze: Freeze? = nil,
        os: OperatingSystem? = nil,
        service: String? = nil,
        session: Session,
        source: Source? = nil,
        stream: Stream? = nil,
        synthetics: RUMSyntheticsTest? = nil,
        tab: TAB? = nil,
        usr: RUMUser? = nil,
        version: String? = nil,
        view: View
    ) {
        self.dd = dd
        self.account = account
        self.action = action
        self.application = application
        self.buildId = buildId
        self.buildVersion = buildVersion
        self.ciTest = ciTest
        self.connectivity = connectivity
        self.container = container
        self.context = context
        self.date = date
        self.ddtags = ddtags
        self.device = device
        self.display = display
        self.error = error
        self.executionContext = executionContext
        self.featureFlags = featureFlags
        self.freeze = freeze
        self.os = os
        self.service = service
        self.session = session
        self.source = source
        self.stream = stream
        self.synthetics = synthetics
        self.tab = tab
        self.usr = usr
        self.version = version
        self.view = view
    }

    /// Internal properties
    public struct DD: Codable, Equatable {
        /// Browser SDK version
        public let browserSdkVersion: String?

        /// Subset of the SDK configuration options in use during its execution
        public let configuration: Configuration?

        /// Mapping of source file URLs to their debug IDs for source map deobfuscation
        public let debugIds: [DebugIds]?

        /// Exception Replay snapshots captured for the stack frames of the error
        public let exceptionReplay: ExceptionReplay?

        /// Version of the RUM event format
        public let formatVersion: Int64 = 2

        /// parent span identifier in decimal format
        public let parentSpanId: String?

        /// Profiling context
        public let profiling: DDProfiling?

        /// trace sample rate in decimal format
        public let rulePsr: Double?

        /// SDK name (e.g. 'logs', 'rum', 'rum-slim', etc.)
        public let sdkName: String?

        /// Session-related internal properties
        public let session: Session?

        /// span identifier in decimal format
        public let spanId: String?

        /// trace identifier, either a 64 bit decimal number or a 128 bit hexadecimal number padded with 0s
        public let traceId: String?

        public enum CodingKeys: String, CodingKey {
            case browserSdkVersion = "browser_sdk_version"
            case configuration = "configuration"
            case debugIds = "debug_ids"
            case exceptionReplay = "exception_replay"
            case formatVersion = "format_version"
            case parentSpanId = "parent_span_id"
            case profiling = "profiling"
            case rulePsr = "rule_psr"
            case sdkName = "sdk_name"
            case session = "session"
            case spanId = "span_id"
            case traceId = "trace_id"
        }

        /// Internal properties
        ///
        /// - Parameters:
        ///   - browserSdkVersion: Browser SDK version
        ///   - configuration: Subset of the SDK configuration options in use during its execution
        ///   - debugIds: Mapping of source file URLs to their debug IDs for source map deobfuscation
        ///   - exceptionReplay: Exception Replay snapshots captured for the stack frames of the error
        ///   - parentSpanId: parent span identifier in decimal format
        ///   - profiling: Profiling context
        ///   - rulePsr: trace sample rate in decimal format
        ///   - sdkName: SDK name (e.g. 'logs', 'rum', 'rum-slim', etc.)
        ///   - session: Session-related internal properties
        ///   - spanId: span identifier in decimal format
        ///   - traceId: trace identifier, either a 64 bit decimal number or a 128 bit hexadecimal number padded with 0s
        public init(
            browserSdkVersion: String? = nil,
            configuration: Configuration? = nil,
            debugIds: [DebugIds]? = nil,
            exceptionReplay: ExceptionReplay? = nil,
            parentSpanId: String? = nil,
            profiling: DDProfiling? = nil,
            rulePsr: Double? = nil,
            sdkName: String? = nil,
            session: Session? = nil,
            spanId: String? = nil,
            traceId: String? = nil
        ) {
            self.browserSdkVersion = browserSdkVersion
            self.configuration = configuration
            self.debugIds = debugIds
            self.exceptionReplay = exceptionReplay
            self.parentSpanId = parentSpanId
            self.profiling = profiling
            self.rulePsr = rulePsr
            self.sdkName = sdkName
            self.session = session
            self.spanId = spanId
            self.traceId = traceId
        }

        /// Subset of the SDK configuration options in use during its execution
        public struct Configuration: Codable, Equatable {
            /// The percentage of sessions profiled
            public let profilingSampleRate: Double?

            /// Session Replay experimental features enabled in the SDK configuration
            public let sessionReplayExperimentalFeatures: [String]?

            /// The percentage of sessions with RUM & Session Replay pricing tracked
            public let sessionReplaySampleRate: Double?

            /// The percentage of sessions tracked
            public let sessionSampleRate: Double

            /// The percentage of sessions with traced resources
            public let traceSampleRate: Double?

            public enum CodingKeys: String, CodingKey {
                case profilingSampleRate = "profiling_sample_rate"
                case sessionReplayExperimentalFeatures = "session_replay_experimental_features"
                case sessionReplaySampleRate = "session_replay_sample_rate"
                case sessionSampleRate = "session_sample_rate"
                case traceSampleRate = "trace_sample_rate"
            }

            /// Subset of the SDK configuration options in use during its execution
            ///
            /// - Parameters:
            ///   - profilingSampleRate: The percentage of sessions profiled
            ///   - sessionReplayExperimentalFeatures: Session Replay experimental features enabled in the SDK configuration
            ///   - sessionReplaySampleRate: The percentage of sessions with RUM & Session Replay pricing tracked
            ///   - sessionSampleRate: The percentage of sessions tracked
            ///   - traceSampleRate: The percentage of sessions with traced resources
            public init(
                profilingSampleRate: Double? = nil,
                sessionReplayExperimentalFeatures: [String]? = nil,
                sessionReplaySampleRate: Double? = nil,
                sessionSampleRate: Double,
                traceSampleRate: Double? = nil
            ) {
                self.profilingSampleRate = profilingSampleRate
                self.sessionReplayExperimentalFeatures = sessionReplayExperimentalFeatures
                self.sessionReplaySampleRate = sessionReplaySampleRate
                self.sessionSampleRate = sessionSampleRate
                self.traceSampleRate = traceSampleRate
            }
        }

        /// Association between a source file URL and its debug ID
        public struct DebugIds: Codable, Equatable {
            /// Debug ID (UUID) for the source file
            public let id: String

            /// URL of the source file
            public let url: String

            public enum CodingKeys: String, CodingKey {
                case id = "id"
                case url = "url"
            }

            /// Association between a source file URL and its debug ID
            ///
            /// - Parameters:
            ///   - id: Debug ID (UUID) for the source file
            ///   - url: URL of the source file
            public init(
                id: String,
                url: String
            ) {
                self.id = id
                self.url = url
            }
        }

        /// Exception Replay snapshots captured for the stack frames of the error
        public struct ExceptionReplay: Codable, Equatable {
            /// UUID of the captured exception, also set as `exceptionId` on each of its snapshots
            public let exceptionId: String

            /// Stack frames of the error that have a snapshot, from the innermost frame outwards
            public let frames: [Frames]

            public enum CodingKeys: String, CodingKey {
                case exceptionId = "exception_id"
                case frames = "frames"
            }

            /// Exception Replay snapshots captured for the stack frames of the error
            ///
            /// - Parameters:
            ///   - exceptionId: UUID of the captured exception, also set as `exceptionId` on each of its snapshots
            ///   - frames: Stack frames of the error that have a snapshot, from the innermost frame outwards
            public init(
                exceptionId: String,
                frames: [Frames]
            ) {
                self.exceptionId = exceptionId
                self.frames = frames
            }

            /// Association between a stack frame and its snapshot
            public struct Frames: Codable, Equatable {
                /// Index of the frame in `error.stack`, starting at 0 for the innermost frame
                public let index: Int64

                /// UUID of the Live Debugger snapshot captured for the frame
                public let snapshotId: String

                public enum CodingKeys: String, CodingKey {
                    case index = "index"
                    case snapshotId = "snapshot_id"
                }

                /// Association between a stack frame and its snapshot
                ///
                /// - Parameters:
                ///   - index: Index of the frame in `error.stack`, starting at 0 for the innermost frame
                ///   - snapshotId: UUID of the Live Debugger snapshot captured for the frame
                public init(
                    index: Int64,
                    snapshotId: String
                ) {
                    self.index = index
                    self.snapshotId = snapshotId
                }
            }
        }

        /// Session-related internal properties
        public struct Session: Codable, Equatable {
            /// Session plan: 1 is the plan without replay, 2 is the plan with replay (deprecated)
            public let plan: Plan?

            /// The precondition that led to the creation of the session
            public let sessionPrecondition: RUMSessionPrecondition?

            public enum CodingKeys: String, CodingKey {
                case plan = "plan"
                case sessionPrecondition = "session_precondition"
            }

            /// Session-related internal properties
            ///
            /// - Parameters:
            ///   - plan: Session plan: 1 is the plan without replay, 2 is the plan with replay (deprecated)
            ///   - sessionPrecondition: The precondition that led to the creation of the session
            public init(
                plan: Plan? = nil,
                sessionPrecondition: RUMSessionPrecondition? = nil
            ) {
                self.plan = plan
                self.sessionPrecondition = sessionPrecondition
            }

            /// Session plan: 1 is the plan without replay, 2 is the plan with replay (deprecated)
            public enum Plan: Int, Codable {
                case plan1 = 1
                case plan2 = 2
            }
        }
    }

    /// Action properties
    public struct Action: Codable, Equatable {
        /// UUID of the action
        public let id: RUMActionID

        public enum CodingKeys: String, CodingKey {
            case id = "id"
        }

        /// Action properties
        ///
        /// - Parameters:
        ///   - id: UUID of the action
        public init(
            id: RUMActionID
        ) {
            self.id = id
        }
    }

    /// Application properties
    public struct Application: Codable, Equatable {
        /// The user's current locale as a language tag (language + region), computed from their preferences and the app's supported languages, e.g. 'es-FR'.
        public let currentLocale: String?

        /// UUID of the application
        public let id: String

        public enum CodingKeys: String, CodingKey {
            case currentLocale = "current_locale"
            case id = "id"
        }

        /// Application properties
        ///
        /// - Parameters:
        ///   - currentLocale: The user's current locale as a language tag (language + region), computed from their preferences and the app's supported languages, e.g. 'es-FR'.
        ///   - id: UUID of the application
        public init(
            currentLocale: String? = nil,
            id: String
        ) {
            self.currentLocale = currentLocale
            self.id = id
        }
    }

    /// View Container properties (view wrapping the current view)
    public struct Container: Codable, Equatable {
        /// Source of the parent view
        public let source: Source

        /// Attributes of the view's container
        public let view: View

        public enum CodingKeys: String, CodingKey {
            case source = "source"
            case view = "view"
        }

        /// View Container properties (view wrapping the current view)
        ///
        /// - Parameters:
        ///   - source: Source of the parent view
        ///   - view: Attributes of the view's container
        public init(
            source: Source,
            view: View
        ) {
            self.source = source
            self.view = view
        }

        /// Source of the parent view
        public enum Source: String, Codable {
            case android = "android"
            case ios = "ios"
            case browser = "browser"
            case flutter = "flutter"
            case reactNative = "react-native"
            case roku = "roku"
            case unity = "unity"
            case kotlinMultiplatform = "kotlin-multiplatform"
            case electron = "electron"
            case cpp = "cpp"
            case maui = "maui"
            case unreal = "unreal"
        }

        /// Attributes of the view's container
        public struct View: Codable, Equatable {
            /// ID of the parent view
            public let id: String

            public enum CodingKeys: String, CodingKey {
                case id = "id"
            }

            /// Attributes of the view's container
            ///
            /// - Parameters:
            ///   - id: ID of the parent view
            public init(
                id: String
            ) {
                self.id = id
            }
        }
    }

    /// Display properties
    public struct Display: Codable, Equatable {
        /// The viewport represents the rectangular area that is currently being viewed. Content outside the viewport is not visible onscreen until scrolled into view.
        public let viewport: Viewport?

        public enum CodingKeys: String, CodingKey {
            case viewport = "viewport"
        }

        /// Display properties
        ///
        /// - Parameters:
        ///   - viewport: The viewport represents the rectangular area that is currently being viewed. Content outside the viewport is not visible onscreen until scrolled into view.
        public init(
            viewport: Viewport? = nil
        ) {
            self.viewport = viewport
        }

        /// The viewport represents the rectangular area that is currently being viewed. Content outside the viewport is not visible onscreen until scrolled into view.
        public struct Viewport: Codable, Equatable {
            /// Height of the viewport (in pixels)
            public let height: Double

            /// Width of the viewport (in pixels)
            public let width: Double

            public enum CodingKeys: String, CodingKey {
                case height = "height"
                case width = "width"
            }

            /// The viewport represents the rectangular area that is currently being viewed. Content outside the viewport is not visible onscreen until scrolled into view.
            ///
            /// - Parameters:
            ///   - height: Height of the viewport (in pixels)
            ///   - width: Width of the viewport (in pixels)
            public init(
                height: Double,
                width: Double
            ) {
                self.height = height
                self.width = width
            }
        }
    }

    /// Error properties
    public struct Error: Codable, Equatable {
        /// Description of each binary image (native libraries; for Android: .so files) loaded or referenced by the process/application.
        public let binaryImages: [BinaryImages]?

        /// The specific category of the error. It provides a high-level grouping for different types of errors.
        public let category: Category?

        /// Causes of the error
        public var causes: [Causes]?

        /// Content Security Violation properties
        public let csp: CSP?

        /// Whether Exception Replay captured snapshots for this error. A string rather than a boolean, to match the `error.debug_info_captured` span tag that Error Tracking reads for backend errors
        public let debugInfoCaptured: DebugInfoCaptured?

        /// Fingerprint used for Error Tracking custom grouping
        public var fingerprint: String?

        /// Whether the error has been handled manually in the source code or not
        public let handling: Handling?

        /// Handling call stack
        public var handlingStack: String?

        /// UUID of the error
        public let id: String?

        /// Whether this error crashed the host application
        public let isCrash: Bool?

        /// Error message
        public var message: String

        /// Platform-specific metadata of the error event.
        public let meta: Meta?

        /// Resource properties of the error
        public var resource: Resource?

        /// Source of the error
        public let source: Source

        /// Source type of the error (the language or platform impacting the error stacktrace format)
        public let sourceType: SourceType?

        /// Stacktrace of the error
        public var stack: String?

        /// Description of each thread in the process when error happened.
        public let threads: [Threads]?

        /// Time since application start when error happened (in milliseconds)
        public let timeSinceAppStart: Int64?

        /// The type of the error
        public let type: String?

        /// A boolean value saying if any of the stack traces was truncated due to minification.
        public let wasTruncated: Bool?

        /// WebAssembly modules available for stack trace symbolication.
        public let wasmModules: [WasmModules]?

        public enum CodingKeys: String, CodingKey {
            case binaryImages = "binary_images"
            case category = "category"
            case causes = "causes"
            case csp = "csp"
            case debugInfoCaptured = "debug_info_captured"
            case fingerprint = "fingerprint"
            case handling = "handling"
            case handlingStack = "handling_stack"
            case id = "id"
            case isCrash = "is_crash"
            case message = "message"
            case meta = "meta"
            case resource = "resource"
            case source = "source"
            case sourceType = "source_type"
            case stack = "stack"
            case threads = "threads"
            case timeSinceAppStart = "time_since_app_start"
            case type = "type"
            case wasTruncated = "was_truncated"
            case wasmModules = "wasm_modules"
        }

        /// Error properties
        ///
        /// - Parameters:
        ///   - binaryImages: Description of each binary image (native libraries; for Android: .so files) loaded or referenced by the process/application.
        ///   - category: The specific category of the error. It provides a high-level grouping for different types of errors.
        ///   - causes: Causes of the error
        ///   - csp: Content Security Violation properties
        ///   - debugInfoCaptured: Whether Exception Replay captured snapshots for this error. A string rather than a boolean, to match the `error.debug_info_captured` span tag that Error Tracking reads for backend errors
        ///   - fingerprint: Fingerprint used for Error Tracking custom grouping
        ///   - handling: Whether the error has been handled manually in the source code or not
        ///   - handlingStack: Handling call stack
        ///   - id: UUID of the error
        ///   - isCrash: Whether this error crashed the host application
        ///   - message: Error message
        ///   - meta: Platform-specific metadata of the error event.
        ///   - resource: Resource properties of the error
        ///   - source: Source of the error
        ///   - sourceType: Source type of the error (the language or platform impacting the error stacktrace format)
        ///   - stack: Stacktrace of the error
        ///   - threads: Description of each thread in the process when error happened.
        ///   - timeSinceAppStart: Time since application start when error happened (in milliseconds)
        ///   - type: The type of the error
        ///   - wasTruncated: A boolean value saying if any of the stack traces was truncated due to minification.
        ///   - wasmModules: WebAssembly modules available for stack trace symbolication.
        public init(
            binaryImages: [BinaryImages]? = nil,
            category: Category? = nil,
            causes: [Causes]? = nil,
            csp: CSP? = nil,
            debugInfoCaptured: DebugInfoCaptured? = nil,
            fingerprint: String? = nil,
            handling: Handling? = nil,
            handlingStack: String? = nil,
            id: String? = nil,
            isCrash: Bool? = nil,
            message: String,
            meta: Meta? = nil,
            resource: Resource? = nil,
            source: Source,
            sourceType: SourceType? = nil,
            stack: String? = nil,
            threads: [Threads]? = nil,
            timeSinceAppStart: Int64? = nil,
            type: String? = nil,
            wasTruncated: Bool? = nil,
            wasmModules: [WasmModules]? = nil
        ) {
            self.binaryImages = binaryImages
            self.category = category
            self.causes = causes
            self.csp = csp
            self.debugInfoCaptured = debugInfoCaptured
            self.fingerprint = fingerprint
            self.handling = handling
            self.handlingStack = handlingStack
            self.id = id
            self.isCrash = isCrash
            self.message = message
            self.meta = meta
            self.resource = resource
            self.source = source
            self.sourceType = sourceType
            self.stack = stack
            self.threads = threads
            self.timeSinceAppStart = timeSinceAppStart
            self.type = type
            self.wasTruncated = wasTruncated
            self.wasmModules = wasmModules
        }

        /// Description of the binary image (native library; for Android: .so file) loaded or referenced by the process/application.
        public struct BinaryImages: Codable, Equatable {
            /// CPU architecture from the library.
            public let arch: String?

            /// Determines if it's a system or user library.
            public let isSystem: Bool

            /// Library's load address (hexadecimal).
            public let loadAddress: String?

            /// Max value from the library address range (hexadecimal).
            public let maxAddress: String?

            /// Name of the library.
            public let name: String

            /// Build UUID that uniquely identifies the binary image.
            public let uuid: String

            public enum CodingKeys: String, CodingKey {
                case arch = "arch"
                case isSystem = "is_system"
                case loadAddress = "load_address"
                case maxAddress = "max_address"
                case name = "name"
                case uuid = "uuid"
            }

            /// Description of the binary image (native library; for Android: .so file) loaded or referenced by the process/application.
            ///
            /// - Parameters:
            ///   - arch: CPU architecture from the library.
            ///   - isSystem: Determines if it's a system or user library.
            ///   - loadAddress: Library's load address (hexadecimal).
            ///   - maxAddress: Max value from the library address range (hexadecimal).
            ///   - name: Name of the library.
            ///   - uuid: Build UUID that uniquely identifies the binary image.
            public init(
                arch: String? = nil,
                isSystem: Bool,
                loadAddress: String? = nil,
                maxAddress: String? = nil,
                name: String,
                uuid: String
            ) {
                self.arch = arch
                self.isSystem = isSystem
                self.loadAddress = loadAddress
                self.maxAddress = maxAddress
                self.name = name
                self.uuid = uuid
            }
        }

        /// The specific category of the error. It provides a high-level grouping for different types of errors.
        public enum Category: String, Codable {
            case aNR = "ANR"
            case appHang = "App Hang"
            case exception = "Exception"
            case watchdogTermination = "Watchdog Termination"
            case memoryWarning = "Memory Warning"
            case network = "Network"
        }

        /// Properties for one of the error causes
        public struct Causes: Codable, Equatable {
            /// Error message
            public var message: String

            /// Source of the error
            public let source: Source

            /// Stacktrace of the error
            public var stack: String?

            /// The type of the error
            public let type: String?

            public enum CodingKeys: String, CodingKey {
                case message = "message"
                case source = "source"
                case stack = "stack"
                case type = "type"
            }

            /// Properties for one of the error causes
            ///
            /// - Parameters:
            ///   - message: Error message
            ///   - source: Source of the error
            ///   - stack: Stacktrace of the error
            ///   - type: The type of the error
            public init(
                message: String,
                source: Source,
                stack: String? = nil,
                type: String? = nil
            ) {
                self.message = message
                self.source = source
                self.stack = stack
                self.type = type
            }

            /// Source of the error
            public enum Source: String, Codable {
                case network = "network"
                case source = "source"
                case console = "console"
                case logger = "logger"
                case agent = "agent"
                case webview = "webview"
                case custom = "custom"
                case report = "report"
            }
        }

        /// Content Security Violation properties
        public struct CSP: Codable, Equatable {
            /// In the context of CSP errors, indicates how the violated policy is configured to be treated by the user agent.
            public let disposition: Disposition?

            public enum CodingKeys: String, CodingKey {
                case disposition = "disposition"
            }

            /// Content Security Violation properties
            ///
            /// - Parameters:
            ///   - disposition: In the context of CSP errors, indicates how the violated policy is configured to be treated by the user agent.
            public init(
                disposition: Disposition? = nil
            ) {
                self.disposition = disposition
            }

            /// In the context of CSP errors, indicates how the violated policy is configured to be treated by the user agent.
            public enum Disposition: String, Codable {
                case enforce = "enforce"
                case report = "report"
            }
        }

        /// Whether Exception Replay captured snapshots for this error. A string rather than a boolean, to match the `error.debug_info_captured` span tag that Error Tracking reads for backend errors
        public enum DebugInfoCaptured: String, Codable {
            case `true` = "true"
        }

        /// Whether the error has been handled manually in the source code or not
        public enum Handling: String, Codable {
            case handled = "handled"
            case unhandled = "unhandled"
        }

        /// Platform-specific metadata of the error event.
        public struct Meta: Codable, Equatable {
            /// The CPU architecture of the process that crashed.
            public let codeType: String?

            /// CPU specific information about the exception encoded into 64-bit hexadecimal number preceded by the signal code.
            public let exceptionCodes: String?

            /// The name of the corresponding BSD termination signal. (in case of iOS crash)
            public let exceptionType: String?

            /// A client-generated 16-byte UUID of the incident.
            public let incidentIdentifier: String?

            /// Parent process information.
            public let parentProcess: String?

            /// The location of the executable.
            public let path: String?

            /// The name of the crashed process.
            public let process: String?

            public enum CodingKeys: String, CodingKey {
                case codeType = "code_type"
                case exceptionCodes = "exception_codes"
                case exceptionType = "exception_type"
                case incidentIdentifier = "incident_identifier"
                case parentProcess = "parent_process"
                case path = "path"
                case process = "process"
            }

            /// Platform-specific metadata of the error event.
            ///
            /// - Parameters:
            ///   - codeType: The CPU architecture of the process that crashed.
            ///   - exceptionCodes: CPU specific information about the exception encoded into 64-bit hexadecimal number preceded by the signal code.
            ///   - exceptionType: The name of the corresponding BSD termination signal. (in case of iOS crash)
            ///   - incidentIdentifier: A client-generated 16-byte UUID of the incident.
            ///   - parentProcess: Parent process information.
            ///   - path: The location of the executable.
            ///   - process: The name of the crashed process.
            public init(
                codeType: String? = nil,
                exceptionCodes: String? = nil,
                exceptionType: String? = nil,
                incidentIdentifier: String? = nil,
                parentProcess: String? = nil,
                path: String? = nil,
                process: String? = nil
            ) {
                self.codeType = codeType
                self.exceptionCodes = exceptionCodes
                self.exceptionType = exceptionType
                self.incidentIdentifier = incidentIdentifier
                self.parentProcess = parentProcess
                self.path = path
                self.process = process
            }
        }

        /// Resource properties of the error
        public struct Resource: Codable, Equatable {
            /// GraphQL request parameters
            public var graphql: RUMGraphql?

            /// HTTP method of the resource
            public let method: RUMMethod

            /// The provider for this resource
            public let provider: Provider?

            /// HTTP Status code of the resource
            public let statusCode: Int64

            /// URL of the resource
            public var url: String

            public enum CodingKeys: String, CodingKey {
                case graphql = "graphql"
                case method = "method"
                case provider = "provider"
                case statusCode = "status_code"
                case url = "url"
            }

            /// Resource properties of the error
            ///
            /// - Parameters:
            ///   - graphql: GraphQL request parameters
            ///   - method: HTTP method of the resource
            ///   - provider: The provider for this resource
            ///   - statusCode: HTTP Status code of the resource
            ///   - url: URL of the resource
            public init(
                graphql: RUMGraphql? = nil,
                method: RUMMethod,
                provider: Provider? = nil,
                statusCode: Int64,
                url: String
            ) {
                self.graphql = graphql
                self.method = method
                self.provider = provider
                self.statusCode = statusCode
                self.url = url
            }

            /// The provider for this resource
            public struct Provider: Codable, Equatable {
                /// The domain name of the provider
                public let domain: String?

                /// The user friendly name of the provider
                public let name: String?

                /// The type of provider
                public let type: ProviderType?

                public enum CodingKeys: String, CodingKey {
                    case domain = "domain"
                    case name = "name"
                    case type = "type"
                }

                /// The provider for this resource
                ///
                /// - Parameters:
                ///   - domain: The domain name of the provider
                ///   - name: The user friendly name of the provider
                ///   - type: The type of provider
                public init(
                    domain: String? = nil,
                    name: String? = nil,
                    type: ProviderType? = nil
                ) {
                    self.domain = domain
                    self.name = name
                    self.type = type
                }

                /// The type of provider
                public enum ProviderType: String, Codable {
                    case ad = "ad"
                    case advertising = "advertising"
                    case analytics = "analytics"
                    case cdn = "cdn"
                    case content = "content"
                    case customerSuccess = "customer-success"
                    case firstParty = "first party"
                    case hosting = "hosting"
                    case marketing = "marketing"
                    case other = "other"
                    case social = "social"
                    case tagManager = "tag-manager"
                    case utility = "utility"
                    case video = "video"
                }
            }
        }

        /// Source of the error
        public enum Source: String, Codable {
            case network = "network"
            case source = "source"
            case console = "console"
            case logger = "logger"
            case agent = "agent"
            case webview = "webview"
            case custom = "custom"
            case report = "report"
        }

        /// Source type of the error (the language or platform impacting the error stacktrace format)
        public enum SourceType: String, Codable {
            case android = "android"
            case browser = "browser"
            case browserWasm = "browser+wasm"
            case ios = "ios"
            case reactNative = "react-native"
            case flutter = "flutter"
            case roku = "roku"
            case ndk = "ndk"
            case iosIl2cpp = "ios+il2cpp"
            case ndkIl2cpp = "ndk+il2cpp"
            case windows = "windows"
            case macos = "macos"
            case linux = "linux"
            case maui = "maui"
            case nodejs = "nodejs"
            case unreal = "unreal"
        }

        /// Description of the thread in the process when error happened.
        public struct Threads: Codable, Equatable {
            /// Tells if the thread crashed.
            public let crashed: Bool

            /// Name of the thread (e.g. 'Thread 0').
            public let name: String

            /// Unsymbolicated stack trace of the given thread.
            public let stack: String

            /// Platform-specific state of the thread when its state was captured (CPU registers dump for iOS, thread state enum for Android, etc.).
            public let state: String?

            public enum CodingKeys: String, CodingKey {
                case crashed = "crashed"
                case name = "name"
                case stack = "stack"
                case state = "state"
            }

            /// Description of the thread in the process when error happened.
            ///
            /// - Parameters:
            ///   - crashed: Tells if the thread crashed.
            ///   - name: Name of the thread (e.g. 'Thread 0').
            ///   - stack: Unsymbolicated stack trace of the given thread.
            ///   - state: Platform-specific state of the thread when its state was captured (CPU registers dump for iOS, thread state enum for Android, etc.).
            public init(
                crashed: Bool,
                name: String,
                stack: String,
                state: String? = nil
            ) {
                self.crashed = crashed
                self.name = name
                self.stack = stack
                self.state = state
            }
        }

        /// A WebAssembly module loaded by the application.
        public struct WasmModules: Codable, Equatable {
            /// Build ID used to identify the WebAssembly debug symbols.
            public let buildId: String

            /// Debug information format used to symbolicate the WebAssembly module.
            public let debugInfoType: DebugInfoType?

            /// URL identifying the WebAssembly module.
            public let url: String

            public enum CodingKeys: String, CodingKey {
                case buildId = "build_id"
                case debugInfoType = "debug_info_type"
                case url = "url"
            }

            /// A WebAssembly module loaded by the application.
            ///
            /// - Parameters:
            ///   - buildId: Build ID used to identify the WebAssembly debug symbols.
            ///   - debugInfoType: Debug information format used to symbolicate the WebAssembly module.
            ///   - url: URL identifying the WebAssembly module.
            public init(
                buildId: String,
                debugInfoType: DebugInfoType? = nil,
                url: String
            ) {
                self.buildId = buildId
                self.debugInfoType = debugInfoType
                self.url = url
            }

            /// Debug information format used to symbolicate the WebAssembly module.
            public enum DebugInfoType: String, Codable {
                case dwarf = "dwarf"
                case sourcemap = "sourcemap"
                case unknown = "unknown"
            }
        }
    }

    /// Execution context properties
    public struct ExecutionContext: Codable, Equatable {
        /// UUID of the execution context
        public let id: String

        /// Execution context name
        public var name: String?

        /// Type of the execution context
        public let type: ExecutionContextType

        public enum CodingKeys: String, CodingKey {
            case id = "id"
            case name = "name"
            case type = "type"
        }

        /// Execution context properties
        ///
        /// - Parameters:
        ///   - id: UUID of the execution context
        ///   - name: Execution context name
        ///   - type: Type of the execution context
        public init(
            id: String,
            name: String? = nil,
            type: ExecutionContextType
        ) {
            self.id = id
            self.name = name
            self.type = type
        }

        /// Type of the execution context
        public enum ExecutionContextType: String, Codable {
            case mainProcess = "main-process"
            case rendererProcess = "renderer-process"
            case utilityProcess = "utility-process"
        }
    }

    /// Feature flags properties
    public struct FeatureFlags: Codable, Equatable {
        public var featureFlagsInfo: [String: Encodable]

        /// Feature flags properties
        ///
        /// - Parameters:
        ///   - featureFlagsInfo:
        public init(
            featureFlagsInfo: [String: Encodable]
        ) {
            self.featureFlagsInfo = featureFlagsInfo
        }
    }

    /// Properties of App Hang and ANR errors
    public struct Freeze: Codable, Equatable {
        /// Duration of the main thread freeze (in ns)
        public let duration: Int64

        public enum CodingKeys: String, CodingKey {
            case duration = "duration"
        }

        /// Properties of App Hang and ANR errors
        ///
        /// - Parameters:
        ///   - duration: Duration of the main thread freeze (in ns)
        public init(
            duration: Int64
        ) {
            self.duration = duration
        }
    }

    /// Session properties
    public struct Session: Codable, Equatable {
        /// Whether this session has a replay
        public let hasReplay: Bool?

        /// Whether this session has performance timeseries data
        public let hasTimeseries: Bool?

        /// UUID of the session
        public let id: String

        /// Whether the SDK is initialised on the application's main or a secondary process
        public let isMainProcess: Bool?

        /// Type of the session
        public let type: RUMSessionType

        public enum CodingKeys: String, CodingKey {
            case hasReplay = "has_replay"
            case hasTimeseries = "has_timeseries"
            case id = "id"
            case isMainProcess = "is_main_process"
            case type = "type"
        }

        /// Session properties
        ///
        /// - Parameters:
        ///   - hasReplay: Whether this session has a replay
        ///   - hasTimeseries: Whether this session has performance timeseries data
        ///   - id: UUID of the session
        ///   - isMainProcess: Whether the SDK is initialised on the application's main or a secondary process
        ///   - type: Type of the session
        public init(
            hasReplay: Bool? = nil,
            hasTimeseries: Bool? = nil,
            id: String,
            isMainProcess: Bool? = nil,
            type: RUMSessionType
        ) {
            self.hasReplay = hasReplay
            self.hasTimeseries = hasTimeseries
            self.id = id
            self.isMainProcess = isMainProcess
            self.type = type
        }
    }

    /// The source of this event
    public enum Source: String, Codable {
        case android = "android"
        case ios = "ios"
        case browser = "browser"
        case flutter = "flutter"
        case reactNative = "react-native"
        case roku = "roku"
        case unity = "unity"
        case kotlinMultiplatform = "kotlin-multiplatform"
        case electron = "electron"
        case cpp = "cpp"
        case maui = "maui"
        case unreal = "unreal"
    }

    /// Stream properties
    public struct Stream: Codable, Equatable {
        /// UUID of the stream
        public let id: String

        public enum CodingKeys: String, CodingKey {
            case id = "id"
        }

        /// Stream properties
        ///
        /// - Parameters:
        ///   - id: UUID of the stream
        public init(
            id: String
        ) {
            self.id = id
        }
    }

    /// Tab properties
    public struct TAB: Codable, Equatable {
        /// UUID of the browser tab
        public let id: String

        public enum CodingKeys: String, CodingKey {
            case id = "id"
        }

        /// Tab properties
        ///
        /// - Parameters:
        ///   - id: UUID of the browser tab
        public init(
            id: String
        ) {
            self.id = id
        }
    }

    /// View properties
    public struct View: Codable, Equatable {
        /// UUID of the view
        public let id: String

        /// Is the error starting in the foreground (focus in browser)
        public let inForeground: Bool?

        /// Whether this view was synthetically created to carry view-less events
        public let isFake: Bool?

        /// User defined name of the view
        public var name: String?

        /// URL that linked to the initial view of the page
        public var referrer: String?

        /// URL of the view
        public var url: String

        public enum CodingKeys: String, CodingKey {
            case id = "id"
            case inForeground = "in_foreground"
            case isFake = "is_fake"
            case name = "name"
            case referrer = "referrer"
            case url = "url"
        }

        /// View properties
        ///
        /// - Parameters:
        ///   - id: UUID of the view
        ///   - inForeground: Is the error starting in the foreground (focus in browser)
        ///   - isFake: Whether this view was synthetically created to carry view-less events
        ///   - name: User defined name of the view
        ///   - referrer: URL that linked to the initial view of the page
        ///   - url: URL of the view
        public init(
            id: String,
            inForeground: Bool? = nil,
            isFake: Bool? = nil,
            name: String? = nil,
            referrer: String? = nil,
            url: String
        ) {
            self.id = id
            self.inForeground = inForeground
            self.isFake = isFake
            self.name = name
            self.referrer = referrer
            self.url = url
        }
    }
}

extension RUMErrorEvent.FeatureFlags {
    public func encode(to encoder: Encoder) throws {
        // Encode dynamic properties:
        var dynamicContainer = encoder.container(keyedBy: DynamicCodingKey.self)
        let shouldRecover = encoder.shouldRecoverAttributeFailures
        try featureFlagsInfo.forEach { name, value in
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
        self.featureFlagsInfo = [:]

        try dynamicContainer.allKeys.forEach {
            self.featureFlagsInfo[$0.stringValue] = try dynamicContainer.decode(AnyCodable.self, forKey: $0)
        }
    }

    public static func == (lhs: RUMErrorEvent.FeatureFlags, rhs: RUMErrorEvent.FeatureFlags) -> Bool {
        lhs.featureFlagsInfo.dd == rhs.featureFlagsInfo.dd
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

/// GraphQL request parameters
public struct RUMGraphql: Codable, Equatable {
    /// Number of GraphQL errors in the response
    public let errorCount: Int64?

    /// Array of GraphQL errors from the response
    public let errors: [Errors]?

    /// Name of the GraphQL operation
    public let operationName: String?

    /// Type of the GraphQL operation
    public let operationType: OperationType?

    /// Content of the GraphQL operation
    public var payload: String?

    /// String representation of the operation variables
    public var variables: String?

    public enum CodingKeys: String, CodingKey {
        case errorCount = "error_count"
        case errors = "errors"
        case operationName = "operationName"
        case operationType = "operationType"
        case payload = "payload"
        case variables = "variables"
    }

    /// GraphQL request parameters
    ///
    /// - Parameters:
    ///   - errorCount: Number of GraphQL errors in the response
    ///   - errors: Array of GraphQL errors from the response
    ///   - operationName: Name of the GraphQL operation
    ///   - operationType: Type of the GraphQL operation
    ///   - payload: Content of the GraphQL operation
    ///   - variables: String representation of the operation variables
    public init(
        errorCount: Int64? = nil,
        errors: [Errors]? = nil,
        operationName: String? = nil,
        operationType: OperationType? = nil,
        payload: String? = nil,
        variables: String? = nil
    ) {
        self.errorCount = errorCount
        self.errors = errors
        self.operationName = operationName
        self.operationType = operationType
        self.payload = payload
        self.variables = variables
    }

    /// GraphQL error details
    public struct Errors: Codable, Equatable {
        /// Error code (used by some providers)
        public let code: String?

        /// Array of error locations in the GraphQL query
        public let locations: [Locations]?

        /// Error message
        public let message: String

        /// Path to the field that caused the error
        public let path: [Path]?

        public enum CodingKeys: String, CodingKey {
            case code = "code"
            case locations = "locations"
            case message = "message"
            case path = "path"
        }

        /// GraphQL error details
        ///
        /// - Parameters:
        ///   - code: Error code (used by some providers)
        ///   - locations: Array of error locations in the GraphQL query
        ///   - message: Error message
        ///   - path: Path to the field that caused the error
        public init(
            code: String? = nil,
            locations: [Locations]? = nil,
            message: String,
            path: [Path]? = nil
        ) {
            self.code = code
            self.locations = locations
            self.message = message
            self.path = path
        }

        /// Error location
        public struct Locations: Codable, Equatable {
            /// Column number where the error occurred
            public let column: Int64

            /// Line number where the error occurred
            public let line: Int64

            public enum CodingKeys: String, CodingKey {
                case column = "column"
                case line = "line"
            }

            /// Error location
            ///
            /// - Parameters:
            ///   - column: Column number where the error occurred
            ///   - line: Line number where the error occurred
            public init(
                column: Int64,
                line: Int64
            ) {
                self.column = column
                self.line = line
            }
        }

        public enum Path: Codable, Equatable {
            case string(value: String)
            case integer(value: Int64)

            // MARK: - Codable

            public func encode(to encoder: Encoder) throws {
                // Encode only the associated value, without encoding enum case
                var container = encoder.singleValueContainer()

                switch self {
                case .string(let value):
                    try container.encode(value)
                case .integer(let value):
                    try container.encode(value)
                }
            }

            public init(from decoder: Decoder) throws {
                // Decode enum case from associated value
                let container = try decoder.singleValueContainer()

                if let value = try? container.decode(String.self) {
                    self = .string(value: value)
                    return
                }
                if let value = try? container.decode(Int64.self) {
                    self = .integer(value: value)
                    return
                }
                let error = DecodingError.Context(
                    codingPath: container.codingPath,
                    debugDescription: """
                    Failed to decode `Path`.
                    Ran out of possibilities when trying to decode the value of associated type.
                    """
                )
                throw DecodingError.typeMismatch(Path.self, error)
            }
        }
    }

    /// Type of the GraphQL operation
    public enum OperationType: String, Codable {
        case query = "query"
        case mutation = "mutation"
        case subscription = "subscription"
    }
}

/// Schema of all properties of a Long Task event
public struct RUMLongTaskEvent: RUMDataModel, Equatable {
    /// Internal properties
    public let dd: DD

    /// Account properties
    public var account: RUMAccount?

    /// Action properties
    public let action: Action?

    /// Application properties
    public let application: Application

    /// Generated unique ID of the application build. Unlike version or build_version this field is not meant to be coming from the user, but rather generated by the tooling for each build.
    public let buildId: String?

    /// The build version for this application
    public let buildVersion: String?

    /// CI Visibility properties
    public let ciTest: RUMCITest?

    /// Device connectivity properties
    public let connectivity: RUMConnectivity?

    /// View Container properties (view wrapping the current view)
    public let container: Container?

    /// User provided context
    public var context: RUMEventAttributes?

    /// Start of the event in ms from epoch
    public let date: Int64

    /// Tags of the event in key:value format, separated by commas (e.g. 'env:prod,version:1.2.3')
    public let ddtags: String?

    /// Device properties
    public let device: Device?

    /// Display properties
    public let display: Display?

    /// Execution context properties
    public var executionContext: ExecutionContext?

    /// Long Task properties
    public let longTask: LongTask

    /// Operating system properties
    public let os: OperatingSystem?

    /// The service name for this application
    public let service: String?

    /// Session properties
    public let session: Session

    /// The source of this event
    public let source: Source?

    /// Stream properties
    public let stream: Stream?

    /// Synthetics properties
    public var synthetics: RUMSyntheticsTest?

    /// Tab properties
    public let tab: TAB?

    /// RUM event type
    public let type: String = "long_task"

    /// User properties
    public var usr: RUMUser?

    /// The version for this application
    public let version: String?

    /// View properties
    public var view: View

    public enum CodingKeys: String, CodingKey {
        case dd = "_dd"
        case account = "account"
        case action = "action"
        case application = "application"
        case buildId = "build_id"
        case buildVersion = "build_version"
        case ciTest = "ci_test"
        case connectivity = "connectivity"
        case container = "container"
        case context = "context"
        case date = "date"
        case ddtags = "ddtags"
        case device = "device"
        case display = "display"
        case executionContext = "execution_context"
        case longTask = "long_task"
        case os = "os"
        case service = "service"
        case session = "session"
        case source = "source"
        case stream = "stream"
        case synthetics = "synthetics"
        case tab = "tab"
        case type = "type"
        case usr = "usr"
        case version = "version"
        case view = "view"
    }

    /// Schema of all properties of a Long Task event
    ///
    /// - Parameters:
    ///   - dd: Internal properties
    ///   - account: Account properties
    ///   - action: Action properties
    ///   - application: Application properties
    ///   - buildId: Generated unique ID of the application build. Unlike version or build_version this field is not meant to be coming from the user, but rather generated by the tooling for each build.
    ///   - buildVersion: The build version for this application
    ///   - ciTest: CI Visibility properties
    ///   - connectivity: Device connectivity properties
    ///   - container: View Container properties (view wrapping the current view)
    ///   - context: User provided context
    ///   - date: Start of the event in ms from epoch
    ///   - ddtags: Tags of the event in key:value format, separated by commas (e.g. 'env:prod,version:1.2.3')
    ///   - device: Device properties
    ///   - display: Display properties
    ///   - executionContext: Execution context properties
    ///   - longTask: Long Task properties
    ///   - os: Operating system properties
    ///   - service: The service name for this application
    ///   - session: Session properties
    ///   - source: The source of this event
    ///   - stream: Stream properties
    ///   - synthetics: Synthetics properties
    ///   - tab: Tab properties
    ///   - usr: User properties
    ///   - version: The version for this application
    ///   - view: View properties
    public init(
        dd: DD,
        account: RUMAccount? = nil,
        action: Action? = nil,
        application: Application,
        buildId: String? = nil,
        buildVersion: String? = nil,
        ciTest: RUMCITest? = nil,
        connectivity: RUMConnectivity? = nil,
        container: Container? = nil,
        context: RUMEventAttributes? = nil,
        date: Int64,
        ddtags: String? = nil,
        device: Device? = nil,
        display: Display? = nil,
        executionContext: ExecutionContext? = nil,
        longTask: LongTask,
        os: OperatingSystem? = nil,
        service: String? = nil,
        session: Session,
        source: Source? = nil,
        stream: Stream? = nil,
        synthetics: RUMSyntheticsTest? = nil,
        tab: TAB? = nil,
        usr: RUMUser? = nil,
        version: String? = nil,
        view: View
    ) {
        self.dd = dd
        self.account = account
        self.action = action
        self.application = application
        self.buildId = buildId
        self.buildVersion = buildVersion
        self.ciTest = ciTest
        self.connectivity = connectivity
        self.container = container
        self.context = context
        self.date = date
        self.ddtags = ddtags
        self.device = device
        self.display = display
        self.executionContext = executionContext
        self.longTask = longTask
        self.os = os
        self.service = service
        self.session = session
        self.source = source
        self.stream = stream
        self.synthetics = synthetics
        self.tab = tab
        self.usr = usr
        self.version = version
        self.view = view
    }

    /// Internal properties
    public struct DD: Codable, Equatable {
        /// Browser SDK version
        public let browserSdkVersion: String?

        /// Subset of the SDK configuration options in use during its execution
        public let configuration: Configuration?

        /// Mapping of source file URLs to their debug IDs for source map deobfuscation
        public let debugIds: [DebugIds]?

        /// Whether the long task should be discarded or indexed
        public let discarded: Bool?

        /// Version of the RUM event format
        public let formatVersion: Int64 = 2

        /// Profiling context
        public let profiling: DDProfiling?

        /// SDK name (e.g. 'logs', 'rum', 'rum-slim', etc.)
        public let sdkName: String?

        /// Session-related internal properties
        public let session: Session?

        public enum CodingKeys: String, CodingKey {
            case browserSdkVersion = "browser_sdk_version"
            case configuration = "configuration"
            case debugIds = "debug_ids"
            case discarded = "discarded"
            case formatVersion = "format_version"
            case profiling = "profiling"
            case sdkName = "sdk_name"
            case session = "session"
        }

        /// Internal properties
        ///
        /// - Parameters:
        ///   - browserSdkVersion: Browser SDK version
        ///   - configuration: Subset of the SDK configuration options in use during its execution
        ///   - debugIds: Mapping of source file URLs to their debug IDs for source map deobfuscation
        ///   - discarded: Whether the long task should be discarded or indexed
        ///   - profiling: Profiling context
        ///   - sdkName: SDK name (e.g. 'logs', 'rum', 'rum-slim', etc.)
        ///   - session: Session-related internal properties
        public init(
            browserSdkVersion: String? = nil,
            configuration: Configuration? = nil,
            debugIds: [DebugIds]? = nil,
            discarded: Bool? = nil,
            profiling: DDProfiling? = nil,
            sdkName: String? = nil,
            session: Session? = nil
        ) {
            self.browserSdkVersion = browserSdkVersion
            self.configuration = configuration
            self.debugIds = debugIds
            self.discarded = discarded
            self.profiling = profiling
            self.sdkName = sdkName
            self.session = session
        }

        /// Subset of the SDK configuration options in use during its execution
        public struct Configuration: Codable, Equatable {
            /// The percentage of sessions profiled
            public let profilingSampleRate: Double?

            /// Session Replay experimental features enabled in the SDK configuration
            public let sessionReplayExperimentalFeatures: [String]?

            /// The percentage of sessions with RUM & Session Replay pricing tracked
            public let sessionReplaySampleRate: Double?

            /// The percentage of sessions tracked
            public let sessionSampleRate: Double

            /// The percentage of sessions with traced resources
            public let traceSampleRate: Double?

            public enum CodingKeys: String, CodingKey {
                case profilingSampleRate = "profiling_sample_rate"
                case sessionReplayExperimentalFeatures = "session_replay_experimental_features"
                case sessionReplaySampleRate = "session_replay_sample_rate"
                case sessionSampleRate = "session_sample_rate"
                case traceSampleRate = "trace_sample_rate"
            }

            /// Subset of the SDK configuration options in use during its execution
            ///
            /// - Parameters:
            ///   - profilingSampleRate: The percentage of sessions profiled
            ///   - sessionReplayExperimentalFeatures: Session Replay experimental features enabled in the SDK configuration
            ///   - sessionReplaySampleRate: The percentage of sessions with RUM & Session Replay pricing tracked
            ///   - sessionSampleRate: The percentage of sessions tracked
            ///   - traceSampleRate: The percentage of sessions with traced resources
            public init(
                profilingSampleRate: Double? = nil,
                sessionReplayExperimentalFeatures: [String]? = nil,
                sessionReplaySampleRate: Double? = nil,
                sessionSampleRate: Double,
                traceSampleRate: Double? = nil
            ) {
                self.profilingSampleRate = profilingSampleRate
                self.sessionReplayExperimentalFeatures = sessionReplayExperimentalFeatures
                self.sessionReplaySampleRate = sessionReplaySampleRate
                self.sessionSampleRate = sessionSampleRate
                self.traceSampleRate = traceSampleRate
            }
        }

        /// Association between a source file URL and its debug ID
        public struct DebugIds: Codable, Equatable {
            /// Debug ID (UUID) for the source file
            public let id: String

            /// URL of the source file
            public let url: String

            public enum CodingKeys: String, CodingKey {
                case id = "id"
                case url = "url"
            }

            /// Association between a source file URL and its debug ID
            ///
            /// - Parameters:
            ///   - id: Debug ID (UUID) for the source file
            ///   - url: URL of the source file
            public init(
                id: String,
                url: String
            ) {
                self.id = id
                self.url = url
            }
        }

        /// Session-related internal properties
        public struct Session: Codable, Equatable {
            /// Session plan: 1 is the plan without replay, 2 is the plan with replay (deprecated)
            public let plan: Plan?

            /// The precondition that led to the creation of the session
            public let sessionPrecondition: RUMSessionPrecondition?

            public enum CodingKeys: String, CodingKey {
                case plan = "plan"
                case sessionPrecondition = "session_precondition"
            }

            /// Session-related internal properties
            ///
            /// - Parameters:
            ///   - plan: Session plan: 1 is the plan without replay, 2 is the plan with replay (deprecated)
            ///   - sessionPrecondition: The precondition that led to the creation of the session
            public init(
                plan: Plan? = nil,
                sessionPrecondition: RUMSessionPrecondition? = nil
            ) {
                self.plan = plan
                self.sessionPrecondition = sessionPrecondition
            }

            /// Session plan: 1 is the plan without replay, 2 is the plan with replay (deprecated)
            public enum Plan: Int, Codable {
                case plan1 = 1
                case plan2 = 2
            }
        }
    }

    /// Action properties
    public struct Action: Codable, Equatable {
        /// UUID of the action
        public let id: RUMActionID

        public enum CodingKeys: String, CodingKey {
            case id = "id"
        }

        /// Action properties
        ///
        /// - Parameters:
        ///   - id: UUID of the action
        public init(
            id: RUMActionID
        ) {
            self.id = id
        }
    }

    /// Application properties
    public struct Application: Codable, Equatable {
        /// The user's current locale as a language tag (language + region), computed from their preferences and the app's supported languages, e.g. 'es-FR'.
        public let currentLocale: String?

        /// UUID of the application
        public let id: String

        public enum CodingKeys: String, CodingKey {
            case currentLocale = "current_locale"
            case id = "id"
        }

        /// Application properties
        ///
        /// - Parameters:
        ///   - currentLocale: The user's current locale as a language tag (language + region), computed from their preferences and the app's supported languages, e.g. 'es-FR'.
        ///   - id: UUID of the application
        public init(
            currentLocale: String? = nil,
            id: String
        ) {
            self.currentLocale = currentLocale
            self.id = id
        }
    }

    /// View Container properties (view wrapping the current view)
    public struct Container: Codable, Equatable {
        /// Source of the parent view
        public let source: Source

        /// Attributes of the view's container
        public let view: View

        public enum CodingKeys: String, CodingKey {
            case source = "source"
            case view = "view"
        }

        /// View Container properties (view wrapping the current view)
        ///
        /// - Parameters:
        ///   - source: Source of the parent view
        ///   - view: Attributes of the view's container
        public init(
            source: Source,
            view: View
        ) {
            self.source = source
            self.view = view
        }

        /// Source of the parent view
        public enum Source: String, Codable {
            case android = "android"
            case ios = "ios"
            case browser = "browser"
            case flutter = "flutter"
            case reactNative = "react-native"
            case roku = "roku"
            case unity = "unity"
            case kotlinMultiplatform = "kotlin-multiplatform"
            case electron = "electron"
            case cpp = "cpp"
            case maui = "maui"
            case unreal = "unreal"
        }

        /// Attributes of the view's container
        public struct View: Codable, Equatable {
            /// ID of the parent view
            public let id: String

            public enum CodingKeys: String, CodingKey {
                case id = "id"
            }

            /// Attributes of the view's container
            ///
            /// - Parameters:
            ///   - id: ID of the parent view
            public init(
                id: String
            ) {
                self.id = id
            }
        }
    }

    /// Display properties
    public struct Display: Codable, Equatable {
        /// The viewport represents the rectangular area that is currently being viewed. Content outside the viewport is not visible onscreen until scrolled into view.
        public let viewport: Viewport?

        public enum CodingKeys: String, CodingKey {
            case viewport = "viewport"
        }

        /// Display properties
        ///
        /// - Parameters:
        ///   - viewport: The viewport represents the rectangular area that is currently being viewed. Content outside the viewport is not visible onscreen until scrolled into view.
        public init(
            viewport: Viewport? = nil
        ) {
            self.viewport = viewport
        }

        /// The viewport represents the rectangular area that is currently being viewed. Content outside the viewport is not visible onscreen until scrolled into view.
        public struct Viewport: Codable, Equatable {
            /// Height of the viewport (in pixels)
            public let height: Double

            /// Width of the viewport (in pixels)
            public let width: Double

            public enum CodingKeys: String, CodingKey {
                case height = "height"
                case width = "width"
            }

            /// The viewport represents the rectangular area that is currently being viewed. Content outside the viewport is not visible onscreen until scrolled into view.
            ///
            /// - Parameters:
            ///   - height: Height of the viewport (in pixels)
            ///   - width: Width of the viewport (in pixels)
            public init(
                height: Double,
                width: Double
            ) {
                self.height = height
                self.width = width
            }
        }
    }

    /// Execution context properties
    public struct ExecutionContext: Codable, Equatable {
        /// UUID of the execution context
        public let id: String

        /// Execution context name
        public var name: String?

        /// Type of the execution context
        public let type: ExecutionContextType

        public enum CodingKeys: String, CodingKey {
            case id = "id"
            case name = "name"
            case type = "type"
        }

        /// Execution context properties
        ///
        /// - Parameters:
        ///   - id: UUID of the execution context
        ///   - name: Execution context name
        ///   - type: Type of the execution context
        public init(
            id: String,
            name: String? = nil,
            type: ExecutionContextType
        ) {
            self.id = id
            self.name = name
            self.type = type
        }

        /// Type of the execution context
        public enum ExecutionContextType: String, Codable {
            case mainProcess = "main-process"
            case rendererProcess = "renderer-process"
            case utilityProcess = "utility-process"
        }
    }

    /// Long Task properties
    public struct LongTask: Codable, Equatable {
        /// Duration in ns for which the animation frame was being blocked
        public let blockingDuration: Int64?

        /// Duration in ns of the long task or long animation frame
        public let duration: Int64

        /// Type of the event: long task or long animation frame
        public let entryType: EntryType?

        /// Time difference (in ns) between the timeOrigin and the start time of of the first UI event (mouse/keyboard and so on) to be handled during the course of this frame
        public let firstUiEventTimestamp: Double?

        /// UUID of the long task or long animation frame
        public let id: String?

        /// Whether this long task is considered a frozen frame
        public let isFrozenFrame: Bool?

        /// Time difference (in ns) between the timeOrigin and the start time of the rendering cycle, which includes requestAnimationFrame callbacks, style and layout calculation, resize observer and intersection observer callbacks
        public let renderStart: Double?

        /// A list of long scripts that were executed over the course of the long frame
        public let scripts: [Scripts]?

        /// Start time of the long animation frame
        public let startTime: Double?

        /// Time difference (in ns) between the timeOrigin and the start time of the time period spent in style and layout calculations
        public let styleAndLayoutStart: Double?

        public enum CodingKeys: String, CodingKey {
            case blockingDuration = "blocking_duration"
            case duration = "duration"
            case entryType = "entry_type"
            case firstUiEventTimestamp = "first_ui_event_timestamp"
            case id = "id"
            case isFrozenFrame = "is_frozen_frame"
            case renderStart = "render_start"
            case scripts = "scripts"
            case startTime = "start_time"
            case styleAndLayoutStart = "style_and_layout_start"
        }

        /// Long Task properties
        ///
        /// - Parameters:
        ///   - blockingDuration: Duration in ns for which the animation frame was being blocked
        ///   - duration: Duration in ns of the long task or long animation frame
        ///   - entryType: Type of the event: long task or long animation frame
        ///   - firstUiEventTimestamp: Time difference (in ns) between the timeOrigin and the start time of of the first UI event (mouse/keyboard and so on) to be handled during the course of this frame
        ///   - id: UUID of the long task or long animation frame
        ///   - isFrozenFrame: Whether this long task is considered a frozen frame
        ///   - renderStart: Time difference (in ns) between the timeOrigin and the start time of the rendering cycle, which includes requestAnimationFrame callbacks, style and layout calculation, resize observer and intersection observer callbacks
        ///   - scripts: A list of long scripts that were executed over the course of the long frame
        ///   - startTime: Start time of the long animation frame
        ///   - styleAndLayoutStart: Time difference (in ns) between the timeOrigin and the start time of the time period spent in style and layout calculations
        public init(
            blockingDuration: Int64? = nil,
            duration: Int64,
            entryType: EntryType? = nil,
            firstUiEventTimestamp: Double? = nil,
            id: String? = nil,
            isFrozenFrame: Bool? = nil,
            renderStart: Double? = nil,
            scripts: [Scripts]? = nil,
            startTime: Double? = nil,
            styleAndLayoutStart: Double? = nil
        ) {
            self.blockingDuration = blockingDuration
            self.duration = duration
            self.entryType = entryType
            self.firstUiEventTimestamp = firstUiEventTimestamp
            self.id = id
            self.isFrozenFrame = isFrozenFrame
            self.renderStart = renderStart
            self.scripts = scripts
            self.startTime = startTime
            self.styleAndLayoutStart = styleAndLayoutStart
        }

        /// Type of the event: long task or long animation frame
        public enum EntryType: String, Codable {
            case longTask = "long-task"
            case longAnimationFrame = "long-animation-frame"
        }

        public struct Scripts: Codable, Equatable {
            /// Duration in ns between startTime and when the subsequent microtask queue has finished processing
            public let duration: Int64?

            /// Time after compilation
            public let executionStart: Double?

            /// Duration in ns of the the total time spent processing forced layout and style inside this function
            public let forcedStyleAndLayoutDuration: Int64?

            /// Information about the invoker of the script
            public let invoker: String?

            /// Type of the invoker of the script
            public let invokerType: InvokerType?

            /// Duration in ns of the total time spent in 'pausing' synchronous operations (alert, synchronous XHR)
            public let pauseDuration: Int64?

            /// The script character position where available (or -1 if not found)
            public let sourceCharPosition: Int64?

            /// The script function name where available (or empty if not found)
            public let sourceFunctionName: String?

            /// The script resource name where available (or empty if not found)
            public let sourceUrl: String?

            /// Time the entry function was invoked
            public let startTime: Double?

            /// The container (the top-level document, or an <iframe>) the long animation frame occurred in
            public let windowAttribution: String?

            public enum CodingKeys: String, CodingKey {
                case duration = "duration"
                case executionStart = "execution_start"
                case forcedStyleAndLayoutDuration = "forced_style_and_layout_duration"
                case invoker = "invoker"
                case invokerType = "invoker_type"
                case pauseDuration = "pause_duration"
                case sourceCharPosition = "source_char_position"
                case sourceFunctionName = "source_function_name"
                case sourceUrl = "source_url"
                case startTime = "start_time"
                case windowAttribution = "window_attribution"
            }

            ///
            /// - Parameters:
            ///   - duration: Duration in ns between startTime and when the subsequent microtask queue has finished processing
            ///   - executionStart: Time after compilation
            ///   - forcedStyleAndLayoutDuration: Duration in ns of the the total time spent processing forced layout and style inside this function
            ///   - invoker: Information about the invoker of the script
            ///   - invokerType: Type of the invoker of the script
            ///   - pauseDuration: Duration in ns of the total time spent in 'pausing' synchronous operations (alert, synchronous XHR)
            ///   - sourceCharPosition: The script character position where available (or -1 if not found)
            ///   - sourceFunctionName: The script function name where available (or empty if not found)
            ///   - sourceUrl: The script resource name where available (or empty if not found)
            ///   - startTime: Time the entry function was invoked
            ///   - windowAttribution: The container (the top-level document, or an <iframe>) the long animation frame occurred in
            public init(
                duration: Int64? = nil,
                executionStart: Double? = nil,
                forcedStyleAndLayoutDuration: Int64? = nil,
                invoker: String? = nil,
                invokerType: InvokerType? = nil,
                pauseDuration: Int64? = nil,
                sourceCharPosition: Int64? = nil,
                sourceFunctionName: String? = nil,
                sourceUrl: String? = nil,
                startTime: Double? = nil,
                windowAttribution: String? = nil
            ) {
                self.duration = duration
                self.executionStart = executionStart
                self.forcedStyleAndLayoutDuration = forcedStyleAndLayoutDuration
                self.invoker = invoker
                self.invokerType = invokerType
                self.pauseDuration = pauseDuration
                self.sourceCharPosition = sourceCharPosition
                self.sourceFunctionName = sourceFunctionName
                self.sourceUrl = sourceUrl
                self.startTime = startTime
                self.windowAttribution = windowAttribution
            }

            /// Type of the invoker of the script
            public enum InvokerType: String, Codable {
                case userCallback = "user-callback"
                case eventListener = "event-listener"
                case resolvePromise = "resolve-promise"
                case rejectPromise = "reject-promise"
                case classicScript = "classic-script"
                case moduleScript = "module-script"
            }
        }
    }

    /// Session properties
    public struct Session: Codable, Equatable {
        /// Whether this session has a replay
        public let hasReplay: Bool?

        /// Whether this session has performance timeseries data
        public let hasTimeseries: Bool?

        /// UUID of the session
        public let id: String

        /// Whether the SDK is initialised on the application's main or a secondary process
        public let isMainProcess: Bool?

        /// Type of the session
        public let type: RUMSessionType

        public enum CodingKeys: String, CodingKey {
            case hasReplay = "has_replay"
            case hasTimeseries = "has_timeseries"
            case id = "id"
            case isMainProcess = "is_main_process"
            case type = "type"
        }

        /// Session properties
        ///
        /// - Parameters:
        ///   - hasReplay: Whether this session has a replay
        ///   - hasTimeseries: Whether this session has performance timeseries data
        ///   - id: UUID of the session
        ///   - isMainProcess: Whether the SDK is initialised on the application's main or a secondary process
        ///   - type: Type of the session
        public init(
            hasReplay: Bool? = nil,
            hasTimeseries: Bool? = nil,
            id: String,
            isMainProcess: Bool? = nil,
            type: RUMSessionType
        ) {
            self.hasReplay = hasReplay
            self.hasTimeseries = hasTimeseries
            self.id = id
            self.isMainProcess = isMainProcess
            self.type = type
        }
    }

    /// The source of this event
    public enum Source: String, Codable {
        case android = "android"
        case ios = "ios"
        case browser = "browser"
        case flutter = "flutter"
        case reactNative = "react-native"
        case roku = "roku"
        case unity = "unity"
        case kotlinMultiplatform = "kotlin-multiplatform"
        case electron = "electron"
        case cpp = "cpp"
        case maui = "maui"
        case unreal = "unreal"
    }

    /// Stream properties
    public struct Stream: Codable, Equatable {
        /// UUID of the stream
        public let id: String

        public enum CodingKeys: String, CodingKey {
            case id = "id"
        }

        /// Stream properties
        ///
        /// - Parameters:
        ///   - id: UUID of the stream
        public init(
            id: String
        ) {
            self.id = id
        }
    }

    /// Tab properties
    public struct TAB: Codable, Equatable {
        /// UUID of the browser tab
        public let id: String

        public enum CodingKeys: String, CodingKey {
            case id = "id"
        }

        /// Tab properties
        ///
        /// - Parameters:
        ///   - id: UUID of the browser tab
        public init(
            id: String
        ) {
            self.id = id
        }
    }

    /// View properties
    public struct View: Codable, Equatable {
        /// UUID of the view
        public let id: String

        /// Whether this view was synthetically created to carry view-less events
        public let isFake: Bool?

        /// User defined name of the view
        public var name: String?

        /// URL that linked to the initial view of the page
        public var referrer: String?

        /// URL of the view
        public var url: String

        public enum CodingKeys: String, CodingKey {
            case id = "id"
            case isFake = "is_fake"
            case name = "name"
            case referrer = "referrer"
            case url = "url"
        }

        /// View properties
        ///
        /// - Parameters:
        ///   - id: UUID of the view
        ///   - isFake: Whether this view was synthetically created to carry view-less events
        ///   - name: User defined name of the view
        ///   - referrer: URL that linked to the initial view of the page
        ///   - url: URL of the view
        public init(
            id: String,
            isFake: Bool? = nil,
            name: String? = nil,
            referrer: String? = nil,
            url: String
        ) {
            self.id = id
            self.isFake = isFake
            self.name = name
            self.referrer = referrer
            self.url = url
        }
    }
}

/// HTTP method of the resource
public enum RUMMethod: String, Codable {
    case post = "POST"
    case get = "GET"
    case head = "HEAD"
    case put = "PUT"
    case delete = "DELETE"
    case patch = "PATCH"
    case trace = "TRACE"
    case options = "OPTIONS"
    case connect = "CONNECT"
}

/// Schema of all properties of a Resource event
public struct RUMResourceEvent: RUMDataModel, Equatable {
    /// Internal properties
    public let dd: DD

    /// Account properties
    public var account: RUMAccount?

    /// Action properties
    public let action: Action?

    /// Application properties
    public let application: Application

    /// Generated unique ID of the application build. Unlike version or build_version this field is not meant to be coming from the user, but rather generated by the tooling for each build.
    public let buildId: String?

    /// The build version for this application
    public let buildVersion: String?

    /// CI Visibility properties
    public let ciTest: RUMCITest?

    /// Device connectivity properties
    public let connectivity: RUMConnectivity?

    /// View Container properties (view wrapping the current view)
    public let container: Container?

    /// User provided context
    public var context: RUMEventAttributes?

    /// Start of the event in ms from epoch
    public let date: Int64

    /// Tags of the event in key:value format, separated by commas (e.g. 'env:prod,version:1.2.3')
    public let ddtags: String?

    /// Device properties
    public let device: Device?

    /// Display properties
    public let display: Display?

    /// Execution context properties
    public var executionContext: ExecutionContext?

    /// Operating system properties
    public let os: OperatingSystem?

    /// Resource properties
    public var resource: Resource

    /// The service name for this application
    public let service: String?

    /// Session properties
    public let session: Session

    /// The source of this event
    public let source: Source?

    /// Stream properties
    public let stream: Stream?

    /// Synthetics properties
    public var synthetics: RUMSyntheticsTest?

    /// Tab properties
    public let tab: TAB?

    /// RUM event type
    public let type: String = "resource"

    /// User properties
    public var usr: RUMUser?

    /// The version for this application
    public let version: String?

    /// View properties
    public var view: View

    public enum CodingKeys: String, CodingKey {
        case dd = "_dd"
        case account = "account"
        case action = "action"
        case application = "application"
        case buildId = "build_id"
        case buildVersion = "build_version"
        case ciTest = "ci_test"
        case connectivity = "connectivity"
        case container = "container"
        case context = "context"
        case date = "date"
        case ddtags = "ddtags"
        case device = "device"
        case display = "display"
        case executionContext = "execution_context"
        case os = "os"
        case resource = "resource"
        case service = "service"
        case session = "session"
        case source = "source"
        case stream = "stream"
        case synthetics = "synthetics"
        case tab = "tab"
        case type = "type"
        case usr = "usr"
        case version = "version"
        case view = "view"
    }

    /// Schema of all properties of a Resource event
    ///
    /// - Parameters:
    ///   - dd: Internal properties
    ///   - account: Account properties
    ///   - action: Action properties
    ///   - application: Application properties
    ///   - buildId: Generated unique ID of the application build. Unlike version or build_version this field is not meant to be coming from the user, but rather generated by the tooling for each build.
    ///   - buildVersion: The build version for this application
    ///   - ciTest: CI Visibility properties
    ///   - connectivity: Device connectivity properties
    ///   - container: View Container properties (view wrapping the current view)
    ///   - context: User provided context
    ///   - date: Start of the event in ms from epoch
    ///   - ddtags: Tags of the event in key:value format, separated by commas (e.g. 'env:prod,version:1.2.3')
    ///   - device: Device properties
    ///   - display: Display properties
    ///   - executionContext: Execution context properties
    ///   - os: Operating system properties
    ///   - resource: Resource properties
    ///   - service: The service name for this application
    ///   - session: Session properties
    ///   - source: The source of this event
    ///   - stream: Stream properties
    ///   - synthetics: Synthetics properties
    ///   - tab: Tab properties
    ///   - usr: User properties
    ///   - version: The version for this application
    ///   - view: View properties
    public init(
        dd: DD,
        account: RUMAccount? = nil,
        action: Action? = nil,
        application: Application,
        buildId: String? = nil,
        buildVersion: String? = nil,
        ciTest: RUMCITest? = nil,
        connectivity: RUMConnectivity? = nil,
        container: Container? = nil,
        context: RUMEventAttributes? = nil,
        date: Int64,
        ddtags: String? = nil,
        device: Device? = nil,
        display: Display? = nil,
        executionContext: ExecutionContext? = nil,
        os: OperatingSystem? = nil,
        resource: Resource,
        service: String? = nil,
        session: Session,
        source: Source? = nil,
        stream: Stream? = nil,
        synthetics: RUMSyntheticsTest? = nil,
        tab: TAB? = nil,
        usr: RUMUser? = nil,
        version: String? = nil,
        view: View
    ) {
        self.dd = dd
        self.account = account
        self.action = action
        self.application = application
        self.buildId = buildId
        self.buildVersion = buildVersion
        self.ciTest = ciTest
        self.connectivity = connectivity
        self.container = container
        self.context = context
        self.date = date
        self.ddtags = ddtags
        self.device = device
        self.display = display
        self.executionContext = executionContext
        self.os = os
        self.resource = resource
        self.service = service
        self.session = session
        self.source = source
        self.stream = stream
        self.synthetics = synthetics
        self.tab = tab
        self.usr = usr
        self.version = version
        self.view = view
    }

    /// Internal properties
    public struct DD: Codable, Equatable {
        /// Browser SDK version
        public let browserSdkVersion: String?

        /// Subset of the SDK configuration options in use during its execution
        public let configuration: Configuration?

        /// Whether the resource should be discarded or indexed
        public let discarded: Bool?

        /// Version of the RUM event format
        public let formatVersion: Int64 = 2

        /// parent span identifier in decimal format
        public let parentSpanId: String?

        /// trace sample rate in decimal format
        public let rulePsr: Double?

        /// SDK name (e.g. 'logs', 'rum', 'rum-slim', etc.)
        public let sdkName: String?

        /// Session-related internal properties
        public let session: Session?

        /// span identifier in decimal format
        public let spanId: String?

        /// trace identifier, either a 64 bit decimal number or a 128 bit hexadecimal number padded with 0s
        public let traceId: String?

        public enum CodingKeys: String, CodingKey {
            case browserSdkVersion = "browser_sdk_version"
            case configuration = "configuration"
            case discarded = "discarded"
            case formatVersion = "format_version"
            case parentSpanId = "parent_span_id"
            case rulePsr = "rule_psr"
            case sdkName = "sdk_name"
            case session = "session"
            case spanId = "span_id"
            case traceId = "trace_id"
        }

        /// Internal properties
        ///
        /// - Parameters:
        ///   - browserSdkVersion: Browser SDK version
        ///   - configuration: Subset of the SDK configuration options in use during its execution
        ///   - discarded: Whether the resource should be discarded or indexed
        ///   - parentSpanId: parent span identifier in decimal format
        ///   - rulePsr: trace sample rate in decimal format
        ///   - sdkName: SDK name (e.g. 'logs', 'rum', 'rum-slim', etc.)
        ///   - session: Session-related internal properties
        ///   - spanId: span identifier in decimal format
        ///   - traceId: trace identifier, either a 64 bit decimal number or a 128 bit hexadecimal number padded with 0s
        public init(
            browserSdkVersion: String? = nil,
            configuration: Configuration? = nil,
            discarded: Bool? = nil,
            parentSpanId: String? = nil,
            rulePsr: Double? = nil,
            sdkName: String? = nil,
            session: Session? = nil,
            spanId: String? = nil,
            traceId: String? = nil
        ) {
            self.browserSdkVersion = browserSdkVersion
            self.configuration = configuration
            self.discarded = discarded
            self.parentSpanId = parentSpanId
            self.rulePsr = rulePsr
            self.sdkName = sdkName
            self.session = session
            self.spanId = spanId
            self.traceId = traceId
        }

        /// Subset of the SDK configuration options in use during its execution
        public struct Configuration: Codable, Equatable {
            /// The percentage of sessions profiled
            public let profilingSampleRate: Double?

            /// Session Replay experimental features enabled in the SDK configuration
            public let sessionReplayExperimentalFeatures: [String]?

            /// The percentage of sessions with RUM & Session Replay pricing tracked
            public let sessionReplaySampleRate: Double?

            /// The percentage of sessions tracked
            public let sessionSampleRate: Double

            /// The percentage of sessions with traced resources
            public let traceSampleRate: Double?

            public enum CodingKeys: String, CodingKey {
                case profilingSampleRate = "profiling_sample_rate"
                case sessionReplayExperimentalFeatures = "session_replay_experimental_features"
                case sessionReplaySampleRate = "session_replay_sample_rate"
                case sessionSampleRate = "session_sample_rate"
                case traceSampleRate = "trace_sample_rate"
            }

            /// Subset of the SDK configuration options in use during its execution
            ///
            /// - Parameters:
            ///   - profilingSampleRate: The percentage of sessions profiled
            ///   - sessionReplayExperimentalFeatures: Session Replay experimental features enabled in the SDK configuration
            ///   - sessionReplaySampleRate: The percentage of sessions with RUM & Session Replay pricing tracked
            ///   - sessionSampleRate: The percentage of sessions tracked
            ///   - traceSampleRate: The percentage of sessions with traced resources
            public init(
                profilingSampleRate: Double? = nil,
                sessionReplayExperimentalFeatures: [String]? = nil,
                sessionReplaySampleRate: Double? = nil,
                sessionSampleRate: Double,
                traceSampleRate: Double? = nil
            ) {
                self.profilingSampleRate = profilingSampleRate
                self.sessionReplayExperimentalFeatures = sessionReplayExperimentalFeatures
                self.sessionReplaySampleRate = sessionReplaySampleRate
                self.sessionSampleRate = sessionSampleRate
                self.traceSampleRate = traceSampleRate
            }
        }

        /// Session-related internal properties
        public struct Session: Codable, Equatable {
            /// Session plan: 1 is the plan without replay, 2 is the plan with replay (deprecated)
            public let plan: Plan?

            /// The precondition that led to the creation of the session
            public let sessionPrecondition: RUMSessionPrecondition?

            public enum CodingKeys: String, CodingKey {
                case plan = "plan"
                case sessionPrecondition = "session_precondition"
            }

            /// Session-related internal properties
            ///
            /// - Parameters:
            ///   - plan: Session plan: 1 is the plan without replay, 2 is the plan with replay (deprecated)
            ///   - sessionPrecondition: The precondition that led to the creation of the session
            public init(
                plan: Plan? = nil,
                sessionPrecondition: RUMSessionPrecondition? = nil
            ) {
                self.plan = plan
                self.sessionPrecondition = sessionPrecondition
            }

            /// Session plan: 1 is the plan without replay, 2 is the plan with replay (deprecated)
            public enum Plan: Int, Codable {
                case plan1 = 1
                case plan2 = 2
            }
        }
    }

    /// Action properties
    public struct Action: Codable, Equatable {
        /// UUID of the action
        public let id: RUMActionID

        public enum CodingKeys: String, CodingKey {
            case id = "id"
        }

        /// Action properties
        ///
        /// - Parameters:
        ///   - id: UUID of the action
        public init(
            id: RUMActionID
        ) {
            self.id = id
        }
    }

    /// Application properties
    public struct Application: Codable, Equatable {
        /// The user's current locale as a language tag (language + region), computed from their preferences and the app's supported languages, e.g. 'es-FR'.
        public let currentLocale: String?

        /// UUID of the application
        public let id: String

        public enum CodingKeys: String, CodingKey {
            case currentLocale = "current_locale"
            case id = "id"
        }

        /// Application properties
        ///
        /// - Parameters:
        ///   - currentLocale: The user's current locale as a language tag (language + region), computed from their preferences and the app's supported languages, e.g. 'es-FR'.
        ///   - id: UUID of the application
        public init(
            currentLocale: String? = nil,
            id: String
        ) {
            self.currentLocale = currentLocale
            self.id = id
        }
    }

    /// View Container properties (view wrapping the current view)
    public struct Container: Codable, Equatable {
        /// Source of the parent view
        public let source: Source

        /// Attributes of the view's container
        public let view: View

        public enum CodingKeys: String, CodingKey {
            case source = "source"
            case view = "view"
        }

        /// View Container properties (view wrapping the current view)
        ///
        /// - Parameters:
        ///   - source: Source of the parent view
        ///   - view: Attributes of the view's container
        public init(
            source: Source,
            view: View
        ) {
            self.source = source
            self.view = view
        }

        /// Source of the parent view
        public enum Source: String, Codable {
            case android = "android"
            case ios = "ios"
            case browser = "browser"
            case flutter = "flutter"
            case reactNative = "react-native"
            case roku = "roku"
            case unity = "unity"
            case kotlinMultiplatform = "kotlin-multiplatform"
            case electron = "electron"
            case cpp = "cpp"
            case maui = "maui"
            case unreal = "unreal"
        }

        /// Attributes of the view's container
        public struct View: Codable, Equatable {
            /// ID of the parent view
            public let id: String

            public enum CodingKeys: String, CodingKey {
                case id = "id"
            }

            /// Attributes of the view's container
            ///
            /// - Parameters:
            ///   - id: ID of the parent view
            public init(
                id: String
            ) {
                self.id = id
            }
        }
    }

    /// Display properties
    public struct Display: Codable, Equatable {
        /// The viewport represents the rectangular area that is currently being viewed. Content outside the viewport is not visible onscreen until scrolled into view.
        public let viewport: Viewport?

        public enum CodingKeys: String, CodingKey {
            case viewport = "viewport"
        }

        /// Display properties
        ///
        /// - Parameters:
        ///   - viewport: The viewport represents the rectangular area that is currently being viewed. Content outside the viewport is not visible onscreen until scrolled into view.
        public init(
            viewport: Viewport? = nil
        ) {
            self.viewport = viewport
        }

        /// The viewport represents the rectangular area that is currently being viewed. Content outside the viewport is not visible onscreen until scrolled into view.
        public struct Viewport: Codable, Equatable {
            /// Height of the viewport (in pixels)
            public let height: Double

            /// Width of the viewport (in pixels)
            public let width: Double

            public enum CodingKeys: String, CodingKey {
                case height = "height"
                case width = "width"
            }

            /// The viewport represents the rectangular area that is currently being viewed. Content outside the viewport is not visible onscreen until scrolled into view.
            ///
            /// - Parameters:
            ///   - height: Height of the viewport (in pixels)
            ///   - width: Width of the viewport (in pixels)
            public init(
                height: Double,
                width: Double
            ) {
                self.height = height
                self.width = width
            }
        }
    }

    /// Execution context properties
    public struct ExecutionContext: Codable, Equatable {
        /// UUID of the execution context
        public let id: String

        /// Execution context name
        public var name: String?

        /// Type of the execution context
        public let type: ExecutionContextType

        public enum CodingKeys: String, CodingKey {
            case id = "id"
            case name = "name"
            case type = "type"
        }

        /// Execution context properties
        ///
        /// - Parameters:
        ///   - id: UUID of the execution context
        ///   - name: Execution context name
        ///   - type: Type of the execution context
        public init(
            id: String,
            name: String? = nil,
            type: ExecutionContextType
        ) {
            self.id = id
            self.name = name
            self.type = type
        }

        /// Type of the execution context
        public enum ExecutionContextType: String, Codable {
            case mainProcess = "main-process"
            case rendererProcess = "renderer-process"
            case utilityProcess = "utility-process"
        }
    }

    /// Resource properties
    public struct Resource: Codable, Equatable {
        /// Connect phase properties
        public let connect: Connect?

        /// Size in octet of the response body after removing any applied encoding
        public let decodedBodySize: Int64?

        /// Delivery type of the resource
        public let deliveryType: DeliveryType?

        /// DNS phase properties
        public let dns: DNS?

        /// Download phase properties
        public let download: Download?

        /// Duration of the resource
        public let duration: Int64?

        /// Size in octet of the response body before removing any applied content encodings
        public let encodedBodySize: Int64?

        /// First Byte phase properties
        public let firstByte: FirstByte?

        /// GraphQL request parameters
        public var graphql: RUMGraphql?

        /// UUID of the resource
        public let id: String?

        /// Whether the resource was served from the device's local cache (deprecated in favor of `delivery_type`/`transfer_size`)
        public let localCacheHit: Bool?

        /// Properties of a message between processes or threads, such as an Electron IPC call. The channel is reported in resource.url
        public let message: Message?

        /// HTTP method of the resource
        public let method: RUMMethod?

        /// Network protocol used to fetch the resource (e.g., 'http/1.1', 'h2')
        public let `protocol`: String?

        /// The provider for this resource
        public let provider: Provider?

        /// Redirect phase properties
        public let redirect: Redirect?

        /// Render blocking status of the resource
        public let renderBlockingStatus: RenderBlockingStatus?

        /// Request properties
        public var request: Request?

        /// Response properties
        public var response: Response?

        /// Size in octet of the resource response body
        public let size: Int64?

        /// SSL phase properties
        public let ssl: SSL?

        /// HTTP status code of the resource
        public let statusCode: Int64?

        /// Size in octet of the fetched response resource
        public let transferSize: Int64?

        /// Resource type
        public let type: ResourceType

        /// URL of the resource
        public var url: String

        /// Worker phase properties
        public let worker: Worker?

        public enum CodingKeys: String, CodingKey {
            case connect = "connect"
            case decodedBodySize = "decoded_body_size"
            case deliveryType = "delivery_type"
            case dns = "dns"
            case download = "download"
            case duration = "duration"
            case encodedBodySize = "encoded_body_size"
            case firstByte = "first_byte"
            case graphql = "graphql"
            case id = "id"
            case localCacheHit = "local_cache_hit"
            case message = "message"
            case method = "method"
            case `protocol` = "protocol"
            case provider = "provider"
            case redirect = "redirect"
            case renderBlockingStatus = "render_blocking_status"
            case request = "request"
            case response = "response"
            case size = "size"
            case ssl = "ssl"
            case statusCode = "status_code"
            case transferSize = "transfer_size"
            case type = "type"
            case url = "url"
            case worker = "worker"
        }

        /// Resource properties
        ///
        /// - Parameters:
        ///   - connect: Connect phase properties
        ///   - decodedBodySize: Size in octet of the response body after removing any applied encoding
        ///   - deliveryType: Delivery type of the resource
        ///   - dns: DNS phase properties
        ///   - download: Download phase properties
        ///   - duration: Duration of the resource
        ///   - encodedBodySize: Size in octet of the response body before removing any applied content encodings
        ///   - firstByte: First Byte phase properties
        ///   - graphql: GraphQL request parameters
        ///   - id: UUID of the resource
        ///   - localCacheHit: Whether the resource was served from the device's local cache (deprecated in favor of `delivery_type`/`transfer_size`)
        ///   - message: Properties of a message between processes or threads, such as an Electron IPC call. The channel is reported in resource.url
        ///   - method: HTTP method of the resource
        ///   - `protocol`: Network protocol used to fetch the resource (e.g., 'http/1.1', 'h2')
        ///   - provider: The provider for this resource
        ///   - redirect: Redirect phase properties
        ///   - renderBlockingStatus: Render blocking status of the resource
        ///   - request: Request properties
        ///   - response: Response properties
        ///   - size: Size in octet of the resource response body
        ///   - ssl: SSL phase properties
        ///   - statusCode: HTTP status code of the resource
        ///   - transferSize: Size in octet of the fetched response resource
        ///   - type: Resource type
        ///   - url: URL of the resource
        ///   - worker: Worker phase properties
        public init(
            connect: Connect? = nil,
            decodedBodySize: Int64? = nil,
            deliveryType: DeliveryType? = nil,
            dns: DNS? = nil,
            download: Download? = nil,
            duration: Int64? = nil,
            encodedBodySize: Int64? = nil,
            firstByte: FirstByte? = nil,
            graphql: RUMGraphql? = nil,
            id: String? = nil,
            localCacheHit: Bool? = nil,
            message: Message? = nil,
            method: RUMMethod? = nil,
            `protocol`: String? = nil,
            provider: Provider? = nil,
            redirect: Redirect? = nil,
            renderBlockingStatus: RenderBlockingStatus? = nil,
            request: Request? = nil,
            response: Response? = nil,
            size: Int64? = nil,
            ssl: SSL? = nil,
            statusCode: Int64? = nil,
            transferSize: Int64? = nil,
            type: ResourceType,
            url: String,
            worker: Worker? = nil
        ) {
            self.connect = connect
            self.decodedBodySize = decodedBodySize
            self.deliveryType = deliveryType
            self.dns = dns
            self.download = download
            self.duration = duration
            self.encodedBodySize = encodedBodySize
            self.firstByte = firstByte
            self.graphql = graphql
            self.id = id
            self.localCacheHit = localCacheHit
            self.message = message
            self.method = method
            self.`protocol` = `protocol`
            self.provider = provider
            self.redirect = redirect
            self.renderBlockingStatus = renderBlockingStatus
            self.request = request
            self.response = response
            self.size = size
            self.ssl = ssl
            self.statusCode = statusCode
            self.transferSize = transferSize
            self.type = type
            self.url = url
            self.worker = worker
        }

        /// Connect phase properties
        public struct Connect: Codable, Equatable {
            /// Duration in ns of the resource connect phase
            public let duration: Int64

            /// Duration in ns between start of the request and start of the connect phase
            public let start: Int64

            public enum CodingKeys: String, CodingKey {
                case duration = "duration"
                case start = "start"
            }

            /// Connect phase properties
            ///
            /// - Parameters:
            ///   - duration: Duration in ns of the resource connect phase
            ///   - start: Duration in ns between start of the request and start of the connect phase
            public init(
                duration: Int64,
                start: Int64
            ) {
                self.duration = duration
                self.start = start
            }
        }

        /// Delivery type of the resource
        public enum DeliveryType: String, Codable {
            case cache = "cache"
            case navigationalPrefetch = "navigational-prefetch"
            case other = "other"
        }

        /// DNS phase properties
        public struct DNS: Codable, Equatable {
            /// Duration in ns of the resource dns phase
            public let duration: Int64

            /// Duration in ns between start of the request and start of the dns phase
            public let start: Int64

            public enum CodingKeys: String, CodingKey {
                case duration = "duration"
                case start = "start"
            }

            /// DNS phase properties
            ///
            /// - Parameters:
            ///   - duration: Duration in ns of the resource dns phase
            ///   - start: Duration in ns between start of the request and start of the dns phase
            public init(
                duration: Int64,
                start: Int64
            ) {
                self.duration = duration
                self.start = start
            }
        }

        /// Download phase properties
        public struct Download: Codable, Equatable {
            /// Duration in ns of the resource download phase
            public let duration: Int64

            /// Duration in ns between start of the request and start of the download phase
            public let start: Int64

            public enum CodingKeys: String, CodingKey {
                case duration = "duration"
                case start = "start"
            }

            /// Download phase properties
            ///
            /// - Parameters:
            ///   - duration: Duration in ns of the resource download phase
            ///   - start: Duration in ns between start of the request and start of the download phase
            public init(
                duration: Int64,
                start: Int64
            ) {
                self.duration = duration
                self.start = start
            }
        }

        /// First Byte phase properties
        public struct FirstByte: Codable, Equatable {
            /// Duration in ns of the resource first byte phase
            public let duration: Int64

            /// Duration in ns between start of the request and start of the first byte phase
            public let start: Int64

            public enum CodingKeys: String, CodingKey {
                case duration = "duration"
                case start = "start"
            }

            /// First Byte phase properties
            ///
            /// - Parameters:
            ///   - duration: Duration in ns of the resource first byte phase
            ///   - start: Duration in ns between start of the request and start of the first byte phase
            public init(
                duration: Int64,
                start: Int64
            ) {
                self.duration = duration
                self.start = start
            }
        }

        /// Properties of a message between processes or threads, such as an Electron IPC call. The channel is reported in resource.url
        public struct Message: Codable, Equatable {
            /// Platform API that sent or received the message
            public let api: API

            /// UUID of the message, the same on every resource that reports it
            public let id: String

            /// Whether sending or handling the message failed, as observed by the side reporting the resource
            public let isError: Bool?

            /// Side of the message reported by the resource: the sender (source) or a receiver (destination)
            public let role: Role

            public enum CodingKeys: String, CodingKey {
                case api = "api"
                case id = "id"
                case isError = "is_error"
                case role = "role"
            }

            /// Properties of a message between processes or threads, such as an Electron IPC call. The channel is reported in resource.url
            ///
            /// - Parameters:
            ///   - api: Platform API that sent or received the message
            ///   - id: UUID of the message, the same on every resource that reports it
            ///   - isError: Whether sending or handling the message failed, as observed by the side reporting the resource
            ///   - role: Side of the message reported by the resource: the sender (source) or a receiver (destination)
            public init(
                api: API,
                id: String,
                isError: Bool? = nil,
                role: Role
            ) {
                self.api = api
                self.id = id
                self.isError = isError
                self.role = role
            }

            /// Platform API that sent or received the message
            public enum API: String, Codable {
                case invoke = "invoke"
                case handle = "handle"
                case send = "send"
                case sendSync = "send_sync"
                case on = "on"
            }

            /// Side of the message reported by the resource: the sender (source) or a receiver (destination)
            public enum Role: String, Codable {
                case source = "source"
                case destination = "destination"
            }
        }

        /// The provider for this resource
        public struct Provider: Codable, Equatable {
            /// The domain name of the provider
            public let domain: String?

            /// The user friendly name of the provider
            public let name: String?

            /// The type of provider
            public let type: ProviderType?

            public enum CodingKeys: String, CodingKey {
                case domain = "domain"
                case name = "name"
                case type = "type"
            }

            /// The provider for this resource
            ///
            /// - Parameters:
            ///   - domain: The domain name of the provider
            ///   - name: The user friendly name of the provider
            ///   - type: The type of provider
            public init(
                domain: String? = nil,
                name: String? = nil,
                type: ProviderType? = nil
            ) {
                self.domain = domain
                self.name = name
                self.type = type
            }

            /// The type of provider
            public enum ProviderType: String, Codable {
                case ad = "ad"
                case advertising = "advertising"
                case analytics = "analytics"
                case cdn = "cdn"
                case content = "content"
                case customerSuccess = "customer-success"
                case firstParty = "first party"
                case hosting = "hosting"
                case marketing = "marketing"
                case other = "other"
                case social = "social"
                case tagManager = "tag-manager"
                case utility = "utility"
                case video = "video"
            }
        }

        /// Redirect phase properties
        public struct Redirect: Codable, Equatable {
            /// Duration in ns of the resource redirect phase
            public let duration: Int64

            /// Duration in ns between start of the request and start of the redirect phase
            public let start: Int64

            public enum CodingKeys: String, CodingKey {
                case duration = "duration"
                case start = "start"
            }

            /// Redirect phase properties
            ///
            /// - Parameters:
            ///   - duration: Duration in ns of the resource redirect phase
            ///   - start: Duration in ns between start of the request and start of the redirect phase
            public init(
                duration: Int64,
                start: Int64
            ) {
                self.duration = duration
                self.start = start
            }
        }

        /// Render blocking status of the resource
        public enum RenderBlockingStatus: String, Codable {
            case blocking = "blocking"
            case nonBlocking = "non-blocking"
        }

        /// Request properties
        public struct Request: Codable, Equatable {
            /// Size in octet of the request body before any encoding
            public let decodedBodySize: Int64?

            /// Size in octet of the request body sent over the network (after encoding)
            public let encodedBodySize: Int64?

            /// HTTP headers of the resource request
            public var headers: Headers?

            public enum CodingKeys: String, CodingKey {
                case decodedBodySize = "decoded_body_size"
                case encodedBodySize = "encoded_body_size"
                case headers = "headers"
            }

            /// Request properties
            ///
            /// - Parameters:
            ///   - decodedBodySize: Size in octet of the request body before any encoding
            ///   - encodedBodySize: Size in octet of the request body sent over the network (after encoding)
            ///   - headers: HTTP headers of the resource request
            public init(
                decodedBodySize: Int64? = nil,
                encodedBodySize: Int64? = nil,
                headers: Headers? = nil
            ) {
                self.decodedBodySize = decodedBodySize
                self.encodedBodySize = encodedBodySize
                self.headers = headers
            }

            /// HTTP headers of the resource request
            public struct Headers: Codable, Equatable {
                public var headersInfo: [String: String]

                /// HTTP headers of the resource request
                ///
                /// - Parameters:
                ///   - headersInfo:
                public init(
                    headersInfo: [String: String]
                ) {
                    self.headersInfo = headersInfo
                }
            }
        }

        /// Response properties
        public struct Response: Codable, Equatable {
            /// HTTP headers of the resource response
            public var headers: Headers?

            public enum CodingKeys: String, CodingKey {
                case headers = "headers"
            }

            /// Response properties
            ///
            /// - Parameters:
            ///   - headers: HTTP headers of the resource response
            public init(
                headers: Headers? = nil
            ) {
                self.headers = headers
            }

            /// HTTP headers of the resource response
            public struct Headers: Codable, Equatable {
                public var headersInfo: [String: String]

                /// HTTP headers of the resource response
                ///
                /// - Parameters:
                ///   - headersInfo:
                public init(
                    headersInfo: [String: String]
                ) {
                    self.headersInfo = headersInfo
                }
            }
        }

        /// SSL phase properties
        public struct SSL: Codable, Equatable {
            /// Duration in ns of the resource ssl phase
            public let duration: Int64

            /// Duration in ns between start of the request and start of the ssl phase
            public let start: Int64

            public enum CodingKeys: String, CodingKey {
                case duration = "duration"
                case start = "start"
            }

            /// SSL phase properties
            ///
            /// - Parameters:
            ///   - duration: Duration in ns of the resource ssl phase
            ///   - start: Duration in ns between start of the request and start of the ssl phase
            public init(
                duration: Int64,
                start: Int64
            ) {
                self.duration = duration
                self.start = start
            }
        }

        /// Resource type
        public enum ResourceType: String, Codable {
            case document = "document"
            case xhr = "xhr"
            case beacon = "beacon"
            case fetch = "fetch"
            case css = "css"
            case js = "js"
            case image = "image"
            case font = "font"
            case media = "media"
            case other = "other"
            case native = "native"
            case message = "message"
        }

        /// Worker phase properties
        public struct Worker: Codable, Equatable {
            /// Duration in nanoseconds of the resource worker phase
            public let duration: Int64

            /// Duration in nanoseconds between start of the request and start of the worker phase
            public let start: Int64

            public enum CodingKeys: String, CodingKey {
                case duration = "duration"
                case start = "start"
            }

            /// Worker phase properties
            ///
            /// - Parameters:
            ///   - duration: Duration in nanoseconds of the resource worker phase
            ///   - start: Duration in nanoseconds between start of the request and start of the worker phase
            public init(
                duration: Int64,
                start: Int64
            ) {
                self.duration = duration
                self.start = start
            }
        }
    }

    /// Session properties
    public struct Session: Codable, Equatable {
        /// Whether this session has a replay
        public let hasReplay: Bool?

        /// Whether this session has performance timeseries data
        public let hasTimeseries: Bool?

        /// UUID of the session
        public let id: String

        /// Whether the SDK is initialised on the application's main or a secondary process
        public let isMainProcess: Bool?

        /// Type of the session
        public let type: RUMSessionType

        public enum CodingKeys: String, CodingKey {
            case hasReplay = "has_replay"
            case hasTimeseries = "has_timeseries"
            case id = "id"
            case isMainProcess = "is_main_process"
            case type = "type"
        }

        /// Session properties
        ///
        /// - Parameters:
        ///   - hasReplay: Whether this session has a replay
        ///   - hasTimeseries: Whether this session has performance timeseries data
        ///   - id: UUID of the session
        ///   - isMainProcess: Whether the SDK is initialised on the application's main or a secondary process
        ///   - type: Type of the session
        public init(
            hasReplay: Bool? = nil,
            hasTimeseries: Bool? = nil,
            id: String,
            isMainProcess: Bool? = nil,
            type: RUMSessionType
        ) {
            self.hasReplay = hasReplay
            self.hasTimeseries = hasTimeseries
            self.id = id
            self.isMainProcess = isMainProcess
            self.type = type
        }
    }

    /// The source of this event
    public enum Source: String, Codable {
        case android = "android"
        case ios = "ios"
        case browser = "browser"
        case flutter = "flutter"
        case reactNative = "react-native"
        case roku = "roku"
        case unity = "unity"
        case kotlinMultiplatform = "kotlin-multiplatform"
        case electron = "electron"
        case cpp = "cpp"
        case maui = "maui"
        case unreal = "unreal"
    }

    /// Stream properties
    public struct Stream: Codable, Equatable {
        /// UUID of the stream
        public let id: String

        public enum CodingKeys: String, CodingKey {
            case id = "id"
        }

        /// Stream properties
        ///
        /// - Parameters:
        ///   - id: UUID of the stream
        public init(
            id: String
        ) {
            self.id = id
        }
    }

    /// Tab properties
    public struct TAB: Codable, Equatable {
        /// UUID of the browser tab
        public let id: String

        public enum CodingKeys: String, CodingKey {
            case id = "id"
        }

        /// Tab properties
        ///
        /// - Parameters:
        ///   - id: UUID of the browser tab
        public init(
            id: String
        ) {
            self.id = id
        }
    }

    /// View properties
    public struct View: Codable, Equatable {
        /// UUID of the view
        public let id: String

        /// Whether this view was synthetically created to carry view-less events
        public let isFake: Bool?

        /// User defined name of the view
        public var name: String?

        /// URL that linked to the initial view of the page
        public var referrer: String?

        /// URL of the view
        public var url: String

        public enum CodingKeys: String, CodingKey {
            case id = "id"
            case isFake = "is_fake"
            case name = "name"
            case referrer = "referrer"
            case url = "url"
        }

        /// View properties
        ///
        /// - Parameters:
        ///   - id: UUID of the view
        ///   - isFake: Whether this view was synthetically created to carry view-less events
        ///   - name: User defined name of the view
        ///   - referrer: URL that linked to the initial view of the page
        ///   - url: URL of the view
        public init(
            id: String,
            isFake: Bool? = nil,
            name: String? = nil,
            referrer: String? = nil,
            url: String
        ) {
            self.id = id
            self.isFake = isFake
            self.name = name
            self.referrer = referrer
            self.url = url
        }
    }
}

extension RUMResourceEvent.Resource.Request.Headers {
    public func encode(to encoder: Encoder) throws {
        // Encode dynamic properties:
        var dynamicContainer = encoder.container(keyedBy: DynamicCodingKey.self)
        let shouldRecover = encoder.shouldRecoverAttributeFailures
        try headersInfo.forEach { name, value in
            try dynamicContainer.encodeAttribute(
                value,
                forKey: DynamicCodingKey(name),
                attributeName: name,
                context: .custom,
                shouldRecover: shouldRecover
            )
        }
    }

    public init(from decoder: Decoder) throws {
        // Decode other properties into [String: String] dictionary:
        let dynamicContainer = try decoder.container(keyedBy: DynamicCodingKey.self)
        self.headersInfo = [:]

        try dynamicContainer.allKeys.forEach {
            self.headersInfo[$0.stringValue] = try dynamicContainer.decode(String.self, forKey: $0)
        }
    }

    public static func == (lhs: RUMResourceEvent.Resource.Request.Headers, rhs: RUMResourceEvent.Resource.Request.Headers) -> Bool {
        lhs.headersInfo == rhs.headersInfo
    }
}

extension RUMResourceEvent.Resource.Response.Headers {
    public func encode(to encoder: Encoder) throws {
        // Encode dynamic properties:
        var dynamicContainer = encoder.container(keyedBy: DynamicCodingKey.self)
        let shouldRecover = encoder.shouldRecoverAttributeFailures
        try headersInfo.forEach { name, value in
            try dynamicContainer.encodeAttribute(
                value,
                forKey: DynamicCodingKey(name),
                attributeName: name,
                context: .custom,
                shouldRecover: shouldRecover
            )
        }
    }

    public init(from decoder: Decoder) throws {
        // Decode other properties into [String: String] dictionary:
        let dynamicContainer = try decoder.container(keyedBy: DynamicCodingKey.self)
        self.headersInfo = [:]

        try dynamicContainer.allKeys.forEach {
            self.headersInfo[$0.stringValue] = try dynamicContainer.decode(String.self, forKey: $0)
        }
    }

    public static func == (lhs: RUMResourceEvent.Resource.Response.Headers, rhs: RUMResourceEvent.Resource.Response.Headers) -> Bool {
        lhs.headersInfo == rhs.headersInfo
    }
}

/// The precondition that led to the creation of the session
public enum RUMSessionPrecondition: String, Codable {
    case userAppLaunch = "user_app_launch"
    case inactivityTimeout = "inactivity_timeout"
    case maxDuration = "max_duration"
    case backgroundLaunch = "background_launch"
    case prewarm = "prewarm"
    case fromNonInteractiveSession = "from_non_interactive_session"
    case explicitStop = "explicit_stop"
}

/// Type of the session
public enum RUMSessionType: String, Codable {
    case user = "user"
    case synthetics = "synthetics"
    case ciTest = "ci_test"
}

/// Synthetics properties
public struct RUMSyntheticsTest: Codable, Equatable {
    /// Whether the event comes from a SDK instance injected by Synthetics
    public let injected: Bool?

    /// The identifier of the current Synthetics test results
    public let resultId: String

    /// The identifier of the current Synthetics test
    public let testId: String

    public var syntheticsInfo: [String: Encodable]

    public enum StaticCodingKeys: String, CodingKey {
        case injected = "injected"
        case resultId = "result_id"
        case testId = "test_id"
    }

    /// Synthetics properties
    ///
    /// - Parameters:
    ///   - injected: Whether the event comes from a SDK instance injected by Synthetics
    ///   - resultId: The identifier of the current Synthetics test results
    ///   - testId: The identifier of the current Synthetics test
    ///   - syntheticsInfo:
    public init(
        injected: Bool? = nil,
        resultId: String,
        testId: String,
        syntheticsInfo: [String: Encodable]
    ) {
        self.injected = injected
        self.resultId = resultId
        self.testId = testId
        self.syntheticsInfo = syntheticsInfo
    }
}

extension RUMSyntheticsTest {
    public func encode(to encoder: Encoder) throws {
        // Encode static properties:
        var staticContainer = encoder.container(keyedBy: StaticCodingKeys.self)
        try staticContainer.encodeIfPresent(injected, forKey: .injected)
        try staticContainer.encodeIfPresent(resultId, forKey: .resultId)
        try staticContainer.encodeIfPresent(testId, forKey: .testId)

        // Encode dynamic properties:
        var dynamicContainer = encoder.container(keyedBy: DynamicCodingKey.self)
        let shouldRecover = encoder.shouldRecoverAttributeFailures
        try syntheticsInfo.forEach { name, value in
            if shouldRecover, StaticCodingKeys(stringValue: name) != nil {
                return
            }

            try dynamicContainer.encodeAttribute(
                AnyEncodable(value),
                forKey: DynamicCodingKey(name),
                attributeName: name,
                context: .internal,
                shouldRecover: shouldRecover
            )
        }
    }

    public init(from decoder: Decoder) throws {
        // Decode static properties:
        let staticContainer = try decoder.container(keyedBy: StaticCodingKeys.self)
        self.injected = try staticContainer.decodeIfPresent(Bool.self, forKey: .injected)
        self.resultId = try staticContainer.decode(String.self, forKey: .resultId)
        self.testId = try staticContainer.decode(String.self, forKey: .testId)

        // Decode other properties into [String: AnyCodable] dictionary:
        let dynamicContainer = try decoder.container(keyedBy: DynamicCodingKey.self)
        self.syntheticsInfo = [:]

        let allStaticKeys = Set(staticContainer.allKeys.map { $0.stringValue })
        try dynamicContainer.allKeys.filter { !allStaticKeys.contains($0.stringValue) }.forEach {
            self.syntheticsInfo[$0.stringValue] = try dynamicContainer.decode(AnyCodable.self, forKey: $0)
        }
    }

    public static func == (lhs: RUMSyntheticsTest, rhs: RUMSyntheticsTest) -> Bool {
        lhs.injected == rhs.injected &&
        lhs.resultId == rhs.resultId &&
        lhs.testId == rhs.testId &&
        lhs.syntheticsInfo.dd == rhs.syntheticsInfo.dd
    }
}

/// Device properties
public struct RUMTelemetryDevice: Codable, Equatable {
    /// Architecture of the device
    public let architecture: String?

    /// Brand of the device
    public let brand: String?

    /// Whether the device is considered a low RAM device (Android)
    public let isLowRam: Bool?

    /// Number of logical CPU cores available for scheduling on the device at runtime, as reported by the operating system.
    public let logicalCpuCount: Double?

    /// Model of the device
    public let model: String?

    /// Total RAM in megabytes
    public let totalRam: Double?

    public enum CodingKeys: String, CodingKey {
        case architecture = "architecture"
        case brand = "brand"
        case isLowRam = "is_low_ram"
        case logicalCpuCount = "logical_cpu_count"
        case model = "model"
        case totalRam = "total_ram"
    }

    /// Device properties
    ///
    /// - Parameters:
    ///   - architecture: Architecture of the device
    ///   - brand: Brand of the device
    ///   - isLowRam: Whether the device is considered a low RAM device (Android)
    ///   - logicalCpuCount: Number of logical CPU cores available for scheduling on the device at runtime, as reported by the operating system.
    ///   - model: Model of the device
    ///   - totalRam: Total RAM in megabytes
    public init(
        architecture: String? = nil,
        brand: String? = nil,
        isLowRam: Bool? = nil,
        logicalCpuCount: Double? = nil,
        model: String? = nil,
        totalRam: Double? = nil
    ) {
        self.architecture = architecture
        self.brand = brand
        self.isLowRam = isLowRam
        self.logicalCpuCount = logicalCpuCount
        self.model = model
        self.totalRam = totalRam
    }
}

/// OS properties
public struct RUMTelemetryOperatingSystem: Codable, Equatable {
    /// Build of the OS
    public let build: String?

    /// Name of the OS
    public let name: String?

    /// Version of the OS
    public let version: String?

    public enum CodingKeys: String, CodingKey {
        case build = "build"
        case name = "name"
        case version = "version"
    }

    /// OS properties
    ///
    /// - Parameters:
    ///   - build: Build of the OS
    ///   - name: Name of the OS
    ///   - version: Version of the OS
    public init(
        build: String? = nil,
        name: String? = nil,
        version: String? = nil
    ) {
        self.build = build
        self.name = name
        self.version = version
    }
}

/// Schema for a CPU timeseries event.
public struct RUMTimeseriesCpuEvent: RUMDataModel, Equatable {
    /// Internal properties
    public let dd: DD

    /// Account properties
    public var account: RUMAccount?

    /// Application properties
    public let application: Application

    /// Generated unique ID of the application build. Unlike version or build_version this field is not meant to be coming from the user, but rather generated by the tooling for each build.
    public let buildId: String?

    /// The build version for this application
    public let buildVersion: String?

    /// CI Visibility properties
    public let ciTest: RUMCITest?

    /// Device connectivity properties
    public let connectivity: RUMConnectivity?

    /// User provided context
    public var context: RUMEventAttributes?

    /// Start of the event in ms from epoch
    public let date: Int64

    /// Tags of the event in key:value format, separated by commas (e.g. 'env:prod,version:1.2.3')
    public let ddtags: String?

    /// Device properties
    public let device: Device?

    /// Display properties
    public let display: Display?

    /// Execution context properties
    public var executionContext: ExecutionContext?

    /// Operating system properties
    public let os: OperatingSystem?

    /// The service name for this application
    public let service: String?

    /// Session properties
    public let session: Session

    /// The source of this event
    public let source: Source?

    /// Stream properties
    public let stream: Stream?

    /// Synthetics properties
    public var synthetics: RUMSyntheticsTest?

    /// Tab properties
    public let tab: TAB?

    /// CPU timeseries properties
    public let timeseries: Timeseries

    /// RUM event type
    public let type: String = "timeseries"

    /// User properties
    public var usr: RUMUser?

    /// The version for this application
    public let version: String?

    /// View properties
    public var view: View?

    public enum CodingKeys: String, CodingKey {
        case dd = "_dd"
        case account = "account"
        case application = "application"
        case buildId = "build_id"
        case buildVersion = "build_version"
        case ciTest = "ci_test"
        case connectivity = "connectivity"
        case context = "context"
        case date = "date"
        case ddtags = "ddtags"
        case device = "device"
        case display = "display"
        case executionContext = "execution_context"
        case os = "os"
        case service = "service"
        case session = "session"
        case source = "source"
        case stream = "stream"
        case synthetics = "synthetics"
        case tab = "tab"
        case timeseries = "timeseries"
        case type = "type"
        case usr = "usr"
        case version = "version"
        case view = "view"
    }

    /// Schema for a CPU timeseries event.
    ///
    /// - Parameters:
    ///   - dd: Internal properties
    ///   - account: Account properties
    ///   - application: Application properties
    ///   - buildId: Generated unique ID of the application build. Unlike version or build_version this field is not meant to be coming from the user, but rather generated by the tooling for each build.
    ///   - buildVersion: The build version for this application
    ///   - ciTest: CI Visibility properties
    ///   - connectivity: Device connectivity properties
    ///   - context: User provided context
    ///   - date: Start of the event in ms from epoch
    ///   - ddtags: Tags of the event in key:value format, separated by commas (e.g. 'env:prod,version:1.2.3')
    ///   - device: Device properties
    ///   - display: Display properties
    ///   - executionContext: Execution context properties
    ///   - os: Operating system properties
    ///   - service: The service name for this application
    ///   - session: Session properties
    ///   - source: The source of this event
    ///   - stream: Stream properties
    ///   - synthetics: Synthetics properties
    ///   - tab: Tab properties
    ///   - timeseries: CPU timeseries properties
    ///   - usr: User properties
    ///   - version: The version for this application
    ///   - view: View properties
    public init(
        dd: DD,
        account: RUMAccount? = nil,
        application: Application,
        buildId: String? = nil,
        buildVersion: String? = nil,
        ciTest: RUMCITest? = nil,
        connectivity: RUMConnectivity? = nil,
        context: RUMEventAttributes? = nil,
        date: Int64,
        ddtags: String? = nil,
        device: Device? = nil,
        display: Display? = nil,
        executionContext: ExecutionContext? = nil,
        os: OperatingSystem? = nil,
        service: String? = nil,
        session: Session,
        source: Source? = nil,
        stream: Stream? = nil,
        synthetics: RUMSyntheticsTest? = nil,
        tab: TAB? = nil,
        timeseries: Timeseries,
        usr: RUMUser? = nil,
        version: String? = nil,
        view: View? = nil
    ) {
        self.dd = dd
        self.account = account
        self.application = application
        self.buildId = buildId
        self.buildVersion = buildVersion
        self.ciTest = ciTest
        self.connectivity = connectivity
        self.context = context
        self.date = date
        self.ddtags = ddtags
        self.device = device
        self.display = display
        self.executionContext = executionContext
        self.os = os
        self.service = service
        self.session = session
        self.source = source
        self.stream = stream
        self.synthetics = synthetics
        self.tab = tab
        self.timeseries = timeseries
        self.usr = usr
        self.version = version
        self.view = view
    }

    /// Internal properties
    public struct DD: Codable, Equatable {
        /// Browser SDK version
        public let browserSdkVersion: String?

        /// Subset of the SDK configuration options in use during its execution
        public let configuration: Configuration?

        /// Version of the RUM event format
        public let formatVersion: Int64 = 2

        /// SDK name (e.g. 'logs', 'rum', 'rum-slim', etc.)
        public let sdkName: String?

        /// Session-related internal properties
        public let session: Session?

        public enum CodingKeys: String, CodingKey {
            case browserSdkVersion = "browser_sdk_version"
            case configuration = "configuration"
            case formatVersion = "format_version"
            case sdkName = "sdk_name"
            case session = "session"
        }

        /// Internal properties
        ///
        /// - Parameters:
        ///   - browserSdkVersion: Browser SDK version
        ///   - configuration: Subset of the SDK configuration options in use during its execution
        ///   - sdkName: SDK name (e.g. 'logs', 'rum', 'rum-slim', etc.)
        ///   - session: Session-related internal properties
        public init(
            browserSdkVersion: String? = nil,
            configuration: Configuration? = nil,
            sdkName: String? = nil,
            session: Session? = nil
        ) {
            self.browserSdkVersion = browserSdkVersion
            self.configuration = configuration
            self.sdkName = sdkName
            self.session = session
        }

        /// Subset of the SDK configuration options in use during its execution
        public struct Configuration: Codable, Equatable {
            /// The percentage of sessions profiled
            public let profilingSampleRate: Double?

            /// Session Replay experimental features enabled in the SDK configuration
            public let sessionReplayExperimentalFeatures: [String]?

            /// The percentage of sessions with RUM & Session Replay pricing tracked
            public let sessionReplaySampleRate: Double?

            /// The percentage of sessions tracked
            public let sessionSampleRate: Double

            /// The percentage of sessions with traced resources
            public let traceSampleRate: Double?

            public enum CodingKeys: String, CodingKey {
                case profilingSampleRate = "profiling_sample_rate"
                case sessionReplayExperimentalFeatures = "session_replay_experimental_features"
                case sessionReplaySampleRate = "session_replay_sample_rate"
                case sessionSampleRate = "session_sample_rate"
                case traceSampleRate = "trace_sample_rate"
            }

            /// Subset of the SDK configuration options in use during its execution
            ///
            /// - Parameters:
            ///   - profilingSampleRate: The percentage of sessions profiled
            ///   - sessionReplayExperimentalFeatures: Session Replay experimental features enabled in the SDK configuration
            ///   - sessionReplaySampleRate: The percentage of sessions with RUM & Session Replay pricing tracked
            ///   - sessionSampleRate: The percentage of sessions tracked
            ///   - traceSampleRate: The percentage of sessions with traced resources
            public init(
                profilingSampleRate: Double? = nil,
                sessionReplayExperimentalFeatures: [String]? = nil,
                sessionReplaySampleRate: Double? = nil,
                sessionSampleRate: Double,
                traceSampleRate: Double? = nil
            ) {
                self.profilingSampleRate = profilingSampleRate
                self.sessionReplayExperimentalFeatures = sessionReplayExperimentalFeatures
                self.sessionReplaySampleRate = sessionReplaySampleRate
                self.sessionSampleRate = sessionSampleRate
                self.traceSampleRate = traceSampleRate
            }
        }

        /// Session-related internal properties
        public struct Session: Codable, Equatable {
            /// Session plan: 1 is the plan without replay, 2 is the plan with replay (deprecated)
            public let plan: Plan?

            /// The precondition that led to the creation of the session
            public let sessionPrecondition: RUMSessionPrecondition?

            public enum CodingKeys: String, CodingKey {
                case plan = "plan"
                case sessionPrecondition = "session_precondition"
            }

            /// Session-related internal properties
            ///
            /// - Parameters:
            ///   - plan: Session plan: 1 is the plan without replay, 2 is the plan with replay (deprecated)
            ///   - sessionPrecondition: The precondition that led to the creation of the session
            public init(
                plan: Plan? = nil,
                sessionPrecondition: RUMSessionPrecondition? = nil
            ) {
                self.plan = plan
                self.sessionPrecondition = sessionPrecondition
            }

            /// Session plan: 1 is the plan without replay, 2 is the plan with replay (deprecated)
            public enum Plan: Int, Codable {
                case plan1 = 1
                case plan2 = 2
            }
        }
    }

    /// Application properties
    public struct Application: Codable, Equatable {
        /// The user's current locale as a language tag (language + region), computed from their preferences and the app's supported languages, e.g. 'es-FR'.
        public let currentLocale: String?

        /// UUID of the application
        public let id: String

        public enum CodingKeys: String, CodingKey {
            case currentLocale = "current_locale"
            case id = "id"
        }

        /// Application properties
        ///
        /// - Parameters:
        ///   - currentLocale: The user's current locale as a language tag (language + region), computed from their preferences and the app's supported languages, e.g. 'es-FR'.
        ///   - id: UUID of the application
        public init(
            currentLocale: String? = nil,
            id: String
        ) {
            self.currentLocale = currentLocale
            self.id = id
        }
    }

    /// Display properties
    public struct Display: Codable, Equatable {
        /// The viewport represents the rectangular area that is currently being viewed. Content outside the viewport is not visible onscreen until scrolled into view.
        public let viewport: Viewport?

        public enum CodingKeys: String, CodingKey {
            case viewport = "viewport"
        }

        /// Display properties
        ///
        /// - Parameters:
        ///   - viewport: The viewport represents the rectangular area that is currently being viewed. Content outside the viewport is not visible onscreen until scrolled into view.
        public init(
            viewport: Viewport? = nil
        ) {
            self.viewport = viewport
        }

        /// The viewport represents the rectangular area that is currently being viewed. Content outside the viewport is not visible onscreen until scrolled into view.
        public struct Viewport: Codable, Equatable {
            /// Height of the viewport (in pixels)
            public let height: Double

            /// Width of the viewport (in pixels)
            public let width: Double

            public enum CodingKeys: String, CodingKey {
                case height = "height"
                case width = "width"
            }

            /// The viewport represents the rectangular area that is currently being viewed. Content outside the viewport is not visible onscreen until scrolled into view.
            ///
            /// - Parameters:
            ///   - height: Height of the viewport (in pixels)
            ///   - width: Width of the viewport (in pixels)
            public init(
                height: Double,
                width: Double
            ) {
                self.height = height
                self.width = width
            }
        }
    }

    /// Execution context properties
    public struct ExecutionContext: Codable, Equatable {
        /// UUID of the execution context
        public let id: String

        /// Execution context name
        public var name: String?

        /// Type of the execution context
        public let type: ExecutionContextType

        public enum CodingKeys: String, CodingKey {
            case id = "id"
            case name = "name"
            case type = "type"
        }

        /// Execution context properties
        ///
        /// - Parameters:
        ///   - id: UUID of the execution context
        ///   - name: Execution context name
        ///   - type: Type of the execution context
        public init(
            id: String,
            name: String? = nil,
            type: ExecutionContextType
        ) {
            self.id = id
            self.name = name
            self.type = type
        }

        /// Type of the execution context
        public enum ExecutionContextType: String, Codable {
            case mainProcess = "main-process"
            case rendererProcess = "renderer-process"
            case utilityProcess = "utility-process"
        }
    }

    /// Session properties
    public struct Session: Codable, Equatable {
        /// Whether this session has a replay
        public let hasReplay: Bool?

        /// Whether this session has performance timeseries data
        public let hasTimeseries: Bool?

        /// UUID of the session
        public let id: String

        /// Whether the SDK is initialised on the application's main or a secondary process
        public let isMainProcess: Bool?

        /// Type of the session
        public let type: RUMSessionType

        public enum CodingKeys: String, CodingKey {
            case hasReplay = "has_replay"
            case hasTimeseries = "has_timeseries"
            case id = "id"
            case isMainProcess = "is_main_process"
            case type = "type"
        }

        /// Session properties
        ///
        /// - Parameters:
        ///   - hasReplay: Whether this session has a replay
        ///   - hasTimeseries: Whether this session has performance timeseries data
        ///   - id: UUID of the session
        ///   - isMainProcess: Whether the SDK is initialised on the application's main or a secondary process
        ///   - type: Type of the session
        public init(
            hasReplay: Bool? = nil,
            hasTimeseries: Bool? = nil,
            id: String,
            isMainProcess: Bool? = nil,
            type: RUMSessionType
        ) {
            self.hasReplay = hasReplay
            self.hasTimeseries = hasTimeseries
            self.id = id
            self.isMainProcess = isMainProcess
            self.type = type
        }
    }

    /// The source of this event
    public enum Source: String, Codable {
        case android = "android"
        case ios = "ios"
        case browser = "browser"
        case flutter = "flutter"
        case reactNative = "react-native"
        case roku = "roku"
        case unity = "unity"
        case kotlinMultiplatform = "kotlin-multiplatform"
        case electron = "electron"
        case cpp = "cpp"
        case maui = "maui"
        case unreal = "unreal"
    }

    /// Stream properties
    public struct Stream: Codable, Equatable {
        /// UUID of the stream
        public let id: String

        public enum CodingKeys: String, CodingKey {
            case id = "id"
        }

        /// Stream properties
        ///
        /// - Parameters:
        ///   - id: UUID of the stream
        public init(
            id: String
        ) {
            self.id = id
        }
    }

    /// Tab properties
    public struct TAB: Codable, Equatable {
        /// UUID of the browser tab
        public let id: String

        public enum CodingKeys: String, CodingKey {
            case id = "id"
        }

        /// Tab properties
        ///
        /// - Parameters:
        ///   - id: UUID of the browser tab
        public init(
            id: String
        ) {
            self.id = id
        }
    }

    /// CPU timeseries properties
    public struct Timeseries: Codable, Equatable {
        /// Flattened CPU data points
        public let data: Data

        /// Timestamp of the last sample in nanoseconds from epoch
        public let end: Int64

        /// UUID of the timeseries batch
        public let id: String

        /// Name identifying the timeseries metric
        public let name: String = "cpu"

        /// Wire-shape discriminator for the data field
        public let schema: String = "object-v2"

        /// Timestamp of the first sample in nanoseconds from epoch
        public let start: Int64

        public enum CodingKeys: String, CodingKey {
            case data = "data"
            case end = "end"
            case id = "id"
            case name = "name"
            case schema = "schema"
            case start = "start"
        }

        /// CPU timeseries properties
        ///
        /// - Parameters:
        ///   - data: Flattened CPU data points
        ///   - end: Timestamp of the last sample in nanoseconds from epoch
        ///   - id: UUID of the timeseries batch
        ///   - start: Timestamp of the first sample in nanoseconds from epoch
        public init(
            data: Data,
            end: Int64,
            id: String,
            start: Int64
        ) {
            self.data = data
            self.end = end
            self.id = id
            self.start = start
        }

        /// Flattened CPU data points
        public struct Data: Codable, Equatable {
            /// Sample timestamps in nanoseconds from epoch
            public let timestamps: [Int64]

            /// CPU measurements, aligned index-for-index with timestamps
            public let values: Values

            public enum CodingKeys: String, CodingKey {
                case timestamps = "timestamps"
                case values = "values"
            }

            /// Flattened CPU data points
            ///
            /// - Parameters:
            ///   - timestamps: Sample timestamps in nanoseconds from epoch
            ///   - values: CPU measurements, aligned index-for-index with timestamps
            public init(
                timestamps: [Int64],
                values: Values
            ) {
                self.timestamps = timestamps
                self.values = values
            }

            /// CPU measurements, aligned index-for-index with timestamps
            public struct Values: Codable, Equatable {
                /// CPU usage as a percentage (0.0 to 100.0)
                public let cpuUsage: [Double]

                public enum CodingKeys: String, CodingKey {
                    case cpuUsage = "cpu_usage"
                }

                /// CPU measurements, aligned index-for-index with timestamps
                ///
                /// - Parameters:
                ///   - cpuUsage: CPU usage as a percentage (0.0 to 100.0)
                public init(
                    cpuUsage: [Double]
                ) {
                    self.cpuUsage = cpuUsage
                }
            }
        }
    }

    /// View properties
    public struct View: Codable, Equatable {
        /// UUID of the view
        public let id: String

        /// Whether this view was synthetically created to carry view-less events
        public let isFake: Bool?

        /// User defined name of the view
        public var name: String?

        /// URL that linked to the initial view of the page
        public var referrer: String?

        /// URL of the view
        public var url: String

        public enum CodingKeys: String, CodingKey {
            case id = "id"
            case isFake = "is_fake"
            case name = "name"
            case referrer = "referrer"
            case url = "url"
        }

        /// View properties
        ///
        /// - Parameters:
        ///   - id: UUID of the view
        ///   - isFake: Whether this view was synthetically created to carry view-less events
        ///   - name: User defined name of the view
        ///   - referrer: URL that linked to the initial view of the page
        ///   - url: URL of the view
        public init(
            id: String,
            isFake: Bool? = nil,
            name: String? = nil,
            referrer: String? = nil,
            url: String
        ) {
            self.id = id
            self.isFake = isFake
            self.name = name
            self.referrer = referrer
            self.url = url
        }
    }
}

/// Schema for a memory timeseries event.
public struct RUMTimeseriesMemoryEvent: RUMDataModel, Equatable {
    /// Internal properties
    public let dd: DD

    /// Account properties
    public var account: RUMAccount?

    /// Application properties
    public let application: Application

    /// Generated unique ID of the application build. Unlike version or build_version this field is not meant to be coming from the user, but rather generated by the tooling for each build.
    public let buildId: String?

    /// The build version for this application
    public let buildVersion: String?

    /// CI Visibility properties
    public let ciTest: RUMCITest?

    /// Device connectivity properties
    public let connectivity: RUMConnectivity?

    /// User provided context
    public var context: RUMEventAttributes?

    /// Start of the event in ms from epoch
    public let date: Int64

    /// Tags of the event in key:value format, separated by commas (e.g. 'env:prod,version:1.2.3')
    public let ddtags: String?

    /// Device properties
    public let device: Device?

    /// Display properties
    public let display: Display?

    /// Execution context properties
    public var executionContext: ExecutionContext?

    /// Operating system properties
    public let os: OperatingSystem?

    /// The service name for this application
    public let service: String?

    /// Session properties
    public let session: Session

    /// The source of this event
    public let source: Source?

    /// Stream properties
    public let stream: Stream?

    /// Synthetics properties
    public var synthetics: RUMSyntheticsTest?

    /// Tab properties
    public let tab: TAB?

    /// Memory timeseries properties
    public let timeseries: Timeseries

    /// RUM event type
    public let type: String = "timeseries"

    /// User properties
    public var usr: RUMUser?

    /// The version for this application
    public let version: String?

    /// View properties
    public var view: View?

    public enum CodingKeys: String, CodingKey {
        case dd = "_dd"
        case account = "account"
        case application = "application"
        case buildId = "build_id"
        case buildVersion = "build_version"
        case ciTest = "ci_test"
        case connectivity = "connectivity"
        case context = "context"
        case date = "date"
        case ddtags = "ddtags"
        case device = "device"
        case display = "display"
        case executionContext = "execution_context"
        case os = "os"
        case service = "service"
        case session = "session"
        case source = "source"
        case stream = "stream"
        case synthetics = "synthetics"
        case tab = "tab"
        case timeseries = "timeseries"
        case type = "type"
        case usr = "usr"
        case version = "version"
        case view = "view"
    }

    /// Schema for a memory timeseries event.
    ///
    /// - Parameters:
    ///   - dd: Internal properties
    ///   - account: Account properties
    ///   - application: Application properties
    ///   - buildId: Generated unique ID of the application build. Unlike version or build_version this field is not meant to be coming from the user, but rather generated by the tooling for each build.
    ///   - buildVersion: The build version for this application
    ///   - ciTest: CI Visibility properties
    ///   - connectivity: Device connectivity properties
    ///   - context: User provided context
    ///   - date: Start of the event in ms from epoch
    ///   - ddtags: Tags of the event in key:value format, separated by commas (e.g. 'env:prod,version:1.2.3')
    ///   - device: Device properties
    ///   - display: Display properties
    ///   - executionContext: Execution context properties
    ///   - os: Operating system properties
    ///   - service: The service name for this application
    ///   - session: Session properties
    ///   - source: The source of this event
    ///   - stream: Stream properties
    ///   - synthetics: Synthetics properties
    ///   - tab: Tab properties
    ///   - timeseries: Memory timeseries properties
    ///   - usr: User properties
    ///   - version: The version for this application
    ///   - view: View properties
    public init(
        dd: DD,
        account: RUMAccount? = nil,
        application: Application,
        buildId: String? = nil,
        buildVersion: String? = nil,
        ciTest: RUMCITest? = nil,
        connectivity: RUMConnectivity? = nil,
        context: RUMEventAttributes? = nil,
        date: Int64,
        ddtags: String? = nil,
        device: Device? = nil,
        display: Display? = nil,
        executionContext: ExecutionContext? = nil,
        os: OperatingSystem? = nil,
        service: String? = nil,
        session: Session,
        source: Source? = nil,
        stream: Stream? = nil,
        synthetics: RUMSyntheticsTest? = nil,
        tab: TAB? = nil,
        timeseries: Timeseries,
        usr: RUMUser? = nil,
        version: String? = nil,
        view: View? = nil
    ) {
        self.dd = dd
        self.account = account
        self.application = application
        self.buildId = buildId
        self.buildVersion = buildVersion
        self.ciTest = ciTest
        self.connectivity = connectivity
        self.context = context
        self.date = date
        self.ddtags = ddtags
        self.device = device
        self.display = display
        self.executionContext = executionContext
        self.os = os
        self.service = service
        self.session = session
        self.source = source
        self.stream = stream
        self.synthetics = synthetics
        self.tab = tab
        self.timeseries = timeseries
        self.usr = usr
        self.version = version
        self.view = view
    }

    /// Internal properties
    public struct DD: Codable, Equatable {
        /// Browser SDK version
        public let browserSdkVersion: String?

        /// Subset of the SDK configuration options in use during its execution
        public let configuration: Configuration?

        /// Version of the RUM event format
        public let formatVersion: Int64 = 2

        /// SDK name (e.g. 'logs', 'rum', 'rum-slim', etc.)
        public let sdkName: String?

        /// Session-related internal properties
        public let session: Session?

        public enum CodingKeys: String, CodingKey {
            case browserSdkVersion = "browser_sdk_version"
            case configuration = "configuration"
            case formatVersion = "format_version"
            case sdkName = "sdk_name"
            case session = "session"
        }

        /// Internal properties
        ///
        /// - Parameters:
        ///   - browserSdkVersion: Browser SDK version
        ///   - configuration: Subset of the SDK configuration options in use during its execution
        ///   - sdkName: SDK name (e.g. 'logs', 'rum', 'rum-slim', etc.)
        ///   - session: Session-related internal properties
        public init(
            browserSdkVersion: String? = nil,
            configuration: Configuration? = nil,
            sdkName: String? = nil,
            session: Session? = nil
        ) {
            self.browserSdkVersion = browserSdkVersion
            self.configuration = configuration
            self.sdkName = sdkName
            self.session = session
        }

        /// Subset of the SDK configuration options in use during its execution
        public struct Configuration: Codable, Equatable {
            /// The percentage of sessions profiled
            public let profilingSampleRate: Double?

            /// Session Replay experimental features enabled in the SDK configuration
            public let sessionReplayExperimentalFeatures: [String]?

            /// The percentage of sessions with RUM & Session Replay pricing tracked
            public let sessionReplaySampleRate: Double?

            /// The percentage of sessions tracked
            public let sessionSampleRate: Double

            /// The percentage of sessions with traced resources
            public let traceSampleRate: Double?

            public enum CodingKeys: String, CodingKey {
                case profilingSampleRate = "profiling_sample_rate"
                case sessionReplayExperimentalFeatures = "session_replay_experimental_features"
                case sessionReplaySampleRate = "session_replay_sample_rate"
                case sessionSampleRate = "session_sample_rate"
                case traceSampleRate = "trace_sample_rate"
            }

            /// Subset of the SDK configuration options in use during its execution
            ///
            /// - Parameters:
            ///   - profilingSampleRate: The percentage of sessions profiled
            ///   - sessionReplayExperimentalFeatures: Session Replay experimental features enabled in the SDK configuration
            ///   - sessionReplaySampleRate: The percentage of sessions with RUM & Session Replay pricing tracked
            ///   - sessionSampleRate: The percentage of sessions tracked
            ///   - traceSampleRate: The percentage of sessions with traced resources
            public init(
                profilingSampleRate: Double? = nil,
                sessionReplayExperimentalFeatures: [String]? = nil,
                sessionReplaySampleRate: Double? = nil,
                sessionSampleRate: Double,
                traceSampleRate: Double? = nil
            ) {
                self.profilingSampleRate = profilingSampleRate
                self.sessionReplayExperimentalFeatures = sessionReplayExperimentalFeatures
                self.sessionReplaySampleRate = sessionReplaySampleRate
                self.sessionSampleRate = sessionSampleRate
                self.traceSampleRate = traceSampleRate
            }
        }

        /// Session-related internal properties
        public struct Session: Codable, Equatable {
            /// Session plan: 1 is the plan without replay, 2 is the plan with replay (deprecated)
            public let plan: Plan?

            /// The precondition that led to the creation of the session
            public let sessionPrecondition: RUMSessionPrecondition?

            public enum CodingKeys: String, CodingKey {
                case plan = "plan"
                case sessionPrecondition = "session_precondition"
            }

            /// Session-related internal properties
            ///
            /// - Parameters:
            ///   - plan: Session plan: 1 is the plan without replay, 2 is the plan with replay (deprecated)
            ///   - sessionPrecondition: The precondition that led to the creation of the session
            public init(
                plan: Plan? = nil,
                sessionPrecondition: RUMSessionPrecondition? = nil
            ) {
                self.plan = plan
                self.sessionPrecondition = sessionPrecondition
            }

            /// Session plan: 1 is the plan without replay, 2 is the plan with replay (deprecated)
            public enum Plan: Int, Codable {
                case plan1 = 1
                case plan2 = 2
            }
        }
    }

    /// Application properties
    public struct Application: Codable, Equatable {
        /// The user's current locale as a language tag (language + region), computed from their preferences and the app's supported languages, e.g. 'es-FR'.
        public let currentLocale: String?

        /// UUID of the application
        public let id: String

        public enum CodingKeys: String, CodingKey {
            case currentLocale = "current_locale"
            case id = "id"
        }

        /// Application properties
        ///
        /// - Parameters:
        ///   - currentLocale: The user's current locale as a language tag (language + region), computed from their preferences and the app's supported languages, e.g. 'es-FR'.
        ///   - id: UUID of the application
        public init(
            currentLocale: String? = nil,
            id: String
        ) {
            self.currentLocale = currentLocale
            self.id = id
        }
    }

    /// Display properties
    public struct Display: Codable, Equatable {
        /// The viewport represents the rectangular area that is currently being viewed. Content outside the viewport is not visible onscreen until scrolled into view.
        public let viewport: Viewport?

        public enum CodingKeys: String, CodingKey {
            case viewport = "viewport"
        }

        /// Display properties
        ///
        /// - Parameters:
        ///   - viewport: The viewport represents the rectangular area that is currently being viewed. Content outside the viewport is not visible onscreen until scrolled into view.
        public init(
            viewport: Viewport? = nil
        ) {
            self.viewport = viewport
        }

        /// The viewport represents the rectangular area that is currently being viewed. Content outside the viewport is not visible onscreen until scrolled into view.
        public struct Viewport: Codable, Equatable {
            /// Height of the viewport (in pixels)
            public let height: Double

            /// Width of the viewport (in pixels)
            public let width: Double

            public enum CodingKeys: String, CodingKey {
                case height = "height"
                case width = "width"
            }

            /// The viewport represents the rectangular area that is currently being viewed. Content outside the viewport is not visible onscreen until scrolled into view.
            ///
            /// - Parameters:
            ///   - height: Height of the viewport (in pixels)
            ///   - width: Width of the viewport (in pixels)
            public init(
                height: Double,
                width: Double
            ) {
                self.height = height
                self.width = width
            }
        }
    }

    /// Execution context properties
    public struct ExecutionContext: Codable, Equatable {
        /// UUID of the execution context
        public let id: String

        /// Execution context name
        public var name: String?

        /// Type of the execution context
        public let type: ExecutionContextType

        public enum CodingKeys: String, CodingKey {
            case id = "id"
            case name = "name"
            case type = "type"
        }

        /// Execution context properties
        ///
        /// - Parameters:
        ///   - id: UUID of the execution context
        ///   - name: Execution context name
        ///   - type: Type of the execution context
        public init(
            id: String,
            name: String? = nil,
            type: ExecutionContextType
        ) {
            self.id = id
            self.name = name
            self.type = type
        }

        /// Type of the execution context
        public enum ExecutionContextType: String, Codable {
            case mainProcess = "main-process"
            case rendererProcess = "renderer-process"
            case utilityProcess = "utility-process"
        }
    }

    /// Session properties
    public struct Session: Codable, Equatable {
        /// Whether this session has a replay
        public let hasReplay: Bool?

        /// Whether this session has performance timeseries data
        public let hasTimeseries: Bool?

        /// UUID of the session
        public let id: String

        /// Whether the SDK is initialised on the application's main or a secondary process
        public let isMainProcess: Bool?

        /// Type of the session
        public let type: RUMSessionType

        public enum CodingKeys: String, CodingKey {
            case hasReplay = "has_replay"
            case hasTimeseries = "has_timeseries"
            case id = "id"
            case isMainProcess = "is_main_process"
            case type = "type"
        }

        /// Session properties
        ///
        /// - Parameters:
        ///   - hasReplay: Whether this session has a replay
        ///   - hasTimeseries: Whether this session has performance timeseries data
        ///   - id: UUID of the session
        ///   - isMainProcess: Whether the SDK is initialised on the application's main or a secondary process
        ///   - type: Type of the session
        public init(
            hasReplay: Bool? = nil,
            hasTimeseries: Bool? = nil,
            id: String,
            isMainProcess: Bool? = nil,
            type: RUMSessionType
        ) {
            self.hasReplay = hasReplay
            self.hasTimeseries = hasTimeseries
            self.id = id
            self.isMainProcess = isMainProcess
            self.type = type
        }
    }

    /// The source of this event
    public enum Source: String, Codable {
        case android = "android"
        case ios = "ios"
        case browser = "browser"
        case flutter = "flutter"
        case reactNative = "react-native"
        case roku = "roku"
        case unity = "unity"
        case kotlinMultiplatform = "kotlin-multiplatform"
        case electron = "electron"
        case cpp = "cpp"
        case maui = "maui"
        case unreal = "unreal"
    }

    /// Stream properties
    public struct Stream: Codable, Equatable {
        /// UUID of the stream
        public let id: String

        public enum CodingKeys: String, CodingKey {
            case id = "id"
        }

        /// Stream properties
        ///
        /// - Parameters:
        ///   - id: UUID of the stream
        public init(
            id: String
        ) {
            self.id = id
        }
    }

    /// Tab properties
    public struct TAB: Codable, Equatable {
        /// UUID of the browser tab
        public let id: String

        public enum CodingKeys: String, CodingKey {
            case id = "id"
        }

        /// Tab properties
        ///
        /// - Parameters:
        ///   - id: UUID of the browser tab
        public init(
            id: String
        ) {
            self.id = id
        }
    }

    /// Memory timeseries properties
    public struct Timeseries: Codable, Equatable {
        /// Flattened memory data points
        public let data: Data

        /// Timestamp of the last sample in nanoseconds from epoch
        public let end: Int64

        /// UUID of the timeseries batch
        public let id: String

        /// Name identifying the timeseries metric
        public let name: String = "memory"

        /// Wire-shape discriminator for the data field
        public let schema: String = "object-v2"

        /// Timestamp of the first sample in nanoseconds from epoch
        public let start: Int64

        public enum CodingKeys: String, CodingKey {
            case data = "data"
            case end = "end"
            case id = "id"
            case name = "name"
            case schema = "schema"
            case start = "start"
        }

        /// Memory timeseries properties
        ///
        /// - Parameters:
        ///   - data: Flattened memory data points
        ///   - end: Timestamp of the last sample in nanoseconds from epoch
        ///   - id: UUID of the timeseries batch
        ///   - start: Timestamp of the first sample in nanoseconds from epoch
        public init(
            data: Data,
            end: Int64,
            id: String,
            start: Int64
        ) {
            self.data = data
            self.end = end
            self.id = id
            self.start = start
        }

        /// Flattened memory data points
        public struct Data: Codable, Equatable {
            /// Sample timestamps in nanoseconds from epoch
            public let timestamps: [Int64]

            /// Memory measurements, aligned index-for-index with timestamps
            public let values: Values

            public enum CodingKeys: String, CodingKey {
                case timestamps = "timestamps"
                case values = "values"
            }

            /// Flattened memory data points
            ///
            /// - Parameters:
            ///   - timestamps: Sample timestamps in nanoseconds from epoch
            ///   - values: Memory measurements, aligned index-for-index with timestamps
            public init(
                timestamps: [Int64],
                values: Values
            ) {
                self.timestamps = timestamps
                self.values = values
            }

            /// Memory measurements, aligned index-for-index with timestamps
            public struct Values: Codable, Equatable {
                /// Memory charged to the process, in kibibytes (1024 bytes). Includes pages the system has compressed or swapped out to reclaim space
                public let memoryFootprint: [Double]

                /// Portion of memory_footprint that the system has compressed or swapped out, in kibibytes (1024 bytes). Zero means nothing is currently reclaimed, not that the value is unavailable
                public let memoryNonResident: [Double]?

                public enum CodingKeys: String, CodingKey {
                    case memoryFootprint = "memory_footprint"
                    case memoryNonResident = "memory_non_resident"
                }

                /// Memory measurements, aligned index-for-index with timestamps
                ///
                /// - Parameters:
                ///   - memoryFootprint: Memory charged to the process, in kibibytes (1024 bytes). Includes pages the system has compressed or swapped out to reclaim space
                ///   - memoryNonResident: Portion of memory_footprint that the system has compressed or swapped out, in kibibytes (1024 bytes). Zero means nothing is currently reclaimed, not that the value is unavailable
                public init(
                    memoryFootprint: [Double],
                    memoryNonResident: [Double]? = nil
                ) {
                    self.memoryFootprint = memoryFootprint
                    self.memoryNonResident = memoryNonResident
                }
            }
        }
    }

    /// View properties
    public struct View: Codable, Equatable {
        /// UUID of the view
        public let id: String

        /// Whether this view was synthetically created to carry view-less events
        public let isFake: Bool?

        /// User defined name of the view
        public var name: String?

        /// URL that linked to the initial view of the page
        public var referrer: String?

        /// URL of the view
        public var url: String

        public enum CodingKeys: String, CodingKey {
            case id = "id"
            case isFake = "is_fake"
            case name = "name"
            case referrer = "referrer"
            case url = "url"
        }

        /// View properties
        ///
        /// - Parameters:
        ///   - id: UUID of the view
        ///   - isFake: Whether this view was synthetically created to carry view-less events
        ///   - name: User defined name of the view
        ///   - referrer: URL that linked to the initial view of the page
        ///   - url: URL of the view
        public init(
            id: String,
            isFake: Bool? = nil,
            name: String? = nil,
            referrer: String? = nil,
            url: String
        ) {
            self.id = id
            self.isFake = isFake
            self.name = name
            self.referrer = referrer
            self.url = url
        }
    }
}

/// User properties
public struct RUMUser: Codable, Equatable {
    /// Identifier of the user across sessions
    public let anonymousId: String?

    /// Email of the user
    public let email: String?

    /// Identifier of the user
    public let id: String?

    /// Name of the user
    public let name: String?

    public var usrInfo: [String: Encodable]

    public enum StaticCodingKeys: String, CodingKey {
        case anonymousId = "anonymous_id"
        case email = "email"
        case id = "id"
        case name = "name"
    }

    /// User properties
    ///
    /// - Parameters:
    ///   - anonymousId: Identifier of the user across sessions
    ///   - email: Email of the user
    ///   - id: Identifier of the user
    ///   - name: Name of the user
    ///   - usrInfo:
    public init(
        anonymousId: String? = nil,
        email: String? = nil,
        id: String? = nil,
        name: String? = nil,
        usrInfo: [String: Encodable]
    ) {
        self.anonymousId = anonymousId
        self.email = email
        self.id = id
        self.name = name
        self.usrInfo = usrInfo
    }
}

extension RUMUser {
    public func encode(to encoder: Encoder) throws {
        // Encode static properties:
        var staticContainer = encoder.container(keyedBy: StaticCodingKeys.self)
        try staticContainer.encodeIfPresent(anonymousId, forKey: .anonymousId)
        try staticContainer.encodeIfPresent(email, forKey: .email)
        try staticContainer.encodeIfPresent(id, forKey: .id)
        try staticContainer.encodeIfPresent(name, forKey: .name)

        // Encode dynamic properties:
        var dynamicContainer = encoder.container(keyedBy: DynamicCodingKey.self)
        let shouldRecover = encoder.shouldRecoverAttributeFailures
        try usrInfo.forEach { name, value in
            if shouldRecover, StaticCodingKeys(stringValue: name) != nil {
                return
            }

            try dynamicContainer.encodeAttribute(
                AnyEncodable(value),
                forKey: DynamicCodingKey(name),
                attributeName: name,
                context: .userInfo,
                shouldRecover: shouldRecover
            )
        }
    }

    public init(from decoder: Decoder) throws {
        // Decode static properties:
        let staticContainer = try decoder.container(keyedBy: StaticCodingKeys.self)
        self.anonymousId = try staticContainer.decodeIfPresent(String.self, forKey: .anonymousId)
        self.email = try staticContainer.decodeIfPresent(String.self, forKey: .email)
        self.id = try staticContainer.decodeIfPresent(String.self, forKey: .id)
        self.name = try staticContainer.decodeIfPresent(String.self, forKey: .name)

        // Decode other properties into [String: AnyCodable] dictionary:
        let dynamicContainer = try decoder.container(keyedBy: DynamicCodingKey.self)
        self.usrInfo = [:]

        let allStaticKeys = Set(staticContainer.allKeys.map { $0.stringValue })
        try dynamicContainer.allKeys.filter { !allStaticKeys.contains($0.stringValue) }.forEach {
            self.usrInfo[$0.stringValue] = try dynamicContainer.decode(AnyCodable.self, forKey: $0)
        }
    }

    public static func == (lhs: RUMUser, rhs: RUMUser) -> Bool {
        lhs.anonymousId == rhs.anonymousId &&
        lhs.email == rhs.email &&
        lhs.id == rhs.id &&
        lhs.name == rhs.name &&
        lhs.usrInfo.dd == rhs.usrInfo.dd
    }
}

/// Schema of all properties of a View event
public struct RUMViewEvent: RUMDataModel, Equatable {
    /// Internal properties
    public let dd: DD

    /// Account properties
    public var account: RUMAccount?

    /// Application properties
    public let application: Application

    /// Generated unique ID of the application build. Unlike version or build_version this field is not meant to be coming from the user, but rather generated by the tooling for each build.
    public let buildId: String?

    /// The build version for this application
    public let buildVersion: String?

    /// CI Visibility properties
    public let ciTest: RUMCITest?

    /// Device connectivity properties
    public let connectivity: RUMConnectivity?

    /// View Container properties (view wrapping the current view)
    public let container: Container?

    /// User provided context
    public var context: RUMEventAttributes?

    /// Start of the event in ms from epoch
    public let date: Int64

    /// Tags of the event in key:value format, separated by commas (e.g. 'env:prod,version:1.2.3')
    public let ddtags: String?

    /// Device properties
    public let device: Device?

    /// Display properties
    public let display: Display?

    /// Execution context properties
    public var executionContext: ExecutionContext?

    /// Feature flags properties
    public var featureFlags: FeatureFlags?

    /// Operating system properties
    public let os: OperatingSystem?

    /// Privacy properties
    public let privacy: Privacy?

    /// The service name for this application
    public let service: String?

    /// Session properties
    public let session: Session

    /// The source of this event
    public let source: Source?

    /// Stream properties
    public let stream: Stream?

    /// Synthetics properties
    public var synthetics: RUMSyntheticsTest?

    /// Tab properties
    public let tab: TAB?

    /// RUM event type
    public let type: String = "view"

    /// User properties
    public var usr: RUMUser?

    /// The version for this application
    public let version: String?

    /// View properties
    public var view: View

    public enum CodingKeys: String, CodingKey {
        case dd = "_dd"
        case account = "account"
        case application = "application"
        case buildId = "build_id"
        case buildVersion = "build_version"
        case ciTest = "ci_test"
        case connectivity = "connectivity"
        case container = "container"
        case context = "context"
        case date = "date"
        case ddtags = "ddtags"
        case device = "device"
        case display = "display"
        case executionContext = "execution_context"
        case featureFlags = "feature_flags"
        case os = "os"
        case privacy = "privacy"
        case service = "service"
        case session = "session"
        case source = "source"
        case stream = "stream"
        case synthetics = "synthetics"
        case tab = "tab"
        case type = "type"
        case usr = "usr"
        case version = "version"
        case view = "view"
    }

    /// Schema of all properties of a View event
    ///
    /// - Parameters:
    ///   - dd: Internal properties
    ///   - account: Account properties
    ///   - application: Application properties
    ///   - buildId: Generated unique ID of the application build. Unlike version or build_version this field is not meant to be coming from the user, but rather generated by the tooling for each build.
    ///   - buildVersion: The build version for this application
    ///   - ciTest: CI Visibility properties
    ///   - connectivity: Device connectivity properties
    ///   - container: View Container properties (view wrapping the current view)
    ///   - context: User provided context
    ///   - date: Start of the event in ms from epoch
    ///   - ddtags: Tags of the event in key:value format, separated by commas (e.g. 'env:prod,version:1.2.3')
    ///   - device: Device properties
    ///   - display: Display properties
    ///   - executionContext: Execution context properties
    ///   - featureFlags: Feature flags properties
    ///   - os: Operating system properties
    ///   - privacy: Privacy properties
    ///   - service: The service name for this application
    ///   - session: Session properties
    ///   - source: The source of this event
    ///   - stream: Stream properties
    ///   - synthetics: Synthetics properties
    ///   - tab: Tab properties
    ///   - usr: User properties
    ///   - version: The version for this application
    ///   - view: View properties
    public init(
        dd: DD,
        account: RUMAccount? = nil,
        application: Application,
        buildId: String? = nil,
        buildVersion: String? = nil,
        ciTest: RUMCITest? = nil,
        connectivity: RUMConnectivity? = nil,
        container: Container? = nil,
        context: RUMEventAttributes? = nil,
        date: Int64,
        ddtags: String? = nil,
        device: Device? = nil,
        display: Display? = nil,
        executionContext: ExecutionContext? = nil,
        featureFlags: FeatureFlags? = nil,
        os: OperatingSystem? = nil,
        privacy: Privacy? = nil,
        service: String? = nil,
        session: Session,
        source: Source? = nil,
        stream: Stream? = nil,
        synthetics: RUMSyntheticsTest? = nil,
        tab: TAB? = nil,
        usr: RUMUser? = nil,
        version: String? = nil,
        view: View
    ) {
        self.dd = dd
        self.account = account
        self.application = application
        self.buildId = buildId
        self.buildVersion = buildVersion
        self.ciTest = ciTest
        self.connectivity = connectivity
        self.container = container
        self.context = context
        self.date = date
        self.ddtags = ddtags
        self.device = device
        self.display = display
        self.executionContext = executionContext
        self.featureFlags = featureFlags
        self.os = os
        self.privacy = privacy
        self.service = service
        self.session = session
        self.source = source
        self.stream = stream
        self.synthetics = synthetics
        self.tab = tab
        self.usr = usr
        self.version = version
        self.view = view
    }

    /// Internal properties
    public struct DD: Codable, Equatable {
        /// Browser SDK version
        public let browserSdkVersion: String?

        /// Additional information of the reported Cumulative Layout Shift
        public let cls: CLS?

        /// Subset of the SDK configuration options in use during its execution
        public let configuration: Configuration?

        /// Version of the update of the view event
        public let documentVersion: Int64

        /// Version of the RUM event format
        public let formatVersion: Int64 = 2

        /// List of the page states during the view
        public let pageStates: [PageStates]?

        /// Profiling context
        public let profiling: DDProfiling?

        /// Debug metadata for Replay Sessions
        public let replayStats: ReplayStats?

        /// SDK name (e.g. 'logs', 'rum', 'rum-slim', etc.)
        public let sdkName: String?

        /// Session-related internal properties
        public let session: Session?

        public enum CodingKeys: String, CodingKey {
            case browserSdkVersion = "browser_sdk_version"
            case cls = "cls"
            case configuration = "configuration"
            case documentVersion = "document_version"
            case formatVersion = "format_version"
            case pageStates = "page_states"
            case profiling = "profiling"
            case replayStats = "replay_stats"
            case sdkName = "sdk_name"
            case session = "session"
        }

        /// Internal properties
        ///
        /// - Parameters:
        ///   - browserSdkVersion: Browser SDK version
        ///   - cls: Additional information of the reported Cumulative Layout Shift
        ///   - configuration: Subset of the SDK configuration options in use during its execution
        ///   - documentVersion: Version of the update of the view event
        ///   - pageStates: List of the page states during the view
        ///   - profiling: Profiling context
        ///   - replayStats: Debug metadata for Replay Sessions
        ///   - sdkName: SDK name (e.g. 'logs', 'rum', 'rum-slim', etc.)
        ///   - session: Session-related internal properties
        public init(
            browserSdkVersion: String? = nil,
            cls: CLS? = nil,
            configuration: Configuration? = nil,
            documentVersion: Int64,
            pageStates: [PageStates]? = nil,
            profiling: DDProfiling? = nil,
            replayStats: ReplayStats? = nil,
            sdkName: String? = nil,
            session: Session? = nil
        ) {
            self.browserSdkVersion = browserSdkVersion
            self.cls = cls
            self.configuration = configuration
            self.documentVersion = documentVersion
            self.pageStates = pageStates
            self.profiling = profiling
            self.replayStats = replayStats
            self.sdkName = sdkName
            self.session = session
        }

        /// Additional information of the reported Cumulative Layout Shift
        public struct CLS: Codable, Equatable {
            /// Pixel ratio of the device where the layout shift was reported
            public let devicePixelRatio: Double?

            public enum CodingKeys: String, CodingKey {
                case devicePixelRatio = "device_pixel_ratio"
            }

            /// Additional information of the reported Cumulative Layout Shift
            ///
            /// - Parameters:
            ///   - devicePixelRatio: Pixel ratio of the device where the layout shift was reported
            public init(
                devicePixelRatio: Double? = nil
            ) {
                self.devicePixelRatio = devicePixelRatio
            }
        }

        /// Subset of the SDK configuration options in use during its execution
        public struct Configuration: Codable, Equatable {
            /// The percentage of sessions profiled
            public let profilingSampleRate: Double?

            /// The id of the remote configuration applied to the SDK, if any
            public let remoteConfigurationId: String?

            /// Session Replay experimental features enabled in the SDK configuration
            public let sessionReplayExperimentalFeatures: [String]?

            /// The percentage of sessions with RUM & Session Replay pricing tracked
            public let sessionReplaySampleRate: Double?

            /// The percentage of sessions tracked
            public let sessionSampleRate: Double

            /// Whether session replay recording configured to start manually
            public let startSessionReplayRecordingManually: Bool?

            /// The percentage of sessions with traced resources
            public let traceSampleRate: Double?

            public enum CodingKeys: String, CodingKey {
                case profilingSampleRate = "profiling_sample_rate"
                case remoteConfigurationId = "remote_configuration_id"
                case sessionReplayExperimentalFeatures = "session_replay_experimental_features"
                case sessionReplaySampleRate = "session_replay_sample_rate"
                case sessionSampleRate = "session_sample_rate"
                case startSessionReplayRecordingManually = "start_session_replay_recording_manually"
                case traceSampleRate = "trace_sample_rate"
            }

            /// Subset of the SDK configuration options in use during its execution
            ///
            /// - Parameters:
            ///   - profilingSampleRate: The percentage of sessions profiled
            ///   - remoteConfigurationId: The id of the remote configuration applied to the SDK, if any
            ///   - sessionReplayExperimentalFeatures: Session Replay experimental features enabled in the SDK configuration
            ///   - sessionReplaySampleRate: The percentage of sessions with RUM & Session Replay pricing tracked
            ///   - sessionSampleRate: The percentage of sessions tracked
            ///   - startSessionReplayRecordingManually: Whether session replay recording configured to start manually
            ///   - traceSampleRate: The percentage of sessions with traced resources
            public init(
                profilingSampleRate: Double? = nil,
                remoteConfigurationId: String? = nil,
                sessionReplayExperimentalFeatures: [String]? = nil,
                sessionReplaySampleRate: Double? = nil,
                sessionSampleRate: Double,
                startSessionReplayRecordingManually: Bool? = nil,
                traceSampleRate: Double? = nil
            ) {
                self.profilingSampleRate = profilingSampleRate
                self.remoteConfigurationId = remoteConfigurationId
                self.sessionReplayExperimentalFeatures = sessionReplayExperimentalFeatures
                self.sessionReplaySampleRate = sessionReplaySampleRate
                self.sessionSampleRate = sessionSampleRate
                self.startSessionReplayRecordingManually = startSessionReplayRecordingManually
                self.traceSampleRate = traceSampleRate
            }
        }

        /// Properties of the page state
        public struct PageStates: Codable, Equatable {
            /// Duration in ns between start of the view and start of the page state
            public let start: Int64

            /// Page state name
            public let state: State

            public enum CodingKeys: String, CodingKey {
                case start = "start"
                case state = "state"
            }

            /// Properties of the page state
            ///
            /// - Parameters:
            ///   - start: Duration in ns between start of the view and start of the page state
            ///   - state: Page state name
            public init(
                start: Int64,
                state: State
            ) {
                self.start = start
                self.state = state
            }

            /// Page state name
            public enum State: String, Codable {
                case active = "active"
                case passive = "passive"
                case hidden = "hidden"
                case frozen = "frozen"
                case terminated = "terminated"
            }
        }

        /// Debug metadata for Replay Sessions
        public struct ReplayStats: Codable, Equatable {
            /// The number of records produced during this view lifetime
            public let recordsCount: Int64?

            /// The number of segments sent during this view lifetime
            public let segmentsCount: Int64?

            /// The total size in bytes of the segments sent during this view lifetime
            public let segmentsTotalRawSize: Int64?

            public enum CodingKeys: String, CodingKey {
                case recordsCount = "records_count"
                case segmentsCount = "segments_count"
                case segmentsTotalRawSize = "segments_total_raw_size"
            }

            /// Debug metadata for Replay Sessions
            ///
            /// - Parameters:
            ///   - recordsCount: The number of records produced during this view lifetime
            ///   - segmentsCount: The number of segments sent during this view lifetime
            ///   - segmentsTotalRawSize: The total size in bytes of the segments sent during this view lifetime
            public init(
                recordsCount: Int64? = nil,
                segmentsCount: Int64? = nil,
                segmentsTotalRawSize: Int64? = nil
            ) {
                self.recordsCount = recordsCount
                self.segmentsCount = segmentsCount
                self.segmentsTotalRawSize = segmentsTotalRawSize
            }
        }

        /// Session-related internal properties
        public struct Session: Codable, Equatable {
            /// Session plan: 1 is the plan without replay, 2 is the plan with replay (deprecated)
            public let plan: Plan?

            /// The precondition that led to the creation of the session
            public let sessionPrecondition: RUMSessionPrecondition?

            public enum CodingKeys: String, CodingKey {
                case plan = "plan"
                case sessionPrecondition = "session_precondition"
            }

            /// Session-related internal properties
            ///
            /// - Parameters:
            ///   - plan: Session plan: 1 is the plan without replay, 2 is the plan with replay (deprecated)
            ///   - sessionPrecondition: The precondition that led to the creation of the session
            public init(
                plan: Plan? = nil,
                sessionPrecondition: RUMSessionPrecondition? = nil
            ) {
                self.plan = plan
                self.sessionPrecondition = sessionPrecondition
            }

            /// Session plan: 1 is the plan without replay, 2 is the plan with replay (deprecated)
            public enum Plan: Int, Codable {
                case plan1 = 1
                case plan2 = 2
            }
        }
    }

    /// Application properties
    public struct Application: Codable, Equatable {
        /// The user's current locale as a language tag (language + region), computed from their preferences and the app's supported languages, e.g. 'es-FR'.
        public let currentLocale: String?

        /// UUID of the application
        public let id: String

        public enum CodingKeys: String, CodingKey {
            case currentLocale = "current_locale"
            case id = "id"
        }

        /// Application properties
        ///
        /// - Parameters:
        ///   - currentLocale: The user's current locale as a language tag (language + region), computed from their preferences and the app's supported languages, e.g. 'es-FR'.
        ///   - id: UUID of the application
        public init(
            currentLocale: String? = nil,
            id: String
        ) {
            self.currentLocale = currentLocale
            self.id = id
        }
    }

    /// View Container properties (view wrapping the current view)
    public struct Container: Codable, Equatable {
        /// Source of the parent view
        public let source: Source

        /// Attributes of the view's container
        public let view: View

        public enum CodingKeys: String, CodingKey {
            case source = "source"
            case view = "view"
        }

        /// View Container properties (view wrapping the current view)
        ///
        /// - Parameters:
        ///   - source: Source of the parent view
        ///   - view: Attributes of the view's container
        public init(
            source: Source,
            view: View
        ) {
            self.source = source
            self.view = view
        }

        /// Source of the parent view
        public enum Source: String, Codable {
            case android = "android"
            case ios = "ios"
            case browser = "browser"
            case flutter = "flutter"
            case reactNative = "react-native"
            case roku = "roku"
            case unity = "unity"
            case kotlinMultiplatform = "kotlin-multiplatform"
            case electron = "electron"
            case cpp = "cpp"
            case maui = "maui"
            case unreal = "unreal"
        }

        /// Attributes of the view's container
        public struct View: Codable, Equatable {
            /// ID of the parent view
            public let id: String

            public enum CodingKeys: String, CodingKey {
                case id = "id"
            }

            /// Attributes of the view's container
            ///
            /// - Parameters:
            ///   - id: ID of the parent view
            public init(
                id: String
            ) {
                self.id = id
            }
        }
    }

    /// Display properties
    public struct Display: Codable, Equatable {
        /// Scroll properties
        public let scroll: Scroll?

        /// The viewport represents the rectangular area that is currently being viewed. Content outside the viewport is not visible onscreen until scrolled into view.
        public let viewport: Viewport?

        public enum CodingKeys: String, CodingKey {
            case scroll = "scroll"
            case viewport = "viewport"
        }

        /// Display properties
        ///
        /// - Parameters:
        ///   - scroll: Scroll properties
        ///   - viewport: The viewport represents the rectangular area that is currently being viewed. Content outside the viewport is not visible onscreen until scrolled into view.
        public init(
            scroll: Scroll? = nil,
            viewport: Viewport? = nil
        ) {
            self.scroll = scroll
            self.viewport = viewport
        }

        /// Scroll properties
        public struct Scroll: Codable, Equatable {
            /// Distance between the top and the lowest point reached on this view (in pixels)
            public let maxDepth: Double

            /// Page scroll top (scrolled distance) when the maximum scroll depth was reached for this view (in pixels)
            public let maxDepthScrollTop: Double

            /// Maximum page scroll height (total height) for this view (in pixels)
            public let maxScrollHeight: Double

            /// Duration between the view start and the time the max scroll height was reached for this view (in nanoseconds)
            public let maxScrollHeightTime: Double

            public enum CodingKeys: String, CodingKey {
                case maxDepth = "max_depth"
                case maxDepthScrollTop = "max_depth_scroll_top"
                case maxScrollHeight = "max_scroll_height"
                case maxScrollHeightTime = "max_scroll_height_time"
            }

            /// Scroll properties
            ///
            /// - Parameters:
            ///   - maxDepth: Distance between the top and the lowest point reached on this view (in pixels)
            ///   - maxDepthScrollTop: Page scroll top (scrolled distance) when the maximum scroll depth was reached for this view (in pixels)
            ///   - maxScrollHeight: Maximum page scroll height (total height) for this view (in pixels)
            ///   - maxScrollHeightTime: Duration between the view start and the time the max scroll height was reached for this view (in nanoseconds)
            public init(
                maxDepth: Double,
                maxDepthScrollTop: Double,
                maxScrollHeight: Double,
                maxScrollHeightTime: Double
            ) {
                self.maxDepth = maxDepth
                self.maxDepthScrollTop = maxDepthScrollTop
                self.maxScrollHeight = maxScrollHeight
                self.maxScrollHeightTime = maxScrollHeightTime
            }
        }

        /// The viewport represents the rectangular area that is currently being viewed. Content outside the viewport is not visible onscreen until scrolled into view.
        public struct Viewport: Codable, Equatable {
            /// Height of the viewport (in pixels)
            public let height: Double

            /// Width of the viewport (in pixels)
            public let width: Double

            public enum CodingKeys: String, CodingKey {
                case height = "height"
                case width = "width"
            }

            /// The viewport represents the rectangular area that is currently being viewed. Content outside the viewport is not visible onscreen until scrolled into view.
            ///
            /// - Parameters:
            ///   - height: Height of the viewport (in pixels)
            ///   - width: Width of the viewport (in pixels)
            public init(
                height: Double,
                width: Double
            ) {
                self.height = height
                self.width = width
            }
        }
    }

    /// Execution context properties
    public struct ExecutionContext: Codable, Equatable {
        /// UUID of the execution context
        public let id: String

        /// Execution context name
        public var name: String?

        /// Type of the execution context
        public let type: ExecutionContextType

        public enum CodingKeys: String, CodingKey {
            case id = "id"
            case name = "name"
            case type = "type"
        }

        /// Execution context properties
        ///
        /// - Parameters:
        ///   - id: UUID of the execution context
        ///   - name: Execution context name
        ///   - type: Type of the execution context
        public init(
            id: String,
            name: String? = nil,
            type: ExecutionContextType
        ) {
            self.id = id
            self.name = name
            self.type = type
        }

        /// Type of the execution context
        public enum ExecutionContextType: String, Codable {
            case mainProcess = "main-process"
            case rendererProcess = "renderer-process"
            case utilityProcess = "utility-process"
        }
    }

    /// Feature flags properties
    public struct FeatureFlags: Codable, Equatable {
        public var featureFlagsInfo: [String: Encodable]

        /// Feature flags properties
        ///
        /// - Parameters:
        ///   - featureFlagsInfo:
        public init(
            featureFlagsInfo: [String: Encodable]
        ) {
            self.featureFlagsInfo = featureFlagsInfo
        }
    }

    /// Privacy properties
    public struct Privacy: Codable, Equatable {
        /// The replay privacy level
        public let replayLevel: ReplayLevel

        public enum CodingKeys: String, CodingKey {
            case replayLevel = "replay_level"
        }

        /// Privacy properties
        ///
        /// - Parameters:
        ///   - replayLevel: The replay privacy level
        public init(
            replayLevel: ReplayLevel
        ) {
            self.replayLevel = replayLevel
        }

        /// The replay privacy level
        public enum ReplayLevel: String, Codable {
            case allow = "allow"
            case mask = "mask"
            case maskUserInput = "mask-user-input"
        }
    }

    /// Session properties
    public struct Session: Codable, Equatable {
        /// Whether this session has a replay
        public let hasReplay: Bool?

        /// Whether this session has performance timeseries data
        public let hasTimeseries: Bool?

        /// UUID of the session
        public let id: String

        /// Whether this session is currently active. Set to false to manually stop a session
        public let isActive: Bool?

        /// Whether the SDK is initialised on the application's main or a secondary process
        public let isMainProcess: Bool?

        /// Whether this session has been sampled for replay
        public let sampledForReplay: Bool?

        /// Type of the session
        public let type: RUMSessionType

        public enum CodingKeys: String, CodingKey {
            case hasReplay = "has_replay"
            case hasTimeseries = "has_timeseries"
            case id = "id"
            case isActive = "is_active"
            case isMainProcess = "is_main_process"
            case sampledForReplay = "sampled_for_replay"
            case type = "type"
        }

        /// Session properties
        ///
        /// - Parameters:
        ///   - hasReplay: Whether this session has a replay
        ///   - hasTimeseries: Whether this session has performance timeseries data
        ///   - id: UUID of the session
        ///   - isActive: Whether this session is currently active. Set to false to manually stop a session
        ///   - isMainProcess: Whether the SDK is initialised on the application's main or a secondary process
        ///   - sampledForReplay: Whether this session has been sampled for replay
        ///   - type: Type of the session
        public init(
            hasReplay: Bool? = nil,
            hasTimeseries: Bool? = nil,
            id: String,
            isActive: Bool? = nil,
            isMainProcess: Bool? = nil,
            sampledForReplay: Bool? = nil,
            type: RUMSessionType
        ) {
            self.hasReplay = hasReplay
            self.hasTimeseries = hasTimeseries
            self.id = id
            self.isActive = isActive
            self.isMainProcess = isMainProcess
            self.sampledForReplay = sampledForReplay
            self.type = type
        }
    }

    /// The source of this event
    public enum Source: String, Codable {
        case android = "android"
        case ios = "ios"
        case browser = "browser"
        case flutter = "flutter"
        case reactNative = "react-native"
        case roku = "roku"
        case unity = "unity"
        case kotlinMultiplatform = "kotlin-multiplatform"
        case electron = "electron"
        case cpp = "cpp"
        case maui = "maui"
        case unreal = "unreal"
    }

    /// Stream properties
    public struct Stream: Codable, Equatable {
        /// current bitrate at the time of collection
        public let bitrate: Double?

        /// Percentage of amount of time watched relative to its total duration
        public let completionPercent: Double?

        /// How long is the content (VOD only) (in ms)
        public let duration: Double?

        /// Stream format
        public let format: String?

        /// current frames per second at the time of collection
        public let fps: Double?

        /// UUID of the stream
        public let id: String

        /// Stream resolution
        public let resolution: String?

        /// current timestamp at the time of collection
        public let timestamp: Int64?

        /// how much did the media progress since the last context update (in ms)
        public let watchTime: Double?

        public enum CodingKeys: String, CodingKey {
            case bitrate = "bitrate"
            case completionPercent = "completion_percent"
            case duration = "duration"
            case format = "format"
            case fps = "fps"
            case id = "id"
            case resolution = "resolution"
            case timestamp = "timestamp"
            case watchTime = "watch_time"
        }

        /// Stream properties
        ///
        /// - Parameters:
        ///   - bitrate: current bitrate at the time of collection
        ///   - completionPercent: Percentage of amount of time watched relative to its total duration
        ///   - duration: How long is the content (VOD only) (in ms)
        ///   - format: Stream format
        ///   - fps: current frames per second at the time of collection
        ///   - id: UUID of the stream
        ///   - resolution: Stream resolution
        ///   - timestamp: current timestamp at the time of collection
        ///   - watchTime: how much did the media progress since the last context update (in ms)
        public init(
            bitrate: Double? = nil,
            completionPercent: Double? = nil,
            duration: Double? = nil,
            format: String? = nil,
            fps: Double? = nil,
            id: String,
            resolution: String? = nil,
            timestamp: Int64? = nil,
            watchTime: Double? = nil
        ) {
            self.bitrate = bitrate
            self.completionPercent = completionPercent
            self.duration = duration
            self.format = format
            self.fps = fps
            self.id = id
            self.resolution = resolution
            self.timestamp = timestamp
            self.watchTime = watchTime
        }
    }

    /// Tab properties
    public struct TAB: Codable, Equatable {
        /// UUID of the browser tab
        public let id: String

        public enum CodingKeys: String, CodingKey {
            case id = "id"
        }

        /// Tab properties
        ///
        /// - Parameters:
        ///   - id: UUID of the browser tab
        public init(
            id: String
        ) {
            self.id = id
        }
    }

    /// View properties
    public struct View: Codable, Equatable {
        /// Accessibility properties of the view
        public let accessibility: Accessibility?

        /// Properties of the actions of the view
        public let action: Action

        /// Total number of cpu ticks during the view's lifetime
        public let cpuTicksCount: Double?

        /// Average number of cpu ticks per second during the view's lifetime
        public let cpuTicksPerSecond: Double?

        /// Properties of the crashes of the view
        public let crash: Crash?

        /// Total layout shift score that occurred on the view (deprecated in favor of `view.performance.cls.score`)
        public let cumulativeLayoutShift: Double?

        /// CSS selector path of the first element (in document order) of the largest layout shift contributing to CLS (deprecated in favor of `view.performance.cls.target_selector`)
        public let cumulativeLayoutShiftTargetSelector: String?

        /// Duration in ns between start of the view and start of the largest layout shift contributing to CLS (deprecated in favor of `view.performance.cls.timestamp`)
        public let cumulativeLayoutShiftTime: Int64?

        /// User custom timings of the view. As timing name is used as facet path, it must contain only letters, digits, or the characters - _ . @ $
        public var customTimings: CustomTimings?

        /// Duration in ns to the complete parsing and loading of the document and its sub resources
        public let domComplete: Int64?

        /// Duration in ns to the complete parsing and loading of the document without its sub resources
        public let domContentLoaded: Int64?

        /// Duration in ns to the end of the parsing of the document
        public let domInteractive: Int64?

        /// Properties of the errors of the view
        public let error: Error

        /// Duration in ns to the response start of the document request
        public let firstByte: Int64?

        /// Duration in ns to the first rendering (deprecated in favor of `view.performance.fcp.timestamp`)
        public let firstContentfulPaint: Int64?

        /// Duration in ns of the first input event delay (deprecated in favor of `view.performance.fid.duration`)
        public let firstInputDelay: Int64?

        /// CSS selector path of the first input target element (deprecated in favor of `view.performance.fid.target_selector`)
        public let firstInputTargetSelector: String?

        /// Duration in ns to the first input (deprecated in favor of `view.performance.fid.timestamp`)
        public let firstInputTime: Int64?

        /// Time taken for Flutter 'build' methods.
        public let flutterBuildTime: FlutterBuildTime?

        /// Time taken for Flutter to rasterize the view.
        public let flutterRasterTime: FlutterRasterTime?

        /// Rate of freezes during the view's lifetime (in seconds per hour)
        public let freezeRate: Double?

        /// Properties of the frozen frames of the view
        public let frozenFrame: FrozenFrame?

        /// Properties of the frustrations of the view
        public let frustration: Frustration?

        /// UUID of the view
        public let id: String

        /// List of the periods of time the user had the view in foreground (focused in the browser)
        public let inForegroundPeriods: [InForegroundPeriods]?

        /// Longest duration in ns between an interaction and the next paint (deprecated in favor of `view.performance.inp.duration`)
        public let interactionToNextPaint: Int64?

        /// CSS selector path of the interacted element corresponding to INP (deprecated in favor of `view.performance.inp.target_selector`)
        public let interactionToNextPaintTargetSelector: String?

        /// Duration in ns between start of the view and start of the INP (deprecated in favor of `view.performance.inp.timestamp`)
        public let interactionToNextPaintTime: Int64?

        /// Duration in ns to from the last interaction on previous view to the moment the current view was displayed
        public let interactionToNextViewTime: Int64?

        /// Whether the View corresponding to this event is considered active
        public let isActive: Bool?

        /// Whether this view was synthetically created to carry view-less events
        public let isFake: Bool?

        /// Whether the View had a low average refresh rate
        public let isSlowRendered: Bool?

        /// The JavaScript refresh rate for React Native
        public let jsRefreshRate: JsRefreshRate?

        /// Duration in ns to the largest contentful paint (deprecated in favor of `view.performance.lcp.timestamp`)
        public let largestContentfulPaint: Int64?

        /// CSS selector path of the largest contentful paint element (deprecated in favor of `view.performance.lcp.target_selector`)
        public let largestContentfulPaintTargetSelector: String?

        /// Duration in ns to the end of the load event handler execution
        public let loadEvent: Int64?

        /// Duration in ns to the view is considered loaded
        public let loadingTime: Int64?

        /// Type of the loading of the view
        public let loadingType: LoadingType?

        /// Properties of the long tasks of the view
        public let longTask: LongTask?

        /// Average memory used during the view lifetime (in bytes)
        public let memoryAverage: Double?

        /// Peak memory used during the view lifetime (in bytes)
        public let memoryMax: Double?

        /// User defined name of the view
        public var name: String?

        /// Duration in ns from the moment the view was started until all the initial network requests settled
        public let networkSettledTime: Int64?

        /// Performance data. (Web Vitals, etc.)
        public var performance: Performance?

        /// URL that linked to the initial view of the page
        public var referrer: String?

        /// Average refresh rate during the view's lifetime (in frames per second)
        public let refreshRateAverage: Double?

        /// Minimum refresh rate during the view's lifetime (in frames per second)
        public let refreshRateMin: Double?

        /// Properties of the resources of the view
        public let resource: Resource

        /// List of slow frames during the view's lifetime
        public let slowFrames: [SlowFrames]?

        /// Rate of slow frames during the view's lifetime (in milliseconds per second)
        public let slowFramesRate: Double?

        /// Time spent on the view in ns
        public let timeSpent: Int64

        /// URL of the view
        public var url: String

        public enum CodingKeys: String, CodingKey {
            case accessibility = "accessibility"
            case action = "action"
            case cpuTicksCount = "cpu_ticks_count"
            case cpuTicksPerSecond = "cpu_ticks_per_second"
            case crash = "crash"
            case cumulativeLayoutShift = "cumulative_layout_shift"
            case cumulativeLayoutShiftTargetSelector = "cumulative_layout_shift_target_selector"
            case cumulativeLayoutShiftTime = "cumulative_layout_shift_time"
            case customTimings = "custom_timings"
            case domComplete = "dom_complete"
            case domContentLoaded = "dom_content_loaded"
            case domInteractive = "dom_interactive"
            case error = "error"
            case firstByte = "first_byte"
            case firstContentfulPaint = "first_contentful_paint"
            case firstInputDelay = "first_input_delay"
            case firstInputTargetSelector = "first_input_target_selector"
            case firstInputTime = "first_input_time"
            case flutterBuildTime = "flutter_build_time"
            case flutterRasterTime = "flutter_raster_time"
            case freezeRate = "freeze_rate"
            case frozenFrame = "frozen_frame"
            case frustration = "frustration"
            case id = "id"
            case inForegroundPeriods = "in_foreground_periods"
            case interactionToNextPaint = "interaction_to_next_paint"
            case interactionToNextPaintTargetSelector = "interaction_to_next_paint_target_selector"
            case interactionToNextPaintTime = "interaction_to_next_paint_time"
            case interactionToNextViewTime = "interaction_to_next_view_time"
            case isActive = "is_active"
            case isFake = "is_fake"
            case isSlowRendered = "is_slow_rendered"
            case jsRefreshRate = "js_refresh_rate"
            case largestContentfulPaint = "largest_contentful_paint"
            case largestContentfulPaintTargetSelector = "largest_contentful_paint_target_selector"
            case loadEvent = "load_event"
            case loadingTime = "loading_time"
            case loadingType = "loading_type"
            case longTask = "long_task"
            case memoryAverage = "memory_average"
            case memoryMax = "memory_max"
            case name = "name"
            case networkSettledTime = "network_settled_time"
            case performance = "performance"
            case referrer = "referrer"
            case refreshRateAverage = "refresh_rate_average"
            case refreshRateMin = "refresh_rate_min"
            case resource = "resource"
            case slowFrames = "slow_frames"
            case slowFramesRate = "slow_frames_rate"
            case timeSpent = "time_spent"
            case url = "url"
        }

        /// View properties
        ///
        /// - Parameters:
        ///   - accessibility: Accessibility properties of the view
        ///   - action: Properties of the actions of the view
        ///   - cpuTicksCount: Total number of cpu ticks during the view's lifetime
        ///   - cpuTicksPerSecond: Average number of cpu ticks per second during the view's lifetime
        ///   - crash: Properties of the crashes of the view
        ///   - cumulativeLayoutShift: Total layout shift score that occurred on the view (deprecated in favor of `view.performance.cls.score`)
        ///   - cumulativeLayoutShiftTargetSelector: CSS selector path of the first element (in document order) of the largest layout shift contributing to CLS (deprecated in favor of `view.performance.cls.target_selector`)
        ///   - cumulativeLayoutShiftTime: Duration in ns between start of the view and start of the largest layout shift contributing to CLS (deprecated in favor of `view.performance.cls.timestamp`)
        ///   - customTimings: User custom timings of the view. As timing name is used as facet path, it must contain only letters, digits, or the characters - _ . @ $
        ///   - domComplete: Duration in ns to the complete parsing and loading of the document and its sub resources
        ///   - domContentLoaded: Duration in ns to the complete parsing and loading of the document without its sub resources
        ///   - domInteractive: Duration in ns to the end of the parsing of the document
        ///   - error: Properties of the errors of the view
        ///   - firstByte: Duration in ns to the response start of the document request
        ///   - firstContentfulPaint: Duration in ns to the first rendering (deprecated in favor of `view.performance.fcp.timestamp`)
        ///   - firstInputDelay: Duration in ns of the first input event delay (deprecated in favor of `view.performance.fid.duration`)
        ///   - firstInputTargetSelector: CSS selector path of the first input target element (deprecated in favor of `view.performance.fid.target_selector`)
        ///   - firstInputTime: Duration in ns to the first input (deprecated in favor of `view.performance.fid.timestamp`)
        ///   - flutterBuildTime: Time taken for Flutter 'build' methods.
        ///   - flutterRasterTime: Time taken for Flutter to rasterize the view.
        ///   - freezeRate: Rate of freezes during the view's lifetime (in seconds per hour)
        ///   - frozenFrame: Properties of the frozen frames of the view
        ///   - frustration: Properties of the frustrations of the view
        ///   - id: UUID of the view
        ///   - inForegroundPeriods: List of the periods of time the user had the view in foreground (focused in the browser)
        ///   - interactionToNextPaint: Longest duration in ns between an interaction and the next paint (deprecated in favor of `view.performance.inp.duration`)
        ///   - interactionToNextPaintTargetSelector: CSS selector path of the interacted element corresponding to INP (deprecated in favor of `view.performance.inp.target_selector`)
        ///   - interactionToNextPaintTime: Duration in ns between start of the view and start of the INP (deprecated in favor of `view.performance.inp.timestamp`)
        ///   - interactionToNextViewTime: Duration in ns to from the last interaction on previous view to the moment the current view was displayed
        ///   - isActive: Whether the View corresponding to this event is considered active
        ///   - isFake: Whether this view was synthetically created to carry view-less events
        ///   - isSlowRendered: Whether the View had a low average refresh rate
        ///   - jsRefreshRate: The JavaScript refresh rate for React Native
        ///   - largestContentfulPaint: Duration in ns to the largest contentful paint (deprecated in favor of `view.performance.lcp.timestamp`)
        ///   - largestContentfulPaintTargetSelector: CSS selector path of the largest contentful paint element (deprecated in favor of `view.performance.lcp.target_selector`)
        ///   - loadEvent: Duration in ns to the end of the load event handler execution
        ///   - loadingTime: Duration in ns to the view is considered loaded
        ///   - loadingType: Type of the loading of the view
        ///   - longTask: Properties of the long tasks of the view
        ///   - memoryAverage: Average memory used during the view lifetime (in bytes)
        ///   - memoryMax: Peak memory used during the view lifetime (in bytes)
        ///   - name: User defined name of the view
        ///   - networkSettledTime: Duration in ns from the moment the view was started until all the initial network requests settled
        ///   - performance: Performance data. (Web Vitals, etc.)
        ///   - referrer: URL that linked to the initial view of the page
        ///   - refreshRateAverage: Average refresh rate during the view's lifetime (in frames per second)
        ///   - refreshRateMin: Minimum refresh rate during the view's lifetime (in frames per second)
        ///   - resource: Properties of the resources of the view
        ///   - slowFrames: List of slow frames during the view's lifetime
        ///   - slowFramesRate: Rate of slow frames during the view's lifetime (in milliseconds per second)
        ///   - timeSpent: Time spent on the view in ns
        ///   - url: URL of the view
        public init(
            accessibility: Accessibility? = nil,
            action: Action,
            cpuTicksCount: Double? = nil,
            cpuTicksPerSecond: Double? = nil,
            crash: Crash? = nil,
            cumulativeLayoutShift: Double? = nil,
            cumulativeLayoutShiftTargetSelector: String? = nil,
            cumulativeLayoutShiftTime: Int64? = nil,
            customTimings: CustomTimings? = nil,
            domComplete: Int64? = nil,
            domContentLoaded: Int64? = nil,
            domInteractive: Int64? = nil,
            error: Error,
            firstByte: Int64? = nil,
            firstContentfulPaint: Int64? = nil,
            firstInputDelay: Int64? = nil,
            firstInputTargetSelector: String? = nil,
            firstInputTime: Int64? = nil,
            flutterBuildTime: FlutterBuildTime? = nil,
            flutterRasterTime: FlutterRasterTime? = nil,
            freezeRate: Double? = nil,
            frozenFrame: FrozenFrame? = nil,
            frustration: Frustration? = nil,
            id: String,
            inForegroundPeriods: [InForegroundPeriods]? = nil,
            interactionToNextPaint: Int64? = nil,
            interactionToNextPaintTargetSelector: String? = nil,
            interactionToNextPaintTime: Int64? = nil,
            interactionToNextViewTime: Int64? = nil,
            isActive: Bool? = nil,
            isFake: Bool? = nil,
            isSlowRendered: Bool? = nil,
            jsRefreshRate: JsRefreshRate? = nil,
            largestContentfulPaint: Int64? = nil,
            largestContentfulPaintTargetSelector: String? = nil,
            loadEvent: Int64? = nil,
            loadingTime: Int64? = nil,
            loadingType: LoadingType? = nil,
            longTask: LongTask? = nil,
            memoryAverage: Double? = nil,
            memoryMax: Double? = nil,
            name: String? = nil,
            networkSettledTime: Int64? = nil,
            performance: Performance? = nil,
            referrer: String? = nil,
            refreshRateAverage: Double? = nil,
            refreshRateMin: Double? = nil,
            resource: Resource,
            slowFrames: [SlowFrames]? = nil,
            slowFramesRate: Double? = nil,
            timeSpent: Int64,
            url: String
        ) {
            self.accessibility = accessibility
            self.action = action
            self.cpuTicksCount = cpuTicksCount
            self.cpuTicksPerSecond = cpuTicksPerSecond
            self.crash = crash
            self.cumulativeLayoutShift = cumulativeLayoutShift
            self.cumulativeLayoutShiftTargetSelector = cumulativeLayoutShiftTargetSelector
            self.cumulativeLayoutShiftTime = cumulativeLayoutShiftTime
            self.customTimings = customTimings
            self.domComplete = domComplete
            self.domContentLoaded = domContentLoaded
            self.domInteractive = domInteractive
            self.error = error
            self.firstByte = firstByte
            self.firstContentfulPaint = firstContentfulPaint
            self.firstInputDelay = firstInputDelay
            self.firstInputTargetSelector = firstInputTargetSelector
            self.firstInputTime = firstInputTime
            self.flutterBuildTime = flutterBuildTime
            self.flutterRasterTime = flutterRasterTime
            self.freezeRate = freezeRate
            self.frozenFrame = frozenFrame
            self.frustration = frustration
            self.id = id
            self.inForegroundPeriods = inForegroundPeriods
            self.interactionToNextPaint = interactionToNextPaint
            self.interactionToNextPaintTargetSelector = interactionToNextPaintTargetSelector
            self.interactionToNextPaintTime = interactionToNextPaintTime
            self.interactionToNextViewTime = interactionToNextViewTime
            self.isActive = isActive
            self.isFake = isFake
            self.isSlowRendered = isSlowRendered
            self.jsRefreshRate = jsRefreshRate
            self.largestContentfulPaint = largestContentfulPaint
            self.largestContentfulPaintTargetSelector = largestContentfulPaintTargetSelector
            self.loadEvent = loadEvent
            self.loadingTime = loadingTime
            self.loadingType = loadingType
            self.longTask = longTask
            self.memoryAverage = memoryAverage
            self.memoryMax = memoryMax
            self.name = name
            self.networkSettledTime = networkSettledTime
            self.performance = performance
            self.referrer = referrer
            self.refreshRateAverage = refreshRateAverage
            self.refreshRateMin = refreshRateMin
            self.resource = resource
            self.slowFrames = slowFrames
            self.slowFramesRate = slowFramesRate
            self.timeSpent = timeSpent
            self.url = url
        }

        /// Accessibility properties of the view
        public struct Accessibility: Codable, Equatable {
            /// Indicates whether an alternative input method like Switch Control or Switch Access is currently enabled.
            public let assistiveSwitchEnabled: Bool?

            /// Indicates whether the system-wide AssistiveTouch feature is currently enabled.
            public let assistiveTouchEnabled: Bool?

            /// Indicates whether the system-wide bold text accessibility setting is enabled.
            public let boldTextEnabled: Bool?

            /// Indicates whether the system-wide button shapes setting is enabled.
            public let buttonShapesEnabled: Bool?

            /// Indicates whether closed captioning is enabled for media playback.
            public let closedCaptioningEnabled: Bool?

            /// Indicates whether the device display is currently using grayscale mode.
            public let grayscaleEnabled: Bool?

            /// Indicates whether the system-wide increase contrast setting is enabled.
            public let increaseContrastEnabled: Bool?

            /// Indicates whether the system-wide color inversion setting is enabled.
            public let invertColorsEnabled: Bool?

            /// Indicates whether the system-wide mono audio setting is enabled.
            public let monoAudioEnabled: Bool?

            /// Indicates whether on/off switch labels are enabled in the system settings.
            public let onOffSwitchLabelsEnabled: Bool?

            /// Indicates whether the system-wide reduce motion setting is enabled.
            public let reduceMotionEnabled: Bool?

            /// Indicates whether the system-wide reduce transparency setting is enabled.
            public let reduceTransparencyEnabled: Bool?

            /// Indicates whether the user prefers reduced animations or cross-fade transitions.
            public let reducedAnimationsEnabled: Bool?

            /// Indicates whether the right-to-left support is enabled.
            public let rtlEnabled: Bool?

            /// Indicates whether a screen reader is currently active.
            public let screenReaderEnabled: Bool?

            /// Indicates whether the Shake to Undo feature is enabled.
            public let shakeToUndoEnabled: Bool?

            /// Indicates whether the system should differentiate interface elements without relying solely on color.
            public let shouldDifferentiateWithoutColor: Bool?

            /// Indicates whether the device is currently locked to a single app through Guided Access or Screen Pinning.
            public let singleAppModeEnabled: Bool?

            /// Indicates whether the Speak Screen feature is enabled.
            public let speakScreenEnabled: Bool?

            /// Indicates whether the text-to-speech selection feature is enabled.
            public let speakSelectionEnabled: Bool?

            /// User’s preferred text scale relative to the default system size.
            public let textSize: String?

            /// Indicates whether the video autoplay setting is enabled in the system or application.
            public let videoAutoplayEnabled: Bool?

            public enum CodingKeys: String, CodingKey {
                case assistiveSwitchEnabled = "assistive_switch_enabled"
                case assistiveTouchEnabled = "assistive_touch_enabled"
                case boldTextEnabled = "bold_text_enabled"
                case buttonShapesEnabled = "button_shapes_enabled"
                case closedCaptioningEnabled = "closed_captioning_enabled"
                case grayscaleEnabled = "grayscale_enabled"
                case increaseContrastEnabled = "increase_contrast_enabled"
                case invertColorsEnabled = "invert_colors_enabled"
                case monoAudioEnabled = "mono_audio_enabled"
                case onOffSwitchLabelsEnabled = "on_off_switch_labels_enabled"
                case reduceMotionEnabled = "reduce_motion_enabled"
                case reduceTransparencyEnabled = "reduce_transparency_enabled"
                case reducedAnimationsEnabled = "reduced_animations_enabled"
                case rtlEnabled = "rtl_enabled"
                case screenReaderEnabled = "screen_reader_enabled"
                case shakeToUndoEnabled = "shake_to_undo_enabled"
                case shouldDifferentiateWithoutColor = "should_differentiate_without_color"
                case singleAppModeEnabled = "single_app_mode_enabled"
                case speakScreenEnabled = "speak_screen_enabled"
                case speakSelectionEnabled = "speak_selection_enabled"
                case textSize = "text_size"
                case videoAutoplayEnabled = "video_autoplay_enabled"
            }

            /// Accessibility properties of the view
            ///
            /// - Parameters:
            ///   - assistiveSwitchEnabled: Indicates whether an alternative input method like Switch Control or Switch Access is currently enabled.
            ///   - assistiveTouchEnabled: Indicates whether the system-wide AssistiveTouch feature is currently enabled.
            ///   - boldTextEnabled: Indicates whether the system-wide bold text accessibility setting is enabled.
            ///   - buttonShapesEnabled: Indicates whether the system-wide button shapes setting is enabled.
            ///   - closedCaptioningEnabled: Indicates whether closed captioning is enabled for media playback.
            ///   - grayscaleEnabled: Indicates whether the device display is currently using grayscale mode.
            ///   - increaseContrastEnabled: Indicates whether the system-wide increase contrast setting is enabled.
            ///   - invertColorsEnabled: Indicates whether the system-wide color inversion setting is enabled.
            ///   - monoAudioEnabled: Indicates whether the system-wide mono audio setting is enabled.
            ///   - onOffSwitchLabelsEnabled: Indicates whether on/off switch labels are enabled in the system settings.
            ///   - reduceMotionEnabled: Indicates whether the system-wide reduce motion setting is enabled.
            ///   - reduceTransparencyEnabled: Indicates whether the system-wide reduce transparency setting is enabled.
            ///   - reducedAnimationsEnabled: Indicates whether the user prefers reduced animations or cross-fade transitions.
            ///   - rtlEnabled: Indicates whether the right-to-left support is enabled.
            ///   - screenReaderEnabled: Indicates whether a screen reader is currently active.
            ///   - shakeToUndoEnabled: Indicates whether the Shake to Undo feature is enabled.
            ///   - shouldDifferentiateWithoutColor: Indicates whether the system should differentiate interface elements without relying solely on color.
            ///   - singleAppModeEnabled: Indicates whether the device is currently locked to a single app through Guided Access or Screen Pinning.
            ///   - speakScreenEnabled: Indicates whether the Speak Screen feature is enabled.
            ///   - speakSelectionEnabled: Indicates whether the text-to-speech selection feature is enabled.
            ///   - textSize: User’s preferred text scale relative to the default system size.
            ///   - videoAutoplayEnabled: Indicates whether the video autoplay setting is enabled in the system or application.
            public init(
                assistiveSwitchEnabled: Bool? = nil,
                assistiveTouchEnabled: Bool? = nil,
                boldTextEnabled: Bool? = nil,
                buttonShapesEnabled: Bool? = nil,
                closedCaptioningEnabled: Bool? = nil,
                grayscaleEnabled: Bool? = nil,
                increaseContrastEnabled: Bool? = nil,
                invertColorsEnabled: Bool? = nil,
                monoAudioEnabled: Bool? = nil,
                onOffSwitchLabelsEnabled: Bool? = nil,
                reduceMotionEnabled: Bool? = nil,
                reduceTransparencyEnabled: Bool? = nil,
                reducedAnimationsEnabled: Bool? = nil,
                rtlEnabled: Bool? = nil,
                screenReaderEnabled: Bool? = nil,
                shakeToUndoEnabled: Bool? = nil,
                shouldDifferentiateWithoutColor: Bool? = nil,
                singleAppModeEnabled: Bool? = nil,
                speakScreenEnabled: Bool? = nil,
                speakSelectionEnabled: Bool? = nil,
                textSize: String? = nil,
                videoAutoplayEnabled: Bool? = nil
            ) {
                self.assistiveSwitchEnabled = assistiveSwitchEnabled
                self.assistiveTouchEnabled = assistiveTouchEnabled
                self.boldTextEnabled = boldTextEnabled
                self.buttonShapesEnabled = buttonShapesEnabled
                self.closedCaptioningEnabled = closedCaptioningEnabled
                self.grayscaleEnabled = grayscaleEnabled
                self.increaseContrastEnabled = increaseContrastEnabled
                self.invertColorsEnabled = invertColorsEnabled
                self.monoAudioEnabled = monoAudioEnabled
                self.onOffSwitchLabelsEnabled = onOffSwitchLabelsEnabled
                self.reduceMotionEnabled = reduceMotionEnabled
                self.reduceTransparencyEnabled = reduceTransparencyEnabled
                self.reducedAnimationsEnabled = reducedAnimationsEnabled
                self.rtlEnabled = rtlEnabled
                self.screenReaderEnabled = screenReaderEnabled
                self.shakeToUndoEnabled = shakeToUndoEnabled
                self.shouldDifferentiateWithoutColor = shouldDifferentiateWithoutColor
                self.singleAppModeEnabled = singleAppModeEnabled
                self.speakScreenEnabled = speakScreenEnabled
                self.speakSelectionEnabled = speakSelectionEnabled
                self.textSize = textSize
                self.videoAutoplayEnabled = videoAutoplayEnabled
            }
        }

        /// Properties of the actions of the view
        public struct Action: Codable, Equatable {
            /// Number of actions that occurred on the view
            public let count: Int64

            public enum CodingKeys: String, CodingKey {
                case count = "count"
            }

            /// Properties of the actions of the view
            ///
            /// - Parameters:
            ///   - count: Number of actions that occurred on the view
            public init(
                count: Int64
            ) {
                self.count = count
            }
        }

        /// Properties of the crashes of the view
        public struct Crash: Codable, Equatable {
            /// Number of crashes that occurred on the view
            public let count: Int64

            public enum CodingKeys: String, CodingKey {
                case count = "count"
            }

            /// Properties of the crashes of the view
            ///
            /// - Parameters:
            ///   - count: Number of crashes that occurred on the view
            public init(
                count: Int64
            ) {
                self.count = count
            }
        }

        /// User custom timings of the view. As timing name is used as facet path, it must contain only letters, digits, or the characters - _ . @ $
        public struct CustomTimings: Codable, Equatable {
            public var customTimingsInfo: [String: Int64]

            /// User custom timings of the view. As timing name is used as facet path, it must contain only letters, digits, or the characters - _ . @ $
            ///
            /// - Parameters:
            ///   - customTimingsInfo:
            public init(
                customTimingsInfo: [String: Int64]
            ) {
                self.customTimingsInfo = customTimingsInfo
            }
        }

        /// Properties of the errors of the view
        public struct Error: Codable, Equatable {
            /// Number of errors that occurred on the view
            public let count: Int64

            public enum CodingKeys: String, CodingKey {
                case count = "count"
            }

            /// Properties of the errors of the view
            ///
            /// - Parameters:
            ///   - count: Number of errors that occurred on the view
            public init(
                count: Int64
            ) {
                self.count = count
            }
        }

        /// Time taken for Flutter 'build' methods.
        public struct FlutterBuildTime: Codable, Equatable {
            /// The average value for this metric during the view's lifetime.
            public let average: Double

            /// The maximum value seen for this metric during the view's lifetime.
            public let max: Double

            /// The maximum possible value we could see for this metric, if such a max is relevant and can vary from session to session.
            public let metricMax: Double?

            /// The minimum value seen for this metric during the view's lifetime.
            public let min: Double

            public enum CodingKeys: String, CodingKey {
                case average = "average"
                case max = "max"
                case metricMax = "metric_max"
                case min = "min"
            }

            /// Time taken for Flutter 'build' methods.
            ///
            /// - Parameters:
            ///   - average: The average value for this metric during the view's lifetime.
            ///   - max: The maximum value seen for this metric during the view's lifetime.
            ///   - metricMax: The maximum possible value we could see for this metric, if such a max is relevant and can vary from session to session.
            ///   - min: The minimum value seen for this metric during the view's lifetime.
            public init(
                average: Double,
                max: Double,
                metricMax: Double? = nil,
                min: Double
            ) {
                self.average = average
                self.max = max
                self.metricMax = metricMax
                self.min = min
            }
        }

        /// Time taken for Flutter to rasterize the view.
        public struct FlutterRasterTime: Codable, Equatable {
            /// The average value for this metric during the view's lifetime.
            public let average: Double

            /// The maximum value seen for this metric during the view's lifetime.
            public let max: Double

            /// The maximum possible value we could see for this metric, if such a max is relevant and can vary from session to session.
            public let metricMax: Double?

            /// The minimum value seen for this metric during the view's lifetime.
            public let min: Double

            public enum CodingKeys: String, CodingKey {
                case average = "average"
                case max = "max"
                case metricMax = "metric_max"
                case min = "min"
            }

            /// Time taken for Flutter to rasterize the view.
            ///
            /// - Parameters:
            ///   - average: The average value for this metric during the view's lifetime.
            ///   - max: The maximum value seen for this metric during the view's lifetime.
            ///   - metricMax: The maximum possible value we could see for this metric, if such a max is relevant and can vary from session to session.
            ///   - min: The minimum value seen for this metric during the view's lifetime.
            public init(
                average: Double,
                max: Double,
                metricMax: Double? = nil,
                min: Double
            ) {
                self.average = average
                self.max = max
                self.metricMax = metricMax
                self.min = min
            }
        }

        /// Properties of the frozen frames of the view
        public struct FrozenFrame: Codable, Equatable {
            /// Number of frozen frames that occurred on the view
            public let count: Int64

            public enum CodingKeys: String, CodingKey {
                case count = "count"
            }

            /// Properties of the frozen frames of the view
            ///
            /// - Parameters:
            ///   - count: Number of frozen frames that occurred on the view
            public init(
                count: Int64
            ) {
                self.count = count
            }
        }

        /// Properties of the frustrations of the view
        public struct Frustration: Codable, Equatable {
            /// Number of frustrations that occurred on the view
            public let count: Int64

            public enum CodingKeys: String, CodingKey {
                case count = "count"
            }

            /// Properties of the frustrations of the view
            ///
            /// - Parameters:
            ///   - count: Number of frustrations that occurred on the view
            public init(
                count: Int64
            ) {
                self.count = count
            }
        }

        /// Properties of the foreground period of the view
        public struct InForegroundPeriods: Codable, Equatable {
            /// Duration in ns of the view foreground period
            public let duration: Int64

            /// Duration in ns between start of the view and start of foreground period
            public let start: Int64

            public enum CodingKeys: String, CodingKey {
                case duration = "duration"
                case start = "start"
            }

            /// Properties of the foreground period of the view
            ///
            /// - Parameters:
            ///   - duration: Duration in ns of the view foreground period
            ///   - start: Duration in ns between start of the view and start of foreground period
            public init(
                duration: Int64,
                start: Int64
            ) {
                self.duration = duration
                self.start = start
            }
        }

        /// The JavaScript refresh rate for React Native
        public struct JsRefreshRate: Codable, Equatable {
            /// The average value for this metric during the view's lifetime.
            public let average: Double

            /// The maximum value seen for this metric during the view's lifetime.
            public let max: Double

            /// The maximum possible value we could see for this metric, if such a max is relevant and can vary from session to session.
            public let metricMax: Double?

            /// The minimum value seen for this metric during the view's lifetime.
            public let min: Double

            public enum CodingKeys: String, CodingKey {
                case average = "average"
                case max = "max"
                case metricMax = "metric_max"
                case min = "min"
            }

            /// The JavaScript refresh rate for React Native
            ///
            /// - Parameters:
            ///   - average: The average value for this metric during the view's lifetime.
            ///   - max: The maximum value seen for this metric during the view's lifetime.
            ///   - metricMax: The maximum possible value we could see for this metric, if such a max is relevant and can vary from session to session.
            ///   - min: The minimum value seen for this metric during the view's lifetime.
            public init(
                average: Double,
                max: Double,
                metricMax: Double? = nil,
                min: Double
            ) {
                self.average = average
                self.max = max
                self.metricMax = metricMax
                self.min = min
            }
        }

        /// Type of the loading of the view
        public enum LoadingType: String, Codable {
            case initialLoad = "initial_load"
            case routeChange = "route_change"
            case activityDisplay = "activity_display"
            case activityRedisplay = "activity_redisplay"
            case fragmentDisplay = "fragment_display"
            case fragmentRedisplay = "fragment_redisplay"
            case viewControllerDisplay = "view_controller_display"
            case viewControllerRedisplay = "view_controller_redisplay"
            case sessionRenewal = "session_renewal"
            case bfCache = "bf_cache"
        }

        /// Properties of the long tasks of the view
        public struct LongTask: Codable, Equatable {
            /// Number of long tasks that occurred on the view
            public let count: Int64

            public enum CodingKeys: String, CodingKey {
                case count = "count"
            }

            /// Properties of the long tasks of the view
            ///
            /// - Parameters:
            ///   - count: Number of long tasks that occurred on the view
            public init(
                count: Int64
            ) {
                self.count = count
            }
        }

        /// Performance data. (Web Vitals, etc.)
        public struct Performance: Codable, Equatable {
            /// Cumulative Layout Shift
            public let cls: CLS?

            /// First Build Complete (Flutter)
            public let fbc: FBC?

            /// First Contentful Paint
            public let fcp: FCP?

            /// First Input Delay
            public let fid: FID?

            /// Interaction to Next Paint
            public let inp: INP?

            /// Largest Contentful Paint
            public var lcp: LCP?

            public enum CodingKeys: String, CodingKey {
                case cls = "cls"
                case fbc = "fbc"
                case fcp = "fcp"
                case fid = "fid"
                case inp = "inp"
                case lcp = "lcp"
            }

            /// Performance data. (Web Vitals, etc.)
            ///
            /// - Parameters:
            ///   - cls: Cumulative Layout Shift
            ///   - fbc: First Build Complete (Flutter)
            ///   - fcp: First Contentful Paint
            ///   - fid: First Input Delay
            ///   - inp: Interaction to Next Paint
            ///   - lcp: Largest Contentful Paint
            public init(
                cls: CLS? = nil,
                fbc: FBC? = nil,
                fcp: FCP? = nil,
                fid: FID? = nil,
                inp: INP? = nil,
                lcp: LCP? = nil
            ) {
                self.cls = cls
                self.fbc = fbc
                self.fcp = fcp
                self.fid = fid
                self.inp = inp
                self.lcp = lcp
            }

            /// Cumulative Layout Shift
            public struct CLS: Codable, Equatable {
                /// Bounding client rect of the element after the layout shift
                public let currentRect: CurrentRect?

                /// Bounding client rect of the element before the layout shift
                public let previousRect: PreviousRect?

                /// Total layout shift score that occurred on the view
                public let score: Double

                /// CSS selector path of the first element (in document order) of the largest layout shift contributing to CLS
                public let targetSelector: String?

                /// The time of the largest layout shift contributing to CLS, in ns since view start.
                public let timestamp: Int64?

                public enum CodingKeys: String, CodingKey {
                    case currentRect = "current_rect"
                    case previousRect = "previous_rect"
                    case score = "score"
                    case targetSelector = "target_selector"
                    case timestamp = "timestamp"
                }

                /// Cumulative Layout Shift
                ///
                /// - Parameters:
                ///   - currentRect: Bounding client rect of the element after the layout shift
                ///   - previousRect: Bounding client rect of the element before the layout shift
                ///   - score: Total layout shift score that occurred on the view
                ///   - targetSelector: CSS selector path of the first element (in document order) of the largest layout shift contributing to CLS
                ///   - timestamp: The time of the largest layout shift contributing to CLS, in ns since view start.
                public init(
                    currentRect: CurrentRect? = nil,
                    previousRect: PreviousRect? = nil,
                    score: Double,
                    targetSelector: String? = nil,
                    timestamp: Int64? = nil
                ) {
                    self.currentRect = currentRect
                    self.previousRect = previousRect
                    self.score = score
                    self.targetSelector = targetSelector
                    self.timestamp = timestamp
                }

                /// Bounding client rect of the element after the layout shift
                public struct CurrentRect: Codable, Equatable {
                    /// The element's height
                    public let height: Double

                    /// The element's width
                    public let width: Double

                    /// The x coordinate of the element's origin
                    public let x: Double

                    /// The y coordinate of the element's origin
                    public let y: Double

                    public enum CodingKeys: String, CodingKey {
                        case height = "height"
                        case width = "width"
                        case x = "x"
                        case y = "y"
                    }

                    /// Bounding client rect of the element after the layout shift
                    ///
                    /// - Parameters:
                    ///   - height: The element's height
                    ///   - width: The element's width
                    ///   - x: The x coordinate of the element's origin
                    ///   - y: The y coordinate of the element's origin
                    public init(
                        height: Double,
                        width: Double,
                        x: Double,
                        y: Double
                    ) {
                        self.height = height
                        self.width = width
                        self.x = x
                        self.y = y
                    }
                }

                /// Bounding client rect of the element before the layout shift
                public struct PreviousRect: Codable, Equatable {
                    /// The element's height
                    public let height: Double

                    /// The element's width
                    public let width: Double

                    /// The x coordinate of the element's origin
                    public let x: Double

                    /// The y coordinate of the element's origin
                    public let y: Double

                    public enum CodingKeys: String, CodingKey {
                        case height = "height"
                        case width = "width"
                        case x = "x"
                        case y = "y"
                    }

                    /// Bounding client rect of the element before the layout shift
                    ///
                    /// - Parameters:
                    ///   - height: The element's height
                    ///   - width: The element's width
                    ///   - x: The x coordinate of the element's origin
                    ///   - y: The y coordinate of the element's origin
                    public init(
                        height: Double,
                        width: Double,
                        x: Double,
                        y: Double
                    ) {
                        self.height = height
                        self.width = width
                        self.x = x
                        self.y = y
                    }
                }
            }

            /// First Build Complete (Flutter)
            public struct FBC: Codable, Equatable {
                /// Time of all completed `build` methods after a route change, in ns since view start.
                public let timestamp: Int64

                public enum CodingKeys: String, CodingKey {
                    case timestamp = "timestamp"
                }

                /// First Build Complete (Flutter)
                ///
                /// - Parameters:
                ///   - timestamp: Time of all completed `build` methods after a route change, in ns since view start.
                public init(
                    timestamp: Int64
                ) {
                    self.timestamp = timestamp
                }
            }

            /// First Contentful Paint
            public struct FCP: Codable, Equatable {
                /// The time of the first rendering, in ns since view start.
                public let timestamp: Int64

                public enum CodingKeys: String, CodingKey {
                    case timestamp = "timestamp"
                }

                /// First Contentful Paint
                ///
                /// - Parameters:
                ///   - timestamp: The time of the first rendering, in ns since view start.
                public init(
                    timestamp: Int64
                ) {
                    self.timestamp = timestamp
                }
            }

            /// First Input Delay
            public struct FID: Codable, Equatable {
                /// Duration in ns of the first input event delay
                public let duration: Int64

                /// CSS selector path of the first input target element
                public let targetSelector: String?

                /// Time of the first input event, in ns since view start.
                public let timestamp: Int64

                public enum CodingKeys: String, CodingKey {
                    case duration = "duration"
                    case targetSelector = "target_selector"
                    case timestamp = "timestamp"
                }

                /// First Input Delay
                ///
                /// - Parameters:
                ///   - duration: Duration in ns of the first input event delay
                ///   - targetSelector: CSS selector path of the first input target element
                ///   - timestamp: Time of the first input event, in ns since view start.
                public init(
                    duration: Int64,
                    targetSelector: String? = nil,
                    timestamp: Int64
                ) {
                    self.duration = duration
                    self.targetSelector = targetSelector
                    self.timestamp = timestamp
                }
            }

            /// Interaction to Next Paint
            public struct INP: Codable, Equatable {
                /// Longest duration in ns between an interaction and the next paint
                public let duration: Int64

                /// Sub-parts of the INP
                public let subParts: SubParts?

                /// CSS selector path of the interacted element for the INP interaction
                public let targetSelector: String?

                /// Time of the start of the INP interaction, in ns since view start.
                public let timestamp: Int64?

                public enum CodingKeys: String, CodingKey {
                    case duration = "duration"
                    case subParts = "sub_parts"
                    case targetSelector = "target_selector"
                    case timestamp = "timestamp"
                }

                /// Interaction to Next Paint
                ///
                /// - Parameters:
                ///   - duration: Longest duration in ns between an interaction and the next paint
                ///   - subParts: Sub-parts of the INP
                ///   - targetSelector: CSS selector path of the interacted element for the INP interaction
                ///   - timestamp: Time of the start of the INP interaction, in ns since view start.
                public init(
                    duration: Int64,
                    subParts: SubParts? = nil,
                    targetSelector: String? = nil,
                    timestamp: Int64? = nil
                ) {
                    self.duration = duration
                    self.subParts = subParts
                    self.targetSelector = targetSelector
                    self.timestamp = timestamp
                }

                /// Sub-parts of the INP
                public struct SubParts: Codable, Equatable {
                    /// Time from the start of the input event to the start of the processing of the event
                    public let inputDelay: Int64

                    /// Rendering time happening after processing
                    public let presentationDelay: Int64

                    /// Event handler execution time
                    public let processingDuration: Int64

                    public enum CodingKeys: String, CodingKey {
                        case inputDelay = "input_delay"
                        case presentationDelay = "presentation_delay"
                        case processingDuration = "processing_duration"
                    }

                    /// Sub-parts of the INP
                    ///
                    /// - Parameters:
                    ///   - inputDelay: Time from the start of the input event to the start of the processing of the event
                    ///   - presentationDelay: Rendering time happening after processing
                    ///   - processingDuration: Event handler execution time
                    public init(
                        inputDelay: Int64,
                        presentationDelay: Int64,
                        processingDuration: Int64
                    ) {
                        self.inputDelay = inputDelay
                        self.presentationDelay = presentationDelay
                        self.processingDuration = processingDuration
                    }
                }
            }

            /// Largest Contentful Paint
            public struct LCP: Codable, Equatable {
                /// URL of the largest contentful paint element
                public var resourceUrl: String?

                /// Sub-parts of the LCP
                public let subParts: SubParts?

                /// CSS selector path of the largest contentful paint element
                public let targetSelector: String?

                /// Time of the largest contentful paint, in ns since view start.
                public let timestamp: Int64

                public enum CodingKeys: String, CodingKey {
                    case resourceUrl = "resource_url"
                    case subParts = "sub_parts"
                    case targetSelector = "target_selector"
                    case timestamp = "timestamp"
                }

                /// Largest Contentful Paint
                ///
                /// - Parameters:
                ///   - resourceUrl: URL of the largest contentful paint element
                ///   - subParts: Sub-parts of the LCP
                ///   - targetSelector: CSS selector path of the largest contentful paint element
                ///   - timestamp: Time of the largest contentful paint, in ns since view start.
                public init(
                    resourceUrl: String? = nil,
                    subParts: SubParts? = nil,
                    targetSelector: String? = nil,
                    timestamp: Int64
                ) {
                    self.resourceUrl = resourceUrl
                    self.subParts = subParts
                    self.targetSelector = targetSelector
                    self.timestamp = timestamp
                }

                /// Sub-parts of the LCP
                public struct SubParts: Codable, Equatable {
                    /// Time between first_byte and the loading start of the resource associated with the LCP
                    public let loadDelay: Int64

                    /// Time to takes to load the resource attached to the LCP
                    public let loadTime: Int64

                    /// Time between the LCP resource finishes loading and the LCP element is fully rendered
                    public let renderDelay: Int64

                    public enum CodingKeys: String, CodingKey {
                        case loadDelay = "load_delay"
                        case loadTime = "load_time"
                        case renderDelay = "render_delay"
                    }

                    /// Sub-parts of the LCP
                    ///
                    /// - Parameters:
                    ///   - loadDelay: Time between first_byte and the loading start of the resource associated with the LCP
                    ///   - loadTime: Time to takes to load the resource attached to the LCP
                    ///   - renderDelay: Time between the LCP resource finishes loading and the LCP element is fully rendered
                    public init(
                        loadDelay: Int64,
                        loadTime: Int64,
                        renderDelay: Int64
                    ) {
                        self.loadDelay = loadDelay
                        self.loadTime = loadTime
                        self.renderDelay = renderDelay
                    }
                }
            }
        }

        /// Properties of the resources of the view
        public struct Resource: Codable, Equatable {
            /// Number of resources that occurred on the view
            public let count: Int64

            public enum CodingKeys: String, CodingKey {
                case count = "count"
            }

            /// Properties of the resources of the view
            ///
            /// - Parameters:
            ///   - count: Number of resources that occurred on the view
            public init(
                count: Int64
            ) {
                self.count = count
            }
        }

        /// Properties of the slow frames
        public struct SlowFrames: Codable, Equatable {
            /// Duration in ns of the slow frame
            public let duration: Int64

            /// Duration in ns between start of the view and the start of the slow frame
            public let start: Int64

            public enum CodingKeys: String, CodingKey {
                case duration = "duration"
                case start = "start"
            }

            /// Properties of the slow frames
            ///
            /// - Parameters:
            ///   - duration: Duration in ns of the slow frame
            ///   - start: Duration in ns between start of the view and the start of the slow frame
            public init(
                duration: Int64,
                start: Int64
            ) {
                self.duration = duration
                self.start = start
            }
        }
    }
}

extension RUMViewEvent.FeatureFlags {
    public func encode(to encoder: Encoder) throws {
        // Encode dynamic properties:
        var dynamicContainer = encoder.container(keyedBy: DynamicCodingKey.self)
        let shouldRecover = encoder.shouldRecoverAttributeFailures
        try featureFlagsInfo.forEach { name, value in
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
        self.featureFlagsInfo = [:]

        try dynamicContainer.allKeys.forEach {
            self.featureFlagsInfo[$0.stringValue] = try dynamicContainer.decode(AnyCodable.self, forKey: $0)
        }
    }

    public static func == (lhs: RUMViewEvent.FeatureFlags, rhs: RUMViewEvent.FeatureFlags) -> Bool {
        lhs.featureFlagsInfo.dd == rhs.featureFlagsInfo.dd
    }
}

extension RUMViewEvent.View.CustomTimings {
    public func encode(to encoder: Encoder) throws {
        // Encode dynamic properties:
        var dynamicContainer = encoder.container(keyedBy: DynamicCodingKey.self)
        let shouldRecover = encoder.shouldRecoverAttributeFailures
        try customTimingsInfo.forEach { name, value in
            try dynamicContainer.encodeAttribute(
                value,
                forKey: DynamicCodingKey(name),
                attributeName: name,
                context: .custom,
                shouldRecover: shouldRecover
            )
        }
    }

    public init(from decoder: Decoder) throws {
        // Decode other properties into [String: Int64] dictionary:
        let dynamicContainer = try decoder.container(keyedBy: DynamicCodingKey.self)
        self.customTimingsInfo = [:]

        try dynamicContainer.allKeys.forEach {
            self.customTimingsInfo[$0.stringValue] = try dynamicContainer.decode(Int64.self, forKey: $0)
        }
    }

    public static func == (lhs: RUMViewEvent.View.CustomTimings, rhs: RUMViewEvent.View.CustomTimings) -> Bool {
        lhs.customTimingsInfo == rhs.customTimingsInfo
    }
}

/// Schema of all properties of a View Update event
public struct RUMViewUpdateEvent: RUMDataModel, Equatable {
    /// Internal properties
    public let dd: DD

    /// Account properties
    public var account: RUMAccount?

    /// Application properties
    public let application: Application

    /// Generated unique ID of the application build. Unlike version or build_version this field is not meant to be coming from the user, but rather generated by the tooling for each build.
    public let buildId: String?

    /// The build version for this application
    public let buildVersion: String?

    /// CI Visibility properties
    public let ciTest: RUMCITest?

    /// Device connectivity properties
    public let connectivity: RUMConnectivity?

    /// View Container properties (view wrapping the current view)
    public let container: Container?

    /// User provided context
    public var context: RUMEventAttributes?

    /// Start of the event in ms from epoch
    public let date: Int64

    /// Tags of the event in key:value format, separated by commas (e.g. 'env:prod,version:1.2.3')
    public let ddtags: String?

    /// Device properties
    public let device: Device?

    /// Display properties
    public let display: Display?

    /// Execution context properties
    public var executionContext: ExecutionContext?

    /// Feature flags properties
    public var featureFlags: FeatureFlags?

    /// Operating system properties
    public let os: OperatingSystem?

    /// Privacy properties
    public let privacy: Privacy?

    /// The service name for this application
    public let service: String?

    /// Session properties
    public let session: Session

    /// The source of this event
    public let source: Source?

    /// Stream properties
    public let stream: Stream?

    /// Synthetics properties
    public var synthetics: RUMSyntheticsTest?

    /// Tab properties
    public let tab: TAB?

    /// RUM event type
    public let type: String = "view_update"

    /// User properties
    public var usr: RUMUser?

    /// The version for this application
    public let version: String?

    /// View properties
    public var view: View

    public enum CodingKeys: String, CodingKey {
        case dd = "_dd"
        case account = "account"
        case application = "application"
        case buildId = "build_id"
        case buildVersion = "build_version"
        case ciTest = "ci_test"
        case connectivity = "connectivity"
        case container = "container"
        case context = "context"
        case date = "date"
        case ddtags = "ddtags"
        case device = "device"
        case display = "display"
        case executionContext = "execution_context"
        case featureFlags = "feature_flags"
        case os = "os"
        case privacy = "privacy"
        case service = "service"
        case session = "session"
        case source = "source"
        case stream = "stream"
        case synthetics = "synthetics"
        case tab = "tab"
        case type = "type"
        case usr = "usr"
        case version = "version"
        case view = "view"
    }

    /// Schema of all properties of a View Update event
    ///
    /// - Parameters:
    ///   - dd: Internal properties
    ///   - account: Account properties
    ///   - application: Application properties
    ///   - buildId: Generated unique ID of the application build. Unlike version or build_version this field is not meant to be coming from the user, but rather generated by the tooling for each build.
    ///   - buildVersion: The build version for this application
    ///   - ciTest: CI Visibility properties
    ///   - connectivity: Device connectivity properties
    ///   - container: View Container properties (view wrapping the current view)
    ///   - context: User provided context
    ///   - date: Start of the event in ms from epoch
    ///   - ddtags: Tags of the event in key:value format, separated by commas (e.g. 'env:prod,version:1.2.3')
    ///   - device: Device properties
    ///   - display: Display properties
    ///   - executionContext: Execution context properties
    ///   - featureFlags: Feature flags properties
    ///   - os: Operating system properties
    ///   - privacy: Privacy properties
    ///   - service: The service name for this application
    ///   - session: Session properties
    ///   - source: The source of this event
    ///   - stream: Stream properties
    ///   - synthetics: Synthetics properties
    ///   - tab: Tab properties
    ///   - usr: User properties
    ///   - version: The version for this application
    ///   - view: View properties
    public init(
        dd: DD,
        account: RUMAccount? = nil,
        application: Application,
        buildId: String? = nil,
        buildVersion: String? = nil,
        ciTest: RUMCITest? = nil,
        connectivity: RUMConnectivity? = nil,
        container: Container? = nil,
        context: RUMEventAttributes? = nil,
        date: Int64,
        ddtags: String? = nil,
        device: Device? = nil,
        display: Display? = nil,
        executionContext: ExecutionContext? = nil,
        featureFlags: FeatureFlags? = nil,
        os: OperatingSystem? = nil,
        privacy: Privacy? = nil,
        service: String? = nil,
        session: Session,
        source: Source? = nil,
        stream: Stream? = nil,
        synthetics: RUMSyntheticsTest? = nil,
        tab: TAB? = nil,
        usr: RUMUser? = nil,
        version: String? = nil,
        view: View
    ) {
        self.dd = dd
        self.account = account
        self.application = application
        self.buildId = buildId
        self.buildVersion = buildVersion
        self.ciTest = ciTest
        self.connectivity = connectivity
        self.container = container
        self.context = context
        self.date = date
        self.ddtags = ddtags
        self.device = device
        self.display = display
        self.executionContext = executionContext
        self.featureFlags = featureFlags
        self.os = os
        self.privacy = privacy
        self.service = service
        self.session = session
        self.source = source
        self.stream = stream
        self.synthetics = synthetics
        self.tab = tab
        self.usr = usr
        self.version = version
        self.view = view
    }

    /// Internal properties
    public struct DD: Codable, Equatable {
        /// Browser SDK version
        public let browserSdkVersion: String?

        /// Additional information of the reported Cumulative Layout Shift
        public let cls: CLS?

        /// Subset of the SDK configuration options in use during its execution
        public let configuration: Configuration?

        /// Version of the update of the view event
        public let documentVersion: Int64

        /// Version of the RUM event format
        public let formatVersion: Int64 = 2

        /// List of the page states during the view
        public let pageStates: [PageStates]?

        /// Profiling context
        public let profiling: DDProfiling?

        /// Debug metadata for Replay Sessions
        public let replayStats: ReplayStats?

        /// SDK name (e.g. 'logs', 'rum', 'rum-slim', etc.)
        public let sdkName: String?

        /// Session-related internal properties
        public let session: Session?

        public enum CodingKeys: String, CodingKey {
            case browserSdkVersion = "browser_sdk_version"
            case cls = "cls"
            case configuration = "configuration"
            case documentVersion = "document_version"
            case formatVersion = "format_version"
            case pageStates = "page_states"
            case profiling = "profiling"
            case replayStats = "replay_stats"
            case sdkName = "sdk_name"
            case session = "session"
        }

        /// Internal properties
        ///
        /// - Parameters:
        ///   - browserSdkVersion: Browser SDK version
        ///   - cls: Additional information of the reported Cumulative Layout Shift
        ///   - configuration: Subset of the SDK configuration options in use during its execution
        ///   - documentVersion: Version of the update of the view event
        ///   - pageStates: List of the page states during the view
        ///   - profiling: Profiling context
        ///   - replayStats: Debug metadata for Replay Sessions
        ///   - sdkName: SDK name (e.g. 'logs', 'rum', 'rum-slim', etc.)
        ///   - session: Session-related internal properties
        public init(
            browserSdkVersion: String? = nil,
            cls: CLS? = nil,
            configuration: Configuration? = nil,
            documentVersion: Int64,
            pageStates: [PageStates]? = nil,
            profiling: DDProfiling? = nil,
            replayStats: ReplayStats? = nil,
            sdkName: String? = nil,
            session: Session? = nil
        ) {
            self.browserSdkVersion = browserSdkVersion
            self.cls = cls
            self.configuration = configuration
            self.documentVersion = documentVersion
            self.pageStates = pageStates
            self.profiling = profiling
            self.replayStats = replayStats
            self.sdkName = sdkName
            self.session = session
        }

        /// Additional information of the reported Cumulative Layout Shift
        public struct CLS: Codable, Equatable {
            /// Pixel ratio of the device where the layout shift was reported
            public let devicePixelRatio: Double?

            public enum CodingKeys: String, CodingKey {
                case devicePixelRatio = "device_pixel_ratio"
            }

            /// Additional information of the reported Cumulative Layout Shift
            ///
            /// - Parameters:
            ///   - devicePixelRatio: Pixel ratio of the device where the layout shift was reported
            public init(
                devicePixelRatio: Double? = nil
            ) {
                self.devicePixelRatio = devicePixelRatio
            }
        }

        /// Subset of the SDK configuration options in use during its execution
        public struct Configuration: Codable, Equatable {
            /// The percentage of sessions profiled
            public let profilingSampleRate: Double?

            /// The id of the remote configuration applied to the SDK, if any
            public let remoteConfigurationId: String?

            /// Session Replay experimental features enabled in the SDK configuration
            public let sessionReplayExperimentalFeatures: [String]?

            /// The percentage of sessions with RUM & Session Replay pricing tracked
            public let sessionReplaySampleRate: Double?

            /// The percentage of sessions tracked
            public let sessionSampleRate: Double

            /// Whether session replay recording configured to start manually
            public let startSessionReplayRecordingManually: Bool?

            /// The percentage of sessions with traced resources
            public let traceSampleRate: Double?

            public enum CodingKeys: String, CodingKey {
                case profilingSampleRate = "profiling_sample_rate"
                case remoteConfigurationId = "remote_configuration_id"
                case sessionReplayExperimentalFeatures = "session_replay_experimental_features"
                case sessionReplaySampleRate = "session_replay_sample_rate"
                case sessionSampleRate = "session_sample_rate"
                case startSessionReplayRecordingManually = "start_session_replay_recording_manually"
                case traceSampleRate = "trace_sample_rate"
            }

            /// Subset of the SDK configuration options in use during its execution
            ///
            /// - Parameters:
            ///   - profilingSampleRate: The percentage of sessions profiled
            ///   - remoteConfigurationId: The id of the remote configuration applied to the SDK, if any
            ///   - sessionReplayExperimentalFeatures: Session Replay experimental features enabled in the SDK configuration
            ///   - sessionReplaySampleRate: The percentage of sessions with RUM & Session Replay pricing tracked
            ///   - sessionSampleRate: The percentage of sessions tracked
            ///   - startSessionReplayRecordingManually: Whether session replay recording configured to start manually
            ///   - traceSampleRate: The percentage of sessions with traced resources
            public init(
                profilingSampleRate: Double? = nil,
                remoteConfigurationId: String? = nil,
                sessionReplayExperimentalFeatures: [String]? = nil,
                sessionReplaySampleRate: Double? = nil,
                sessionSampleRate: Double,
                startSessionReplayRecordingManually: Bool? = nil,
                traceSampleRate: Double? = nil
            ) {
                self.profilingSampleRate = profilingSampleRate
                self.remoteConfigurationId = remoteConfigurationId
                self.sessionReplayExperimentalFeatures = sessionReplayExperimentalFeatures
                self.sessionReplaySampleRate = sessionReplaySampleRate
                self.sessionSampleRate = sessionSampleRate
                self.startSessionReplayRecordingManually = startSessionReplayRecordingManually
                self.traceSampleRate = traceSampleRate
            }
        }

        /// Properties of the page state
        public struct PageStates: Codable, Equatable {
            /// Duration in ns between start of the view and start of the page state
            public let start: Int64

            /// Page state name
            public let state: State

            public enum CodingKeys: String, CodingKey {
                case start = "start"
                case state = "state"
            }

            /// Properties of the page state
            ///
            /// - Parameters:
            ///   - start: Duration in ns between start of the view and start of the page state
            ///   - state: Page state name
            public init(
                start: Int64,
                state: State
            ) {
                self.start = start
                self.state = state
            }

            /// Page state name
            public enum State: String, Codable {
                case active = "active"
                case passive = "passive"
                case hidden = "hidden"
                case frozen = "frozen"
                case terminated = "terminated"
            }
        }

        /// Debug metadata for Replay Sessions
        public struct ReplayStats: Codable, Equatable {
            /// The number of records produced during this view lifetime
            public let recordsCount: Int64?

            /// The number of segments sent during this view lifetime
            public let segmentsCount: Int64?

            /// The total size in bytes of the segments sent during this view lifetime
            public let segmentsTotalRawSize: Int64?

            public enum CodingKeys: String, CodingKey {
                case recordsCount = "records_count"
                case segmentsCount = "segments_count"
                case segmentsTotalRawSize = "segments_total_raw_size"
            }

            /// Debug metadata for Replay Sessions
            ///
            /// - Parameters:
            ///   - recordsCount: The number of records produced during this view lifetime
            ///   - segmentsCount: The number of segments sent during this view lifetime
            ///   - segmentsTotalRawSize: The total size in bytes of the segments sent during this view lifetime
            public init(
                recordsCount: Int64? = nil,
                segmentsCount: Int64? = nil,
                segmentsTotalRawSize: Int64? = nil
            ) {
                self.recordsCount = recordsCount
                self.segmentsCount = segmentsCount
                self.segmentsTotalRawSize = segmentsTotalRawSize
            }
        }

        /// Session-related internal properties
        public struct Session: Codable, Equatable {
            /// Session plan: 1 is the plan without replay, 2 is the plan with replay (deprecated)
            public let plan: Plan?

            /// The precondition that led to the creation of the session
            public let sessionPrecondition: RUMSessionPrecondition?

            public enum CodingKeys: String, CodingKey {
                case plan = "plan"
                case sessionPrecondition = "session_precondition"
            }

            /// Session-related internal properties
            ///
            /// - Parameters:
            ///   - plan: Session plan: 1 is the plan without replay, 2 is the plan with replay (deprecated)
            ///   - sessionPrecondition: The precondition that led to the creation of the session
            public init(
                plan: Plan? = nil,
                sessionPrecondition: RUMSessionPrecondition? = nil
            ) {
                self.plan = plan
                self.sessionPrecondition = sessionPrecondition
            }

            /// Session plan: 1 is the plan without replay, 2 is the plan with replay (deprecated)
            public enum Plan: Int, Codable {
                case plan1 = 1
                case plan2 = 2
            }
        }
    }

    /// Application properties
    public struct Application: Codable, Equatable {
        /// The user's current locale as a language tag (language + region), computed from their preferences and the app's supported languages, e.g. 'es-FR'.
        public let currentLocale: String?

        /// UUID of the application
        public let id: String

        public enum CodingKeys: String, CodingKey {
            case currentLocale = "current_locale"
            case id = "id"
        }

        /// Application properties
        ///
        /// - Parameters:
        ///   - currentLocale: The user's current locale as a language tag (language + region), computed from their preferences and the app's supported languages, e.g. 'es-FR'.
        ///   - id: UUID of the application
        public init(
            currentLocale: String? = nil,
            id: String
        ) {
            self.currentLocale = currentLocale
            self.id = id
        }
    }

    /// View Container properties (view wrapping the current view)
    public struct Container: Codable, Equatable {
        /// Source of the parent view
        public let source: Source

        /// Attributes of the view's container
        public let view: View

        public enum CodingKeys: String, CodingKey {
            case source = "source"
            case view = "view"
        }

        /// View Container properties (view wrapping the current view)
        ///
        /// - Parameters:
        ///   - source: Source of the parent view
        ///   - view: Attributes of the view's container
        public init(
            source: Source,
            view: View
        ) {
            self.source = source
            self.view = view
        }

        /// Source of the parent view
        public enum Source: String, Codable {
            case android = "android"
            case ios = "ios"
            case browser = "browser"
            case flutter = "flutter"
            case reactNative = "react-native"
            case roku = "roku"
            case unity = "unity"
            case kotlinMultiplatform = "kotlin-multiplatform"
            case electron = "electron"
            case cpp = "cpp"
            case maui = "maui"
            case unreal = "unreal"
        }

        /// Attributes of the view's container
        public struct View: Codable, Equatable {
            /// ID of the parent view
            public let id: String

            public enum CodingKeys: String, CodingKey {
                case id = "id"
            }

            /// Attributes of the view's container
            ///
            /// - Parameters:
            ///   - id: ID of the parent view
            public init(
                id: String
            ) {
                self.id = id
            }
        }
    }

    /// Display properties
    public struct Display: Codable, Equatable {
        /// Scroll properties
        public let scroll: Scroll?

        /// The viewport represents the rectangular area that is currently being viewed. Content outside the viewport is not visible onscreen until scrolled into view.
        public let viewport: Viewport?

        public enum CodingKeys: String, CodingKey {
            case scroll = "scroll"
            case viewport = "viewport"
        }

        /// Display properties
        ///
        /// - Parameters:
        ///   - scroll: Scroll properties
        ///   - viewport: The viewport represents the rectangular area that is currently being viewed. Content outside the viewport is not visible onscreen until scrolled into view.
        public init(
            scroll: Scroll? = nil,
            viewport: Viewport? = nil
        ) {
            self.scroll = scroll
            self.viewport = viewport
        }

        /// Scroll properties
        public struct Scroll: Codable, Equatable {
            /// Distance between the top and the lowest point reached on this view (in pixels)
            public let maxDepth: Double

            /// Page scroll top (scrolled distance) when the maximum scroll depth was reached for this view (in pixels)
            public let maxDepthScrollTop: Double

            /// Maximum page scroll height (total height) for this view (in pixels)
            public let maxScrollHeight: Double

            /// Duration between the view start and the time the max scroll height was reached for this view (in nanoseconds)
            public let maxScrollHeightTime: Double

            public enum CodingKeys: String, CodingKey {
                case maxDepth = "max_depth"
                case maxDepthScrollTop = "max_depth_scroll_top"
                case maxScrollHeight = "max_scroll_height"
                case maxScrollHeightTime = "max_scroll_height_time"
            }

            /// Scroll properties
            ///
            /// - Parameters:
            ///   - maxDepth: Distance between the top and the lowest point reached on this view (in pixels)
            ///   - maxDepthScrollTop: Page scroll top (scrolled distance) when the maximum scroll depth was reached for this view (in pixels)
            ///   - maxScrollHeight: Maximum page scroll height (total height) for this view (in pixels)
            ///   - maxScrollHeightTime: Duration between the view start and the time the max scroll height was reached for this view (in nanoseconds)
            public init(
                maxDepth: Double,
                maxDepthScrollTop: Double,
                maxScrollHeight: Double,
                maxScrollHeightTime: Double
            ) {
                self.maxDepth = maxDepth
                self.maxDepthScrollTop = maxDepthScrollTop
                self.maxScrollHeight = maxScrollHeight
                self.maxScrollHeightTime = maxScrollHeightTime
            }
        }

        /// The viewport represents the rectangular area that is currently being viewed. Content outside the viewport is not visible onscreen until scrolled into view.
        public struct Viewport: Codable, Equatable {
            /// Height of the viewport (in pixels)
            public let height: Double

            /// Width of the viewport (in pixels)
            public let width: Double

            public enum CodingKeys: String, CodingKey {
                case height = "height"
                case width = "width"
            }

            /// The viewport represents the rectangular area that is currently being viewed. Content outside the viewport is not visible onscreen until scrolled into view.
            ///
            /// - Parameters:
            ///   - height: Height of the viewport (in pixels)
            ///   - width: Width of the viewport (in pixels)
            public init(
                height: Double,
                width: Double
            ) {
                self.height = height
                self.width = width
            }
        }
    }

    /// Execution context properties
    public struct ExecutionContext: Codable, Equatable {
        /// UUID of the execution context
        public let id: String

        /// Execution context name
        public var name: String?

        /// Type of the execution context
        public let type: ExecutionContextType

        public enum CodingKeys: String, CodingKey {
            case id = "id"
            case name = "name"
            case type = "type"
        }

        /// Execution context properties
        ///
        /// - Parameters:
        ///   - id: UUID of the execution context
        ///   - name: Execution context name
        ///   - type: Type of the execution context
        public init(
            id: String,
            name: String? = nil,
            type: ExecutionContextType
        ) {
            self.id = id
            self.name = name
            self.type = type
        }

        /// Type of the execution context
        public enum ExecutionContextType: String, Codable {
            case mainProcess = "main-process"
            case rendererProcess = "renderer-process"
            case utilityProcess = "utility-process"
        }
    }

    /// Feature flags properties
    public struct FeatureFlags: Codable, Equatable {
        public var featureFlagsInfo: [String: Encodable]

        /// Feature flags properties
        ///
        /// - Parameters:
        ///   - featureFlagsInfo:
        public init(
            featureFlagsInfo: [String: Encodable]
        ) {
            self.featureFlagsInfo = featureFlagsInfo
        }
    }

    /// Privacy properties
    public struct Privacy: Codable, Equatable {
        /// The replay privacy level
        public let replayLevel: ReplayLevel

        public enum CodingKeys: String, CodingKey {
            case replayLevel = "replay_level"
        }

        /// Privacy properties
        ///
        /// - Parameters:
        ///   - replayLevel: The replay privacy level
        public init(
            replayLevel: ReplayLevel
        ) {
            self.replayLevel = replayLevel
        }

        /// The replay privacy level
        public enum ReplayLevel: String, Codable {
            case allow = "allow"
            case mask = "mask"
            case maskUserInput = "mask-user-input"
        }
    }

    /// Session properties
    public struct Session: Codable, Equatable {
        /// Whether this session has a replay
        public let hasReplay: Bool?

        /// Whether this session has performance timeseries data
        public let hasTimeseries: Bool?

        /// UUID of the session
        public let id: String

        /// Whether this session is currently active. Set to false to manually stop a session
        public let isActive: Bool?

        /// Whether the SDK is initialised on the application's main or a secondary process
        public let isMainProcess: Bool?

        /// Whether this session has been sampled for replay
        public let sampledForReplay: Bool?

        /// Type of the session
        public let type: RUMSessionType

        public enum CodingKeys: String, CodingKey {
            case hasReplay = "has_replay"
            case hasTimeseries = "has_timeseries"
            case id = "id"
            case isActive = "is_active"
            case isMainProcess = "is_main_process"
            case sampledForReplay = "sampled_for_replay"
            case type = "type"
        }

        /// Session properties
        ///
        /// - Parameters:
        ///   - hasReplay: Whether this session has a replay
        ///   - hasTimeseries: Whether this session has performance timeseries data
        ///   - id: UUID of the session
        ///   - isActive: Whether this session is currently active. Set to false to manually stop a session
        ///   - isMainProcess: Whether the SDK is initialised on the application's main or a secondary process
        ///   - sampledForReplay: Whether this session has been sampled for replay
        ///   - type: Type of the session
        public init(
            hasReplay: Bool? = nil,
            hasTimeseries: Bool? = nil,
            id: String,
            isActive: Bool? = nil,
            isMainProcess: Bool? = nil,
            sampledForReplay: Bool? = nil,
            type: RUMSessionType
        ) {
            self.hasReplay = hasReplay
            self.hasTimeseries = hasTimeseries
            self.id = id
            self.isActive = isActive
            self.isMainProcess = isMainProcess
            self.sampledForReplay = sampledForReplay
            self.type = type
        }
    }

    /// The source of this event
    public enum Source: String, Codable {
        case android = "android"
        case ios = "ios"
        case browser = "browser"
        case flutter = "flutter"
        case reactNative = "react-native"
        case roku = "roku"
        case unity = "unity"
        case kotlinMultiplatform = "kotlin-multiplatform"
        case electron = "electron"
        case cpp = "cpp"
        case maui = "maui"
        case unreal = "unreal"
    }

    /// Stream properties
    public struct Stream: Codable, Equatable {
        /// current bitrate at the time of collection
        public let bitrate: Double?

        /// Percentage of amount of time watched relative to its total duration
        public let completionPercent: Double?

        /// How long is the content (VOD only) (in ms)
        public let duration: Double?

        /// Stream format
        public let format: String?

        /// current frames per second at the time of collection
        public let fps: Double?

        /// UUID of the stream
        public let id: String

        /// Stream resolution
        public let resolution: String?

        /// current timestamp at the time of collection
        public let timestamp: Int64?

        /// how much did the media progress since the last context update (in ms)
        public let watchTime: Double?

        public enum CodingKeys: String, CodingKey {
            case bitrate = "bitrate"
            case completionPercent = "completion_percent"
            case duration = "duration"
            case format = "format"
            case fps = "fps"
            case id = "id"
            case resolution = "resolution"
            case timestamp = "timestamp"
            case watchTime = "watch_time"
        }

        /// Stream properties
        ///
        /// - Parameters:
        ///   - bitrate: current bitrate at the time of collection
        ///   - completionPercent: Percentage of amount of time watched relative to its total duration
        ///   - duration: How long is the content (VOD only) (in ms)
        ///   - format: Stream format
        ///   - fps: current frames per second at the time of collection
        ///   - id: UUID of the stream
        ///   - resolution: Stream resolution
        ///   - timestamp: current timestamp at the time of collection
        ///   - watchTime: how much did the media progress since the last context update (in ms)
        public init(
            bitrate: Double? = nil,
            completionPercent: Double? = nil,
            duration: Double? = nil,
            format: String? = nil,
            fps: Double? = nil,
            id: String,
            resolution: String? = nil,
            timestamp: Int64? = nil,
            watchTime: Double? = nil
        ) {
            self.bitrate = bitrate
            self.completionPercent = completionPercent
            self.duration = duration
            self.format = format
            self.fps = fps
            self.id = id
            self.resolution = resolution
            self.timestamp = timestamp
            self.watchTime = watchTime
        }
    }

    /// Tab properties
    public struct TAB: Codable, Equatable {
        /// UUID of the browser tab
        public let id: String

        public enum CodingKeys: String, CodingKey {
            case id = "id"
        }

        /// Tab properties
        ///
        /// - Parameters:
        ///   - id: UUID of the browser tab
        public init(
            id: String
        ) {
            self.id = id
        }
    }

    /// View properties
    public struct View: Codable, Equatable {
        /// Accessibility properties of the view
        public let accessibility: Accessibility?

        /// Properties of the actions of the view
        public let action: Action?

        /// Total number of cpu ticks during the view's lifetime
        public let cpuTicksCount: Double?

        /// Average number of cpu ticks per second during the view's lifetime
        public let cpuTicksPerSecond: Double?

        /// Properties of the crashes of the view
        public let crash: Crash?

        /// Total layout shift score that occurred on the view (deprecated in favor of `view.performance.cls.score`)
        public let cumulativeLayoutShift: Double?

        /// CSS selector path of the first element (in document order) of the largest layout shift contributing to CLS (deprecated in favor of `view.performance.cls.target_selector`)
        public let cumulativeLayoutShiftTargetSelector: String?

        /// Duration in ns between start of the view and start of the largest layout shift contributing to CLS (deprecated in favor of `view.performance.cls.timestamp`)
        public let cumulativeLayoutShiftTime: Int64?

        /// User custom timings of the view. As timing name is used as facet path, it must contain only letters, digits, or the characters - _ . @ $
        public var customTimings: CustomTimings?

        /// Duration in ns to the complete parsing and loading of the document and its sub resources
        public let domComplete: Int64?

        /// Duration in ns to the complete parsing and loading of the document without its sub resources
        public let domContentLoaded: Int64?

        /// Duration in ns to the end of the parsing of the document
        public let domInteractive: Int64?

        /// Properties of the errors of the view
        public let error: Error?

        /// Duration in ns to the response start of the document request
        public let firstByte: Int64?

        /// Duration in ns to the first rendering (deprecated in favor of `view.performance.fcp.timestamp`)
        public let firstContentfulPaint: Int64?

        /// Duration in ns of the first input event delay (deprecated in favor of `view.performance.fid.duration`)
        public let firstInputDelay: Int64?

        /// CSS selector path of the first input target element (deprecated in favor of `view.performance.fid.target_selector`)
        public let firstInputTargetSelector: String?

        /// Duration in ns to the first input (deprecated in favor of `view.performance.fid.timestamp`)
        public let firstInputTime: Int64?

        /// Time taken for Flutter 'build' methods.
        public let flutterBuildTime: FlutterBuildTime?

        /// Time taken for Flutter to rasterize the view.
        public let flutterRasterTime: FlutterRasterTime?

        /// Rate of freezes during the view's lifetime (in seconds per hour)
        public let freezeRate: Double?

        /// Properties of the frozen frames of the view
        public let frozenFrame: FrozenFrame?

        /// Properties of the frustrations of the view
        public let frustration: Frustration?

        /// UUID of the view
        public let id: String

        /// List of the periods of time the user had the view in foreground (focused in the browser)
        public let inForegroundPeriods: [InForegroundPeriods]?

        /// Longest duration in ns between an interaction and the next paint (deprecated in favor of `view.performance.inp.duration`)
        public let interactionToNextPaint: Int64?

        /// CSS selector path of the interacted element corresponding to INP (deprecated in favor of `view.performance.inp.target_selector`)
        public let interactionToNextPaintTargetSelector: String?

        /// Duration in ns between start of the view and start of the INP (deprecated in favor of `view.performance.inp.timestamp`)
        public let interactionToNextPaintTime: Int64?

        /// Duration in ns to from the last interaction on previous view to the moment the current view was displayed
        public let interactionToNextViewTime: Int64?

        /// Whether the View corresponding to this event is considered active
        public let isActive: Bool?

        /// Whether this view was synthetically created to carry view-less events
        public let isFake: Bool?

        /// Whether the View had a low average refresh rate
        public let isSlowRendered: Bool?

        /// The JavaScript refresh rate for React Native
        public let jsRefreshRate: JsRefreshRate?

        /// Duration in ns to the largest contentful paint (deprecated in favor of `view.performance.lcp.timestamp`)
        public let largestContentfulPaint: Int64?

        /// CSS selector path of the largest contentful paint element (deprecated in favor of `view.performance.lcp.target_selector`)
        public let largestContentfulPaintTargetSelector: String?

        /// Duration in ns to the end of the load event handler execution
        public let loadEvent: Int64?

        /// Duration in ns to the view is considered loaded
        public let loadingTime: Int64?

        /// Type of the loading of the view
        public let loadingType: LoadingType?

        /// Properties of the long tasks of the view
        public let longTask: LongTask?

        /// Average memory used during the view lifetime (in bytes)
        public let memoryAverage: Double?

        /// Peak memory used during the view lifetime (in bytes)
        public let memoryMax: Double?

        /// User defined name of the view
        public var name: String?

        /// Duration in ns from the moment the view was started until all the initial network requests settled
        public let networkSettledTime: Int64?

        /// Performance data. (Web Vitals, etc.)
        public var performance: Performance?

        /// URL that linked to the initial view of the page
        public var referrer: String?

        /// Average refresh rate during the view's lifetime (in frames per second)
        public let refreshRateAverage: Double?

        /// Minimum refresh rate during the view's lifetime (in frames per second)
        public let refreshRateMin: Double?

        /// Properties of the resources of the view
        public let resource: Resource?

        /// List of slow frames during the view's lifetime
        public let slowFrames: [SlowFrames]?

        /// Rate of slow frames during the view's lifetime (in milliseconds per second)
        public let slowFramesRate: Double?

        /// Time spent on the view in ns
        public let timeSpent: Int64?

        /// URL of the view
        public var url: String

        public enum CodingKeys: String, CodingKey {
            case accessibility = "accessibility"
            case action = "action"
            case cpuTicksCount = "cpu_ticks_count"
            case cpuTicksPerSecond = "cpu_ticks_per_second"
            case crash = "crash"
            case cumulativeLayoutShift = "cumulative_layout_shift"
            case cumulativeLayoutShiftTargetSelector = "cumulative_layout_shift_target_selector"
            case cumulativeLayoutShiftTime = "cumulative_layout_shift_time"
            case customTimings = "custom_timings"
            case domComplete = "dom_complete"
            case domContentLoaded = "dom_content_loaded"
            case domInteractive = "dom_interactive"
            case error = "error"
            case firstByte = "first_byte"
            case firstContentfulPaint = "first_contentful_paint"
            case firstInputDelay = "first_input_delay"
            case firstInputTargetSelector = "first_input_target_selector"
            case firstInputTime = "first_input_time"
            case flutterBuildTime = "flutter_build_time"
            case flutterRasterTime = "flutter_raster_time"
            case freezeRate = "freeze_rate"
            case frozenFrame = "frozen_frame"
            case frustration = "frustration"
            case id = "id"
            case inForegroundPeriods = "in_foreground_periods"
            case interactionToNextPaint = "interaction_to_next_paint"
            case interactionToNextPaintTargetSelector = "interaction_to_next_paint_target_selector"
            case interactionToNextPaintTime = "interaction_to_next_paint_time"
            case interactionToNextViewTime = "interaction_to_next_view_time"
            case isActive = "is_active"
            case isFake = "is_fake"
            case isSlowRendered = "is_slow_rendered"
            case jsRefreshRate = "js_refresh_rate"
            case largestContentfulPaint = "largest_contentful_paint"
            case largestContentfulPaintTargetSelector = "largest_contentful_paint_target_selector"
            case loadEvent = "load_event"
            case loadingTime = "loading_time"
            case loadingType = "loading_type"
            case longTask = "long_task"
            case memoryAverage = "memory_average"
            case memoryMax = "memory_max"
            case name = "name"
            case networkSettledTime = "network_settled_time"
            case performance = "performance"
            case referrer = "referrer"
            case refreshRateAverage = "refresh_rate_average"
            case refreshRateMin = "refresh_rate_min"
            case resource = "resource"
            case slowFrames = "slow_frames"
            case slowFramesRate = "slow_frames_rate"
            case timeSpent = "time_spent"
            case url = "url"
        }

        /// View properties
        ///
        /// - Parameters:
        ///   - accessibility: Accessibility properties of the view
        ///   - action: Properties of the actions of the view
        ///   - cpuTicksCount: Total number of cpu ticks during the view's lifetime
        ///   - cpuTicksPerSecond: Average number of cpu ticks per second during the view's lifetime
        ///   - crash: Properties of the crashes of the view
        ///   - cumulativeLayoutShift: Total layout shift score that occurred on the view (deprecated in favor of `view.performance.cls.score`)
        ///   - cumulativeLayoutShiftTargetSelector: CSS selector path of the first element (in document order) of the largest layout shift contributing to CLS (deprecated in favor of `view.performance.cls.target_selector`)
        ///   - cumulativeLayoutShiftTime: Duration in ns between start of the view and start of the largest layout shift contributing to CLS (deprecated in favor of `view.performance.cls.timestamp`)
        ///   - customTimings: User custom timings of the view. As timing name is used as facet path, it must contain only letters, digits, or the characters - _ . @ $
        ///   - domComplete: Duration in ns to the complete parsing and loading of the document and its sub resources
        ///   - domContentLoaded: Duration in ns to the complete parsing and loading of the document without its sub resources
        ///   - domInteractive: Duration in ns to the end of the parsing of the document
        ///   - error: Properties of the errors of the view
        ///   - firstByte: Duration in ns to the response start of the document request
        ///   - firstContentfulPaint: Duration in ns to the first rendering (deprecated in favor of `view.performance.fcp.timestamp`)
        ///   - firstInputDelay: Duration in ns of the first input event delay (deprecated in favor of `view.performance.fid.duration`)
        ///   - firstInputTargetSelector: CSS selector path of the first input target element (deprecated in favor of `view.performance.fid.target_selector`)
        ///   - firstInputTime: Duration in ns to the first input (deprecated in favor of `view.performance.fid.timestamp`)
        ///   - flutterBuildTime: Time taken for Flutter 'build' methods.
        ///   - flutterRasterTime: Time taken for Flutter to rasterize the view.
        ///   - freezeRate: Rate of freezes during the view's lifetime (in seconds per hour)
        ///   - frozenFrame: Properties of the frozen frames of the view
        ///   - frustration: Properties of the frustrations of the view
        ///   - id: UUID of the view
        ///   - inForegroundPeriods: List of the periods of time the user had the view in foreground (focused in the browser)
        ///   - interactionToNextPaint: Longest duration in ns between an interaction and the next paint (deprecated in favor of `view.performance.inp.duration`)
        ///   - interactionToNextPaintTargetSelector: CSS selector path of the interacted element corresponding to INP (deprecated in favor of `view.performance.inp.target_selector`)
        ///   - interactionToNextPaintTime: Duration in ns between start of the view and start of the INP (deprecated in favor of `view.performance.inp.timestamp`)
        ///   - interactionToNextViewTime: Duration in ns to from the last interaction on previous view to the moment the current view was displayed
        ///   - isActive: Whether the View corresponding to this event is considered active
        ///   - isFake: Whether this view was synthetically created to carry view-less events
        ///   - isSlowRendered: Whether the View had a low average refresh rate
        ///   - jsRefreshRate: The JavaScript refresh rate for React Native
        ///   - largestContentfulPaint: Duration in ns to the largest contentful paint (deprecated in favor of `view.performance.lcp.timestamp`)
        ///   - largestContentfulPaintTargetSelector: CSS selector path of the largest contentful paint element (deprecated in favor of `view.performance.lcp.target_selector`)
        ///   - loadEvent: Duration in ns to the end of the load event handler execution
        ///   - loadingTime: Duration in ns to the view is considered loaded
        ///   - loadingType: Type of the loading of the view
        ///   - longTask: Properties of the long tasks of the view
        ///   - memoryAverage: Average memory used during the view lifetime (in bytes)
        ///   - memoryMax: Peak memory used during the view lifetime (in bytes)
        ///   - name: User defined name of the view
        ///   - networkSettledTime: Duration in ns from the moment the view was started until all the initial network requests settled
        ///   - performance: Performance data. (Web Vitals, etc.)
        ///   - referrer: URL that linked to the initial view of the page
        ///   - refreshRateAverage: Average refresh rate during the view's lifetime (in frames per second)
        ///   - refreshRateMin: Minimum refresh rate during the view's lifetime (in frames per second)
        ///   - resource: Properties of the resources of the view
        ///   - slowFrames: List of slow frames during the view's lifetime
        ///   - slowFramesRate: Rate of slow frames during the view's lifetime (in milliseconds per second)
        ///   - timeSpent: Time spent on the view in ns
        ///   - url: URL of the view
        public init(
            accessibility: Accessibility? = nil,
            action: Action? = nil,
            cpuTicksCount: Double? = nil,
            cpuTicksPerSecond: Double? = nil,
            crash: Crash? = nil,
            cumulativeLayoutShift: Double? = nil,
            cumulativeLayoutShiftTargetSelector: String? = nil,
            cumulativeLayoutShiftTime: Int64? = nil,
            customTimings: CustomTimings? = nil,
            domComplete: Int64? = nil,
            domContentLoaded: Int64? = nil,
            domInteractive: Int64? = nil,
            error: Error? = nil,
            firstByte: Int64? = nil,
            firstContentfulPaint: Int64? = nil,
            firstInputDelay: Int64? = nil,
            firstInputTargetSelector: String? = nil,
            firstInputTime: Int64? = nil,
            flutterBuildTime: FlutterBuildTime? = nil,
            flutterRasterTime: FlutterRasterTime? = nil,
            freezeRate: Double? = nil,
            frozenFrame: FrozenFrame? = nil,
            frustration: Frustration? = nil,
            id: String,
            inForegroundPeriods: [InForegroundPeriods]? = nil,
            interactionToNextPaint: Int64? = nil,
            interactionToNextPaintTargetSelector: String? = nil,
            interactionToNextPaintTime: Int64? = nil,
            interactionToNextViewTime: Int64? = nil,
            isActive: Bool? = nil,
            isFake: Bool? = nil,
            isSlowRendered: Bool? = nil,
            jsRefreshRate: JsRefreshRate? = nil,
            largestContentfulPaint: Int64? = nil,
            largestContentfulPaintTargetSelector: String? = nil,
            loadEvent: Int64? = nil,
            loadingTime: Int64? = nil,
            loadingType: LoadingType? = nil,
            longTask: LongTask? = nil,
            memoryAverage: Double? = nil,
            memoryMax: Double? = nil,
            name: String? = nil,
            networkSettledTime: Int64? = nil,
            performance: Performance? = nil,
            referrer: String? = nil,
            refreshRateAverage: Double? = nil,
            refreshRateMin: Double? = nil,
            resource: Resource? = nil,
            slowFrames: [SlowFrames]? = nil,
            slowFramesRate: Double? = nil,
            timeSpent: Int64? = nil,
            url: String
        ) {
            self.accessibility = accessibility
            self.action = action
            self.cpuTicksCount = cpuTicksCount
            self.cpuTicksPerSecond = cpuTicksPerSecond
            self.crash = crash
            self.cumulativeLayoutShift = cumulativeLayoutShift
            self.cumulativeLayoutShiftTargetSelector = cumulativeLayoutShiftTargetSelector
            self.cumulativeLayoutShiftTime = cumulativeLayoutShiftTime
            self.customTimings = customTimings
            self.domComplete = domComplete
            self.domContentLoaded = domContentLoaded
            self.domInteractive = domInteractive
            self.error = error
            self.firstByte = firstByte
            self.firstContentfulPaint = firstContentfulPaint
            self.firstInputDelay = firstInputDelay
            self.firstInputTargetSelector = firstInputTargetSelector
            self.firstInputTime = firstInputTime
            self.flutterBuildTime = flutterBuildTime
            self.flutterRasterTime = flutterRasterTime
            self.freezeRate = freezeRate
            self.frozenFrame = frozenFrame
            self.frustration = frustration
            self.id = id
            self.inForegroundPeriods = inForegroundPeriods
            self.interactionToNextPaint = interactionToNextPaint
            self.interactionToNextPaintTargetSelector = interactionToNextPaintTargetSelector
            self.interactionToNextPaintTime = interactionToNextPaintTime
            self.interactionToNextViewTime = interactionToNextViewTime
            self.isActive = isActive
            self.isFake = isFake
            self.isSlowRendered = isSlowRendered
            self.jsRefreshRate = jsRefreshRate
            self.largestContentfulPaint = largestContentfulPaint
            self.largestContentfulPaintTargetSelector = largestContentfulPaintTargetSelector
            self.loadEvent = loadEvent
            self.loadingTime = loadingTime
            self.loadingType = loadingType
            self.longTask = longTask
            self.memoryAverage = memoryAverage
            self.memoryMax = memoryMax
            self.name = name
            self.networkSettledTime = networkSettledTime
            self.performance = performance
            self.referrer = referrer
            self.refreshRateAverage = refreshRateAverage
            self.refreshRateMin = refreshRateMin
            self.resource = resource
            self.slowFrames = slowFrames
            self.slowFramesRate = slowFramesRate
            self.timeSpent = timeSpent
            self.url = url
        }

        /// Accessibility properties of the view
        public struct Accessibility: Codable, Equatable {
            /// Indicates whether an alternative input method like Switch Control or Switch Access is currently enabled.
            public let assistiveSwitchEnabled: Bool?

            /// Indicates whether the system-wide AssistiveTouch feature is currently enabled.
            public let assistiveTouchEnabled: Bool?

            /// Indicates whether the system-wide bold text accessibility setting is enabled.
            public let boldTextEnabled: Bool?

            /// Indicates whether the system-wide button shapes setting is enabled.
            public let buttonShapesEnabled: Bool?

            /// Indicates whether closed captioning is enabled for media playback.
            public let closedCaptioningEnabled: Bool?

            /// Indicates whether the device display is currently using grayscale mode.
            public let grayscaleEnabled: Bool?

            /// Indicates whether the system-wide increase contrast setting is enabled.
            public let increaseContrastEnabled: Bool?

            /// Indicates whether the system-wide color inversion setting is enabled.
            public let invertColorsEnabled: Bool?

            /// Indicates whether the system-wide mono audio setting is enabled.
            public let monoAudioEnabled: Bool?

            /// Indicates whether on/off switch labels are enabled in the system settings.
            public let onOffSwitchLabelsEnabled: Bool?

            /// Indicates whether the system-wide reduce motion setting is enabled.
            public let reduceMotionEnabled: Bool?

            /// Indicates whether the system-wide reduce transparency setting is enabled.
            public let reduceTransparencyEnabled: Bool?

            /// Indicates whether the user prefers reduced animations or cross-fade transitions.
            public let reducedAnimationsEnabled: Bool?

            /// Indicates whether the right-to-left support is enabled.
            public let rtlEnabled: Bool?

            /// Indicates whether a screen reader is currently active.
            public let screenReaderEnabled: Bool?

            /// Indicates whether the Shake to Undo feature is enabled.
            public let shakeToUndoEnabled: Bool?

            /// Indicates whether the system should differentiate interface elements without relying solely on color.
            public let shouldDifferentiateWithoutColor: Bool?

            /// Indicates whether the device is currently locked to a single app through Guided Access or Screen Pinning.
            public let singleAppModeEnabled: Bool?

            /// Indicates whether the Speak Screen feature is enabled.
            public let speakScreenEnabled: Bool?

            /// Indicates whether the text-to-speech selection feature is enabled.
            public let speakSelectionEnabled: Bool?

            /// User’s preferred text scale relative to the default system size.
            public let textSize: String?

            /// Indicates whether the video autoplay setting is enabled in the system or application.
            public let videoAutoplayEnabled: Bool?

            public enum CodingKeys: String, CodingKey {
                case assistiveSwitchEnabled = "assistive_switch_enabled"
                case assistiveTouchEnabled = "assistive_touch_enabled"
                case boldTextEnabled = "bold_text_enabled"
                case buttonShapesEnabled = "button_shapes_enabled"
                case closedCaptioningEnabled = "closed_captioning_enabled"
                case grayscaleEnabled = "grayscale_enabled"
                case increaseContrastEnabled = "increase_contrast_enabled"
                case invertColorsEnabled = "invert_colors_enabled"
                case monoAudioEnabled = "mono_audio_enabled"
                case onOffSwitchLabelsEnabled = "on_off_switch_labels_enabled"
                case reduceMotionEnabled = "reduce_motion_enabled"
                case reduceTransparencyEnabled = "reduce_transparency_enabled"
                case reducedAnimationsEnabled = "reduced_animations_enabled"
                case rtlEnabled = "rtl_enabled"
                case screenReaderEnabled = "screen_reader_enabled"
                case shakeToUndoEnabled = "shake_to_undo_enabled"
                case shouldDifferentiateWithoutColor = "should_differentiate_without_color"
                case singleAppModeEnabled = "single_app_mode_enabled"
                case speakScreenEnabled = "speak_screen_enabled"
                case speakSelectionEnabled = "speak_selection_enabled"
                case textSize = "text_size"
                case videoAutoplayEnabled = "video_autoplay_enabled"
            }

            /// Accessibility properties of the view
            ///
            /// - Parameters:
            ///   - assistiveSwitchEnabled: Indicates whether an alternative input method like Switch Control or Switch Access is currently enabled.
            ///   - assistiveTouchEnabled: Indicates whether the system-wide AssistiveTouch feature is currently enabled.
            ///   - boldTextEnabled: Indicates whether the system-wide bold text accessibility setting is enabled.
            ///   - buttonShapesEnabled: Indicates whether the system-wide button shapes setting is enabled.
            ///   - closedCaptioningEnabled: Indicates whether closed captioning is enabled for media playback.
            ///   - grayscaleEnabled: Indicates whether the device display is currently using grayscale mode.
            ///   - increaseContrastEnabled: Indicates whether the system-wide increase contrast setting is enabled.
            ///   - invertColorsEnabled: Indicates whether the system-wide color inversion setting is enabled.
            ///   - monoAudioEnabled: Indicates whether the system-wide mono audio setting is enabled.
            ///   - onOffSwitchLabelsEnabled: Indicates whether on/off switch labels are enabled in the system settings.
            ///   - reduceMotionEnabled: Indicates whether the system-wide reduce motion setting is enabled.
            ///   - reduceTransparencyEnabled: Indicates whether the system-wide reduce transparency setting is enabled.
            ///   - reducedAnimationsEnabled: Indicates whether the user prefers reduced animations or cross-fade transitions.
            ///   - rtlEnabled: Indicates whether the right-to-left support is enabled.
            ///   - screenReaderEnabled: Indicates whether a screen reader is currently active.
            ///   - shakeToUndoEnabled: Indicates whether the Shake to Undo feature is enabled.
            ///   - shouldDifferentiateWithoutColor: Indicates whether the system should differentiate interface elements without relying solely on color.
            ///   - singleAppModeEnabled: Indicates whether the device is currently locked to a single app through Guided Access or Screen Pinning.
            ///   - speakScreenEnabled: Indicates whether the Speak Screen feature is enabled.
            ///   - speakSelectionEnabled: Indicates whether the text-to-speech selection feature is enabled.
            ///   - textSize: User’s preferred text scale relative to the default system size.
            ///   - videoAutoplayEnabled: Indicates whether the video autoplay setting is enabled in the system or application.
            public init(
                assistiveSwitchEnabled: Bool? = nil,
                assistiveTouchEnabled: Bool? = nil,
                boldTextEnabled: Bool? = nil,
                buttonShapesEnabled: Bool? = nil,
                closedCaptioningEnabled: Bool? = nil,
                grayscaleEnabled: Bool? = nil,
                increaseContrastEnabled: Bool? = nil,
                invertColorsEnabled: Bool? = nil,
                monoAudioEnabled: Bool? = nil,
                onOffSwitchLabelsEnabled: Bool? = nil,
                reduceMotionEnabled: Bool? = nil,
                reduceTransparencyEnabled: Bool? = nil,
                reducedAnimationsEnabled: Bool? = nil,
                rtlEnabled: Bool? = nil,
                screenReaderEnabled: Bool? = nil,
                shakeToUndoEnabled: Bool? = nil,
                shouldDifferentiateWithoutColor: Bool? = nil,
                singleAppModeEnabled: Bool? = nil,
                speakScreenEnabled: Bool? = nil,
                speakSelectionEnabled: Bool? = nil,
                textSize: String? = nil,
                videoAutoplayEnabled: Bool? = nil
            ) {
                self.assistiveSwitchEnabled = assistiveSwitchEnabled
                self.assistiveTouchEnabled = assistiveTouchEnabled
                self.boldTextEnabled = boldTextEnabled
                self.buttonShapesEnabled = buttonShapesEnabled
                self.closedCaptioningEnabled = closedCaptioningEnabled
                self.grayscaleEnabled = grayscaleEnabled
                self.increaseContrastEnabled = increaseContrastEnabled
                self.invertColorsEnabled = invertColorsEnabled
                self.monoAudioEnabled = monoAudioEnabled
                self.onOffSwitchLabelsEnabled = onOffSwitchLabelsEnabled
                self.reduceMotionEnabled = reduceMotionEnabled
                self.reduceTransparencyEnabled = reduceTransparencyEnabled
                self.reducedAnimationsEnabled = reducedAnimationsEnabled
                self.rtlEnabled = rtlEnabled
                self.screenReaderEnabled = screenReaderEnabled
                self.shakeToUndoEnabled = shakeToUndoEnabled
                self.shouldDifferentiateWithoutColor = shouldDifferentiateWithoutColor
                self.singleAppModeEnabled = singleAppModeEnabled
                self.speakScreenEnabled = speakScreenEnabled
                self.speakSelectionEnabled = speakSelectionEnabled
                self.textSize = textSize
                self.videoAutoplayEnabled = videoAutoplayEnabled
            }
        }

        /// Properties of the actions of the view
        public struct Action: Codable, Equatable {
            /// Number of actions that occurred on the view
            public let count: Int64

            public enum CodingKeys: String, CodingKey {
                case count = "count"
            }

            /// Properties of the actions of the view
            ///
            /// - Parameters:
            ///   - count: Number of actions that occurred on the view
            public init(
                count: Int64
            ) {
                self.count = count
            }
        }

        /// Properties of the crashes of the view
        public struct Crash: Codable, Equatable {
            /// Number of crashes that occurred on the view
            public let count: Int64

            public enum CodingKeys: String, CodingKey {
                case count = "count"
            }

            /// Properties of the crashes of the view
            ///
            /// - Parameters:
            ///   - count: Number of crashes that occurred on the view
            public init(
                count: Int64
            ) {
                self.count = count
            }
        }

        /// User custom timings of the view. As timing name is used as facet path, it must contain only letters, digits, or the characters - _ . @ $
        public struct CustomTimings: Codable, Equatable {
            public var customTimingsInfo: [String: Int64]

            /// User custom timings of the view. As timing name is used as facet path, it must contain only letters, digits, or the characters - _ . @ $
            ///
            /// - Parameters:
            ///   - customTimingsInfo:
            public init(
                customTimingsInfo: [String: Int64]
            ) {
                self.customTimingsInfo = customTimingsInfo
            }
        }

        /// Properties of the errors of the view
        public struct Error: Codable, Equatable {
            /// Number of errors that occurred on the view
            public let count: Int64

            public enum CodingKeys: String, CodingKey {
                case count = "count"
            }

            /// Properties of the errors of the view
            ///
            /// - Parameters:
            ///   - count: Number of errors that occurred on the view
            public init(
                count: Int64
            ) {
                self.count = count
            }
        }

        /// Time taken for Flutter 'build' methods.
        public struct FlutterBuildTime: Codable, Equatable {
            /// The average value for this metric during the view's lifetime.
            public let average: Double

            /// The maximum value seen for this metric during the view's lifetime.
            public let max: Double

            /// The maximum possible value we could see for this metric, if such a max is relevant and can vary from session to session.
            public let metricMax: Double?

            /// The minimum value seen for this metric during the view's lifetime.
            public let min: Double

            public enum CodingKeys: String, CodingKey {
                case average = "average"
                case max = "max"
                case metricMax = "metric_max"
                case min = "min"
            }

            /// Time taken for Flutter 'build' methods.
            ///
            /// - Parameters:
            ///   - average: The average value for this metric during the view's lifetime.
            ///   - max: The maximum value seen for this metric during the view's lifetime.
            ///   - metricMax: The maximum possible value we could see for this metric, if such a max is relevant and can vary from session to session.
            ///   - min: The minimum value seen for this metric during the view's lifetime.
            public init(
                average: Double,
                max: Double,
                metricMax: Double? = nil,
                min: Double
            ) {
                self.average = average
                self.max = max
                self.metricMax = metricMax
                self.min = min
            }
        }

        /// Time taken for Flutter to rasterize the view.
        public struct FlutterRasterTime: Codable, Equatable {
            /// The average value for this metric during the view's lifetime.
            public let average: Double

            /// The maximum value seen for this metric during the view's lifetime.
            public let max: Double

            /// The maximum possible value we could see for this metric, if such a max is relevant and can vary from session to session.
            public let metricMax: Double?

            /// The minimum value seen for this metric during the view's lifetime.
            public let min: Double

            public enum CodingKeys: String, CodingKey {
                case average = "average"
                case max = "max"
                case metricMax = "metric_max"
                case min = "min"
            }

            /// Time taken for Flutter to rasterize the view.
            ///
            /// - Parameters:
            ///   - average: The average value for this metric during the view's lifetime.
            ///   - max: The maximum value seen for this metric during the view's lifetime.
            ///   - metricMax: The maximum possible value we could see for this metric, if such a max is relevant and can vary from session to session.
            ///   - min: The minimum value seen for this metric during the view's lifetime.
            public init(
                average: Double,
                max: Double,
                metricMax: Double? = nil,
                min: Double
            ) {
                self.average = average
                self.max = max
                self.metricMax = metricMax
                self.min = min
            }
        }

        /// Properties of the frozen frames of the view
        public struct FrozenFrame: Codable, Equatable {
            /// Number of frozen frames that occurred on the view
            public let count: Int64

            public enum CodingKeys: String, CodingKey {
                case count = "count"
            }

            /// Properties of the frozen frames of the view
            ///
            /// - Parameters:
            ///   - count: Number of frozen frames that occurred on the view
            public init(
                count: Int64
            ) {
                self.count = count
            }
        }

        /// Properties of the frustrations of the view
        public struct Frustration: Codable, Equatable {
            /// Number of frustrations that occurred on the view
            public let count: Int64

            public enum CodingKeys: String, CodingKey {
                case count = "count"
            }

            /// Properties of the frustrations of the view
            ///
            /// - Parameters:
            ///   - count: Number of frustrations that occurred on the view
            public init(
                count: Int64
            ) {
                self.count = count
            }
        }

        /// Properties of the foreground period of the view
        public struct InForegroundPeriods: Codable, Equatable {
            /// Duration in ns of the view foreground period
            public let duration: Int64

            /// Duration in ns between start of the view and start of foreground period
            public let start: Int64

            public enum CodingKeys: String, CodingKey {
                case duration = "duration"
                case start = "start"
            }

            /// Properties of the foreground period of the view
            ///
            /// - Parameters:
            ///   - duration: Duration in ns of the view foreground period
            ///   - start: Duration in ns between start of the view and start of foreground period
            public init(
                duration: Int64,
                start: Int64
            ) {
                self.duration = duration
                self.start = start
            }
        }

        /// The JavaScript refresh rate for React Native
        public struct JsRefreshRate: Codable, Equatable {
            /// The average value for this metric during the view's lifetime.
            public let average: Double

            /// The maximum value seen for this metric during the view's lifetime.
            public let max: Double

            /// The maximum possible value we could see for this metric, if such a max is relevant and can vary from session to session.
            public let metricMax: Double?

            /// The minimum value seen for this metric during the view's lifetime.
            public let min: Double

            public enum CodingKeys: String, CodingKey {
                case average = "average"
                case max = "max"
                case metricMax = "metric_max"
                case min = "min"
            }

            /// The JavaScript refresh rate for React Native
            ///
            /// - Parameters:
            ///   - average: The average value for this metric during the view's lifetime.
            ///   - max: The maximum value seen for this metric during the view's lifetime.
            ///   - metricMax: The maximum possible value we could see for this metric, if such a max is relevant and can vary from session to session.
            ///   - min: The minimum value seen for this metric during the view's lifetime.
            public init(
                average: Double,
                max: Double,
                metricMax: Double? = nil,
                min: Double
            ) {
                self.average = average
                self.max = max
                self.metricMax = metricMax
                self.min = min
            }
        }

        /// Type of the loading of the view
        public enum LoadingType: String, Codable {
            case initialLoad = "initial_load"
            case routeChange = "route_change"
            case activityDisplay = "activity_display"
            case activityRedisplay = "activity_redisplay"
            case fragmentDisplay = "fragment_display"
            case fragmentRedisplay = "fragment_redisplay"
            case viewControllerDisplay = "view_controller_display"
            case viewControllerRedisplay = "view_controller_redisplay"
            case sessionRenewal = "session_renewal"
            case bfCache = "bf_cache"
        }

        /// Properties of the long tasks of the view
        public struct LongTask: Codable, Equatable {
            /// Number of long tasks that occurred on the view
            public let count: Int64

            public enum CodingKeys: String, CodingKey {
                case count = "count"
            }

            /// Properties of the long tasks of the view
            ///
            /// - Parameters:
            ///   - count: Number of long tasks that occurred on the view
            public init(
                count: Int64
            ) {
                self.count = count
            }
        }

        /// Performance data. (Web Vitals, etc.)
        public struct Performance: Codable, Equatable {
            /// Cumulative Layout Shift
            public let cls: CLS?

            /// First Build Complete (Flutter)
            public let fbc: FBC?

            /// First Contentful Paint
            public let fcp: FCP?

            /// First Input Delay
            public let fid: FID?

            /// Interaction to Next Paint
            public let inp: INP?

            /// Largest Contentful Paint
            public var lcp: LCP?

            public enum CodingKeys: String, CodingKey {
                case cls = "cls"
                case fbc = "fbc"
                case fcp = "fcp"
                case fid = "fid"
                case inp = "inp"
                case lcp = "lcp"
            }

            /// Performance data. (Web Vitals, etc.)
            ///
            /// - Parameters:
            ///   - cls: Cumulative Layout Shift
            ///   - fbc: First Build Complete (Flutter)
            ///   - fcp: First Contentful Paint
            ///   - fid: First Input Delay
            ///   - inp: Interaction to Next Paint
            ///   - lcp: Largest Contentful Paint
            public init(
                cls: CLS? = nil,
                fbc: FBC? = nil,
                fcp: FCP? = nil,
                fid: FID? = nil,
                inp: INP? = nil,
                lcp: LCP? = nil
            ) {
                self.cls = cls
                self.fbc = fbc
                self.fcp = fcp
                self.fid = fid
                self.inp = inp
                self.lcp = lcp
            }

            /// Cumulative Layout Shift
            public struct CLS: Codable, Equatable {
                /// Bounding client rect of the element after the layout shift
                public let currentRect: CurrentRect?

                /// Bounding client rect of the element before the layout shift
                public let previousRect: PreviousRect?

                /// Total layout shift score that occurred on the view
                public let score: Double

                /// CSS selector path of the first element (in document order) of the largest layout shift contributing to CLS
                public let targetSelector: String?

                /// The time of the largest layout shift contributing to CLS, in ns since view start.
                public let timestamp: Int64?

                public enum CodingKeys: String, CodingKey {
                    case currentRect = "current_rect"
                    case previousRect = "previous_rect"
                    case score = "score"
                    case targetSelector = "target_selector"
                    case timestamp = "timestamp"
                }

                /// Cumulative Layout Shift
                ///
                /// - Parameters:
                ///   - currentRect: Bounding client rect of the element after the layout shift
                ///   - previousRect: Bounding client rect of the element before the layout shift
                ///   - score: Total layout shift score that occurred on the view
                ///   - targetSelector: CSS selector path of the first element (in document order) of the largest layout shift contributing to CLS
                ///   - timestamp: The time of the largest layout shift contributing to CLS, in ns since view start.
                public init(
                    currentRect: CurrentRect? = nil,
                    previousRect: PreviousRect? = nil,
                    score: Double,
                    targetSelector: String? = nil,
                    timestamp: Int64? = nil
                ) {
                    self.currentRect = currentRect
                    self.previousRect = previousRect
                    self.score = score
                    self.targetSelector = targetSelector
                    self.timestamp = timestamp
                }

                /// Bounding client rect of the element after the layout shift
                public struct CurrentRect: Codable, Equatable {
                    /// The element's height
                    public let height: Double

                    /// The element's width
                    public let width: Double

                    /// The x coordinate of the element's origin
                    public let x: Double

                    /// The y coordinate of the element's origin
                    public let y: Double

                    public enum CodingKeys: String, CodingKey {
                        case height = "height"
                        case width = "width"
                        case x = "x"
                        case y = "y"
                    }

                    /// Bounding client rect of the element after the layout shift
                    ///
                    /// - Parameters:
                    ///   - height: The element's height
                    ///   - width: The element's width
                    ///   - x: The x coordinate of the element's origin
                    ///   - y: The y coordinate of the element's origin
                    public init(
                        height: Double,
                        width: Double,
                        x: Double,
                        y: Double
                    ) {
                        self.height = height
                        self.width = width
                        self.x = x
                        self.y = y
                    }
                }

                /// Bounding client rect of the element before the layout shift
                public struct PreviousRect: Codable, Equatable {
                    /// The element's height
                    public let height: Double

                    /// The element's width
                    public let width: Double

                    /// The x coordinate of the element's origin
                    public let x: Double

                    /// The y coordinate of the element's origin
                    public let y: Double

                    public enum CodingKeys: String, CodingKey {
                        case height = "height"
                        case width = "width"
                        case x = "x"
                        case y = "y"
                    }

                    /// Bounding client rect of the element before the layout shift
                    ///
                    /// - Parameters:
                    ///   - height: The element's height
                    ///   - width: The element's width
                    ///   - x: The x coordinate of the element's origin
                    ///   - y: The y coordinate of the element's origin
                    public init(
                        height: Double,
                        width: Double,
                        x: Double,
                        y: Double
                    ) {
                        self.height = height
                        self.width = width
                        self.x = x
                        self.y = y
                    }
                }
            }

            /// First Build Complete (Flutter)
            public struct FBC: Codable, Equatable {
                /// Time of all completed `build` methods after a route change, in ns since view start.
                public let timestamp: Int64

                public enum CodingKeys: String, CodingKey {
                    case timestamp = "timestamp"
                }

                /// First Build Complete (Flutter)
                ///
                /// - Parameters:
                ///   - timestamp: Time of all completed `build` methods after a route change, in ns since view start.
                public init(
                    timestamp: Int64
                ) {
                    self.timestamp = timestamp
                }
            }

            /// First Contentful Paint
            public struct FCP: Codable, Equatable {
                /// The time of the first rendering, in ns since view start.
                public let timestamp: Int64

                public enum CodingKeys: String, CodingKey {
                    case timestamp = "timestamp"
                }

                /// First Contentful Paint
                ///
                /// - Parameters:
                ///   - timestamp: The time of the first rendering, in ns since view start.
                public init(
                    timestamp: Int64
                ) {
                    self.timestamp = timestamp
                }
            }

            /// First Input Delay
            public struct FID: Codable, Equatable {
                /// Duration in ns of the first input event delay
                public let duration: Int64

                /// CSS selector path of the first input target element
                public let targetSelector: String?

                /// Time of the first input event, in ns since view start.
                public let timestamp: Int64

                public enum CodingKeys: String, CodingKey {
                    case duration = "duration"
                    case targetSelector = "target_selector"
                    case timestamp = "timestamp"
                }

                /// First Input Delay
                ///
                /// - Parameters:
                ///   - duration: Duration in ns of the first input event delay
                ///   - targetSelector: CSS selector path of the first input target element
                ///   - timestamp: Time of the first input event, in ns since view start.
                public init(
                    duration: Int64,
                    targetSelector: String? = nil,
                    timestamp: Int64
                ) {
                    self.duration = duration
                    self.targetSelector = targetSelector
                    self.timestamp = timestamp
                }
            }

            /// Interaction to Next Paint
            public struct INP: Codable, Equatable {
                /// Longest duration in ns between an interaction and the next paint
                public let duration: Int64

                /// Sub-parts of the INP
                public let subParts: SubParts?

                /// CSS selector path of the interacted element for the INP interaction
                public let targetSelector: String?

                /// Time of the start of the INP interaction, in ns since view start.
                public let timestamp: Int64?

                public enum CodingKeys: String, CodingKey {
                    case duration = "duration"
                    case subParts = "sub_parts"
                    case targetSelector = "target_selector"
                    case timestamp = "timestamp"
                }

                /// Interaction to Next Paint
                ///
                /// - Parameters:
                ///   - duration: Longest duration in ns between an interaction and the next paint
                ///   - subParts: Sub-parts of the INP
                ///   - targetSelector: CSS selector path of the interacted element for the INP interaction
                ///   - timestamp: Time of the start of the INP interaction, in ns since view start.
                public init(
                    duration: Int64,
                    subParts: SubParts? = nil,
                    targetSelector: String? = nil,
                    timestamp: Int64? = nil
                ) {
                    self.duration = duration
                    self.subParts = subParts
                    self.targetSelector = targetSelector
                    self.timestamp = timestamp
                }

                /// Sub-parts of the INP
                public struct SubParts: Codable, Equatable {
                    /// Time from the start of the input event to the start of the processing of the event
                    public let inputDelay: Int64

                    /// Rendering time happening after processing
                    public let presentationDelay: Int64

                    /// Event handler execution time
                    public let processingDuration: Int64

                    public enum CodingKeys: String, CodingKey {
                        case inputDelay = "input_delay"
                        case presentationDelay = "presentation_delay"
                        case processingDuration = "processing_duration"
                    }

                    /// Sub-parts of the INP
                    ///
                    /// - Parameters:
                    ///   - inputDelay: Time from the start of the input event to the start of the processing of the event
                    ///   - presentationDelay: Rendering time happening after processing
                    ///   - processingDuration: Event handler execution time
                    public init(
                        inputDelay: Int64,
                        presentationDelay: Int64,
                        processingDuration: Int64
                    ) {
                        self.inputDelay = inputDelay
                        self.presentationDelay = presentationDelay
                        self.processingDuration = processingDuration
                    }
                }
            }

            /// Largest Contentful Paint
            public struct LCP: Codable, Equatable {
                /// URL of the largest contentful paint element
                public var resourceUrl: String?

                /// Sub-parts of the LCP
                public let subParts: SubParts?

                /// CSS selector path of the largest contentful paint element
                public let targetSelector: String?

                /// Time of the largest contentful paint, in ns since view start.
                public let timestamp: Int64

                public enum CodingKeys: String, CodingKey {
                    case resourceUrl = "resource_url"
                    case subParts = "sub_parts"
                    case targetSelector = "target_selector"
                    case timestamp = "timestamp"
                }

                /// Largest Contentful Paint
                ///
                /// - Parameters:
                ///   - resourceUrl: URL of the largest contentful paint element
                ///   - subParts: Sub-parts of the LCP
                ///   - targetSelector: CSS selector path of the largest contentful paint element
                ///   - timestamp: Time of the largest contentful paint, in ns since view start.
                public init(
                    resourceUrl: String? = nil,
                    subParts: SubParts? = nil,
                    targetSelector: String? = nil,
                    timestamp: Int64
                ) {
                    self.resourceUrl = resourceUrl
                    self.subParts = subParts
                    self.targetSelector = targetSelector
                    self.timestamp = timestamp
                }

                /// Sub-parts of the LCP
                public struct SubParts: Codable, Equatable {
                    /// Time between first_byte and the loading start of the resource associated with the LCP
                    public let loadDelay: Int64

                    /// Time to takes to load the resource attached to the LCP
                    public let loadTime: Int64

                    /// Time between the LCP resource finishes loading and the LCP element is fully rendered
                    public let renderDelay: Int64

                    public enum CodingKeys: String, CodingKey {
                        case loadDelay = "load_delay"
                        case loadTime = "load_time"
                        case renderDelay = "render_delay"
                    }

                    /// Sub-parts of the LCP
                    ///
                    /// - Parameters:
                    ///   - loadDelay: Time between first_byte and the loading start of the resource associated with the LCP
                    ///   - loadTime: Time to takes to load the resource attached to the LCP
                    ///   - renderDelay: Time between the LCP resource finishes loading and the LCP element is fully rendered
                    public init(
                        loadDelay: Int64,
                        loadTime: Int64,
                        renderDelay: Int64
                    ) {
                        self.loadDelay = loadDelay
                        self.loadTime = loadTime
                        self.renderDelay = renderDelay
                    }
                }
            }
        }

        /// Properties of the resources of the view
        public struct Resource: Codable, Equatable {
            /// Number of resources that occurred on the view
            public let count: Int64

            public enum CodingKeys: String, CodingKey {
                case count = "count"
            }

            /// Properties of the resources of the view
            ///
            /// - Parameters:
            ///   - count: Number of resources that occurred on the view
            public init(
                count: Int64
            ) {
                self.count = count
            }
        }

        /// Properties of the slow frames
        public struct SlowFrames: Codable, Equatable {
            /// Duration in ns of the slow frame
            public let duration: Int64

            /// Duration in ns between start of the view and the start of the slow frame
            public let start: Int64

            public enum CodingKeys: String, CodingKey {
                case duration = "duration"
                case start = "start"
            }

            /// Properties of the slow frames
            ///
            /// - Parameters:
            ///   - duration: Duration in ns of the slow frame
            ///   - start: Duration in ns between start of the view and the start of the slow frame
            public init(
                duration: Int64,
                start: Int64
            ) {
                self.duration = duration
                self.start = start
            }
        }
    }
}

extension RUMViewUpdateEvent.FeatureFlags {
    public func encode(to encoder: Encoder) throws {
        // Encode dynamic properties:
        var dynamicContainer = encoder.container(keyedBy: DynamicCodingKey.self)
        let shouldRecover = encoder.shouldRecoverAttributeFailures
        try featureFlagsInfo.forEach { name, value in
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
        self.featureFlagsInfo = [:]

        try dynamicContainer.allKeys.forEach {
            self.featureFlagsInfo[$0.stringValue] = try dynamicContainer.decode(AnyCodable.self, forKey: $0)
        }
    }

    public static func == (lhs: RUMViewUpdateEvent.FeatureFlags, rhs: RUMViewUpdateEvent.FeatureFlags) -> Bool {
        lhs.featureFlagsInfo.dd == rhs.featureFlagsInfo.dd
    }
}

extension RUMViewUpdateEvent.View.CustomTimings {
    public func encode(to encoder: Encoder) throws {
        // Encode dynamic properties:
        var dynamicContainer = encoder.container(keyedBy: DynamicCodingKey.self)
        let shouldRecover = encoder.shouldRecoverAttributeFailures
        try customTimingsInfo.forEach { name, value in
            try dynamicContainer.encodeAttribute(
                value,
                forKey: DynamicCodingKey(name),
                attributeName: name,
                context: .custom,
                shouldRecover: shouldRecover
            )
        }
    }

    public init(from decoder: Decoder) throws {
        // Decode other properties into [String: Int64] dictionary:
        let dynamicContainer = try decoder.container(keyedBy: DynamicCodingKey.self)
        self.customTimingsInfo = [:]

        try dynamicContainer.allKeys.forEach {
            self.customTimingsInfo[$0.stringValue] = try dynamicContainer.decode(Int64.self, forKey: $0)
        }
    }

    public static func == (lhs: RUMViewUpdateEvent.View.CustomTimings, rhs: RUMViewUpdateEvent.View.CustomTimings) -> Bool {
        lhs.customTimingsInfo == rhs.customTimingsInfo
    }
}

/// Schema for app launch metrics.
public struct RUMVitalAppLaunchEvent: RUMDataModel, Equatable {
    /// Internal properties
    public let dd: DD

    /// Account properties
    public var account: RUMAccount?

    /// Application properties
    public let application: Application

    /// Generated unique ID of the application build. Unlike version or build_version this field is not meant to be coming from the user, but rather generated by the tooling for each build.
    public let buildId: String?

    /// The build version for this application
    public let buildVersion: String?

    /// CI Visibility properties
    public let ciTest: RUMCITest?

    /// Device connectivity properties
    public let connectivity: RUMConnectivity?

    /// View Container properties (view wrapping the current view)
    public let container: Container?

    /// User provided context
    public var context: RUMEventAttributes?

    /// Start of the event in ms from epoch
    public let date: Int64

    /// Tags of the event in key:value format, separated by commas (e.g. 'env:prod,version:1.2.3')
    public let ddtags: String?

    /// Device properties
    public let device: Device?

    /// Display properties
    public let display: Display?

    /// Execution context properties
    public var executionContext: ExecutionContext?

    /// Operating system properties
    public let os: OperatingSystem?

    /// The service name for this application
    public let service: String?

    /// Session properties
    public let session: Session

    /// The source of this event
    public let source: Source?

    /// Stream properties
    public let stream: Stream?

    /// Synthetics properties
    public var synthetics: RUMSyntheticsTest?

    /// Tab properties
    public let tab: TAB?

    /// RUM event type
    public let type: String = "vital"

    /// User properties
    public var usr: RUMUser?

    /// The version for this application
    public let version: String?

    /// View properties
    public var view: View

    /// Vital properties
    public let vital: Vital

    public enum CodingKeys: String, CodingKey {
        case dd = "_dd"
        case account = "account"
        case application = "application"
        case buildId = "build_id"
        case buildVersion = "build_version"
        case ciTest = "ci_test"
        case connectivity = "connectivity"
        case container = "container"
        case context = "context"
        case date = "date"
        case ddtags = "ddtags"
        case device = "device"
        case display = "display"
        case executionContext = "execution_context"
        case os = "os"
        case service = "service"
        case session = "session"
        case source = "source"
        case stream = "stream"
        case synthetics = "synthetics"
        case tab = "tab"
        case type = "type"
        case usr = "usr"
        case version = "version"
        case view = "view"
        case vital = "vital"
    }

    /// Schema for app launch metrics.
    ///
    /// - Parameters:
    ///   - dd: Internal properties
    ///   - account: Account properties
    ///   - application: Application properties
    ///   - buildId: Generated unique ID of the application build. Unlike version or build_version this field is not meant to be coming from the user, but rather generated by the tooling for each build.
    ///   - buildVersion: The build version for this application
    ///   - ciTest: CI Visibility properties
    ///   - connectivity: Device connectivity properties
    ///   - container: View Container properties (view wrapping the current view)
    ///   - context: User provided context
    ///   - date: Start of the event in ms from epoch
    ///   - ddtags: Tags of the event in key:value format, separated by commas (e.g. 'env:prod,version:1.2.3')
    ///   - device: Device properties
    ///   - display: Display properties
    ///   - executionContext: Execution context properties
    ///   - os: Operating system properties
    ///   - service: The service name for this application
    ///   - session: Session properties
    ///   - source: The source of this event
    ///   - stream: Stream properties
    ///   - synthetics: Synthetics properties
    ///   - tab: Tab properties
    ///   - usr: User properties
    ///   - version: The version for this application
    ///   - view: View properties
    ///   - vital: Vital properties
    public init(
        dd: DD,
        account: RUMAccount? = nil,
        application: Application,
        buildId: String? = nil,
        buildVersion: String? = nil,
        ciTest: RUMCITest? = nil,
        connectivity: RUMConnectivity? = nil,
        container: Container? = nil,
        context: RUMEventAttributes? = nil,
        date: Int64,
        ddtags: String? = nil,
        device: Device? = nil,
        display: Display? = nil,
        executionContext: ExecutionContext? = nil,
        os: OperatingSystem? = nil,
        service: String? = nil,
        session: Session,
        source: Source? = nil,
        stream: Stream? = nil,
        synthetics: RUMSyntheticsTest? = nil,
        tab: TAB? = nil,
        usr: RUMUser? = nil,
        version: String? = nil,
        view: View,
        vital: Vital
    ) {
        self.dd = dd
        self.account = account
        self.application = application
        self.buildId = buildId
        self.buildVersion = buildVersion
        self.ciTest = ciTest
        self.connectivity = connectivity
        self.container = container
        self.context = context
        self.date = date
        self.ddtags = ddtags
        self.device = device
        self.display = display
        self.executionContext = executionContext
        self.os = os
        self.service = service
        self.session = session
        self.source = source
        self.stream = stream
        self.synthetics = synthetics
        self.tab = tab
        self.usr = usr
        self.version = version
        self.view = view
        self.vital = vital
    }

    /// Internal properties
    public struct DD: Codable, Equatable {
        /// Browser SDK version
        public let browserSdkVersion: String?

        /// Subset of the SDK configuration options in use during its execution
        public let configuration: Configuration?

        /// Version of the RUM event format
        public let formatVersion: Int64 = 2

        /// Profiling context
        public let profiling: DDProfiling?

        /// SDK name (e.g. 'logs', 'rum', 'rum-slim', etc.)
        public let sdkName: String?

        /// Session-related internal properties
        public let session: Session?

        public enum CodingKeys: String, CodingKey {
            case browserSdkVersion = "browser_sdk_version"
            case configuration = "configuration"
            case formatVersion = "format_version"
            case profiling = "profiling"
            case sdkName = "sdk_name"
            case session = "session"
        }

        /// Internal properties
        ///
        /// - Parameters:
        ///   - browserSdkVersion: Browser SDK version
        ///   - configuration: Subset of the SDK configuration options in use during its execution
        ///   - profiling: Profiling context
        ///   - sdkName: SDK name (e.g. 'logs', 'rum', 'rum-slim', etc.)
        ///   - session: Session-related internal properties
        public init(
            browserSdkVersion: String? = nil,
            configuration: Configuration? = nil,
            profiling: DDProfiling? = nil,
            sdkName: String? = nil,
            session: Session? = nil
        ) {
            self.browserSdkVersion = browserSdkVersion
            self.configuration = configuration
            self.profiling = profiling
            self.sdkName = sdkName
            self.session = session
        }

        /// Subset of the SDK configuration options in use during its execution
        public struct Configuration: Codable, Equatable {
            /// The percentage of sessions profiled
            public let profilingSampleRate: Double?

            /// Session Replay experimental features enabled in the SDK configuration
            public let sessionReplayExperimentalFeatures: [String]?

            /// The percentage of sessions with RUM & Session Replay pricing tracked
            public let sessionReplaySampleRate: Double?

            /// The percentage of sessions tracked
            public let sessionSampleRate: Double

            /// The percentage of sessions with traced resources
            public let traceSampleRate: Double?

            public enum CodingKeys: String, CodingKey {
                case profilingSampleRate = "profiling_sample_rate"
                case sessionReplayExperimentalFeatures = "session_replay_experimental_features"
                case sessionReplaySampleRate = "session_replay_sample_rate"
                case sessionSampleRate = "session_sample_rate"
                case traceSampleRate = "trace_sample_rate"
            }

            /// Subset of the SDK configuration options in use during its execution
            ///
            /// - Parameters:
            ///   - profilingSampleRate: The percentage of sessions profiled
            ///   - sessionReplayExperimentalFeatures: Session Replay experimental features enabled in the SDK configuration
            ///   - sessionReplaySampleRate: The percentage of sessions with RUM & Session Replay pricing tracked
            ///   - sessionSampleRate: The percentage of sessions tracked
            ///   - traceSampleRate: The percentage of sessions with traced resources
            public init(
                profilingSampleRate: Double? = nil,
                sessionReplayExperimentalFeatures: [String]? = nil,
                sessionReplaySampleRate: Double? = nil,
                sessionSampleRate: Double,
                traceSampleRate: Double? = nil
            ) {
                self.profilingSampleRate = profilingSampleRate
                self.sessionReplayExperimentalFeatures = sessionReplayExperimentalFeatures
                self.sessionReplaySampleRate = sessionReplaySampleRate
                self.sessionSampleRate = sessionSampleRate
                self.traceSampleRate = traceSampleRate
            }
        }

        /// Session-related internal properties
        public struct Session: Codable, Equatable {
            /// Session plan: 1 is the plan without replay, 2 is the plan with replay (deprecated)
            public let plan: Plan?

            /// The precondition that led to the creation of the session
            public let sessionPrecondition: RUMSessionPrecondition?

            public enum CodingKeys: String, CodingKey {
                case plan = "plan"
                case sessionPrecondition = "session_precondition"
            }

            /// Session-related internal properties
            ///
            /// - Parameters:
            ///   - plan: Session plan: 1 is the plan without replay, 2 is the plan with replay (deprecated)
            ///   - sessionPrecondition: The precondition that led to the creation of the session
            public init(
                plan: Plan? = nil,
                sessionPrecondition: RUMSessionPrecondition? = nil
            ) {
                self.plan = plan
                self.sessionPrecondition = sessionPrecondition
            }

            /// Session plan: 1 is the plan without replay, 2 is the plan with replay (deprecated)
            public enum Plan: Int, Codable {
                case plan1 = 1
                case plan2 = 2
            }
        }
    }

    /// Application properties
    public struct Application: Codable, Equatable {
        /// The user's current locale as a language tag (language + region), computed from their preferences and the app's supported languages, e.g. 'es-FR'.
        public let currentLocale: String?

        /// UUID of the application
        public let id: String

        public enum CodingKeys: String, CodingKey {
            case currentLocale = "current_locale"
            case id = "id"
        }

        /// Application properties
        ///
        /// - Parameters:
        ///   - currentLocale: The user's current locale as a language tag (language + region), computed from their preferences and the app's supported languages, e.g. 'es-FR'.
        ///   - id: UUID of the application
        public init(
            currentLocale: String? = nil,
            id: String
        ) {
            self.currentLocale = currentLocale
            self.id = id
        }
    }

    /// View Container properties (view wrapping the current view)
    public struct Container: Codable, Equatable {
        /// Source of the parent view
        public let source: Source

        /// Attributes of the view's container
        public let view: View

        public enum CodingKeys: String, CodingKey {
            case source = "source"
            case view = "view"
        }

        /// View Container properties (view wrapping the current view)
        ///
        /// - Parameters:
        ///   - source: Source of the parent view
        ///   - view: Attributes of the view's container
        public init(
            source: Source,
            view: View
        ) {
            self.source = source
            self.view = view
        }

        /// Source of the parent view
        public enum Source: String, Codable {
            case android = "android"
            case ios = "ios"
            case browser = "browser"
            case flutter = "flutter"
            case reactNative = "react-native"
            case roku = "roku"
            case unity = "unity"
            case kotlinMultiplatform = "kotlin-multiplatform"
            case electron = "electron"
            case cpp = "cpp"
            case maui = "maui"
            case unreal = "unreal"
        }

        /// Attributes of the view's container
        public struct View: Codable, Equatable {
            /// ID of the parent view
            public let id: String

            public enum CodingKeys: String, CodingKey {
                case id = "id"
            }

            /// Attributes of the view's container
            ///
            /// - Parameters:
            ///   - id: ID of the parent view
            public init(
                id: String
            ) {
                self.id = id
            }
        }
    }

    /// Display properties
    public struct Display: Codable, Equatable {
        /// The viewport represents the rectangular area that is currently being viewed. Content outside the viewport is not visible onscreen until scrolled into view.
        public let viewport: Viewport?

        public enum CodingKeys: String, CodingKey {
            case viewport = "viewport"
        }

        /// Display properties
        ///
        /// - Parameters:
        ///   - viewport: The viewport represents the rectangular area that is currently being viewed. Content outside the viewport is not visible onscreen until scrolled into view.
        public init(
            viewport: Viewport? = nil
        ) {
            self.viewport = viewport
        }

        /// The viewport represents the rectangular area that is currently being viewed. Content outside the viewport is not visible onscreen until scrolled into view.
        public struct Viewport: Codable, Equatable {
            /// Height of the viewport (in pixels)
            public let height: Double

            /// Width of the viewport (in pixels)
            public let width: Double

            public enum CodingKeys: String, CodingKey {
                case height = "height"
                case width = "width"
            }

            /// The viewport represents the rectangular area that is currently being viewed. Content outside the viewport is not visible onscreen until scrolled into view.
            ///
            /// - Parameters:
            ///   - height: Height of the viewport (in pixels)
            ///   - width: Width of the viewport (in pixels)
            public init(
                height: Double,
                width: Double
            ) {
                self.height = height
                self.width = width
            }
        }
    }

    /// Execution context properties
    public struct ExecutionContext: Codable, Equatable {
        /// UUID of the execution context
        public let id: String

        /// Execution context name
        public var name: String?

        /// Type of the execution context
        public let type: ExecutionContextType

        public enum CodingKeys: String, CodingKey {
            case id = "id"
            case name = "name"
            case type = "type"
        }

        /// Execution context properties
        ///
        /// - Parameters:
        ///   - id: UUID of the execution context
        ///   - name: Execution context name
        ///   - type: Type of the execution context
        public init(
            id: String,
            name: String? = nil,
            type: ExecutionContextType
        ) {
            self.id = id
            self.name = name
            self.type = type
        }

        /// Type of the execution context
        public enum ExecutionContextType: String, Codable {
            case mainProcess = "main-process"
            case rendererProcess = "renderer-process"
            case utilityProcess = "utility-process"
        }
    }

    /// Session properties
    public struct Session: Codable, Equatable {
        /// Whether this session has a replay
        public let hasReplay: Bool?

        /// Whether this session has performance timeseries data
        public let hasTimeseries: Bool?

        /// UUID of the session
        public let id: String

        /// Whether the SDK is initialised on the application's main or a secondary process
        public let isMainProcess: Bool?

        /// Type of the session
        public let type: RUMSessionType

        public enum CodingKeys: String, CodingKey {
            case hasReplay = "has_replay"
            case hasTimeseries = "has_timeseries"
            case id = "id"
            case isMainProcess = "is_main_process"
            case type = "type"
        }

        /// Session properties
        ///
        /// - Parameters:
        ///   - hasReplay: Whether this session has a replay
        ///   - hasTimeseries: Whether this session has performance timeseries data
        ///   - id: UUID of the session
        ///   - isMainProcess: Whether the SDK is initialised on the application's main or a secondary process
        ///   - type: Type of the session
        public init(
            hasReplay: Bool? = nil,
            hasTimeseries: Bool? = nil,
            id: String,
            isMainProcess: Bool? = nil,
            type: RUMSessionType
        ) {
            self.hasReplay = hasReplay
            self.hasTimeseries = hasTimeseries
            self.id = id
            self.isMainProcess = isMainProcess
            self.type = type
        }
    }

    /// The source of this event
    public enum Source: String, Codable {
        case android = "android"
        case ios = "ios"
        case browser = "browser"
        case flutter = "flutter"
        case reactNative = "react-native"
        case roku = "roku"
        case unity = "unity"
        case kotlinMultiplatform = "kotlin-multiplatform"
        case electron = "electron"
        case cpp = "cpp"
        case maui = "maui"
        case unreal = "unreal"
    }

    /// Stream properties
    public struct Stream: Codable, Equatable {
        /// UUID of the stream
        public let id: String

        public enum CodingKeys: String, CodingKey {
            case id = "id"
        }

        /// Stream properties
        ///
        /// - Parameters:
        ///   - id: UUID of the stream
        public init(
            id: String
        ) {
            self.id = id
        }
    }

    /// Tab properties
    public struct TAB: Codable, Equatable {
        /// UUID of the browser tab
        public let id: String

        public enum CodingKeys: String, CodingKey {
            case id = "id"
        }

        /// Tab properties
        ///
        /// - Parameters:
        ///   - id: UUID of the browser tab
        public init(
            id: String
        ) {
            self.id = id
        }
    }

    /// View properties
    public struct View: Codable, Equatable {
        /// UUID of the view
        public let id: String

        /// Whether this view was synthetically created to carry view-less events
        public let isFake: Bool?

        /// User defined name of the view
        public var name: String?

        /// URL that linked to the initial view of the page
        public var referrer: String?

        /// URL of the view
        public var url: String

        public enum CodingKeys: String, CodingKey {
            case id = "id"
            case isFake = "is_fake"
            case name = "name"
            case referrer = "referrer"
            case url = "url"
        }

        /// View properties
        ///
        /// - Parameters:
        ///   - id: UUID of the view
        ///   - isFake: Whether this view was synthetically created to carry view-less events
        ///   - name: User defined name of the view
        ///   - referrer: URL that linked to the initial view of the page
        ///   - url: URL of the view
        public init(
            id: String,
            isFake: Bool? = nil,
            name: String? = nil,
            referrer: String? = nil,
            url: String
        ) {
            self.id = id
            self.isFake = isFake
            self.name = name
            self.referrer = referrer
            self.url = url
        }
    }

    /// Vital properties
    public struct Vital: Codable, Equatable {
        /// The metric of the app launch.
        public let appLaunchMetric: AppLaunchMetric

        /// Description of the vital. It can be used as a secondary identifier (URL, React component name...)
        public let vitalDescription: String?

        /// Duration of the vital in nanoseconds.
        public let duration: Double

        /// If the app launch had a saved instance state bundle.
        public let hasSavedInstanceStateBundle: Bool?

        /// UUID of the vital
        public let id: String

        /// Whether the app launch was prewarmed.
        public let isPrewarmed: Bool?

        /// Name of the vital, as it is also used as facet path for its value, it must contain only letters, digits, or the characters - _ . @ $
        public let name: String?

        /// The type of the app launch.
        public let startupType: StartupType?

        /// Type of the vital.
        public let type: String = "app_launch"

        public enum CodingKeys: String, CodingKey {
            case appLaunchMetric = "app_launch_metric"
            case vitalDescription = "description"
            case duration = "duration"
            case hasSavedInstanceStateBundle = "has_saved_instance_state_bundle"
            case id = "id"
            case isPrewarmed = "is_prewarmed"
            case name = "name"
            case startupType = "startup_type"
            case type = "type"
        }

        /// Vital properties
        ///
        /// - Parameters:
        ///   - appLaunchMetric: The metric of the app launch.
        ///   - vitalDescription: Description of the vital. It can be used as a secondary identifier (URL, React component name...)
        ///   - duration: Duration of the vital in nanoseconds.
        ///   - hasSavedInstanceStateBundle: If the app launch had a saved instance state bundle.
        ///   - id: UUID of the vital
        ///   - isPrewarmed: Whether the app launch was prewarmed.
        ///   - name: Name of the vital, as it is also used as facet path for its value, it must contain only letters, digits, or the characters - _ . @ $
        ///   - startupType: The type of the app launch.
        public init(
            appLaunchMetric: AppLaunchMetric,
            vitalDescription: String? = nil,
            duration: Double,
            hasSavedInstanceStateBundle: Bool? = nil,
            id: String,
            isPrewarmed: Bool? = nil,
            name: String? = nil,
            startupType: StartupType? = nil
        ) {
            self.appLaunchMetric = appLaunchMetric
            self.vitalDescription = vitalDescription
            self.duration = duration
            self.hasSavedInstanceStateBundle = hasSavedInstanceStateBundle
            self.id = id
            self.isPrewarmed = isPrewarmed
            self.name = name
            self.startupType = startupType
        }

        /// The metric of the app launch.
        public enum AppLaunchMetric: String, Codable {
            case ttid = "ttid"
            case ttfd = "ttfd"
        }

        /// The type of the app launch.
        public enum StartupType: String, Codable {
            case coldStart = "cold_start"
            case warmStart = "warm_start"
        }
    }
}

/// Schema for a duration vital event.
public struct RUMVitalDurationEvent: RUMDataModel, Equatable {
    /// Internal properties
    public let dd: DD

    /// Account properties
    public var account: RUMAccount?

    /// Application properties
    public let application: Application

    /// Generated unique ID of the application build. Unlike version or build_version this field is not meant to be coming from the user, but rather generated by the tooling for each build.
    public let buildId: String?

    /// The build version for this application
    public let buildVersion: String?

    /// CI Visibility properties
    public let ciTest: RUMCITest?

    /// Device connectivity properties
    public let connectivity: RUMConnectivity?

    /// View Container properties (view wrapping the current view)
    public let container: Container?

    /// User provided context
    public var context: RUMEventAttributes?

    /// Start of the event in ms from epoch
    public let date: Int64

    /// Tags of the event in key:value format, separated by commas (e.g. 'env:prod,version:1.2.3')
    public let ddtags: String?

    /// Device properties
    public let device: Device?

    /// Display properties
    public let display: Display?

    /// Execution context properties
    public var executionContext: ExecutionContext?

    /// Operating system properties
    public let os: OperatingSystem?

    /// The service name for this application
    public let service: String?

    /// Session properties
    public let session: Session

    /// The source of this event
    public let source: Source?

    /// Stream properties
    public let stream: Stream?

    /// Synthetics properties
    public var synthetics: RUMSyntheticsTest?

    /// Tab properties
    public let tab: TAB?

    /// RUM event type
    public let type: String = "vital"

    /// User properties
    public var usr: RUMUser?

    /// The version for this application
    public let version: String?

    /// View properties
    public var view: View

    /// Vital properties
    public let vital: Vital

    public enum CodingKeys: String, CodingKey {
        case dd = "_dd"
        case account = "account"
        case application = "application"
        case buildId = "build_id"
        case buildVersion = "build_version"
        case ciTest = "ci_test"
        case connectivity = "connectivity"
        case container = "container"
        case context = "context"
        case date = "date"
        case ddtags = "ddtags"
        case device = "device"
        case display = "display"
        case executionContext = "execution_context"
        case os = "os"
        case service = "service"
        case session = "session"
        case source = "source"
        case stream = "stream"
        case synthetics = "synthetics"
        case tab = "tab"
        case type = "type"
        case usr = "usr"
        case version = "version"
        case view = "view"
        case vital = "vital"
    }

    /// Schema for a duration vital event.
    ///
    /// - Parameters:
    ///   - dd: Internal properties
    ///   - account: Account properties
    ///   - application: Application properties
    ///   - buildId: Generated unique ID of the application build. Unlike version or build_version this field is not meant to be coming from the user, but rather generated by the tooling for each build.
    ///   - buildVersion: The build version for this application
    ///   - ciTest: CI Visibility properties
    ///   - connectivity: Device connectivity properties
    ///   - container: View Container properties (view wrapping the current view)
    ///   - context: User provided context
    ///   - date: Start of the event in ms from epoch
    ///   - ddtags: Tags of the event in key:value format, separated by commas (e.g. 'env:prod,version:1.2.3')
    ///   - device: Device properties
    ///   - display: Display properties
    ///   - executionContext: Execution context properties
    ///   - os: Operating system properties
    ///   - service: The service name for this application
    ///   - session: Session properties
    ///   - source: The source of this event
    ///   - stream: Stream properties
    ///   - synthetics: Synthetics properties
    ///   - tab: Tab properties
    ///   - usr: User properties
    ///   - version: The version for this application
    ///   - view: View properties
    ///   - vital: Vital properties
    public init(
        dd: DD,
        account: RUMAccount? = nil,
        application: Application,
        buildId: String? = nil,
        buildVersion: String? = nil,
        ciTest: RUMCITest? = nil,
        connectivity: RUMConnectivity? = nil,
        container: Container? = nil,
        context: RUMEventAttributes? = nil,
        date: Int64,
        ddtags: String? = nil,
        device: Device? = nil,
        display: Display? = nil,
        executionContext: ExecutionContext? = nil,
        os: OperatingSystem? = nil,
        service: String? = nil,
        session: Session,
        source: Source? = nil,
        stream: Stream? = nil,
        synthetics: RUMSyntheticsTest? = nil,
        tab: TAB? = nil,
        usr: RUMUser? = nil,
        version: String? = nil,
        view: View,
        vital: Vital
    ) {
        self.dd = dd
        self.account = account
        self.application = application
        self.buildId = buildId
        self.buildVersion = buildVersion
        self.ciTest = ciTest
        self.connectivity = connectivity
        self.container = container
        self.context = context
        self.date = date
        self.ddtags = ddtags
        self.device = device
        self.display = display
        self.executionContext = executionContext
        self.os = os
        self.service = service
        self.session = session
        self.source = source
        self.stream = stream
        self.synthetics = synthetics
        self.tab = tab
        self.usr = usr
        self.version = version
        self.view = view
        self.vital = vital
    }

    /// Internal properties
    public struct DD: Codable, Equatable {
        /// Browser SDK version
        public let browserSdkVersion: String?

        /// Subset of the SDK configuration options in use during its execution
        public let configuration: Configuration?

        /// Version of the RUM event format
        public let formatVersion: Int64 = 2

        /// Profiling context
        public let profiling: DDProfiling?

        /// SDK name (e.g. 'logs', 'rum', 'rum-slim', etc.)
        public let sdkName: String?

        /// Session-related internal properties
        public let session: Session?

        public enum CodingKeys: String, CodingKey {
            case browserSdkVersion = "browser_sdk_version"
            case configuration = "configuration"
            case formatVersion = "format_version"
            case profiling = "profiling"
            case sdkName = "sdk_name"
            case session = "session"
        }

        /// Internal properties
        ///
        /// - Parameters:
        ///   - browserSdkVersion: Browser SDK version
        ///   - configuration: Subset of the SDK configuration options in use during its execution
        ///   - profiling: Profiling context
        ///   - sdkName: SDK name (e.g. 'logs', 'rum', 'rum-slim', etc.)
        ///   - session: Session-related internal properties
        public init(
            browserSdkVersion: String? = nil,
            configuration: Configuration? = nil,
            profiling: DDProfiling? = nil,
            sdkName: String? = nil,
            session: Session? = nil
        ) {
            self.browserSdkVersion = browserSdkVersion
            self.configuration = configuration
            self.profiling = profiling
            self.sdkName = sdkName
            self.session = session
        }

        /// Subset of the SDK configuration options in use during its execution
        public struct Configuration: Codable, Equatable {
            /// The percentage of sessions profiled
            public let profilingSampleRate: Double?

            /// Session Replay experimental features enabled in the SDK configuration
            public let sessionReplayExperimentalFeatures: [String]?

            /// The percentage of sessions with RUM & Session Replay pricing tracked
            public let sessionReplaySampleRate: Double?

            /// The percentage of sessions tracked
            public let sessionSampleRate: Double

            /// The percentage of sessions with traced resources
            public let traceSampleRate: Double?

            public enum CodingKeys: String, CodingKey {
                case profilingSampleRate = "profiling_sample_rate"
                case sessionReplayExperimentalFeatures = "session_replay_experimental_features"
                case sessionReplaySampleRate = "session_replay_sample_rate"
                case sessionSampleRate = "session_sample_rate"
                case traceSampleRate = "trace_sample_rate"
            }

            /// Subset of the SDK configuration options in use during its execution
            ///
            /// - Parameters:
            ///   - profilingSampleRate: The percentage of sessions profiled
            ///   - sessionReplayExperimentalFeatures: Session Replay experimental features enabled in the SDK configuration
            ///   - sessionReplaySampleRate: The percentage of sessions with RUM & Session Replay pricing tracked
            ///   - sessionSampleRate: The percentage of sessions tracked
            ///   - traceSampleRate: The percentage of sessions with traced resources
            public init(
                profilingSampleRate: Double? = nil,
                sessionReplayExperimentalFeatures: [String]? = nil,
                sessionReplaySampleRate: Double? = nil,
                sessionSampleRate: Double,
                traceSampleRate: Double? = nil
            ) {
                self.profilingSampleRate = profilingSampleRate
                self.sessionReplayExperimentalFeatures = sessionReplayExperimentalFeatures
                self.sessionReplaySampleRate = sessionReplaySampleRate
                self.sessionSampleRate = sessionSampleRate
                self.traceSampleRate = traceSampleRate
            }
        }

        /// Session-related internal properties
        public struct Session: Codable, Equatable {
            /// Session plan: 1 is the plan without replay, 2 is the plan with replay (deprecated)
            public let plan: Plan?

            /// The precondition that led to the creation of the session
            public let sessionPrecondition: RUMSessionPrecondition?

            public enum CodingKeys: String, CodingKey {
                case plan = "plan"
                case sessionPrecondition = "session_precondition"
            }

            /// Session-related internal properties
            ///
            /// - Parameters:
            ///   - plan: Session plan: 1 is the plan without replay, 2 is the plan with replay (deprecated)
            ///   - sessionPrecondition: The precondition that led to the creation of the session
            public init(
                plan: Plan? = nil,
                sessionPrecondition: RUMSessionPrecondition? = nil
            ) {
                self.plan = plan
                self.sessionPrecondition = sessionPrecondition
            }

            /// Session plan: 1 is the plan without replay, 2 is the plan with replay (deprecated)
            public enum Plan: Int, Codable {
                case plan1 = 1
                case plan2 = 2
            }
        }
    }

    /// Application properties
    public struct Application: Codable, Equatable {
        /// The user's current locale as a language tag (language + region), computed from their preferences and the app's supported languages, e.g. 'es-FR'.
        public let currentLocale: String?

        /// UUID of the application
        public let id: String

        public enum CodingKeys: String, CodingKey {
            case currentLocale = "current_locale"
            case id = "id"
        }

        /// Application properties
        ///
        /// - Parameters:
        ///   - currentLocale: The user's current locale as a language tag (language + region), computed from their preferences and the app's supported languages, e.g. 'es-FR'.
        ///   - id: UUID of the application
        public init(
            currentLocale: String? = nil,
            id: String
        ) {
            self.currentLocale = currentLocale
            self.id = id
        }
    }

    /// View Container properties (view wrapping the current view)
    public struct Container: Codable, Equatable {
        /// Source of the parent view
        public let source: Source

        /// Attributes of the view's container
        public let view: View

        public enum CodingKeys: String, CodingKey {
            case source = "source"
            case view = "view"
        }

        /// View Container properties (view wrapping the current view)
        ///
        /// - Parameters:
        ///   - source: Source of the parent view
        ///   - view: Attributes of the view's container
        public init(
            source: Source,
            view: View
        ) {
            self.source = source
            self.view = view
        }

        /// Source of the parent view
        public enum Source: String, Codable {
            case android = "android"
            case ios = "ios"
            case browser = "browser"
            case flutter = "flutter"
            case reactNative = "react-native"
            case roku = "roku"
            case unity = "unity"
            case kotlinMultiplatform = "kotlin-multiplatform"
            case electron = "electron"
            case cpp = "cpp"
            case maui = "maui"
            case unreal = "unreal"
        }

        /// Attributes of the view's container
        public struct View: Codable, Equatable {
            /// ID of the parent view
            public let id: String

            public enum CodingKeys: String, CodingKey {
                case id = "id"
            }

            /// Attributes of the view's container
            ///
            /// - Parameters:
            ///   - id: ID of the parent view
            public init(
                id: String
            ) {
                self.id = id
            }
        }
    }

    /// Display properties
    public struct Display: Codable, Equatable {
        /// The viewport represents the rectangular area that is currently being viewed. Content outside the viewport is not visible onscreen until scrolled into view.
        public let viewport: Viewport?

        public enum CodingKeys: String, CodingKey {
            case viewport = "viewport"
        }

        /// Display properties
        ///
        /// - Parameters:
        ///   - viewport: The viewport represents the rectangular area that is currently being viewed. Content outside the viewport is not visible onscreen until scrolled into view.
        public init(
            viewport: Viewport? = nil
        ) {
            self.viewport = viewport
        }

        /// The viewport represents the rectangular area that is currently being viewed. Content outside the viewport is not visible onscreen until scrolled into view.
        public struct Viewport: Codable, Equatable {
            /// Height of the viewport (in pixels)
            public let height: Double

            /// Width of the viewport (in pixels)
            public let width: Double

            public enum CodingKeys: String, CodingKey {
                case height = "height"
                case width = "width"
            }

            /// The viewport represents the rectangular area that is currently being viewed. Content outside the viewport is not visible onscreen until scrolled into view.
            ///
            /// - Parameters:
            ///   - height: Height of the viewport (in pixels)
            ///   - width: Width of the viewport (in pixels)
            public init(
                height: Double,
                width: Double
            ) {
                self.height = height
                self.width = width
            }
        }
    }

    /// Execution context properties
    public struct ExecutionContext: Codable, Equatable {
        /// UUID of the execution context
        public let id: String

        /// Execution context name
        public var name: String?

        /// Type of the execution context
        public let type: ExecutionContextType

        public enum CodingKeys: String, CodingKey {
            case id = "id"
            case name = "name"
            case type = "type"
        }

        /// Execution context properties
        ///
        /// - Parameters:
        ///   - id: UUID of the execution context
        ///   - name: Execution context name
        ///   - type: Type of the execution context
        public init(
            id: String,
            name: String? = nil,
            type: ExecutionContextType
        ) {
            self.id = id
            self.name = name
            self.type = type
        }

        /// Type of the execution context
        public enum ExecutionContextType: String, Codable {
            case mainProcess = "main-process"
            case rendererProcess = "renderer-process"
            case utilityProcess = "utility-process"
        }
    }

    /// Session properties
    public struct Session: Codable, Equatable {
        /// Whether this session has a replay
        public let hasReplay: Bool?

        /// Whether this session has performance timeseries data
        public let hasTimeseries: Bool?

        /// UUID of the session
        public let id: String

        /// Whether the SDK is initialised on the application's main or a secondary process
        public let isMainProcess: Bool?

        /// Type of the session
        public let type: RUMSessionType

        public enum CodingKeys: String, CodingKey {
            case hasReplay = "has_replay"
            case hasTimeseries = "has_timeseries"
            case id = "id"
            case isMainProcess = "is_main_process"
            case type = "type"
        }

        /// Session properties
        ///
        /// - Parameters:
        ///   - hasReplay: Whether this session has a replay
        ///   - hasTimeseries: Whether this session has performance timeseries data
        ///   - id: UUID of the session
        ///   - isMainProcess: Whether the SDK is initialised on the application's main or a secondary process
        ///   - type: Type of the session
        public init(
            hasReplay: Bool? = nil,
            hasTimeseries: Bool? = nil,
            id: String,
            isMainProcess: Bool? = nil,
            type: RUMSessionType
        ) {
            self.hasReplay = hasReplay
            self.hasTimeseries = hasTimeseries
            self.id = id
            self.isMainProcess = isMainProcess
            self.type = type
        }
    }

    /// The source of this event
    public enum Source: String, Codable {
        case android = "android"
        case ios = "ios"
        case browser = "browser"
        case flutter = "flutter"
        case reactNative = "react-native"
        case roku = "roku"
        case unity = "unity"
        case kotlinMultiplatform = "kotlin-multiplatform"
        case electron = "electron"
        case cpp = "cpp"
        case maui = "maui"
        case unreal = "unreal"
    }

    /// Stream properties
    public struct Stream: Codable, Equatable {
        /// UUID of the stream
        public let id: String

        public enum CodingKeys: String, CodingKey {
            case id = "id"
        }

        /// Stream properties
        ///
        /// - Parameters:
        ///   - id: UUID of the stream
        public init(
            id: String
        ) {
            self.id = id
        }
    }

    /// Tab properties
    public struct TAB: Codable, Equatable {
        /// UUID of the browser tab
        public let id: String

        public enum CodingKeys: String, CodingKey {
            case id = "id"
        }

        /// Tab properties
        ///
        /// - Parameters:
        ///   - id: UUID of the browser tab
        public init(
            id: String
        ) {
            self.id = id
        }
    }

    /// View properties
    public struct View: Codable, Equatable {
        /// UUID of the view
        public let id: String

        /// Whether this view was synthetically created to carry view-less events
        public let isFake: Bool?

        /// User defined name of the view
        public var name: String?

        /// URL that linked to the initial view of the page
        public var referrer: String?

        /// URL of the view
        public var url: String

        public enum CodingKeys: String, CodingKey {
            case id = "id"
            case isFake = "is_fake"
            case name = "name"
            case referrer = "referrer"
            case url = "url"
        }

        /// View properties
        ///
        /// - Parameters:
        ///   - id: UUID of the view
        ///   - isFake: Whether this view was synthetically created to carry view-less events
        ///   - name: User defined name of the view
        ///   - referrer: URL that linked to the initial view of the page
        ///   - url: URL of the view
        public init(
            id: String,
            isFake: Bool? = nil,
            name: String? = nil,
            referrer: String? = nil,
            url: String
        ) {
            self.id = id
            self.isFake = isFake
            self.name = name
            self.referrer = referrer
            self.url = url
        }
    }

    /// Vital properties
    public struct Vital: Codable, Equatable {
        /// Description of the vital. It can be used as a secondary identifier (URL, React component name...)
        public let vitalDescription: String?

        /// Duration of the vital in nanoseconds.
        public let duration: Double

        /// UUID of the vital
        public let id: String

        /// Name of the vital, as it is also used as facet path for its value, it must contain only letters, digits, or the characters - _ . @ $
        public let name: String?

        /// Type of the vital.
        public let type: String = "duration"

        public enum CodingKeys: String, CodingKey {
            case vitalDescription = "description"
            case duration = "duration"
            case id = "id"
            case name = "name"
            case type = "type"
        }

        /// Vital properties
        ///
        /// - Parameters:
        ///   - vitalDescription: Description of the vital. It can be used as a secondary identifier (URL, React component name...)
        ///   - duration: Duration of the vital in nanoseconds.
        ///   - id: UUID of the vital
        ///   - name: Name of the vital, as it is also used as facet path for its value, it must contain only letters, digits, or the characters - _ . @ $
        public init(
            vitalDescription: String? = nil,
            duration: Double,
            id: String,
            name: String? = nil
        ) {
            self.vitalDescription = vitalDescription
            self.duration = duration
            self.id = id
            self.name = name
        }
    }
}

/// Schema for a vital operation step event.
public struct RUMVitalOperationStepEvent: RUMDataModel, Equatable {
    /// Internal properties
    public let dd: DD

    /// Account properties
    public var account: RUMAccount?

    /// Application properties
    public let application: Application

    /// Generated unique ID of the application build. Unlike version or build_version this field is not meant to be coming from the user, but rather generated by the tooling for each build.
    public let buildId: String?

    /// The build version for this application
    public let buildVersion: String?

    /// CI Visibility properties
    public let ciTest: RUMCITest?

    /// Device connectivity properties
    public let connectivity: RUMConnectivity?

    /// View Container properties (view wrapping the current view)
    public let container: Container?

    /// User provided context
    public var context: RUMEventAttributes?

    /// Start of the event in ms from epoch
    public let date: Int64

    /// Tags of the event in key:value format, separated by commas (e.g. 'env:prod,version:1.2.3')
    public let ddtags: String?

    /// Device properties
    public let device: Device?

    /// Display properties
    public let display: Display?

    /// Execution context properties
    public var executionContext: ExecutionContext?

    /// Operating system properties
    public let os: OperatingSystem?

    /// The service name for this application
    public let service: String?

    /// Session properties
    public let session: Session

    /// The source of this event
    public let source: Source?

    /// Stream properties
    public let stream: Stream?

    /// Synthetics properties
    public var synthetics: RUMSyntheticsTest?

    /// Tab properties
    public let tab: TAB?

    /// RUM event type
    public let type: String = "vital"

    /// User properties
    public var usr: RUMUser?

    /// The version for this application
    public let version: String?

    /// View properties
    public var view: View

    /// Vital properties
    public let vital: Vital

    public enum CodingKeys: String, CodingKey {
        case dd = "_dd"
        case account = "account"
        case application = "application"
        case buildId = "build_id"
        case buildVersion = "build_version"
        case ciTest = "ci_test"
        case connectivity = "connectivity"
        case container = "container"
        case context = "context"
        case date = "date"
        case ddtags = "ddtags"
        case device = "device"
        case display = "display"
        case executionContext = "execution_context"
        case os = "os"
        case service = "service"
        case session = "session"
        case source = "source"
        case stream = "stream"
        case synthetics = "synthetics"
        case tab = "tab"
        case type = "type"
        case usr = "usr"
        case version = "version"
        case view = "view"
        case vital = "vital"
    }

    /// Schema for a vital operation step event.
    ///
    /// - Parameters:
    ///   - dd: Internal properties
    ///   - account: Account properties
    ///   - application: Application properties
    ///   - buildId: Generated unique ID of the application build. Unlike version or build_version this field is not meant to be coming from the user, but rather generated by the tooling for each build.
    ///   - buildVersion: The build version for this application
    ///   - ciTest: CI Visibility properties
    ///   - connectivity: Device connectivity properties
    ///   - container: View Container properties (view wrapping the current view)
    ///   - context: User provided context
    ///   - date: Start of the event in ms from epoch
    ///   - ddtags: Tags of the event in key:value format, separated by commas (e.g. 'env:prod,version:1.2.3')
    ///   - device: Device properties
    ///   - display: Display properties
    ///   - executionContext: Execution context properties
    ///   - os: Operating system properties
    ///   - service: The service name for this application
    ///   - session: Session properties
    ///   - source: The source of this event
    ///   - stream: Stream properties
    ///   - synthetics: Synthetics properties
    ///   - tab: Tab properties
    ///   - usr: User properties
    ///   - version: The version for this application
    ///   - view: View properties
    ///   - vital: Vital properties
    public init(
        dd: DD,
        account: RUMAccount? = nil,
        application: Application,
        buildId: String? = nil,
        buildVersion: String? = nil,
        ciTest: RUMCITest? = nil,
        connectivity: RUMConnectivity? = nil,
        container: Container? = nil,
        context: RUMEventAttributes? = nil,
        date: Int64,
        ddtags: String? = nil,
        device: Device? = nil,
        display: Display? = nil,
        executionContext: ExecutionContext? = nil,
        os: OperatingSystem? = nil,
        service: String? = nil,
        session: Session,
        source: Source? = nil,
        stream: Stream? = nil,
        synthetics: RUMSyntheticsTest? = nil,
        tab: TAB? = nil,
        usr: RUMUser? = nil,
        version: String? = nil,
        view: View,
        vital: Vital
    ) {
        self.dd = dd
        self.account = account
        self.application = application
        self.buildId = buildId
        self.buildVersion = buildVersion
        self.ciTest = ciTest
        self.connectivity = connectivity
        self.container = container
        self.context = context
        self.date = date
        self.ddtags = ddtags
        self.device = device
        self.display = display
        self.executionContext = executionContext
        self.os = os
        self.service = service
        self.session = session
        self.source = source
        self.stream = stream
        self.synthetics = synthetics
        self.tab = tab
        self.usr = usr
        self.version = version
        self.view = view
        self.vital = vital
    }

    /// Internal properties
    public struct DD: Codable, Equatable {
        /// Browser SDK version
        public let browserSdkVersion: String?

        /// Subset of the SDK configuration options in use during its execution
        public let configuration: Configuration?

        /// Version of the RUM event format
        public let formatVersion: Int64 = 2

        /// Profiling context
        public let profiling: DDProfiling?

        /// SDK name (e.g. 'logs', 'rum', 'rum-slim', etc.)
        public let sdkName: String?

        /// Session-related internal properties
        public let session: Session?

        public enum CodingKeys: String, CodingKey {
            case browserSdkVersion = "browser_sdk_version"
            case configuration = "configuration"
            case formatVersion = "format_version"
            case profiling = "profiling"
            case sdkName = "sdk_name"
            case session = "session"
        }

        /// Internal properties
        ///
        /// - Parameters:
        ///   - browserSdkVersion: Browser SDK version
        ///   - configuration: Subset of the SDK configuration options in use during its execution
        ///   - profiling: Profiling context
        ///   - sdkName: SDK name (e.g. 'logs', 'rum', 'rum-slim', etc.)
        ///   - session: Session-related internal properties
        public init(
            browserSdkVersion: String? = nil,
            configuration: Configuration? = nil,
            profiling: DDProfiling? = nil,
            sdkName: String? = nil,
            session: Session? = nil
        ) {
            self.browserSdkVersion = browserSdkVersion
            self.configuration = configuration
            self.profiling = profiling
            self.sdkName = sdkName
            self.session = session
        }

        /// Subset of the SDK configuration options in use during its execution
        public struct Configuration: Codable, Equatable {
            /// The percentage of sessions profiled
            public let profilingSampleRate: Double?

            /// Session Replay experimental features enabled in the SDK configuration
            public let sessionReplayExperimentalFeatures: [String]?

            /// The percentage of sessions with RUM & Session Replay pricing tracked
            public let sessionReplaySampleRate: Double?

            /// The percentage of sessions tracked
            public let sessionSampleRate: Double

            /// The percentage of sessions with traced resources
            public let traceSampleRate: Double?

            public enum CodingKeys: String, CodingKey {
                case profilingSampleRate = "profiling_sample_rate"
                case sessionReplayExperimentalFeatures = "session_replay_experimental_features"
                case sessionReplaySampleRate = "session_replay_sample_rate"
                case sessionSampleRate = "session_sample_rate"
                case traceSampleRate = "trace_sample_rate"
            }

            /// Subset of the SDK configuration options in use during its execution
            ///
            /// - Parameters:
            ///   - profilingSampleRate: The percentage of sessions profiled
            ///   - sessionReplayExperimentalFeatures: Session Replay experimental features enabled in the SDK configuration
            ///   - sessionReplaySampleRate: The percentage of sessions with RUM & Session Replay pricing tracked
            ///   - sessionSampleRate: The percentage of sessions tracked
            ///   - traceSampleRate: The percentage of sessions with traced resources
            public init(
                profilingSampleRate: Double? = nil,
                sessionReplayExperimentalFeatures: [String]? = nil,
                sessionReplaySampleRate: Double? = nil,
                sessionSampleRate: Double,
                traceSampleRate: Double? = nil
            ) {
                self.profilingSampleRate = profilingSampleRate
                self.sessionReplayExperimentalFeatures = sessionReplayExperimentalFeatures
                self.sessionReplaySampleRate = sessionReplaySampleRate
                self.sessionSampleRate = sessionSampleRate
                self.traceSampleRate = traceSampleRate
            }
        }

        /// Session-related internal properties
        public struct Session: Codable, Equatable {
            /// Session plan: 1 is the plan without replay, 2 is the plan with replay (deprecated)
            public let plan: Plan?

            /// The precondition that led to the creation of the session
            public let sessionPrecondition: RUMSessionPrecondition?

            public enum CodingKeys: String, CodingKey {
                case plan = "plan"
                case sessionPrecondition = "session_precondition"
            }

            /// Session-related internal properties
            ///
            /// - Parameters:
            ///   - plan: Session plan: 1 is the plan without replay, 2 is the plan with replay (deprecated)
            ///   - sessionPrecondition: The precondition that led to the creation of the session
            public init(
                plan: Plan? = nil,
                sessionPrecondition: RUMSessionPrecondition? = nil
            ) {
                self.plan = plan
                self.sessionPrecondition = sessionPrecondition
            }

            /// Session plan: 1 is the plan without replay, 2 is the plan with replay (deprecated)
            public enum Plan: Int, Codable {
                case plan1 = 1
                case plan2 = 2
            }
        }
    }

    /// Application properties
    public struct Application: Codable, Equatable {
        /// The user's current locale as a language tag (language + region), computed from their preferences and the app's supported languages, e.g. 'es-FR'.
        public let currentLocale: String?

        /// UUID of the application
        public let id: String

        public enum CodingKeys: String, CodingKey {
            case currentLocale = "current_locale"
            case id = "id"
        }

        /// Application properties
        ///
        /// - Parameters:
        ///   - currentLocale: The user's current locale as a language tag (language + region), computed from their preferences and the app's supported languages, e.g. 'es-FR'.
        ///   - id: UUID of the application
        public init(
            currentLocale: String? = nil,
            id: String
        ) {
            self.currentLocale = currentLocale
            self.id = id
        }
    }

    /// View Container properties (view wrapping the current view)
    public struct Container: Codable, Equatable {
        /// Source of the parent view
        public let source: Source

        /// Attributes of the view's container
        public let view: View

        public enum CodingKeys: String, CodingKey {
            case source = "source"
            case view = "view"
        }

        /// View Container properties (view wrapping the current view)
        ///
        /// - Parameters:
        ///   - source: Source of the parent view
        ///   - view: Attributes of the view's container
        public init(
            source: Source,
            view: View
        ) {
            self.source = source
            self.view = view
        }

        /// Source of the parent view
        public enum Source: String, Codable {
            case android = "android"
            case ios = "ios"
            case browser = "browser"
            case flutter = "flutter"
            case reactNative = "react-native"
            case roku = "roku"
            case unity = "unity"
            case kotlinMultiplatform = "kotlin-multiplatform"
            case electron = "electron"
            case cpp = "cpp"
            case maui = "maui"
            case unreal = "unreal"
        }

        /// Attributes of the view's container
        public struct View: Codable, Equatable {
            /// ID of the parent view
            public let id: String

            public enum CodingKeys: String, CodingKey {
                case id = "id"
            }

            /// Attributes of the view's container
            ///
            /// - Parameters:
            ///   - id: ID of the parent view
            public init(
                id: String
            ) {
                self.id = id
            }
        }
    }

    /// Display properties
    public struct Display: Codable, Equatable {
        /// The viewport represents the rectangular area that is currently being viewed. Content outside the viewport is not visible onscreen until scrolled into view.
        public let viewport: Viewport?

        public enum CodingKeys: String, CodingKey {
            case viewport = "viewport"
        }

        /// Display properties
        ///
        /// - Parameters:
        ///   - viewport: The viewport represents the rectangular area that is currently being viewed. Content outside the viewport is not visible onscreen until scrolled into view.
        public init(
            viewport: Viewport? = nil
        ) {
            self.viewport = viewport
        }

        /// The viewport represents the rectangular area that is currently being viewed. Content outside the viewport is not visible onscreen until scrolled into view.
        public struct Viewport: Codable, Equatable {
            /// Height of the viewport (in pixels)
            public let height: Double

            /// Width of the viewport (in pixels)
            public let width: Double

            public enum CodingKeys: String, CodingKey {
                case height = "height"
                case width = "width"
            }

            /// The viewport represents the rectangular area that is currently being viewed. Content outside the viewport is not visible onscreen until scrolled into view.
            ///
            /// - Parameters:
            ///   - height: Height of the viewport (in pixels)
            ///   - width: Width of the viewport (in pixels)
            public init(
                height: Double,
                width: Double
            ) {
                self.height = height
                self.width = width
            }
        }
    }

    /// Execution context properties
    public struct ExecutionContext: Codable, Equatable {
        /// UUID of the execution context
        public let id: String

        /// Execution context name
        public var name: String?

        /// Type of the execution context
        public let type: ExecutionContextType

        public enum CodingKeys: String, CodingKey {
            case id = "id"
            case name = "name"
            case type = "type"
        }

        /// Execution context properties
        ///
        /// - Parameters:
        ///   - id: UUID of the execution context
        ///   - name: Execution context name
        ///   - type: Type of the execution context
        public init(
            id: String,
            name: String? = nil,
            type: ExecutionContextType
        ) {
            self.id = id
            self.name = name
            self.type = type
        }

        /// Type of the execution context
        public enum ExecutionContextType: String, Codable {
            case mainProcess = "main-process"
            case rendererProcess = "renderer-process"
            case utilityProcess = "utility-process"
        }
    }

    /// Session properties
    public struct Session: Codable, Equatable {
        /// Whether this session has a replay
        public let hasReplay: Bool?

        /// Whether this session has performance timeseries data
        public let hasTimeseries: Bool?

        /// UUID of the session
        public let id: String

        /// Whether the SDK is initialised on the application's main or a secondary process
        public let isMainProcess: Bool?

        /// Type of the session
        public let type: RUMSessionType

        public enum CodingKeys: String, CodingKey {
            case hasReplay = "has_replay"
            case hasTimeseries = "has_timeseries"
            case id = "id"
            case isMainProcess = "is_main_process"
            case type = "type"
        }

        /// Session properties
        ///
        /// - Parameters:
        ///   - hasReplay: Whether this session has a replay
        ///   - hasTimeseries: Whether this session has performance timeseries data
        ///   - id: UUID of the session
        ///   - isMainProcess: Whether the SDK is initialised on the application's main or a secondary process
        ///   - type: Type of the session
        public init(
            hasReplay: Bool? = nil,
            hasTimeseries: Bool? = nil,
            id: String,
            isMainProcess: Bool? = nil,
            type: RUMSessionType
        ) {
            self.hasReplay = hasReplay
            self.hasTimeseries = hasTimeseries
            self.id = id
            self.isMainProcess = isMainProcess
            self.type = type
        }
    }

    /// The source of this event
    public enum Source: String, Codable {
        case android = "android"
        case ios = "ios"
        case browser = "browser"
        case flutter = "flutter"
        case reactNative = "react-native"
        case roku = "roku"
        case unity = "unity"
        case kotlinMultiplatform = "kotlin-multiplatform"
        case electron = "electron"
        case cpp = "cpp"
        case maui = "maui"
        case unreal = "unreal"
    }

    /// Stream properties
    public struct Stream: Codable, Equatable {
        /// UUID of the stream
        public let id: String

        public enum CodingKeys: String, CodingKey {
            case id = "id"
        }

        /// Stream properties
        ///
        /// - Parameters:
        ///   - id: UUID of the stream
        public init(
            id: String
        ) {
            self.id = id
        }
    }

    /// Tab properties
    public struct TAB: Codable, Equatable {
        /// UUID of the browser tab
        public let id: String

        public enum CodingKeys: String, CodingKey {
            case id = "id"
        }

        /// Tab properties
        ///
        /// - Parameters:
        ///   - id: UUID of the browser tab
        public init(
            id: String
        ) {
            self.id = id
        }
    }

    /// View properties
    public struct View: Codable, Equatable {
        /// UUID of the view
        public let id: String

        /// Whether this view was synthetically created to carry view-less events
        public let isFake: Bool?

        /// User defined name of the view
        public var name: String?

        /// URL that linked to the initial view of the page
        public var referrer: String?

        /// URL of the view
        public var url: String

        public enum CodingKeys: String, CodingKey {
            case id = "id"
            case isFake = "is_fake"
            case name = "name"
            case referrer = "referrer"
            case url = "url"
        }

        /// View properties
        ///
        /// - Parameters:
        ///   - id: UUID of the view
        ///   - isFake: Whether this view was synthetically created to carry view-less events
        ///   - name: User defined name of the view
        ///   - referrer: URL that linked to the initial view of the page
        ///   - url: URL of the view
        public init(
            id: String,
            isFake: Bool? = nil,
            name: String? = nil,
            referrer: String? = nil,
            url: String
        ) {
            self.id = id
            self.isFake = isFake
            self.name = name
            self.referrer = referrer
            self.url = url
        }
    }

    /// Vital properties
    public struct Vital: Codable, Equatable {
        /// Description of the vital. It can be used as a secondary identifier (URL, React component name...)
        public let vitalDescription: String?

        /// Reason for the failure of the step, if applicable
        public let failureReason: FailureReason?

        /// UUID of the vital
        public let id: String

        /// Name of the vital, as it is also used as facet path for its value, it must contain only letters, digits, or the characters - _ . @ $
        public let name: String?

        /// Optional key to distinguish between multiple operations of the same name running in parallel (e.g., 'photo_upload' with keys 'profile_pic' vs 'cover')
        public let operationKey: String?

        /// Type of the step that triggered the vital, if applicable
        public let stepType: StepType

        /// Type of the vital.
        public let type: String = "operation_step"

        public enum CodingKeys: String, CodingKey {
            case vitalDescription = "description"
            case failureReason = "failure_reason"
            case id = "id"
            case name = "name"
            case operationKey = "operation_key"
            case stepType = "step_type"
            case type = "type"
        }

        /// Vital properties
        ///
        /// - Parameters:
        ///   - vitalDescription: Description of the vital. It can be used as a secondary identifier (URL, React component name...)
        ///   - failureReason: Reason for the failure of the step, if applicable
        ///   - id: UUID of the vital
        ///   - name: Name of the vital, as it is also used as facet path for its value, it must contain only letters, digits, or the characters - _ . @ $
        ///   - operationKey: Optional key to distinguish between multiple operations of the same name running in parallel (e.g., 'photo_upload' with keys 'profile_pic' vs 'cover')
        ///   - stepType: Type of the step that triggered the vital, if applicable
        public init(
            vitalDescription: String? = nil,
            failureReason: FailureReason? = nil,
            id: String,
            name: String? = nil,
            operationKey: String? = nil,
            stepType: StepType
        ) {
            self.vitalDescription = vitalDescription
            self.failureReason = failureReason
            self.id = id
            self.name = name
            self.operationKey = operationKey
            self.stepType = stepType
        }

        /// Reason for the failure of the step, if applicable
        public enum FailureReason: String, Codable {
            case error = "error"
            case abandoned = "abandoned"
            case other = "other"
        }

        /// Type of the step that triggered the vital, if applicable
        public enum StepType: String, Codable {
            case start = "start"
            case update = "update"
            case retry = "retry"
            case end = "end"
        }
    }
}

/// Schema of all properties of a telemetry configuration event
public struct TelemetryConfigurationEvent: RUMDataModel, Equatable {
    /// Internal properties
    public let dd: DD

    /// Action properties
    public let action: Action?

    /// Application properties
    public let application: Application?

    /// Start of the event in ms from epoch
    public let date: Int64

    /// The actual percentage of telemetry usage per event
    public let effectiveSampleRate: Double?

    /// Enabled experimental features
    public let experimentalFeatures: [String]?

    /// The SDK generating the telemetry event
    public let service: String

    /// Session properties
    public let session: Session?

    /// The source of this event
    public let source: Source

    /// The telemetry configuration information
    public var telemetry: Telemetry

    /// Telemetry event type. Should specify telemetry only.
    public let type: String = "telemetry"

    /// The version of the SDK generating the telemetry event
    public let version: String

    /// View properties
    public let view: View?

    public enum CodingKeys: String, CodingKey {
        case dd = "_dd"
        case action = "action"
        case application = "application"
        case date = "date"
        case effectiveSampleRate = "effective_sample_rate"
        case experimentalFeatures = "experimental_features"
        case service = "service"
        case session = "session"
        case source = "source"
        case telemetry = "telemetry"
        case type = "type"
        case version = "version"
        case view = "view"
    }

    /// Schema of all properties of a telemetry configuration event
    ///
    /// - Parameters:
    ///   - dd: Internal properties
    ///   - action: Action properties
    ///   - application: Application properties
    ///   - date: Start of the event in ms from epoch
    ///   - effectiveSampleRate: The actual percentage of telemetry usage per event
    ///   - experimentalFeatures: Enabled experimental features
    ///   - service: The SDK generating the telemetry event
    ///   - session: Session properties
    ///   - source: The source of this event
    ///   - telemetry: The telemetry configuration information
    ///   - version: The version of the SDK generating the telemetry event
    ///   - view: View properties
    public init(
        dd: DD,
        action: Action? = nil,
        application: Application? = nil,
        date: Int64,
        effectiveSampleRate: Double? = nil,
        experimentalFeatures: [String]? = nil,
        service: String,
        session: Session? = nil,
        source: Source,
        telemetry: Telemetry,
        version: String,
        view: View? = nil
    ) {
        self.dd = dd
        self.action = action
        self.application = application
        self.date = date
        self.effectiveSampleRate = effectiveSampleRate
        self.experimentalFeatures = experimentalFeatures
        self.service = service
        self.session = session
        self.source = source
        self.telemetry = telemetry
        self.version = version
        self.view = view
    }

    /// Internal properties
    public struct DD: Codable, Equatable {
        /// Version of the RUM event format
        public let formatVersion: Int64 = 2

        public enum CodingKeys: String, CodingKey {
            case formatVersion = "format_version"
        }

        /// Internal properties
        public init() { }
    }

    /// Action properties
    public struct Action: Codable, Equatable {
        /// UUID of the action
        public let id: RUMActionID

        public enum CodingKeys: String, CodingKey {
            case id = "id"
        }

        /// Action properties
        ///
        /// - Parameters:
        ///   - id: UUID of the action
        public init(
            id: RUMActionID
        ) {
            self.id = id
        }
    }

    /// Application properties
    public struct Application: Codable, Equatable {
        /// UUID of the application
        public let id: String

        public enum CodingKeys: String, CodingKey {
            case id = "id"
        }

        /// Application properties
        ///
        /// - Parameters:
        ///   - id: UUID of the application
        public init(
            id: String
        ) {
            self.id = id
        }
    }

    /// Session properties
    public struct Session: Codable, Equatable {
        /// UUID of the session
        public let id: String

        public enum CodingKeys: String, CodingKey {
            case id = "id"
        }

        /// Session properties
        ///
        /// - Parameters:
        ///   - id: UUID of the session
        public init(
            id: String
        ) {
            self.id = id
        }
    }

    /// The source of this event
    public enum Source: String, Codable {
        case android = "android"
        case ios = "ios"
        case browser = "browser"
        case flutter = "flutter"
        case reactNative = "react-native"
        case unity = "unity"
        case kotlinMultiplatform = "kotlin-multiplatform"
        case electron = "electron"
        case cpp = "cpp"
        case maui = "maui"
        case unreal = "unreal"
    }

    /// The telemetry configuration information
    public struct Telemetry: Codable, Equatable {
        /// Configuration properties
        public var configuration: Configuration

        /// Device properties
        public let device: RUMTelemetryDevice?

        /// OS properties
        public let os: RUMTelemetryOperatingSystem?

        /// Telemetry type
        public let type: String = "configuration"

        public var telemetryInfo: [String: Encodable]

        public enum StaticCodingKeys: String, CodingKey {
            case configuration = "configuration"
            case device = "device"
            case os = "os"
            case type = "type"
        }

        /// The telemetry configuration information
        ///
        /// - Parameters:
        ///   - configuration: Configuration properties
        ///   - device: Device properties
        ///   - os: OS properties
        ///   - telemetryInfo:
        public init(
            configuration: Configuration,
            device: RUMTelemetryDevice? = nil,
            os: RUMTelemetryOperatingSystem? = nil,
            telemetryInfo: [String: Encodable]
        ) {
            self.configuration = configuration
            self.device = device
            self.os = os
            self.telemetryInfo = telemetryInfo
        }

        /// Configuration properties
        public struct Configuration: Codable, Equatable {
            /// Attribute to be used to name actions
            public let actionNameAttribute: String?

            /// Whether it is allowed to use LocalStorage when cookies are not available (deprecated in favor of session_persistence)
            public let allowFallbackToLocalStorage: Bool?

            /// Whether untrusted events are allowed
            public let allowUntrustedEvents: Bool?

            /// The threshold used for iOS App Hangs monitoring (in milliseconds)
            public let appHangThreshold: Int64?

            /// Whether UIApplication background tasks are enabled
            public let backgroundTasksEnabled: Bool?

            /// Maximum number of batches processed sequentially without a delay
            public let batchProcessingLevel: Int64?

            /// The window duration for batches sent by the SDK (in milliseconds)
            public let batchSize: Int64?

            /// The upload frequency of batches (in milliseconds)
            public let batchUploadFrequency: Int64?

            /// Whether the beta partial view updates feature is enabled
            public var betaEnableViewUpdates: Bool?

            /// Whether the beta encode cookie options is enabled
            public var betaEncodeCookieOptions: Bool?

            /// Whether the beta track soft navigations feature is enabled
            public var betaTrackSoftNavigations: Bool?

            /// Whether the beta track WebSockets feature is enabled
            public var betaTrackWebSockets: Bool?

            /// Whether intake requests are compressed
            public let compressIntakeRequests: Bool?

            /// The version of Dart used in a Flutter application
            public var dartVersion: String?

            /// Session replay default privacy level
            public var defaultPrivacyLevel: String?

            /// Privacy control for action name
            public var enablePrivacyForActionName: Bool?

            /// The console.* tracked
            public let forwardConsoleLogs: ForwardConsoleLogs?

            /// Whether console.error logs, uncaught exceptions and network errors are tracked
            public let forwardErrorsToLogs: Bool?

            /// The reports from the Reporting API tracked
            public let forwardReports: ForwardReports?

            /// Session replay image privacy level
            public var imagePrivacyLevel: String?

            /// The properties provided in the init context when initializing the SDK
            public let initContext: InitContext?

            /// The type of initialization the SDK used, in case multiple are supported
            public var initializationType: String?

            /// Interval in milliseconds when the last action is considered as the action that created the next view. Only sent if a time based strategy has been used
            public let invTimeThresholdMs: Int64?

            /// Whether the SDK is initialised on the application's main or a secondary process
            public let isMainProcess: Bool?

            /// The version of MAUI used in a .NET MAUI application
            public var mauiVersion: String?

            /// The period between each Mobile Vital sample (in milliseconds)
            public var mobileVitalsUpdatePeriod: Int64?

            /// The number of displays available to the device
            public let numberOfDisplays: Int64?

            /// The list of plugins enabled
            public var plugins: [Plugins]?

            /// The percentage of sessions with Browser RUM & Session Replay pricing tracked (deprecated in favor of session_replay_sample_rate)
            public let premiumSampleRate: Int64?

            /// Whether collecting a profile when an ANR occurs is enabled on Android
            public var profilingAnrEnabled: Bool?

            /// The percentage of sessions with Application Launch profiling enabled. For mobile SDKs, this is the sampling rate of application launch profiling
            public var profilingApplicationLaunchSampleRate: Double?

            /// The percentage of sessions with Continuous profiling enabled
            public var profilingSampleRate: Double?

            /// Whether trace baggage is propagated to child spans
            public var propagateTraceBaggage: Bool?

            /// The version of ReactNative used in a ReactNative application
            public var reactNativeVersion: String?

            /// The version of React used in a ReactNative application
            public var reactVersion: String?

            /// Metadata of the remote configuration currently applied for this session
            public var remoteConfiguration: RemoteConfiguration?

            /// The id of the remote configuration
            public var remoteConfigurationId: String?

            /// The percentage of sessions with Browser RUM & Session Replay pricing tracked (deprecated in favor of session_replay_sample_rate)
            public let replaySampleRate: Int64?

            /// The version of the SDK that is running.
            public var sdkVersion: String?

            /// A list of selected tracing propagators
            public let selectedTracingPropagators: [SelectedTracingPropagators]?

            /// Whether logs are sent after the session expiration
            public var sendLogsAfterSessionExpiration: Bool?

            /// Configure the storage strategy for persisting sessions
            public let sessionPersistence: SessionPersistence?

            /// Whether canvas elements are recorded in Session Replay
            public var sessionReplayCanvasRecording: Bool?

            /// The quality preset requested for canvas recording in Session Replay
            public var sessionReplayCanvasRecordingQuality: SessionReplayCanvasRecordingQuality?

            /// The percentage of sessions with RUM & Session Replay pricing tracked
            public var sessionReplaySampleRate: Int64?

            /// The percentage of sessions tracked
            public let sessionSampleRate: Int64?

            /// Whether initialization fails silently if the SDK is already initialized
            public let silentMultipleInit: Bool?

            /// The source of the SDK, e.g., 'browser', 'ios', 'android', 'flutter', 'react-native', 'unity', 'kotlin-multiplatform', 'maui', 'unreal'.
            public var source: String?

            /// Whether Session Replay should automatically start a recording when enabled
            public var startRecordingImmediately: Bool?

            /// Whether the session replay start is handled manually
            public var startSessionReplayRecordingManually: Bool?

            /// Whether contexts are stored in local storage
            public let storeContextsAcrossPages: Bool?

            /// Whether SwiftUI action instrumentation is enabled
            public var swiftuiActionTrackingEnabled: Bool?

            /// Whether SwiftUI view instrumentation is enabled
            public var swiftuiViewTrackingEnabled: Bool?

            /// The percentage of telemetry configuration events sent after being sampled by telemetry_sample_rate
            public let telemetryConfigurationSampleRate: Int64?

            /// The percentage of telemetry events sent
            public let telemetrySampleRate: Int64?

            /// The percentage of telemetry usage events sent after being sampled by telemetry_sample_rate
            public let telemetryUsageSampleRate: Int64?

            /// Session replay text and input privacy level
            public var textAndInputPrivacyLevel: String?

            /// The interval in milliseconds during which all network requests will be considered as initial, i.e. caused by the creation of this view. Only sent if a time based strategy has been used
            public let tnsTimeThresholdMs: Int64?

            /// Session replay touch privacy level
            public var touchPrivacyLevel: String?

            /// The opt-in configuration to add trace context
            public var traceContextInjection: TraceContextInjection?

            /// The percentage of requests traced
            public let traceSampleRate: Int64?

            /// The tracer API used by the SDK. Possible values: 'Datadog', 'OpenTelemetry', 'OpenTracing'
            public var tracerApi: String?

            /// The version of the tracer API used by the SDK. Eg. '0.1.0'
            public var tracerApiVersion: String?

            /// Whether the anonymous users are tracked
            public var trackAnonymousUser: Bool?

            /// Whether RUM events are tracked when the application is in Background
            public var trackBackgroundEvents: Bool?

            /// Whether views loaded from the bfcache are tracked
            public var trackBfcacheViews: Bool?

            /// Whether long task tracking is performed automatically for cross platform SDKs
            public var trackCrossPlatformLongTasks: Bool?

            /// Whether early requests are tracked
            public var trackEarlyRequests: Bool?

            /// Whether error monitoring & crash reporting is enabled for the source platform
            public var trackErrors: Bool?

            /// The list of events that include feature flags collection. The tracking is always enabled for views and errors.
            public let trackFeatureFlagsForEvents: [TrackFeatureFlagsForEvents]?

            /// Whether Flutter build and raster time tracking is enabled
            public var trackFlutterPerformance: Bool?

            /// Whether user frustrations are tracked
            public var trackFrustrations: Bool?

            /// Whether user actions are tracked (deprecated in favor of track_user_interactions)
            public var trackInteractions: Bool?

            /// Whether Electron IPC calls are tracked as resources
            public var trackIpcResources: Bool?

            /// Whether long tasks are tracked
            public var trackLongTask: Bool?

            /// Whether native error monitoring & crash reporting is enabled (for cross platform SDKs)
            public var trackNativeErrors: Bool?

            /// Whether long task tracking is performed automatically
            public var trackNativeLongTasks: Bool?

            /// Whether native views are tracked (for cross platform SDKs)
            public var trackNativeViews: Bool?

            /// Whether automatic collection of network requests is enabled
            public var trackNetworkRequests: Bool?

            /// How the SDK tracks resource request/response headers
            public var trackResourceHeaders: TrackResourceHeaders?

            /// Whether resources are tracked
            public var trackResources: Bool?

            /// Whether sessions across subdomains for the same site are tracked
            public let trackSessionAcrossSubdomains: Bool?

            /// Whether user actions are tracked
            public var trackUserInteractions: Bool?

            /// Whether the RUM views creation is handled manually
            public var trackViewsManually: Bool?

            /// The initial tracking consent value
            public let trackingConsent: TrackingConsent?

            /// The version of Unity used in a Unity application
            public var unityVersion: String?

            /// The version of Unreal Engine used in an Unreal Engine application
            public var unrealVersion: String?

            /// Whether the allowed GraphQL urls list is used
            public let useAllowedGraphQlUrls: Bool?

            /// Whether the allowed tracing origins list is used (deprecated in favor of use_allowed_tracing_urls)
            public let useAllowedTracingOrigins: Bool?

            /// Whether the allowed tracing urls list is used
            public let useAllowedTracingUrls: Bool?

            /// Whether a list of allowed origins is used to control SDK execution in browser extension contexts. When enabled, the SDK will check if the current origin matches the allowed origins list before running.
            public var useAllowedTrackingOrigins: Bool?

            /// Whether beforeSend callback function is used
            public let useBeforeSend: Bool?

            /// Whether tracing feature's client-side-stats generation is enabled
            public let useClientSideStats: Bool?

            /// Whether a secure cross-site session cookie is used (deprecated)
            public let useCrossSiteSessionCookie: Bool?

            /// Whether the client has provided a list of URL patterns to exclude from resource tracking
            public var useDisallowList: Bool?

            /// Whether the request origins list to ignore when computing the page activity is used
            public let useExcludedActivityUrls: Bool?

            /// Whether the client has provided a list of first party hosts
            public var useFirstPartyHosts: Bool?

            /// Whether local encryption is used
            public let useLocalEncryption: Bool?

            /// Whether a partitioned secure cross-site session cookie is used
            public let usePartitionedCrossSiteSessionCookie: Bool?

            /// Whether logs are sent to the PCI-compliant intake
            public var usePciIntake: Bool?

            /// Whether a proxy is used
            public var useProxy: Bool?

            /// Whether a proxy is used for remote configuration
            public var useRemoteConfigurationProxy: Bool?

            /// Whether a secure session cookie is used
            public let useSecureSessionCookie: Bool?

            /// Whether trace sampling rules are configured
            public let useTraceSamplingRules: Bool?

            /// Whether tracing features are enabled
            public let useTracing: Bool?

            /// Whether GraphQL payload tracking is used for at least one GraphQL endpoint
            public let useTrackGraphQlPayload: Bool?

            /// Whether GraphQL response errors tracking is used for at least one GraphQL endpoint
            public let useTrackGraphQlResponseErrors: Bool?

            /// Whether the Worker is loaded from an external URL
            public let useWorkerUrl: Bool?

            /// The variant of the SDK build (e.g., standard, lite, etc.).
            public var variant: String?

            /// View tracking strategy
            public let viewTrackingStrategy: ViewTrackingStrategy?

            public enum CodingKeys: String, CodingKey {
                case actionNameAttribute = "action_name_attribute"
                case allowFallbackToLocalStorage = "allow_fallback_to_local_storage"
                case allowUntrustedEvents = "allow_untrusted_events"
                case appHangThreshold = "app_hang_threshold"
                case backgroundTasksEnabled = "background_tasks_enabled"
                case batchProcessingLevel = "batch_processing_level"
                case batchSize = "batch_size"
                case batchUploadFrequency = "batch_upload_frequency"
                case betaEnableViewUpdates = "beta_enable_view_updates"
                case betaEncodeCookieOptions = "beta_encode_cookie_options"
                case betaTrackSoftNavigations = "beta_track_soft_navigations"
                case betaTrackWebSockets = "beta_track_web_sockets"
                case compressIntakeRequests = "compress_intake_requests"
                case dartVersion = "dart_version"
                case defaultPrivacyLevel = "default_privacy_level"
                case enablePrivacyForActionName = "enable_privacy_for_action_name"
                case forwardConsoleLogs = "forward_console_logs"
                case forwardErrorsToLogs = "forward_errors_to_logs"
                case forwardReports = "forward_reports"
                case imagePrivacyLevel = "image_privacy_level"
                case initContext = "init_context"
                case initializationType = "initialization_type"
                case invTimeThresholdMs = "inv_time_threshold_ms"
                case isMainProcess = "is_main_process"
                case mauiVersion = "maui_version"
                case mobileVitalsUpdatePeriod = "mobile_vitals_update_period"
                case numberOfDisplays = "number_of_displays"
                case plugins = "plugins"
                case premiumSampleRate = "premium_sample_rate"
                case profilingAnrEnabled = "profiling_anr_enabled"
                case profilingApplicationLaunchSampleRate = "profiling_application_launch_sample_rate"
                case profilingSampleRate = "profiling_sample_rate"
                case propagateTraceBaggage = "propagate_trace_baggage"
                case reactNativeVersion = "react_native_version"
                case reactVersion = "react_version"
                case remoteConfiguration = "remote_configuration"
                case remoteConfigurationId = "remote_configuration_id"
                case replaySampleRate = "replay_sample_rate"
                case sdkVersion = "sdk_version"
                case selectedTracingPropagators = "selected_tracing_propagators"
                case sendLogsAfterSessionExpiration = "send_logs_after_session_expiration"
                case sessionPersistence = "session_persistence"
                case sessionReplayCanvasRecording = "session_replay_canvas_recording"
                case sessionReplayCanvasRecordingQuality = "session_replay_canvas_recording_quality"
                case sessionReplaySampleRate = "session_replay_sample_rate"
                case sessionSampleRate = "session_sample_rate"
                case silentMultipleInit = "silent_multiple_init"
                case source = "source"
                case startRecordingImmediately = "start_recording_immediately"
                case startSessionReplayRecordingManually = "start_session_replay_recording_manually"
                case storeContextsAcrossPages = "store_contexts_across_pages"
                case swiftuiActionTrackingEnabled = "swiftui_action_tracking_enabled"
                case swiftuiViewTrackingEnabled = "swiftui_view_tracking_enabled"
                case telemetryConfigurationSampleRate = "telemetry_configuration_sample_rate"
                case telemetrySampleRate = "telemetry_sample_rate"
                case telemetryUsageSampleRate = "telemetry_usage_sample_rate"
                case textAndInputPrivacyLevel = "text_and_input_privacy_level"
                case tnsTimeThresholdMs = "tns_time_threshold_ms"
                case touchPrivacyLevel = "touch_privacy_level"
                case traceContextInjection = "trace_context_injection"
                case traceSampleRate = "trace_sample_rate"
                case tracerApi = "tracer_api"
                case tracerApiVersion = "tracer_api_version"
                case trackAnonymousUser = "track_anonymous_user"
                case trackBackgroundEvents = "track_background_events"
                case trackBfcacheViews = "track_bfcache_views"
                case trackCrossPlatformLongTasks = "track_cross_platform_long_tasks"
                case trackEarlyRequests = "track_early_requests"
                case trackErrors = "track_errors"
                case trackFeatureFlagsForEvents = "track_feature_flags_for_events"
                case trackFlutterPerformance = "track_flutter_performance"
                case trackFrustrations = "track_frustrations"
                case trackInteractions = "track_interactions"
                case trackIpcResources = "track_ipc_resources"
                case trackLongTask = "track_long_task"
                case trackNativeErrors = "track_native_errors"
                case trackNativeLongTasks = "track_native_long_tasks"
                case trackNativeViews = "track_native_views"
                case trackNetworkRequests = "track_network_requests"
                case trackResourceHeaders = "track_resource_headers"
                case trackResources = "track_resources"
                case trackSessionAcrossSubdomains = "track_session_across_subdomains"
                case trackUserInteractions = "track_user_interactions"
                case trackViewsManually = "track_views_manually"
                case trackingConsent = "tracking_consent"
                case unityVersion = "unity_version"
                case unrealVersion = "unreal_version"
                case useAllowedGraphQlUrls = "use_allowed_graph_ql_urls"
                case useAllowedTracingOrigins = "use_allowed_tracing_origins"
                case useAllowedTracingUrls = "use_allowed_tracing_urls"
                case useAllowedTrackingOrigins = "use_allowed_tracking_origins"
                case useBeforeSend = "use_before_send"
                case useClientSideStats = "use_client_side_stats"
                case useCrossSiteSessionCookie = "use_cross_site_session_cookie"
                case useDisallowList = "use_disallow_list"
                case useExcludedActivityUrls = "use_excluded_activity_urls"
                case useFirstPartyHosts = "use_first_party_hosts"
                case useLocalEncryption = "use_local_encryption"
                case usePartitionedCrossSiteSessionCookie = "use_partitioned_cross_site_session_cookie"
                case usePciIntake = "use_pci_intake"
                case useProxy = "use_proxy"
                case useRemoteConfigurationProxy = "use_remote_configuration_proxy"
                case useSecureSessionCookie = "use_secure_session_cookie"
                case useTraceSamplingRules = "use_trace_sampling_rules"
                case useTracing = "use_tracing"
                case useTrackGraphQlPayload = "use_track_graph_ql_payload"
                case useTrackGraphQlResponseErrors = "use_track_graph_ql_response_errors"
                case useWorkerUrl = "use_worker_url"
                case variant = "variant"
                case viewTrackingStrategy = "view_tracking_strategy"
            }

            /// Configuration properties
            ///
            /// - Parameters:
            ///   - actionNameAttribute: Attribute to be used to name actions
            ///   - allowFallbackToLocalStorage: Whether it is allowed to use LocalStorage when cookies are not available (deprecated in favor of session_persistence)
            ///   - allowUntrustedEvents: Whether untrusted events are allowed
            ///   - appHangThreshold: The threshold used for iOS App Hangs monitoring (in milliseconds)
            ///   - backgroundTasksEnabled: Whether UIApplication background tasks are enabled
            ///   - batchProcessingLevel: Maximum number of batches processed sequentially without a delay
            ///   - batchSize: The window duration for batches sent by the SDK (in milliseconds)
            ///   - batchUploadFrequency: The upload frequency of batches (in milliseconds)
            ///   - betaEnableViewUpdates: Whether the beta partial view updates feature is enabled
            ///   - betaEncodeCookieOptions: Whether the beta encode cookie options is enabled
            ///   - betaTrackSoftNavigations: Whether the beta track soft navigations feature is enabled
            ///   - betaTrackWebSockets: Whether the beta track WebSockets feature is enabled
            ///   - compressIntakeRequests: Whether intake requests are compressed
            ///   - dartVersion: The version of Dart used in a Flutter application
            ///   - defaultPrivacyLevel: Session replay default privacy level
            ///   - enablePrivacyForActionName: Privacy control for action name
            ///   - forwardConsoleLogs: The console.* tracked
            ///   - forwardErrorsToLogs: Whether console.error logs, uncaught exceptions and network errors are tracked
            ///   - forwardReports: The reports from the Reporting API tracked
            ///   - imagePrivacyLevel: Session replay image privacy level
            ///   - initContext: The properties provided in the init context when initializing the SDK
            ///   - initializationType: The type of initialization the SDK used, in case multiple are supported
            ///   - invTimeThresholdMs: Interval in milliseconds when the last action is considered as the action that created the next view. Only sent if a time based strategy has been used
            ///   - isMainProcess: Whether the SDK is initialised on the application's main or a secondary process
            ///   - mauiVersion: The version of MAUI used in a .NET MAUI application
            ///   - mobileVitalsUpdatePeriod: The period between each Mobile Vital sample (in milliseconds)
            ///   - numberOfDisplays: The number of displays available to the device
            ///   - plugins: The list of plugins enabled
            ///   - premiumSampleRate: The percentage of sessions with Browser RUM & Session Replay pricing tracked (deprecated in favor of session_replay_sample_rate)
            ///   - profilingAnrEnabled: Whether collecting a profile when an ANR occurs is enabled on Android
            ///   - profilingApplicationLaunchSampleRate: The percentage of sessions with Application Launch profiling enabled. For mobile SDKs, this is the sampling rate of application launch profiling
            ///   - profilingSampleRate: The percentage of sessions with Continuous profiling enabled
            ///   - propagateTraceBaggage: Whether trace baggage is propagated to child spans
            ///   - reactNativeVersion: The version of ReactNative used in a ReactNative application
            ///   - reactVersion: The version of React used in a ReactNative application
            ///   - remoteConfiguration: Metadata of the remote configuration currently applied for this session
            ///   - remoteConfigurationId: The id of the remote configuration
            ///   - replaySampleRate: The percentage of sessions with Browser RUM & Session Replay pricing tracked (deprecated in favor of session_replay_sample_rate)
            ///   - sdkVersion: The version of the SDK that is running.
            ///   - selectedTracingPropagators: A list of selected tracing propagators
            ///   - sendLogsAfterSessionExpiration: Whether logs are sent after the session expiration
            ///   - sessionPersistence: Configure the storage strategy for persisting sessions
            ///   - sessionReplayCanvasRecording: Whether canvas elements are recorded in Session Replay
            ///   - sessionReplayCanvasRecordingQuality: The quality preset requested for canvas recording in Session Replay
            ///   - sessionReplaySampleRate: The percentage of sessions with RUM & Session Replay pricing tracked
            ///   - sessionSampleRate: The percentage of sessions tracked
            ///   - silentMultipleInit: Whether initialization fails silently if the SDK is already initialized
            ///   - source: The source of the SDK, e.g., 'browser', 'ios', 'android', 'flutter', 'react-native', 'unity', 'kotlin-multiplatform', 'maui', 'unreal'.
            ///   - startRecordingImmediately: Whether Session Replay should automatically start a recording when enabled
            ///   - startSessionReplayRecordingManually: Whether the session replay start is handled manually
            ///   - storeContextsAcrossPages: Whether contexts are stored in local storage
            ///   - swiftuiActionTrackingEnabled: Whether SwiftUI action instrumentation is enabled
            ///   - swiftuiViewTrackingEnabled: Whether SwiftUI view instrumentation is enabled
            ///   - telemetryConfigurationSampleRate: The percentage of telemetry configuration events sent after being sampled by telemetry_sample_rate
            ///   - telemetrySampleRate: The percentage of telemetry events sent
            ///   - telemetryUsageSampleRate: The percentage of telemetry usage events sent after being sampled by telemetry_sample_rate
            ///   - textAndInputPrivacyLevel: Session replay text and input privacy level
            ///   - tnsTimeThresholdMs: The interval in milliseconds during which all network requests will be considered as initial, i.e. caused by the creation of this view. Only sent if a time based strategy has been used
            ///   - touchPrivacyLevel: Session replay touch privacy level
            ///   - traceContextInjection: The opt-in configuration to add trace context
            ///   - traceSampleRate: The percentage of requests traced
            ///   - tracerApi: The tracer API used by the SDK. Possible values: 'Datadog', 'OpenTelemetry', 'OpenTracing'
            ///   - tracerApiVersion: The version of the tracer API used by the SDK. Eg. '0.1.0'
            ///   - trackAnonymousUser: Whether the anonymous users are tracked
            ///   - trackBackgroundEvents: Whether RUM events are tracked when the application is in Background
            ///   - trackBfcacheViews: Whether views loaded from the bfcache are tracked
            ///   - trackCrossPlatformLongTasks: Whether long task tracking is performed automatically for cross platform SDKs
            ///   - trackEarlyRequests: Whether early requests are tracked
            ///   - trackErrors: Whether error monitoring & crash reporting is enabled for the source platform
            ///   - trackFeatureFlagsForEvents: The list of events that include feature flags collection. The tracking is always enabled for views and errors.
            ///   - trackFlutterPerformance: Whether Flutter build and raster time tracking is enabled
            ///   - trackFrustrations: Whether user frustrations are tracked
            ///   - trackInteractions: Whether user actions are tracked (deprecated in favor of track_user_interactions)
            ///   - trackIpcResources: Whether Electron IPC calls are tracked as resources
            ///   - trackLongTask: Whether long tasks are tracked
            ///   - trackNativeErrors: Whether native error monitoring & crash reporting is enabled (for cross platform SDKs)
            ///   - trackNativeLongTasks: Whether long task tracking is performed automatically
            ///   - trackNativeViews: Whether native views are tracked (for cross platform SDKs)
            ///   - trackNetworkRequests: Whether automatic collection of network requests is enabled
            ///   - trackResourceHeaders: How the SDK tracks resource request/response headers
            ///   - trackResources: Whether resources are tracked
            ///   - trackSessionAcrossSubdomains: Whether sessions across subdomains for the same site are tracked
            ///   - trackUserInteractions: Whether user actions are tracked
            ///   - trackViewsManually: Whether the RUM views creation is handled manually
            ///   - trackingConsent: The initial tracking consent value
            ///   - unityVersion: The version of Unity used in a Unity application
            ///   - unrealVersion: The version of Unreal Engine used in an Unreal Engine application
            ///   - useAllowedGraphQlUrls: Whether the allowed GraphQL urls list is used
            ///   - useAllowedTracingOrigins: Whether the allowed tracing origins list is used (deprecated in favor of use_allowed_tracing_urls)
            ///   - useAllowedTracingUrls: Whether the allowed tracing urls list is used
            ///   - useAllowedTrackingOrigins: Whether a list of allowed origins is used to control SDK execution in browser extension contexts. When enabled, the SDK will check if the current origin matches the allowed origins list before running.
            ///   - useBeforeSend: Whether beforeSend callback function is used
            ///   - useClientSideStats: Whether tracing feature's client-side-stats generation is enabled
            ///   - useCrossSiteSessionCookie: Whether a secure cross-site session cookie is used (deprecated)
            ///   - useDisallowList: Whether the client has provided a list of URL patterns to exclude from resource tracking
            ///   - useExcludedActivityUrls: Whether the request origins list to ignore when computing the page activity is used
            ///   - useFirstPartyHosts: Whether the client has provided a list of first party hosts
            ///   - useLocalEncryption: Whether local encryption is used
            ///   - usePartitionedCrossSiteSessionCookie: Whether a partitioned secure cross-site session cookie is used
            ///   - usePciIntake: Whether logs are sent to the PCI-compliant intake
            ///   - useProxy: Whether a proxy is used
            ///   - useRemoteConfigurationProxy: Whether a proxy is used for remote configuration
            ///   - useSecureSessionCookie: Whether a secure session cookie is used
            ///   - useTraceSamplingRules: Whether trace sampling rules are configured
            ///   - useTracing: Whether tracing features are enabled
            ///   - useTrackGraphQlPayload: Whether GraphQL payload tracking is used for at least one GraphQL endpoint
            ///   - useTrackGraphQlResponseErrors: Whether GraphQL response errors tracking is used for at least one GraphQL endpoint
            ///   - useWorkerUrl: Whether the Worker is loaded from an external URL
            ///   - variant: The variant of the SDK build (e.g., standard, lite, etc.).
            ///   - viewTrackingStrategy: View tracking strategy
            public init(
                actionNameAttribute: String? = nil,
                allowFallbackToLocalStorage: Bool? = nil,
                allowUntrustedEvents: Bool? = nil,
                appHangThreshold: Int64? = nil,
                backgroundTasksEnabled: Bool? = nil,
                batchProcessingLevel: Int64? = nil,
                batchSize: Int64? = nil,
                batchUploadFrequency: Int64? = nil,
                betaEnableViewUpdates: Bool? = nil,
                betaEncodeCookieOptions: Bool? = nil,
                betaTrackSoftNavigations: Bool? = nil,
                betaTrackWebSockets: Bool? = nil,
                compressIntakeRequests: Bool? = nil,
                dartVersion: String? = nil,
                defaultPrivacyLevel: String? = nil,
                enablePrivacyForActionName: Bool? = nil,
                forwardConsoleLogs: ForwardConsoleLogs? = nil,
                forwardErrorsToLogs: Bool? = nil,
                forwardReports: ForwardReports? = nil,
                imagePrivacyLevel: String? = nil,
                initContext: InitContext? = nil,
                initializationType: String? = nil,
                invTimeThresholdMs: Int64? = nil,
                isMainProcess: Bool? = nil,
                mauiVersion: String? = nil,
                mobileVitalsUpdatePeriod: Int64? = nil,
                numberOfDisplays: Int64? = nil,
                plugins: [Plugins]? = nil,
                premiumSampleRate: Int64? = nil,
                profilingAnrEnabled: Bool? = nil,
                profilingApplicationLaunchSampleRate: Double? = nil,
                profilingSampleRate: Double? = nil,
                propagateTraceBaggage: Bool? = nil,
                reactNativeVersion: String? = nil,
                reactVersion: String? = nil,
                remoteConfiguration: RemoteConfiguration? = nil,
                remoteConfigurationId: String? = nil,
                replaySampleRate: Int64? = nil,
                sdkVersion: String? = nil,
                selectedTracingPropagators: [SelectedTracingPropagators]? = nil,
                sendLogsAfterSessionExpiration: Bool? = nil,
                sessionPersistence: SessionPersistence? = nil,
                sessionReplayCanvasRecording: Bool? = nil,
                sessionReplayCanvasRecordingQuality: SessionReplayCanvasRecordingQuality? = nil,
                sessionReplaySampleRate: Int64? = nil,
                sessionSampleRate: Int64? = nil,
                silentMultipleInit: Bool? = nil,
                source: String? = nil,
                startRecordingImmediately: Bool? = nil,
                startSessionReplayRecordingManually: Bool? = nil,
                storeContextsAcrossPages: Bool? = nil,
                swiftuiActionTrackingEnabled: Bool? = nil,
                swiftuiViewTrackingEnabled: Bool? = nil,
                telemetryConfigurationSampleRate: Int64? = nil,
                telemetrySampleRate: Int64? = nil,
                telemetryUsageSampleRate: Int64? = nil,
                textAndInputPrivacyLevel: String? = nil,
                tnsTimeThresholdMs: Int64? = nil,
                touchPrivacyLevel: String? = nil,
                traceContextInjection: TraceContextInjection? = nil,
                traceSampleRate: Int64? = nil,
                tracerApi: String? = nil,
                tracerApiVersion: String? = nil,
                trackAnonymousUser: Bool? = nil,
                trackBackgroundEvents: Bool? = nil,
                trackBfcacheViews: Bool? = nil,
                trackCrossPlatformLongTasks: Bool? = nil,
                trackEarlyRequests: Bool? = nil,
                trackErrors: Bool? = nil,
                trackFeatureFlagsForEvents: [TrackFeatureFlagsForEvents]? = nil,
                trackFlutterPerformance: Bool? = nil,
                trackFrustrations: Bool? = nil,
                trackInteractions: Bool? = nil,
                trackIpcResources: Bool? = nil,
                trackLongTask: Bool? = nil,
                trackNativeErrors: Bool? = nil,
                trackNativeLongTasks: Bool? = nil,
                trackNativeViews: Bool? = nil,
                trackNetworkRequests: Bool? = nil,
                trackResourceHeaders: TrackResourceHeaders? = nil,
                trackResources: Bool? = nil,
                trackSessionAcrossSubdomains: Bool? = nil,
                trackUserInteractions: Bool? = nil,
                trackViewsManually: Bool? = nil,
                trackingConsent: TrackingConsent? = nil,
                unityVersion: String? = nil,
                unrealVersion: String? = nil,
                useAllowedGraphQlUrls: Bool? = nil,
                useAllowedTracingOrigins: Bool? = nil,
                useAllowedTracingUrls: Bool? = nil,
                useAllowedTrackingOrigins: Bool? = nil,
                useBeforeSend: Bool? = nil,
                useClientSideStats: Bool? = nil,
                useCrossSiteSessionCookie: Bool? = nil,
                useDisallowList: Bool? = nil,
                useExcludedActivityUrls: Bool? = nil,
                useFirstPartyHosts: Bool? = nil,
                useLocalEncryption: Bool? = nil,
                usePartitionedCrossSiteSessionCookie: Bool? = nil,
                usePciIntake: Bool? = nil,
                useProxy: Bool? = nil,
                useRemoteConfigurationProxy: Bool? = nil,
                useSecureSessionCookie: Bool? = nil,
                useTraceSamplingRules: Bool? = nil,
                useTracing: Bool? = nil,
                useTrackGraphQlPayload: Bool? = nil,
                useTrackGraphQlResponseErrors: Bool? = nil,
                useWorkerUrl: Bool? = nil,
                variant: String? = nil,
                viewTrackingStrategy: ViewTrackingStrategy? = nil
            ) {
                self.actionNameAttribute = actionNameAttribute
                self.allowFallbackToLocalStorage = allowFallbackToLocalStorage
                self.allowUntrustedEvents = allowUntrustedEvents
                self.appHangThreshold = appHangThreshold
                self.backgroundTasksEnabled = backgroundTasksEnabled
                self.batchProcessingLevel = batchProcessingLevel
                self.batchSize = batchSize
                self.batchUploadFrequency = batchUploadFrequency
                self.betaEnableViewUpdates = betaEnableViewUpdates
                self.betaEncodeCookieOptions = betaEncodeCookieOptions
                self.betaTrackSoftNavigations = betaTrackSoftNavigations
                self.betaTrackWebSockets = betaTrackWebSockets
                self.compressIntakeRequests = compressIntakeRequests
                self.dartVersion = dartVersion
                self.defaultPrivacyLevel = defaultPrivacyLevel
                self.enablePrivacyForActionName = enablePrivacyForActionName
                self.forwardConsoleLogs = forwardConsoleLogs
                self.forwardErrorsToLogs = forwardErrorsToLogs
                self.forwardReports = forwardReports
                self.imagePrivacyLevel = imagePrivacyLevel
                self.initContext = initContext
                self.initializationType = initializationType
                self.invTimeThresholdMs = invTimeThresholdMs
                self.isMainProcess = isMainProcess
                self.mauiVersion = mauiVersion
                self.mobileVitalsUpdatePeriod = mobileVitalsUpdatePeriod
                self.numberOfDisplays = numberOfDisplays
                self.plugins = plugins
                self.premiumSampleRate = premiumSampleRate
                self.profilingAnrEnabled = profilingAnrEnabled
                self.profilingApplicationLaunchSampleRate = profilingApplicationLaunchSampleRate
                self.profilingSampleRate = profilingSampleRate
                self.propagateTraceBaggage = propagateTraceBaggage
                self.reactNativeVersion = reactNativeVersion
                self.reactVersion = reactVersion
                self.remoteConfiguration = remoteConfiguration
                self.remoteConfigurationId = remoteConfigurationId
                self.replaySampleRate = replaySampleRate
                self.sdkVersion = sdkVersion
                self.selectedTracingPropagators = selectedTracingPropagators
                self.sendLogsAfterSessionExpiration = sendLogsAfterSessionExpiration
                self.sessionPersistence = sessionPersistence
                self.sessionReplayCanvasRecording = sessionReplayCanvasRecording
                self.sessionReplayCanvasRecordingQuality = sessionReplayCanvasRecordingQuality
                self.sessionReplaySampleRate = sessionReplaySampleRate
                self.sessionSampleRate = sessionSampleRate
                self.silentMultipleInit = silentMultipleInit
                self.source = source
                self.startRecordingImmediately = startRecordingImmediately
                self.startSessionReplayRecordingManually = startSessionReplayRecordingManually
                self.storeContextsAcrossPages = storeContextsAcrossPages
                self.swiftuiActionTrackingEnabled = swiftuiActionTrackingEnabled
                self.swiftuiViewTrackingEnabled = swiftuiViewTrackingEnabled
                self.telemetryConfigurationSampleRate = telemetryConfigurationSampleRate
                self.telemetrySampleRate = telemetrySampleRate
                self.telemetryUsageSampleRate = telemetryUsageSampleRate
                self.textAndInputPrivacyLevel = textAndInputPrivacyLevel
                self.tnsTimeThresholdMs = tnsTimeThresholdMs
                self.touchPrivacyLevel = touchPrivacyLevel
                self.traceContextInjection = traceContextInjection
                self.traceSampleRate = traceSampleRate
                self.tracerApi = tracerApi
                self.tracerApiVersion = tracerApiVersion
                self.trackAnonymousUser = trackAnonymousUser
                self.trackBackgroundEvents = trackBackgroundEvents
                self.trackBfcacheViews = trackBfcacheViews
                self.trackCrossPlatformLongTasks = trackCrossPlatformLongTasks
                self.trackEarlyRequests = trackEarlyRequests
                self.trackErrors = trackErrors
                self.trackFeatureFlagsForEvents = trackFeatureFlagsForEvents
                self.trackFlutterPerformance = trackFlutterPerformance
                self.trackFrustrations = trackFrustrations
                self.trackInteractions = trackInteractions
                self.trackIpcResources = trackIpcResources
                self.trackLongTask = trackLongTask
                self.trackNativeErrors = trackNativeErrors
                self.trackNativeLongTasks = trackNativeLongTasks
                self.trackNativeViews = trackNativeViews
                self.trackNetworkRequests = trackNetworkRequests
                self.trackResourceHeaders = trackResourceHeaders
                self.trackResources = trackResources
                self.trackSessionAcrossSubdomains = trackSessionAcrossSubdomains
                self.trackUserInteractions = trackUserInteractions
                self.trackViewsManually = trackViewsManually
                self.trackingConsent = trackingConsent
                self.unityVersion = unityVersion
                self.unrealVersion = unrealVersion
                self.useAllowedGraphQlUrls = useAllowedGraphQlUrls
                self.useAllowedTracingOrigins = useAllowedTracingOrigins
                self.useAllowedTracingUrls = useAllowedTracingUrls
                self.useAllowedTrackingOrigins = useAllowedTrackingOrigins
                self.useBeforeSend = useBeforeSend
                self.useClientSideStats = useClientSideStats
                self.useCrossSiteSessionCookie = useCrossSiteSessionCookie
                self.useDisallowList = useDisallowList
                self.useExcludedActivityUrls = useExcludedActivityUrls
                self.useFirstPartyHosts = useFirstPartyHosts
                self.useLocalEncryption = useLocalEncryption
                self.usePartitionedCrossSiteSessionCookie = usePartitionedCrossSiteSessionCookie
                self.usePciIntake = usePciIntake
                self.useProxy = useProxy
                self.useRemoteConfigurationProxy = useRemoteConfigurationProxy
                self.useSecureSessionCookie = useSecureSessionCookie
                self.useTraceSamplingRules = useTraceSamplingRules
                self.useTracing = useTracing
                self.useTrackGraphQlPayload = useTrackGraphQlPayload
                self.useTrackGraphQlResponseErrors = useTrackGraphQlResponseErrors
                self.useWorkerUrl = useWorkerUrl
                self.variant = variant
                self.viewTrackingStrategy = viewTrackingStrategy
            }

            /// The console.* tracked
            public enum ForwardConsoleLogs: Codable, Equatable {
                case stringsArray(value: [String])
                case string(value: String)

                // MARK: - Codable

                public func encode(to encoder: Encoder) throws {
                    // Encode only the associated value, without encoding enum case
                    var container = encoder.singleValueContainer()

                    switch self {
                    case .stringsArray(let value):
                        try container.encode(value)
                    case .string(let value):
                        try container.encode(value)
                    }
                }

                public init(from decoder: Decoder) throws {
                    // Decode enum case from associated value
                    let container = try decoder.singleValueContainer()

                    if let value = try? container.decode([String].self) {
                        self = .stringsArray(value: value)
                        return
                    }
                    if let value = try? container.decode(String.self) {
                        self = .string(value: value)
                        return
                    }
                    let error = DecodingError.Context(
                        codingPath: container.codingPath,
                        debugDescription: """
                        Failed to decode `ForwardConsoleLogs`.
                        Ran out of possibilities when trying to decode the value of associated type.
                        """
                    )
                    throw DecodingError.typeMismatch(ForwardConsoleLogs.self, error)
                }
            }

            /// The reports from the Reporting API tracked
            public enum ForwardReports: Codable, Equatable {
                case stringsArray(value: [String])
                case string(value: String)

                // MARK: - Codable

                public func encode(to encoder: Encoder) throws {
                    // Encode only the associated value, without encoding enum case
                    var container = encoder.singleValueContainer()

                    switch self {
                    case .stringsArray(let value):
                        try container.encode(value)
                    case .string(let value):
                        try container.encode(value)
                    }
                }

                public init(from decoder: Decoder) throws {
                    // Decode enum case from associated value
                    let container = try decoder.singleValueContainer()

                    if let value = try? container.decode([String].self) {
                        self = .stringsArray(value: value)
                        return
                    }
                    if let value = try? container.decode(String.self) {
                        self = .string(value: value)
                        return
                    }
                    let error = DecodingError.Context(
                        codingPath: container.codingPath,
                        debugDescription: """
                        Failed to decode `ForwardReports`.
                        Ran out of possibilities when trying to decode the value of associated type.
                        """
                    )
                    throw DecodingError.typeMismatch(ForwardReports.self, error)
                }
            }

            /// The properties provided in the init context when initializing the SDK
            public struct InitContext: Codable, Equatable {
                /// Whether account information is provided in the init context
                public let hasAccount: Bool?

                /// Whether user information is provided in the init context
                public let hasUser: Bool?

                public enum CodingKeys: String, CodingKey {
                    case hasAccount = "has_account"
                    case hasUser = "has_user"
                }

                /// The properties provided in the init context when initializing the SDK
                ///
                /// - Parameters:
                ///   - hasAccount: Whether account information is provided in the init context
                ///   - hasUser: Whether user information is provided in the init context
                public init(
                    hasAccount: Bool? = nil,
                    hasUser: Bool? = nil
                ) {
                    self.hasAccount = hasAccount
                    self.hasUser = hasUser
                }
            }

            public struct Plugins: Codable, Equatable {
                /// The name of the plugin
                public let name: String

                public var pluginsInfo: [String: Encodable]

                public enum StaticCodingKeys: String, CodingKey {
                    case name = "name"
                }

                ///
                /// - Parameters:
                ///   - name: The name of the plugin
                ///   - pluginsInfo:
                public init(
                    name: String,
                    pluginsInfo: [String: Encodable]
                ) {
                    self.name = name
                    self.pluginsInfo = pluginsInfo
                }
            }

            /// Metadata of the remote configuration currently applied for this session
            public struct RemoteConfiguration: Codable, Equatable {
                /// Identifier of the remote configuration bundle this metadata belongs to
                public var configId: String?

                /// Timestamp at which this configuration version was first observed as applied by the device, in ms from epoch. Stamped once and reused on every subsequent session that runs on the same version
                public var firstApplied: Int64?

                /// CDN publish timestamp of the applied configuration, in ms from epoch
                public var lastModified: Int64?

                /// Timestamp at which the device fetched and cached this configuration version, in ms from epoch
                public var lastSynced: Int64?

                /// Identifier of the sync that produced this configuration version, used to deduplicate repeat sessions from the same device without a persistent identifier
                public var syncId: String?

                /// CDN version identifier of the applied configuration
                public var versionId: String?

                public enum CodingKeys: String, CodingKey {
                    case configId = "config_id"
                    case firstApplied = "first_applied"
                    case lastModified = "last_modified"
                    case lastSynced = "last_synced"
                    case syncId = "sync_id"
                    case versionId = "version_id"
                }

                /// Metadata of the remote configuration currently applied for this session
                ///
                /// - Parameters:
                ///   - configId: Identifier of the remote configuration bundle this metadata belongs to
                ///   - firstApplied: Timestamp at which this configuration version was first observed as applied by the device, in ms from epoch. Stamped once and reused on every subsequent session that runs on the same version
                ///   - lastModified: CDN publish timestamp of the applied configuration, in ms from epoch
                ///   - lastSynced: Timestamp at which the device fetched and cached this configuration version, in ms from epoch
                ///   - syncId: Identifier of the sync that produced this configuration version, used to deduplicate repeat sessions from the same device without a persistent identifier
                ///   - versionId: CDN version identifier of the applied configuration
                public init(
                    configId: String? = nil,
                    firstApplied: Int64? = nil,
                    lastModified: Int64? = nil,
                    lastSynced: Int64? = nil,
                    syncId: String? = nil,
                    versionId: String? = nil
                ) {
                    self.configId = configId
                    self.firstApplied = firstApplied
                    self.lastModified = lastModified
                    self.lastSynced = lastSynced
                    self.syncId = syncId
                    self.versionId = versionId
                }
            }

            public enum SelectedTracingPropagators: String, Codable {
                case datadog = "datadog"
                case b3 = "b3"
                case b3multi = "b3multi"
                case tracecontext = "tracecontext"
            }

            /// Configure the storage strategy for persisting sessions
            public enum SessionPersistence: String, Codable {
                case localStorage = "local-storage"
                case cookie = "cookie"
                case memory = "memory"
            }

            /// The quality preset requested for canvas recording in Session Replay
            public enum SessionReplayCanvasRecordingQuality: String, Codable {
                case low = "low"
                case medium = "medium"
                case high = "high"
            }

            /// The opt-in configuration to add trace context
            public enum TraceContextInjection: String, Codable {
                case all = "all"
                case sampled = "sampled"
            }

            public enum TrackFeatureFlagsForEvents: String, Codable {
                case vital = "vital"
                case resource = "resource"
                case action = "action"
                case longTask = "long_task"
            }

            /// How the SDK tracks resource request/response headers
            public enum TrackResourceHeaders: String, Codable {
                case defaultHeaders = "default_headers"
                case custom = "custom"
            }

            /// The initial tracking consent value
            public enum TrackingConsent: String, Codable {
                case granted = "granted"
                case notGranted = "not-granted"
                case pending = "pending"
            }

            /// View tracking strategy
            public enum ViewTrackingStrategy: String, Codable {
                case activityViewTrackingStrategy = "ActivityViewTrackingStrategy"
                case fragmentViewTrackingStrategy = "FragmentViewTrackingStrategy"
                case mixedViewTrackingStrategy = "MixedViewTrackingStrategy"
                case navigationViewTrackingStrategy = "NavigationViewTrackingStrategy"
            }
        }
    }

    /// View properties
    public struct View: Codable, Equatable {
        /// UUID of the view
        public let id: String

        public enum CodingKeys: String, CodingKey {
            case id = "id"
        }

        /// View properties
        ///
        /// - Parameters:
        ///   - id: UUID of the view
        public init(
            id: String
        ) {
            self.id = id
        }
    }
}

extension TelemetryConfigurationEvent.Telemetry {
    public func encode(to encoder: Encoder) throws {
        // Encode static properties:
        var staticContainer = encoder.container(keyedBy: StaticCodingKeys.self)
        try staticContainer.encodeIfPresent(configuration, forKey: .configuration)
        try staticContainer.encodeIfPresent(device, forKey: .device)
        try staticContainer.encodeIfPresent(os, forKey: .os)
        try staticContainer.encodeIfPresent(type, forKey: .type)

        // Encode dynamic properties:
        var dynamicContainer = encoder.container(keyedBy: DynamicCodingKey.self)
        let shouldRecover = encoder.shouldRecoverAttributeFailures
        try telemetryInfo.forEach { name, value in
            if shouldRecover, StaticCodingKeys(stringValue: name) != nil {
                return
            }

            try dynamicContainer.encodeAttribute(
                AnyEncodable(value),
                forKey: DynamicCodingKey(name),
                attributeName: name,
                context: .internal,
                shouldRecover: shouldRecover
            )
        }
    }

    public init(from decoder: Decoder) throws {
        // Decode static properties:
        let staticContainer = try decoder.container(keyedBy: StaticCodingKeys.self)
        self.configuration = try staticContainer.decode(Configuration.self, forKey: .configuration)
        self.device = try staticContainer.decodeIfPresent(RUMTelemetryDevice.self, forKey: .device)
        self.os = try staticContainer.decodeIfPresent(RUMTelemetryOperatingSystem.self, forKey: .os)

        // Decode other properties into [String: AnyCodable] dictionary:
        let dynamicContainer = try decoder.container(keyedBy: DynamicCodingKey.self)
        self.telemetryInfo = [:]

        let allStaticKeys = Set(staticContainer.allKeys.map { $0.stringValue })
        try dynamicContainer.allKeys.filter { !allStaticKeys.contains($0.stringValue) }.forEach {
            self.telemetryInfo[$0.stringValue] = try dynamicContainer.decode(AnyCodable.self, forKey: $0)
        }
    }

    public static func == (lhs: TelemetryConfigurationEvent.Telemetry, rhs: TelemetryConfigurationEvent.Telemetry) -> Bool {
        lhs.configuration == rhs.configuration &&
        lhs.device == rhs.device &&
        lhs.os == rhs.os &&
        lhs.type == rhs.type &&
        lhs.telemetryInfo.dd == rhs.telemetryInfo.dd
    }
}

extension TelemetryConfigurationEvent.Telemetry.Configuration.Plugins {
    public func encode(to encoder: Encoder) throws {
        // Encode static properties:
        var staticContainer = encoder.container(keyedBy: StaticCodingKeys.self)
        try staticContainer.encodeIfPresent(name, forKey: .name)

        // Encode dynamic properties:
        var dynamicContainer = encoder.container(keyedBy: DynamicCodingKey.self)
        let shouldRecover = encoder.shouldRecoverAttributeFailures
        try pluginsInfo.forEach { name, value in
            if shouldRecover, StaticCodingKeys(stringValue: name) != nil {
                return
            }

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
        // Decode static properties:
        let staticContainer = try decoder.container(keyedBy: StaticCodingKeys.self)
        self.name = try staticContainer.decode(String.self, forKey: .name)

        // Decode other properties into [String: AnyCodable] dictionary:
        let dynamicContainer = try decoder.container(keyedBy: DynamicCodingKey.self)
        self.pluginsInfo = [:]

        let allStaticKeys = Set(staticContainer.allKeys.map { $0.stringValue })
        try dynamicContainer.allKeys.filter { !allStaticKeys.contains($0.stringValue) }.forEach {
            self.pluginsInfo[$0.stringValue] = try dynamicContainer.decode(AnyCodable.self, forKey: $0)
        }
    }

    public static func == (lhs: TelemetryConfigurationEvent.Telemetry.Configuration.Plugins, rhs: TelemetryConfigurationEvent.Telemetry.Configuration.Plugins) -> Bool {
        lhs.name == rhs.name &&
        lhs.pluginsInfo.dd == rhs.pluginsInfo.dd
    }
}

/// Schema of all properties of a telemetry debug event
public struct TelemetryDebugEvent: RUMDataModel, Equatable {
    /// Internal properties
    public let dd: DD

    /// Action properties
    public let action: Action?

    /// Application properties
    public let application: Application?

    /// Start of the event in ms from epoch
    public let date: Int64

    /// The actual percentage of telemetry usage per event
    public let effectiveSampleRate: Double?

    /// Enabled experimental features
    public let experimentalFeatures: [String]?

    /// The SDK generating the telemetry event
    public let service: String

    /// Session properties
    public let session: Session?

    /// The source of this event
    public let source: Source

    /// The telemetry log information
    public var telemetry: Telemetry

    /// Telemetry event type. Should specify telemetry only.
    public let type: String = "telemetry"

    /// The version of the SDK generating the telemetry event
    public let version: String

    /// View properties
    public let view: View?

    public enum CodingKeys: String, CodingKey {
        case dd = "_dd"
        case action = "action"
        case application = "application"
        case date = "date"
        case effectiveSampleRate = "effective_sample_rate"
        case experimentalFeatures = "experimental_features"
        case service = "service"
        case session = "session"
        case source = "source"
        case telemetry = "telemetry"
        case type = "type"
        case version = "version"
        case view = "view"
    }

    /// Schema of all properties of a telemetry debug event
    ///
    /// - Parameters:
    ///   - dd: Internal properties
    ///   - action: Action properties
    ///   - application: Application properties
    ///   - date: Start of the event in ms from epoch
    ///   - effectiveSampleRate: The actual percentage of telemetry usage per event
    ///   - experimentalFeatures: Enabled experimental features
    ///   - service: The SDK generating the telemetry event
    ///   - session: Session properties
    ///   - source: The source of this event
    ///   - telemetry: The telemetry log information
    ///   - version: The version of the SDK generating the telemetry event
    ///   - view: View properties
    public init(
        dd: DD,
        action: Action? = nil,
        application: Application? = nil,
        date: Int64,
        effectiveSampleRate: Double? = nil,
        experimentalFeatures: [String]? = nil,
        service: String,
        session: Session? = nil,
        source: Source,
        telemetry: Telemetry,
        version: String,
        view: View? = nil
    ) {
        self.dd = dd
        self.action = action
        self.application = application
        self.date = date
        self.effectiveSampleRate = effectiveSampleRate
        self.experimentalFeatures = experimentalFeatures
        self.service = service
        self.session = session
        self.source = source
        self.telemetry = telemetry
        self.version = version
        self.view = view
    }

    /// Internal properties
    public struct DD: Codable, Equatable {
        /// Version of the RUM event format
        public let formatVersion: Int64 = 2

        public enum CodingKeys: String, CodingKey {
            case formatVersion = "format_version"
        }

        /// Internal properties
        public init() { }
    }

    /// Action properties
    public struct Action: Codable, Equatable {
        /// UUID of the action
        public let id: RUMActionID

        public enum CodingKeys: String, CodingKey {
            case id = "id"
        }

        /// Action properties
        ///
        /// - Parameters:
        ///   - id: UUID of the action
        public init(
            id: RUMActionID
        ) {
            self.id = id
        }
    }

    /// Application properties
    public struct Application: Codable, Equatable {
        /// UUID of the application
        public let id: String

        public enum CodingKeys: String, CodingKey {
            case id = "id"
        }

        /// Application properties
        ///
        /// - Parameters:
        ///   - id: UUID of the application
        public init(
            id: String
        ) {
            self.id = id
        }
    }

    /// Session properties
    public struct Session: Codable, Equatable {
        /// UUID of the session
        public let id: String

        public enum CodingKeys: String, CodingKey {
            case id = "id"
        }

        /// Session properties
        ///
        /// - Parameters:
        ///   - id: UUID of the session
        public init(
            id: String
        ) {
            self.id = id
        }
    }

    /// The source of this event
    public enum Source: String, Codable {
        case android = "android"
        case ios = "ios"
        case browser = "browser"
        case flutter = "flutter"
        case reactNative = "react-native"
        case unity = "unity"
        case kotlinMultiplatform = "kotlin-multiplatform"
        case electron = "electron"
        case cpp = "cpp"
        case maui = "maui"
        case unreal = "unreal"
    }

    /// The telemetry log information
    public struct Telemetry: Codable, Equatable {
        /// Device properties
        public let device: RUMTelemetryDevice?

        /// Body of the log
        public let message: String

        /// OS properties
        public let os: RUMTelemetryOperatingSystem?

        /// Level/severity of the log
        public let status: String = "debug"

        /// Telemetry type
        public let type: String? = "log"

        public var telemetryInfo: [String: Encodable]

        public enum StaticCodingKeys: String, CodingKey {
            case device = "device"
            case message = "message"
            case os = "os"
            case status = "status"
            case type = "type"
        }

        /// The telemetry log information
        ///
        /// - Parameters:
        ///   - device: Device properties
        ///   - message: Body of the log
        ///   - os: OS properties
        ///   - telemetryInfo:
        public init(
            device: RUMTelemetryDevice? = nil,
            message: String,
            os: RUMTelemetryOperatingSystem? = nil,
            telemetryInfo: [String: Encodable]
        ) {
            self.device = device
            self.message = message
            self.os = os
            self.telemetryInfo = telemetryInfo
        }
    }

    /// View properties
    public struct View: Codable, Equatable {
        /// UUID of the view
        public let id: String

        public enum CodingKeys: String, CodingKey {
            case id = "id"
        }

        /// View properties
        ///
        /// - Parameters:
        ///   - id: UUID of the view
        public init(
            id: String
        ) {
            self.id = id
        }
    }
}

extension TelemetryDebugEvent.Telemetry {
    public func encode(to encoder: Encoder) throws {
        // Encode static properties:
        var staticContainer = encoder.container(keyedBy: StaticCodingKeys.self)
        try staticContainer.encodeIfPresent(device, forKey: .device)
        try staticContainer.encodeIfPresent(message, forKey: .message)
        try staticContainer.encodeIfPresent(os, forKey: .os)
        try staticContainer.encodeIfPresent(status, forKey: .status)
        try staticContainer.encodeIfPresent(type, forKey: .type)

        // Encode dynamic properties:
        var dynamicContainer = encoder.container(keyedBy: DynamicCodingKey.self)
        let shouldRecover = encoder.shouldRecoverAttributeFailures
        try telemetryInfo.forEach { name, value in
            if shouldRecover, StaticCodingKeys(stringValue: name) != nil {
                return
            }

            try dynamicContainer.encodeAttribute(
                AnyEncodable(value),
                forKey: DynamicCodingKey(name),
                attributeName: name,
                context: .internal,
                shouldRecover: shouldRecover
            )
        }
    }

    public init(from decoder: Decoder) throws {
        // Decode static properties:
        let staticContainer = try decoder.container(keyedBy: StaticCodingKeys.self)
        self.device = try staticContainer.decodeIfPresent(RUMTelemetryDevice.self, forKey: .device)
        self.message = try staticContainer.decode(String.self, forKey: .message)
        self.os = try staticContainer.decodeIfPresent(RUMTelemetryOperatingSystem.self, forKey: .os)

        // Decode other properties into [String: AnyCodable] dictionary:
        let dynamicContainer = try decoder.container(keyedBy: DynamicCodingKey.self)
        self.telemetryInfo = [:]

        let allStaticKeys = Set(staticContainer.allKeys.map { $0.stringValue })
        try dynamicContainer.allKeys.filter { !allStaticKeys.contains($0.stringValue) }.forEach {
            self.telemetryInfo[$0.stringValue] = try dynamicContainer.decode(AnyCodable.self, forKey: $0)
        }
    }

    public static func == (lhs: TelemetryDebugEvent.Telemetry, rhs: TelemetryDebugEvent.Telemetry) -> Bool {
        lhs.device == rhs.device &&
        lhs.message == rhs.message &&
        lhs.os == rhs.os &&
        lhs.status == rhs.status &&
        lhs.type == rhs.type &&
        lhs.telemetryInfo.dd == rhs.telemetryInfo.dd
    }
}

/// Schema of all properties of a telemetry error event
public struct TelemetryErrorEvent: RUMDataModel, Equatable {
    /// Internal properties
    public let dd: DD

    /// Action properties
    public let action: Action?

    /// Application properties
    public let application: Application?

    /// Start of the event in ms from epoch
    public let date: Int64

    /// The actual percentage of telemetry usage per event
    public let effectiveSampleRate: Double?

    /// Enabled experimental features
    public let experimentalFeatures: [String]?

    /// The SDK generating the telemetry event
    public let service: String

    /// Session properties
    public let session: Session?

    /// The source of this event
    public let source: Source

    /// The telemetry log information
    public var telemetry: Telemetry

    /// Telemetry event type. Should specify telemetry only.
    public let type: String = "telemetry"

    /// The version of the SDK generating the telemetry event
    public let version: String

    /// View properties
    public let view: View?

    public enum CodingKeys: String, CodingKey {
        case dd = "_dd"
        case action = "action"
        case application = "application"
        case date = "date"
        case effectiveSampleRate = "effective_sample_rate"
        case experimentalFeatures = "experimental_features"
        case service = "service"
        case session = "session"
        case source = "source"
        case telemetry = "telemetry"
        case type = "type"
        case version = "version"
        case view = "view"
    }

    /// Schema of all properties of a telemetry error event
    ///
    /// - Parameters:
    ///   - dd: Internal properties
    ///   - action: Action properties
    ///   - application: Application properties
    ///   - date: Start of the event in ms from epoch
    ///   - effectiveSampleRate: The actual percentage of telemetry usage per event
    ///   - experimentalFeatures: Enabled experimental features
    ///   - service: The SDK generating the telemetry event
    ///   - session: Session properties
    ///   - source: The source of this event
    ///   - telemetry: The telemetry log information
    ///   - version: The version of the SDK generating the telemetry event
    ///   - view: View properties
    public init(
        dd: DD,
        action: Action? = nil,
        application: Application? = nil,
        date: Int64,
        effectiveSampleRate: Double? = nil,
        experimentalFeatures: [String]? = nil,
        service: String,
        session: Session? = nil,
        source: Source,
        telemetry: Telemetry,
        version: String,
        view: View? = nil
    ) {
        self.dd = dd
        self.action = action
        self.application = application
        self.date = date
        self.effectiveSampleRate = effectiveSampleRate
        self.experimentalFeatures = experimentalFeatures
        self.service = service
        self.session = session
        self.source = source
        self.telemetry = telemetry
        self.version = version
        self.view = view
    }

    /// Internal properties
    public struct DD: Codable, Equatable {
        /// Version of the RUM event format
        public let formatVersion: Int64 = 2

        public enum CodingKeys: String, CodingKey {
            case formatVersion = "format_version"
        }

        /// Internal properties
        public init() { }
    }

    /// Action properties
    public struct Action: Codable, Equatable {
        /// UUID of the action
        public let id: RUMActionID

        public enum CodingKeys: String, CodingKey {
            case id = "id"
        }

        /// Action properties
        ///
        /// - Parameters:
        ///   - id: UUID of the action
        public init(
            id: RUMActionID
        ) {
            self.id = id
        }
    }

    /// Application properties
    public struct Application: Codable, Equatable {
        /// UUID of the application
        public let id: String

        public enum CodingKeys: String, CodingKey {
            case id = "id"
        }

        /// Application properties
        ///
        /// - Parameters:
        ///   - id: UUID of the application
        public init(
            id: String
        ) {
            self.id = id
        }
    }

    /// Session properties
    public struct Session: Codable, Equatable {
        /// UUID of the session
        public let id: String

        public enum CodingKeys: String, CodingKey {
            case id = "id"
        }

        /// Session properties
        ///
        /// - Parameters:
        ///   - id: UUID of the session
        public init(
            id: String
        ) {
            self.id = id
        }
    }

    /// The source of this event
    public enum Source: String, Codable {
        case android = "android"
        case ios = "ios"
        case browser = "browser"
        case flutter = "flutter"
        case reactNative = "react-native"
        case unity = "unity"
        case kotlinMultiplatform = "kotlin-multiplatform"
        case electron = "electron"
        case cpp = "cpp"
        case maui = "maui"
        case unreal = "unreal"
    }

    /// The telemetry log information
    public struct Telemetry: Codable, Equatable {
        /// Device properties
        public let device: RUMTelemetryDevice?

        /// Error properties
        public let error: Error?

        /// Body of the log
        public let message: String

        /// OS properties
        public let os: RUMTelemetryOperatingSystem?

        /// Level/severity of the log
        public let status: String = "error"

        /// Telemetry type
        public let type: String? = "log"

        public var telemetryInfo: [String: Encodable]

        public enum StaticCodingKeys: String, CodingKey {
            case device = "device"
            case error = "error"
            case message = "message"
            case os = "os"
            case status = "status"
            case type = "type"
        }

        /// The telemetry log information
        ///
        /// - Parameters:
        ///   - device: Device properties
        ///   - error: Error properties
        ///   - message: Body of the log
        ///   - os: OS properties
        ///   - telemetryInfo:
        public init(
            device: RUMTelemetryDevice? = nil,
            error: Error? = nil,
            message: String,
            os: RUMTelemetryOperatingSystem? = nil,
            telemetryInfo: [String: Encodable]
        ) {
            self.device = device
            self.error = error
            self.message = message
            self.os = os
            self.telemetryInfo = telemetryInfo
        }

        /// Error properties
        public struct Error: Codable, Equatable {
            /// The error type or kind (or code in some cases)
            public let kind: String?

            /// The stack trace or the complementary information about the error
            public let stack: String?

            public enum CodingKeys: String, CodingKey {
                case kind = "kind"
                case stack = "stack"
            }

            /// Error properties
            ///
            /// - Parameters:
            ///   - kind: The error type or kind (or code in some cases)
            ///   - stack: The stack trace or the complementary information about the error
            public init(
                kind: String? = nil,
                stack: String? = nil
            ) {
                self.kind = kind
                self.stack = stack
            }
        }
    }

    /// View properties
    public struct View: Codable, Equatable {
        /// UUID of the view
        public let id: String

        public enum CodingKeys: String, CodingKey {
            case id = "id"
        }

        /// View properties
        ///
        /// - Parameters:
        ///   - id: UUID of the view
        public init(
            id: String
        ) {
            self.id = id
        }
    }
}

extension TelemetryErrorEvent.Telemetry {
    public func encode(to encoder: Encoder) throws {
        // Encode static properties:
        var staticContainer = encoder.container(keyedBy: StaticCodingKeys.self)
        try staticContainer.encodeIfPresent(device, forKey: .device)
        try staticContainer.encodeIfPresent(error, forKey: .error)
        try staticContainer.encodeIfPresent(message, forKey: .message)
        try staticContainer.encodeIfPresent(os, forKey: .os)
        try staticContainer.encodeIfPresent(status, forKey: .status)
        try staticContainer.encodeIfPresent(type, forKey: .type)

        // Encode dynamic properties:
        var dynamicContainer = encoder.container(keyedBy: DynamicCodingKey.self)
        let shouldRecover = encoder.shouldRecoverAttributeFailures
        try telemetryInfo.forEach { name, value in
            if shouldRecover, StaticCodingKeys(stringValue: name) != nil {
                return
            }

            try dynamicContainer.encodeAttribute(
                AnyEncodable(value),
                forKey: DynamicCodingKey(name),
                attributeName: name,
                context: .internal,
                shouldRecover: shouldRecover
            )
        }
    }

    public init(from decoder: Decoder) throws {
        // Decode static properties:
        let staticContainer = try decoder.container(keyedBy: StaticCodingKeys.self)
        self.device = try staticContainer.decodeIfPresent(RUMTelemetryDevice.self, forKey: .device)
        self.error = try staticContainer.decodeIfPresent(Error.self, forKey: .error)
        self.message = try staticContainer.decode(String.self, forKey: .message)
        self.os = try staticContainer.decodeIfPresent(RUMTelemetryOperatingSystem.self, forKey: .os)

        // Decode other properties into [String: AnyCodable] dictionary:
        let dynamicContainer = try decoder.container(keyedBy: DynamicCodingKey.self)
        self.telemetryInfo = [:]

        let allStaticKeys = Set(staticContainer.allKeys.map { $0.stringValue })
        try dynamicContainer.allKeys.filter { !allStaticKeys.contains($0.stringValue) }.forEach {
            self.telemetryInfo[$0.stringValue] = try dynamicContainer.decode(AnyCodable.self, forKey: $0)
        }
    }

    public static func == (lhs: TelemetryErrorEvent.Telemetry, rhs: TelemetryErrorEvent.Telemetry) -> Bool {
        lhs.device == rhs.device &&
        lhs.error == rhs.error &&
        lhs.message == rhs.message &&
        lhs.os == rhs.os &&
        lhs.status == rhs.status &&
        lhs.type == rhs.type &&
        lhs.telemetryInfo.dd == rhs.telemetryInfo.dd
    }
}

/// Schema of all properties of a telemetry usage event
public struct TelemetryUsageEvent: RUMDataModel, Equatable {
    /// Internal properties
    public let dd: DD

    /// Action properties
    public let action: Action?

    /// Application properties
    public let application: Application?

    /// Start of the event in ms from epoch
    public let date: Int64

    /// The actual percentage of telemetry usage per event
    public let effectiveSampleRate: Double?

    /// Enabled experimental features
    public let experimentalFeatures: [String]?

    /// The SDK generating the telemetry event
    public let service: String

    /// Session properties
    public let session: Session?

    /// The source of this event
    public let source: Source

    /// The telemetry usage information
    public var telemetry: Telemetry

    /// Telemetry event type. Should specify telemetry only.
    public let type: String = "telemetry"

    /// The version of the SDK generating the telemetry event
    public let version: String

    /// View properties
    public let view: View?

    public enum CodingKeys: String, CodingKey {
        case dd = "_dd"
        case action = "action"
        case application = "application"
        case date = "date"
        case effectiveSampleRate = "effective_sample_rate"
        case experimentalFeatures = "experimental_features"
        case service = "service"
        case session = "session"
        case source = "source"
        case telemetry = "telemetry"
        case type = "type"
        case version = "version"
        case view = "view"
    }

    /// Schema of all properties of a telemetry usage event
    ///
    /// - Parameters:
    ///   - dd: Internal properties
    ///   - action: Action properties
    ///   - application: Application properties
    ///   - date: Start of the event in ms from epoch
    ///   - effectiveSampleRate: The actual percentage of telemetry usage per event
    ///   - experimentalFeatures: Enabled experimental features
    ///   - service: The SDK generating the telemetry event
    ///   - session: Session properties
    ///   - source: The source of this event
    ///   - telemetry: The telemetry usage information
    ///   - version: The version of the SDK generating the telemetry event
    ///   - view: View properties
    public init(
        dd: DD,
        action: Action? = nil,
        application: Application? = nil,
        date: Int64,
        effectiveSampleRate: Double? = nil,
        experimentalFeatures: [String]? = nil,
        service: String,
        session: Session? = nil,
        source: Source,
        telemetry: Telemetry,
        version: String,
        view: View? = nil
    ) {
        self.dd = dd
        self.action = action
        self.application = application
        self.date = date
        self.effectiveSampleRate = effectiveSampleRate
        self.experimentalFeatures = experimentalFeatures
        self.service = service
        self.session = session
        self.source = source
        self.telemetry = telemetry
        self.version = version
        self.view = view
    }

    /// Internal properties
    public struct DD: Codable, Equatable {
        /// Version of the RUM event format
        public let formatVersion: Int64 = 2

        public enum CodingKeys: String, CodingKey {
            case formatVersion = "format_version"
        }

        /// Internal properties
        public init() { }
    }

    /// Action properties
    public struct Action: Codable, Equatable {
        /// UUID of the action
        public let id: RUMActionID

        public enum CodingKeys: String, CodingKey {
            case id = "id"
        }

        /// Action properties
        ///
        /// - Parameters:
        ///   - id: UUID of the action
        public init(
            id: RUMActionID
        ) {
            self.id = id
        }
    }

    /// Application properties
    public struct Application: Codable, Equatable {
        /// UUID of the application
        public let id: String

        public enum CodingKeys: String, CodingKey {
            case id = "id"
        }

        /// Application properties
        ///
        /// - Parameters:
        ///   - id: UUID of the application
        public init(
            id: String
        ) {
            self.id = id
        }
    }

    /// Session properties
    public struct Session: Codable, Equatable {
        /// UUID of the session
        public let id: String

        public enum CodingKeys: String, CodingKey {
            case id = "id"
        }

        /// Session properties
        ///
        /// - Parameters:
        ///   - id: UUID of the session
        public init(
            id: String
        ) {
            self.id = id
        }
    }

    /// The source of this event
    public enum Source: String, Codable {
        case android = "android"
        case ios = "ios"
        case browser = "browser"
        case flutter = "flutter"
        case reactNative = "react-native"
        case unity = "unity"
        case kotlinMultiplatform = "kotlin-multiplatform"
        case electron = "electron"
        case cpp = "cpp"
        case maui = "maui"
        case unreal = "unreal"
    }

    /// The telemetry usage information
    public struct Telemetry: Codable, Equatable {
        /// Device properties
        public let device: RUMTelemetryDevice?

        /// OS properties
        public let os: RUMTelemetryOperatingSystem?

        /// Telemetry type
        public let type: String = "usage"

        public let usage: Usage

        public var telemetryInfo: [String: Encodable]

        public enum StaticCodingKeys: String, CodingKey {
            case device = "device"
            case os = "os"
            case type = "type"
            case usage = "usage"
        }

        /// The telemetry usage information
        ///
        /// - Parameters:
        ///   - device: Device properties
        ///   - os: OS properties
        ///   - usage:
        ///   - telemetryInfo:
        public init(
            device: RUMTelemetryDevice? = nil,
            os: RUMTelemetryOperatingSystem? = nil,
            usage: Usage,
            telemetryInfo: [String: Encodable]
        ) {
            self.device = device
            self.os = os
            self.usage = usage
            self.telemetryInfo = telemetryInfo
        }

        public enum Usage: Codable, Equatable {
            case telemetryCommonFeaturesUsage(value: TelemetryCommonFeaturesUsage)
            case telemetryMobileFeaturesUsage(value: TelemetryMobileFeaturesUsage)

            // MARK: - Codable

            public func encode(to encoder: Encoder) throws {
                // Encode only the associated value, without encoding enum case
                var container = encoder.singleValueContainer()

                switch self {
                case .telemetryCommonFeaturesUsage(let value):
                    try container.encode(value)
                case .telemetryMobileFeaturesUsage(let value):
                    try container.encode(value)
                }
            }

            public init(from decoder: Decoder) throws {
                // Decode enum case from associated value
                let container = try decoder.singleValueContainer()

                if let value = try? container.decode(TelemetryCommonFeaturesUsage.self) {
                    self = .telemetryCommonFeaturesUsage(value: value)
                    return
                }
                if let value = try? container.decode(TelemetryMobileFeaturesUsage.self) {
                    self = .telemetryMobileFeaturesUsage(value: value)
                    return
                }
                let error = DecodingError.Context(
                    codingPath: container.codingPath,
                    debugDescription: """
                    Failed to decode `Usage`.
                    Ran out of possibilities when trying to decode the value of associated type.
                    """
                )
                throw DecodingError.typeMismatch(Usage.self, error)
            }

            /// Schema of features usage common across SDKs
            public enum TelemetryCommonFeaturesUsage: Codable, Equatable {
                case setTrackingConsent(value: SetTrackingConsent)
                case stopSession(value: StopSession)
                case startView(value: StartView)
                case setViewContext(value: SetViewContext)
                case setViewContextProperty(value: SetViewContextProperty)
                case setViewName(value: SetViewName)
                case getViewContext(value: GetViewContext)
                case addAction(value: AddAction)
                case addError(value: AddError)
                case getGlobalContext(value: GetGlobalContext)
                case setGlobalContext(value: SetGlobalContext)
                case setGlobalContextProperty(value: SetGlobalContextProperty)
                case removeGlobalContextProperty(value: RemoveGlobalContextProperty)
                case clearGlobalContext(value: ClearGlobalContext)
                case getUser(value: GetUser)
                case setUser(value: SetUser)
                case setUserProperty(value: SetUserProperty)
                case removeUserProperty(value: RemoveUserProperty)
                case clearUser(value: ClearUser)
                case getAccount(value: GetAccount)
                case setAccount(value: SetAccount)
                case setAccountProperty(value: SetAccountProperty)
                case removeAccountProperty(value: RemoveAccountProperty)
                case clearAccount(value: ClearAccount)
                case addFeatureFlagEvaluation(value: AddFeatureFlagEvaluation)
                case addOperationStepVital(value: AddOperationStepVital)
                case graphQLRequest(value: GraphQLRequest)
                case addViewLoadingTime(value: AddViewLoadingTime)

                // MARK: - Codable

                public func encode(to encoder: Encoder) throws {
                    // Encode only the associated value, without encoding enum case
                    var container = encoder.singleValueContainer()

                    switch self {
                    case .setTrackingConsent(let value):
                        try container.encode(value)
                    case .stopSession(let value):
                        try container.encode(value)
                    case .startView(let value):
                        try container.encode(value)
                    case .setViewContext(let value):
                        try container.encode(value)
                    case .setViewContextProperty(let value):
                        try container.encode(value)
                    case .setViewName(let value):
                        try container.encode(value)
                    case .getViewContext(let value):
                        try container.encode(value)
                    case .addAction(let value):
                        try container.encode(value)
                    case .addError(let value):
                        try container.encode(value)
                    case .getGlobalContext(let value):
                        try container.encode(value)
                    case .setGlobalContext(let value):
                        try container.encode(value)
                    case .setGlobalContextProperty(let value):
                        try container.encode(value)
                    case .removeGlobalContextProperty(let value):
                        try container.encode(value)
                    case .clearGlobalContext(let value):
                        try container.encode(value)
                    case .getUser(let value):
                        try container.encode(value)
                    case .setUser(let value):
                        try container.encode(value)
                    case .setUserProperty(let value):
                        try container.encode(value)
                    case .removeUserProperty(let value):
                        try container.encode(value)
                    case .clearUser(let value):
                        try container.encode(value)
                    case .getAccount(let value):
                        try container.encode(value)
                    case .setAccount(let value):
                        try container.encode(value)
                    case .setAccountProperty(let value):
                        try container.encode(value)
                    case .removeAccountProperty(let value):
                        try container.encode(value)
                    case .clearAccount(let value):
                        try container.encode(value)
                    case .addFeatureFlagEvaluation(let value):
                        try container.encode(value)
                    case .addOperationStepVital(let value):
                        try container.encode(value)
                    case .graphQLRequest(let value):
                        try container.encode(value)
                    case .addViewLoadingTime(let value):
                        try container.encode(value)
                    }
                }

                public init(from decoder: Decoder) throws {
                    // Decode enum case from associated value
                    let container = try decoder.singleValueContainer()

                    if let value = try? container.decode(SetTrackingConsent.self) {
                        self = .setTrackingConsent(value: value)
                        return
                    }
                    if let value = try? container.decode(StopSession.self) {
                        self = .stopSession(value: value)
                        return
                    }
                    if let value = try? container.decode(StartView.self) {
                        self = .startView(value: value)
                        return
                    }
                    if let value = try? container.decode(SetViewContext.self) {
                        self = .setViewContext(value: value)
                        return
                    }
                    if let value = try? container.decode(SetViewContextProperty.self) {
                        self = .setViewContextProperty(value: value)
                        return
                    }
                    if let value = try? container.decode(SetViewName.self) {
                        self = .setViewName(value: value)
                        return
                    }
                    if let value = try? container.decode(GetViewContext.self) {
                        self = .getViewContext(value: value)
                        return
                    }
                    if let value = try? container.decode(AddAction.self) {
                        self = .addAction(value: value)
                        return
                    }
                    if let value = try? container.decode(AddError.self) {
                        self = .addError(value: value)
                        return
                    }
                    if let value = try? container.decode(GetGlobalContext.self) {
                        self = .getGlobalContext(value: value)
                        return
                    }
                    if let value = try? container.decode(SetGlobalContext.self) {
                        self = .setGlobalContext(value: value)
                        return
                    }
                    if let value = try? container.decode(SetGlobalContextProperty.self) {
                        self = .setGlobalContextProperty(value: value)
                        return
                    }
                    if let value = try? container.decode(RemoveGlobalContextProperty.self) {
                        self = .removeGlobalContextProperty(value: value)
                        return
                    }
                    if let value = try? container.decode(ClearGlobalContext.self) {
                        self = .clearGlobalContext(value: value)
                        return
                    }
                    if let value = try? container.decode(GetUser.self) {
                        self = .getUser(value: value)
                        return
                    }
                    if let value = try? container.decode(SetUser.self) {
                        self = .setUser(value: value)
                        return
                    }
                    if let value = try? container.decode(SetUserProperty.self) {
                        self = .setUserProperty(value: value)
                        return
                    }
                    if let value = try? container.decode(RemoveUserProperty.self) {
                        self = .removeUserProperty(value: value)
                        return
                    }
                    if let value = try? container.decode(ClearUser.self) {
                        self = .clearUser(value: value)
                        return
                    }
                    if let value = try? container.decode(GetAccount.self) {
                        self = .getAccount(value: value)
                        return
                    }
                    if let value = try? container.decode(SetAccount.self) {
                        self = .setAccount(value: value)
                        return
                    }
                    if let value = try? container.decode(SetAccountProperty.self) {
                        self = .setAccountProperty(value: value)
                        return
                    }
                    if let value = try? container.decode(RemoveAccountProperty.self) {
                        self = .removeAccountProperty(value: value)
                        return
                    }
                    if let value = try? container.decode(ClearAccount.self) {
                        self = .clearAccount(value: value)
                        return
                    }
                    if let value = try? container.decode(AddFeatureFlagEvaluation.self) {
                        self = .addFeatureFlagEvaluation(value: value)
                        return
                    }
                    if let value = try? container.decode(AddOperationStepVital.self) {
                        self = .addOperationStepVital(value: value)
                        return
                    }
                    if let value = try? container.decode(GraphQLRequest.self) {
                        self = .graphQLRequest(value: value)
                        return
                    }
                    if let value = try? container.decode(AddViewLoadingTime.self) {
                        self = .addViewLoadingTime(value: value)
                        return
                    }
                    let error = DecodingError.Context(
                        codingPath: container.codingPath,
                        debugDescription: """
                        Failed to decode `TelemetryCommonFeaturesUsage`.
                        Ran out of possibilities when trying to decode the value of associated type.
                        """
                    )
                    throw DecodingError.typeMismatch(TelemetryCommonFeaturesUsage.self, error)
                }

                public struct SetTrackingConsent: Codable, Equatable {
                    /// setTrackingConsent API
                    public let feature: String = "set-tracking-consent"

                    /// The tracking consent value set by the user
                    public let trackingConsent: TrackingConsent

                    public enum CodingKeys: String, CodingKey {
                        case feature = "feature"
                        case trackingConsent = "tracking_consent"
                    }

                    ///
                    /// - Parameters:
                    ///   - trackingConsent: The tracking consent value set by the user
                    public init(
                        trackingConsent: TrackingConsent
                    ) {
                        self.trackingConsent = trackingConsent
                    }

                    /// The tracking consent value set by the user
                    public enum TrackingConsent: String, Codable {
                        case granted = "granted"
                        case notGranted = "not-granted"
                        case pending = "pending"
                    }
                }

                public struct StopSession: Codable, Equatable {
                    /// stopSession API
                    public let feature: String = "stop-session"

                    public enum CodingKeys: String, CodingKey {
                        case feature = "feature"
                    }

                    public init() { }
                }

                public struct StartView: Codable, Equatable {
                    /// startView API
                    public let feature: String = "start-view"

                    public enum CodingKeys: String, CodingKey {
                        case feature = "feature"
                    }

                    public init() { }
                }

                public struct SetViewContext: Codable, Equatable {
                    /// setViewContext API
                    public let feature: String = "set-view-context"

                    public enum CodingKeys: String, CodingKey {
                        case feature = "feature"
                    }

                    public init() { }
                }

                public struct SetViewContextProperty: Codable, Equatable {
                    /// setViewContextProperty API
                    public let feature: String = "set-view-context-property"

                    public enum CodingKeys: String, CodingKey {
                        case feature = "feature"
                    }

                    public init() { }
                }

                public struct SetViewName: Codable, Equatable {
                    /// setViewName API
                    public let feature: String = "set-view-name"

                    public enum CodingKeys: String, CodingKey {
                        case feature = "feature"
                    }

                    public init() { }
                }

                public struct GetViewContext: Codable, Equatable {
                    /// getViewContext API
                    public let feature: String = "get-view-context"

                    public enum CodingKeys: String, CodingKey {
                        case feature = "feature"
                    }

                    public init() { }
                }

                public struct AddAction: Codable, Equatable {
                    /// addAction API
                    public let feature: String = "add-action"

                    public enum CodingKeys: String, CodingKey {
                        case feature = "feature"
                    }

                    public init() { }
                }

                public struct AddError: Codable, Equatable {
                    /// addError API
                    public let feature: String = "add-error"

                    public enum CodingKeys: String, CodingKey {
                        case feature = "feature"
                    }

                    public init() { }
                }

                public struct GetGlobalContext: Codable, Equatable {
                    /// getGlobalContext API
                    public let feature: String = "get-global-context"

                    public enum CodingKeys: String, CodingKey {
                        case feature = "feature"
                    }

                    public init() { }
                }

                public struct SetGlobalContext: Codable, Equatable {
                    /// setGlobalContext, addAttribute APIs
                    public let feature: String = "set-global-context"

                    public enum CodingKeys: String, CodingKey {
                        case feature = "feature"
                    }

                    public init() { }
                }

                public struct SetGlobalContextProperty: Codable, Equatable {
                    /// setGlobalContextProperty API
                    public let feature: String = "set-global-context-property"

                    public enum CodingKeys: String, CodingKey {
                        case feature = "feature"
                    }

                    public init() { }
                }

                public struct RemoveGlobalContextProperty: Codable, Equatable {
                    /// removeGlobalContextProperty API
                    public let feature: String = "remove-global-context-property"

                    public enum CodingKeys: String, CodingKey {
                        case feature = "feature"
                    }

                    public init() { }
                }

                public struct ClearGlobalContext: Codable, Equatable {
                    /// clearGlobalContext API
                    public let feature: String = "clear-global-context"

                    public enum CodingKeys: String, CodingKey {
                        case feature = "feature"
                    }

                    public init() { }
                }

                public struct GetUser: Codable, Equatable {
                    /// getUser API
                    public let feature: String = "get-user"

                    public enum CodingKeys: String, CodingKey {
                        case feature = "feature"
                    }

                    public init() { }
                }

                public struct SetUser: Codable, Equatable {
                    /// setUser, setUserInfo APIs
                    public let feature: String = "set-user"

                    public enum CodingKeys: String, CodingKey {
                        case feature = "feature"
                    }

                    public init() { }
                }

                public struct SetUserProperty: Codable, Equatable {
                    /// setUserProperty API
                    public let feature: String = "set-user-property"

                    public enum CodingKeys: String, CodingKey {
                        case feature = "feature"
                    }

                    public init() { }
                }

                public struct RemoveUserProperty: Codable, Equatable {
                    /// removeUserProperty API
                    public let feature: String = "remove-user-property"

                    public enum CodingKeys: String, CodingKey {
                        case feature = "feature"
                    }

                    public init() { }
                }

                public struct ClearUser: Codable, Equatable {
                    /// clearUser API
                    public let feature: String = "clear-user"

                    public enum CodingKeys: String, CodingKey {
                        case feature = "feature"
                    }

                    public init() { }
                }

                public struct GetAccount: Codable, Equatable {
                    /// getAccount API
                    public let feature: String = "get-account"

                    public enum CodingKeys: String, CodingKey {
                        case feature = "feature"
                    }

                    public init() { }
                }

                public struct SetAccount: Codable, Equatable {
                    /// setAccount, setAccountProperty APIs
                    public let feature: String = "set-account"

                    public enum CodingKeys: String, CodingKey {
                        case feature = "feature"
                    }

                    public init() { }
                }

                public struct SetAccountProperty: Codable, Equatable {
                    /// setAccountProperty API
                    public let feature: String = "set-account-property"

                    public enum CodingKeys: String, CodingKey {
                        case feature = "feature"
                    }

                    public init() { }
                }

                public struct RemoveAccountProperty: Codable, Equatable {
                    /// removeAccountProperty API
                    public let feature: String = "remove-account-property"

                    public enum CodingKeys: String, CodingKey {
                        case feature = "feature"
                    }

                    public init() { }
                }

                public struct ClearAccount: Codable, Equatable {
                    /// clearAccount API
                    public let feature: String = "clear-account"

                    public enum CodingKeys: String, CodingKey {
                        case feature = "feature"
                    }

                    public init() { }
                }

                public struct AddFeatureFlagEvaluation: Codable, Equatable {
                    /// addFeatureFlagEvaluation API
                    public let feature: String = "add-feature-flag-evaluation"

                    public enum CodingKeys: String, CodingKey {
                        case feature = "feature"
                    }

                    public init() { }
                }

                public struct AddOperationStepVital: Codable, Equatable {
                    /// Operations step type
                    public let actionType: ActionType

                    /// addOperationStepVital API
                    public let feature: String = "add-operation-step-vital"

                    public enum CodingKeys: String, CodingKey {
                        case actionType = "action_type"
                        case feature = "feature"
                    }

                    ///
                    /// - Parameters:
                    ///   - actionType: Operations step type
                    public init(
                        actionType: ActionType
                    ) {
                        self.actionType = actionType
                    }

                    /// Operations step type
                    public enum ActionType: String, Codable {
                        case start = "start"
                        case succeed = "succeed"
                        case fail = "fail"
                    }
                }

                public struct GraphQLRequest: Codable, Equatable {
                    /// GraphQL request detected
                    public let feature: String = "graphql-request"

                    public enum CodingKeys: String, CodingKey {
                        case feature = "feature"
                    }

                    public init() { }
                }

                public struct AddViewLoadingTime: Codable, Equatable {
                    /// addViewLoadingTime API
                    public let feature: String = "addViewLoadingTime"

                    /// Whether the available view is not active
                    public let noActiveView: Bool?

                    /// Whether the view is not available
                    public let noView: Bool?

                    /// Whether this call overwrote a previously set loading time
                    public let overwritten: Bool?

                    public enum CodingKeys: String, CodingKey {
                        case feature = "feature"
                        case noActiveView = "no_active_view"
                        case noView = "no_view"
                        case overwritten = "overwritten"
                    }

                    ///
                    /// - Parameters:
                    ///   - noActiveView: Whether the available view is not active
                    ///   - noView: Whether the view is not available
                    ///   - overwritten: Whether this call overwrote a previously set loading time
                    public init(
                        noActiveView: Bool? = nil,
                        noView: Bool? = nil,
                        overwritten: Bool? = nil
                    ) {
                        self.noActiveView = noActiveView
                        self.noView = noView
                        self.overwritten = overwritten
                    }
                }
            }

            /// Schema of mobile specific features usage
            public enum TelemetryMobileFeaturesUsage: Codable, Equatable {
                case trackWebView(value: TrackWebView)
                case timeseries(value: Timeseries)
                case androidNetworkInstrumentation(value: AndroidNetworkInstrumentation)

                // MARK: - Codable

                public func encode(to encoder: Encoder) throws {
                    // Encode only the associated value, without encoding enum case
                    var container = encoder.singleValueContainer()

                    switch self {
                    case .trackWebView(let value):
                        try container.encode(value)
                    case .timeseries(let value):
                        try container.encode(value)
                    case .androidNetworkInstrumentation(let value):
                        try container.encode(value)
                    }
                }

                public init(from decoder: Decoder) throws {
                    // Decode enum case from associated value
                    let container = try decoder.singleValueContainer()

                    if let value = try? container.decode(TrackWebView.self) {
                        self = .trackWebView(value: value)
                        return
                    }
                    if let value = try? container.decode(Timeseries.self) {
                        self = .timeseries(value: value)
                        return
                    }
                    if let value = try? container.decode(AndroidNetworkInstrumentation.self) {
                        self = .androidNetworkInstrumentation(value: value)
                        return
                    }
                    let error = DecodingError.Context(
                        codingPath: container.codingPath,
                        debugDescription: """
                        Failed to decode `TelemetryMobileFeaturesUsage`.
                        Ran out of possibilities when trying to decode the value of associated type.
                        """
                    )
                    throw DecodingError.typeMismatch(TelemetryMobileFeaturesUsage.self, error)
                }

                public struct TrackWebView: Codable, Equatable {
                    /// trackWebView API
                    public let feature: String = "trackWebView"

                    public enum CodingKeys: String, CodingKey {
                        case feature = "feature"
                    }

                    public init() { }
                }

                public struct Timeseries: Codable, Equatable {
                    /// Timeseries tracking enabled
                    public let feature: String = "timeseries"

                    public enum CodingKeys: String, CodingKey {
                        case feature = "feature"
                    }

                    public init() { }
                }

                public struct AndroidNetworkInstrumentation: Codable, Equatable {
                    /// Android network instrumentation
                    public let feature: String = "androidNetworkInstrumentation"

                    /// The network instrumentation API used
                    public let type: AndroidNetworkInstrumentationType

                    public enum CodingKeys: String, CodingKey {
                        case feature = "feature"
                        case type = "type"
                    }

                    ///
                    /// - Parameters:
                    ///   - type: The network instrumentation API used
                    public init(
                        type: AndroidNetworkInstrumentationType
                    ) {
                        self.type = type
                    }

                    /// The network instrumentation API used
                    public enum AndroidNetworkInstrumentationType: String, Codable {
                        case cRONET = "CRONET"
                        case oKHTTP = "OKHTTP"
                        case lEGACYOKHTTP = "LEGACY_OKHTTP"
                    }
                }
            }
        }
    }

    /// View properties
    public struct View: Codable, Equatable {
        /// UUID of the view
        public let id: String

        public enum CodingKeys: String, CodingKey {
            case id = "id"
        }

        /// View properties
        ///
        /// - Parameters:
        ///   - id: UUID of the view
        public init(
            id: String
        ) {
            self.id = id
        }
    }
}

extension TelemetryUsageEvent.Telemetry {
    public func encode(to encoder: Encoder) throws {
        // Encode static properties:
        var staticContainer = encoder.container(keyedBy: StaticCodingKeys.self)
        try staticContainer.encodeIfPresent(device, forKey: .device)
        try staticContainer.encodeIfPresent(os, forKey: .os)
        try staticContainer.encodeIfPresent(type, forKey: .type)
        try staticContainer.encodeIfPresent(usage, forKey: .usage)

        // Encode dynamic properties:
        var dynamicContainer = encoder.container(keyedBy: DynamicCodingKey.self)
        let shouldRecover = encoder.shouldRecoverAttributeFailures
        try telemetryInfo.forEach { name, value in
            if shouldRecover, StaticCodingKeys(stringValue: name) != nil {
                return
            }

            try dynamicContainer.encodeAttribute(
                AnyEncodable(value),
                forKey: DynamicCodingKey(name),
                attributeName: name,
                context: .internal,
                shouldRecover: shouldRecover
            )
        }
    }

    public init(from decoder: Decoder) throws {
        // Decode static properties:
        let staticContainer = try decoder.container(keyedBy: StaticCodingKeys.self)
        self.device = try staticContainer.decodeIfPresent(RUMTelemetryDevice.self, forKey: .device)
        self.os = try staticContainer.decodeIfPresent(RUMTelemetryOperatingSystem.self, forKey: .os)
        self.usage = try staticContainer.decode(Usage.self, forKey: .usage)

        // Decode other properties into [String: AnyCodable] dictionary:
        let dynamicContainer = try decoder.container(keyedBy: DynamicCodingKey.self)
        self.telemetryInfo = [:]

        let allStaticKeys = Set(staticContainer.allKeys.map { $0.stringValue })
        try dynamicContainer.allKeys.filter { !allStaticKeys.contains($0.stringValue) }.forEach {
            self.telemetryInfo[$0.stringValue] = try dynamicContainer.decode(AnyCodable.self, forKey: $0)
        }
    }

    public static func == (lhs: TelemetryUsageEvent.Telemetry, rhs: TelemetryUsageEvent.Telemetry) -> Bool {
        lhs.device == rhs.device &&
        lhs.os == rhs.os &&
        lhs.type == rhs.type &&
        lhs.usage == rhs.usage &&
        lhs.telemetryInfo.dd == rhs.telemetryInfo.dd
    }
}

// Generated from https://github.com/DataDog/rum-events-format/tree/9c50236424cac85eda1d9f5ad4717affc24b4097
