/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation

/// Describes current Datadog SDK context, so the app state information can be attached to
/// the crash report and retrieved back when the application is started again.
///
/// Note: as it gets saved along with the crash report during process interruption, it's good
/// to keep this data well-packed and as small as possible.
public struct CrashContext: Codable, Equatable {
    /// The Application Launch Date
    public var appLaunchDate: Date?

    /// Interval between device and server time.
    ///
    /// The value can change as the device continue to sync with the server.
    public let serverTimeOffset: TimeInterval

    /// The name of the service that data is generated from. Used for [Unified Service Tagging](https://docs.datadoghq.com/getting_started/tagging/unified_service_tagging).
    public let service: String

    /// The name of the environment that data is generated from. Used for [Unified Service Tagging](https://docs.datadoghq.com/getting_started/tagging/unified_service_tagging).
    public let env: String

    /// The version of the application that data is generated from. Used for [Unified Service Tagging](https://docs.datadoghq.com/getting_started/tagging/unified_service_tagging).
    public let version: String

    /// The build number of the application that data is generated from.
    public let buildNumber: String

    /// Current device information.
    public let device: Device

    /// Operating System information.
    public let os: OperatingSystem

    /// The version of Datadog iOS SDK.
    public let sdkVersion: String

    /// Denotes the mobile application's platform, such as `"ios"` or `"flutter"` that data is generated from.
    ///  - See: Datadog [Reserved Attributes](https://docs.datadoghq.com/logs/log_configuration/attributes_naming_convention/#reserved-attributes).
    public let source: String

    /// The user's consent to data collection
    public let trackingConsent: TrackingConsent

    /// Current user information.
    public let userInfo: UserInfo?

    /// Current account information
    public let accountInfo: AccountInfo?

    /// Network information.
    ///
    /// Represents the current state of the device network connectivity and interface.
    /// The value can be `unknown` if the network interface is not available or if it has not
    /// yet been evaluated.
    public let networkConnectionInfo: NetworkConnectionInfo?

    /// Carrier information.
    ///
    /// Represents the current telephony service info of the device.
    /// This value can be `nil` of no service is currently registered, or if the device does
    /// not support telephony services.
    public let carrierInfo: CarrierInfo?

    /// The last _"Is app in foreground?"_ information from crashed app process.
    public let lastIsAppInForeground: Bool

    /// The identifier of the remote configuration the SDK was configured with.
    public let remoteConfigurationId: String?

    /// Denotes the mobile application's process type, such as its main process or an app extension process.
    public let applicationBundleType: BundleType

    /// The last RUM view in crashed app process, type-erased.
    ///
    /// The RUM module writes it and reads it back. Other modules do not need its concrete type.
    /// It is encoded under the `lastRUMViewEvent` key, so contexts persisted by older SDK versions stay readable.
    public var lastRUMView: AnyCodable?

    /// The last RUM view in crashed app process.
    @available(*, deprecated, message: "Use `lastRUMView`. The RUM view model will move to DatadogRUM in the next major version.")
    public var lastRUMViewEvent: RUMViewEvent? {
        get { try? lastRUMView?.decode(RUMViewEvent.self) }
        set { lastRUMView = newValue.map { AnyCodable($0) } }
    }

    /// State of the last RUM session in crashed app process.
    public var lastRUMSessionState: RUMSessionState?

    /// Last global log attributes, set with Logs.addAttribute / Logs.removeAttribute
    public var lastLogAttributes: LogEventAttributes?

    /// Last global RUM attributes. It gets updated with adding or removing attributes on `RUMMonitor`.
    public var lastRUMAttributes: RUMEventAttributes?

    /// If the RUM session was stopped with `stopSession()` and no RUM view has been tracked since.
    public var isRUMSessionStopped: Bool

    // MARK: - Initialization

    public init(
        serverTimeOffset: TimeInterval,
        service: String,
        env: String,
        version: String,
        buildNumber: String,
        device: Device,
        os: OperatingSystem,
        sdkVersion: String,
        source: String,
        trackingConsent: TrackingConsent,
        userInfo: UserInfo?,
        accountInfo: AccountInfo?,
        networkConnectionInfo: NetworkConnectionInfo?,
        carrierInfo: CarrierInfo?,
        lastIsAppInForeground: Bool,
        appLaunchDate: Date?,
        lastRUMView: AnyCodable?,
        lastRUMSessionState: RUMSessionState?,
        lastRUMAttributes: RUMEventAttributes?,
        lastLogAttributes: LogEventAttributes?,
        remoteConfigurationId: String? = nil,
        applicationBundleType: BundleType = .iOSApp,
        isRUMSessionStopped: Bool = false
    ) {
        self.serverTimeOffset = serverTimeOffset
        self.service = service.sanitizedToDDTags()
        self.env = env.sanitizedToDDTags()
        self.version = version.sanitizedToDDTags()
        self.buildNumber = buildNumber
        self.device = device
        self.os = os
        self.sdkVersion = sdkVersion.sanitizedToDDTags()
        self.source = source
        self.trackingConsent = trackingConsent
        self.userInfo = userInfo
        self.accountInfo = accountInfo
        self.networkConnectionInfo = networkConnectionInfo
        self.carrierInfo = carrierInfo
        self.lastIsAppInForeground = lastIsAppInForeground
        self.appLaunchDate = appLaunchDate
        self.remoteConfigurationId = remoteConfigurationId
        self.applicationBundleType = applicationBundleType
        self.lastRUMView = lastRUMView
        self.lastRUMSessionState = lastRUMSessionState
        self.lastRUMAttributes = lastRUMAttributes
        self.lastLogAttributes = lastLogAttributes
        self.isRUMSessionStopped = isRUMSessionStopped
    }

    public init(
        _ context: DatadogContext,
        lastRUMView: AnyCodable?,
        lastRUMSessionState: RUMSessionState?,
        lastRUMAttributes: RUMEventAttributes?,
        lastLogAttributes: LogEventAttributes?,
        isRUMSessionStopped: Bool = false
    ) {
        self.serverTimeOffset = context.serverTimeOffset
        self.service = context.service
        self.env = context.env
        self.version = context.version
        self.buildNumber = context.buildNumber
        self.device = context.normalizedDevice()
        self.os = context.os
        self.sdkVersion = context.sdkVersion
        self.source = context.source
        self.trackingConsent = context.trackingConsent
        self.userInfo = context.userInfo
        self.accountInfo = context.accountInfo
        self.networkConnectionInfo = context.networkConnectionInfo
        self.carrierInfo = context.carrierInfo
        self.lastIsAppInForeground = context.applicationStateHistory.currentState.isRunningInForeground
        self.remoteConfigurationId = context.remoteConfigurationId
        self.applicationBundleType = context.applicationBundleType

        self.lastRUMView = lastRUMView
        self.lastRUMSessionState = lastRUMSessionState
        self.lastRUMAttributes = lastRUMAttributes
        self.lastLogAttributes = lastLogAttributes
        self.isRUMSessionStopped = isRUMSessionStopped

        self.appLaunchDate = context.launchInfo.launchPhaseDates[.processLaunch]
    }

    @available(*, deprecated, message: "Use `init(..., lastRUMView:, ...)`. The RUM view model will move to DatadogRUM in the next major version.")
    public init(
        serverTimeOffset: TimeInterval,
        service: String,
        env: String,
        version: String,
        buildNumber: String,
        device: Device,
        os: OperatingSystem,
        sdkVersion: String,
        source: String,
        trackingConsent: TrackingConsent,
        userInfo: UserInfo?,
        accountInfo: AccountInfo?,
        networkConnectionInfo: NetworkConnectionInfo?,
        carrierInfo: CarrierInfo?,
        lastIsAppInForeground: Bool,
        appLaunchDate: Date?,
        lastRUMViewEvent: RUMViewEvent?,
        lastRUMSessionState: RUMSessionState?,
        lastRUMAttributes: RUMEventAttributes?,
        lastLogAttributes: LogEventAttributes?,
        remoteConfigurationId: String? = nil,
        applicationBundleType: BundleType = .iOSApp,
        isRUMSessionStopped: Bool = false
    ) {
        self.init(
            serverTimeOffset: serverTimeOffset,
            service: service,
            env: env,
            version: version,
            buildNumber: buildNumber,
            device: device,
            os: os,
            sdkVersion: sdkVersion,
            source: source,
            trackingConsent: trackingConsent,
            userInfo: userInfo,
            accountInfo: accountInfo,
            networkConnectionInfo: networkConnectionInfo,
            carrierInfo: carrierInfo,
            lastIsAppInForeground: lastIsAppInForeground,
            appLaunchDate: appLaunchDate,
            lastRUMView: lastRUMViewEvent.map { AnyCodable($0) },
            lastRUMSessionState: lastRUMSessionState,
            lastRUMAttributes: lastRUMAttributes,
            lastLogAttributes: lastLogAttributes,
            remoteConfigurationId: remoteConfigurationId,
            applicationBundleType: applicationBundleType,
            isRUMSessionStopped: isRUMSessionStopped
        )
    }

    @available(*, deprecated, message: "Use `init(_:lastRUMView:...)`. The RUM view model will move to DatadogRUM in the next major version.")
    public init(
        _ context: DatadogContext,
        lastRUMViewEvent: RUMViewEvent?,
        lastRUMSessionState: RUMSessionState?,
        lastRUMAttributes: RUMEventAttributes?,
        lastLogAttributes: LogEventAttributes?,
        isRUMSessionStopped: Bool = false
    ) {
        self.init(
            context,
            lastRUMView: lastRUMViewEvent.map { AnyCodable($0) },
            lastRUMSessionState: lastRUMSessionState,
            lastRUMAttributes: lastRUMAttributes,
            lastLogAttributes: lastLogAttributes,
            isRUMSessionStopped: isRUMSessionStopped
        )
    }

    // MARK: - Codable

    enum CodingKeys: String, CodingKey {
        case appLaunchDate
        case serverTimeOffset
        case service
        case env
        case version
        case buildNumber
        case device
        case os
        case sdkVersion
        case source
        case trackingConsent
        case userInfo
        case accountInfo
        case networkConnectionInfo
        case carrierInfo
        case lastIsAppInForeground
        case remoteConfigurationId
        case applicationBundleType
        // Keep the historical key: crash contexts persisted by older SDK versions use it.
        case lastRUMView = "lastRUMViewEvent"
        case lastRUMSessionState
        case lastLogAttributes
        case lastRUMAttributes
        case isRUMSessionStopped
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        appLaunchDate = try container.decodeIfPresent(Date.self, forKey: .appLaunchDate)
        serverTimeOffset = try container.decode(TimeInterval.self, forKey: .serverTimeOffset)
        service = try container.decode(String.self, forKey: .service)
        env = try container.decode(String.self, forKey: .env)
        version = try container.decode(String.self, forKey: .version)
        buildNumber = try container.decode(String.self, forKey: .buildNumber)
        device = try container.decode(Device.self, forKey: .device)
        os = try container.decode(OperatingSystem.self, forKey: .os)
        sdkVersion = try container.decode(String.self, forKey: .sdkVersion)
        source = try container.decode(String.self, forKey: .source)
        trackingConsent = try container.decode(TrackingConsent.self, forKey: .trackingConsent)
        userInfo = try container.decodeIfPresent(UserInfo.self, forKey: .userInfo)
        accountInfo = try container.decodeIfPresent(AccountInfo.self, forKey: .accountInfo)
        networkConnectionInfo = try container.decodeIfPresent(NetworkConnectionInfo.self, forKey: .networkConnectionInfo)
        carrierInfo = try container.decodeIfPresent(CarrierInfo.self, forKey: .carrierInfo)
        lastIsAppInForeground = try container.decode(Bool.self, forKey: .lastIsAppInForeground)
        remoteConfigurationId = try container.decodeIfPresent(String.self, forKey: .remoteConfigurationId)
        // Older, already-persisted crash contexts predate this field, so it must be decoded
        // leniently to avoid dropping crash reports captured by a prior SDK version.
        applicationBundleType = try container.decodeIfPresent(BundleType.self, forKey: .applicationBundleType) ?? .iOSApp
        lastRUMView = try container.decodeIfPresent(AnyCodable.self, forKey: .lastRUMView)
        lastRUMSessionState = try container.decodeIfPresent(RUMSessionState.self, forKey: .lastRUMSessionState)
        lastLogAttributes = try container.decodeIfPresent(LogEventAttributes.self, forKey: .lastLogAttributes)
        lastRUMAttributes = try container.decodeIfPresent(RUMEventAttributes.self, forKey: .lastRUMAttributes)
        // Contexts persisted by older SDK versions have no stop information.
        isRUMSessionStopped = try container.decodeIfPresent(Bool.self, forKey: .isRUMSessionStopped) ?? false
    }

    public static func == (lhs: CrashContext, rhs: CrashContext) -> Bool {
        lhs.serverTimeOffset == rhs.serverTimeOffset &&
        lhs.service == rhs.service &&
        lhs.env == rhs.env &&
        lhs.version == rhs.version &&
        lhs.buildNumber == rhs.buildNumber &&
        lhs.source == rhs.source &&
        lhs.trackingConsent == rhs.trackingConsent &&
        lhs.networkConnectionInfo == rhs.networkConnectionInfo &&
        lhs.carrierInfo == rhs.carrierInfo &&
        lhs.lastIsAppInForeground == rhs.lastIsAppInForeground &&
        lhs.userInfo?.id == rhs.userInfo?.id &&
        lhs.userInfo?.name == rhs.userInfo?.name &&
        lhs.userInfo?.email == rhs.userInfo?.email &&
        lhs.accountInfo?.id == rhs.accountInfo?.id &&
        lhs.accountInfo?.name == rhs.accountInfo?.name &&
        lhs.appLaunchDate == rhs.appLaunchDate
    }
}

extension CrashContext {
    /// Datadog tags to send in the error events.
    public var ddTags: String {
        "\(DDTag.service):\(service),\(DDTag.version):\(version),\(DDTag.sdkVersion):\(sdkVersion),\(DDTag.env):\(env)"
    }
}
