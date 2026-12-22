/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import DatadogInternal

@objc(DDSite)
@objcMembers
@_spi(objc)
public final class objc_DatadogSite: NSObject {
    internal let sdkSite: DatadogSite

    internal init(sdkSite: DatadogSite) {
        self.sdkSite = sdkSite
    }

    // MARK: - Public

    public static func us1() -> objc_DatadogSite { .init(sdkSite: .us1) }

    public static func us3() -> objc_DatadogSite { .init(sdkSite: .us3) }

    public static func us5() -> objc_DatadogSite { .init(sdkSite: .us5) }

    public static func eu1() -> objc_DatadogSite { .init(sdkSite: .eu1) }

    public static func ap1() -> objc_DatadogSite { .init(sdkSite: .ap1) }

    public static func ap2() -> objc_DatadogSite { .init(sdkSite: .ap2) }

    public static func uk1() -> objc_DatadogSite { .init(sdkSite: .uk1) }

    public static func us1_fed() -> objc_DatadogSite { .init(sdkSite: .us1_fed) }

    public static func us2_fed() -> objc_DatadogSite { .init(sdkSite: .us2_fed) }
}

@objc(DDBatchSize)
@_spi(objc)
public enum objc_BatchSize: Int {
    case small
    case medium
    case large

    internal var swiftType: Datadog.Configuration.BatchSize {
        switch self {
        case .small: return .small
        case .medium: return .medium
        case .large: return .large
        }
    }

    internal init(swiftType: Datadog.Configuration.BatchSize) {
        switch swiftType {
        case .small: self = .small
        case .medium: self = .medium
        case .large: self = .large
        }
    }
}

@objc(DDUploadFrequency)
@_spi(objc)
public enum objc_UploadFrequency: Int {
    case frequent
    case average
    case rare

    internal var swiftType: Datadog.Configuration.UploadFrequency {
        switch self {
        case .frequent: return .frequent
        case .average: return .average
        case .rare: return .rare
        }
    }

    internal init(swiftType: Datadog.Configuration.UploadFrequency) {
        switch swiftType {
        case .frequent: self = .frequent
        case .average: self = .average
        case .rare: self = .rare
        }
    }
}

@objc(DDBatchProcessingLevel)
@_spi(objc)
public enum objc_BatchProcessingLevel: Int {
    case low
    case medium
    case high

    internal var swiftType: Datadog.Configuration.BatchProcessingLevel {
        switch self {
        case .low: return .low
        case .medium: return .medium
        case .high: return .high
        }
    }

    internal init(swiftType: Datadog.Configuration.BatchProcessingLevel) {
        switch swiftType {
        case .low: self = .low
        case .medium: self = .medium
        case .high: self = .high
        }
    }
}

@objc(DDDataEncryption)
@_spi(objc)
public protocol objc_DataEncryption: AnyObject {
    /// Encrypts given `Data` with user-chosen encryption.
    ///
    /// - Parameter data: Data to encrypt.
    /// - Returns: The encrypted data.
    func encrypt(data: Data) throws -> Data

    /// Decrypts given `Data` with user-chosen encryption.
    ///
    /// Beware that data to decrypt could be encrypted in a previous
    /// app launch, so implementation should be aware of the case when decryption could
    /// fail (for example, key used for encryption is different from key used for decryption, if
    /// they are unique for every app launch).
    ///
    /// - Parameter data: Data to decrypt.
    /// - Returns: The decrypted data.
    func decrypt(data: Data) throws -> Data
}

internal struct DDDataEncryptionBridge: DataEncryption {
    let objcEncryption: objc_DataEncryption

    func encrypt(data: Data) throws -> Data {
        return try objcEncryption.encrypt(data: data)
    }

    func decrypt(data: Data) throws -> Data {
        return try objcEncryption.decrypt(data: data)
    }
}

@objc(DDServerDateProvider)
@_spi(objc)
public protocol objc_ServerDateProvider: AnyObject {
    /// Start the clock synchronisation with NTP server.
    ///
    /// Calls the `completion` by passing it the server time offset when the synchronization succeeds or`nil` if it fails.
    func synchronize(update: @escaping (TimeInterval) -> Void)
}

internal struct DDServerDateProviderBridge: ServerDateProvider {
    let objcProvider: objc_ServerDateProvider

    func synchronize(update: @escaping (TimeInterval) -> Void) {
        objcProvider.synchronize(update: update)
    }
}

@objc(DDRemoteConfiguration)
@objcMembers
@_spi(objc)
public final class objc_RemoteConfiguration: NSObject {
    internal var swiftType: Datadog.Configuration.RemoteConfiguration

    /// The remote configuration ID used to fetch SDK settings from the Datadog CDN.
    public var id: String {
        get { swiftType.id }
        set { swiftType.id = newValue }
    }

    /// A custom URL to fetch the remote configuration document from, overriding the
    /// default CDN endpoint derived from the resolved `site`.
    public var customURL: URL? {
        get { swiftType.customURL }
        set { swiftType.customURL = newValue }
    }

    public init(id: String) {
        swiftType = .init(id: id)
    }

    internal init(swiftType: Datadog.Configuration.RemoteConfiguration) {
        self.swiftType = swiftType
    }
}

@objc(DDConfiguration)
@objcMembers
@_spi(objc)
public final class objc_Configuration: NSObject {
    internal var sdkConfiguration: Datadog.Configuration

    /// Either the RUM client token (which supports RUM, Logging and APM) or regular client token, only for Logging and APM.
    public var clientToken: String {
        get { sdkConfiguration.clientToken }
        set { sdkConfiguration.clientToken = newValue }
    }

    /// The environment name which will be sent to Datadog. This can be used
    /// To filter events on different environments (e.g. "staging" or "production").
    public var env: String {
        get { sdkConfiguration.env }
        set { sdkConfiguration.env = newValue }
    }

    /// The Datadog server site where data is sent.
    ///
    /// Default value is `.us1`.
    public var site: objc_DatadogSite {
        get { objc_DatadogSite(sdkSite: sdkConfiguration.site) }
        set { sdkConfiguration.site = newValue.sdkSite }
    }

    /// The service name associated with data send to Datadog.
    ///
    /// Default value is set to application bundle identifier.
    public var service: String? {
        get { sdkConfiguration.service }
        set { sdkConfiguration.service = newValue }
    }

    /// The application version used for Unified Service Tagging.
    ///
    /// If not provided, the SDK will use the version from the application's Info.plist
    /// (`CFBundleShortVersionString` or `CFBundleVersion`).
    public var version: String? {
        get { sdkConfiguration.version }
        set { sdkConfiguration.version = newValue }
    }

    /// The preferred size of batched data uploaded to Datadog servers.
    /// This value impacts the size and number of requests performed by the SDK.
    ///
    /// `.medium` by default.
    public var batchSize: objc_BatchSize {
        get { objc_BatchSize(swiftType: sdkConfiguration.batchSize) }
        set { sdkConfiguration.batchSize = newValue.swiftType }
    }

    /// The preferred frequency of uploading data to Datadog servers.
    /// This value impacts the frequency of performing network requests by the SDK.
    ///
    /// `.average` by default.
    public var uploadFrequency: objc_UploadFrequency {
        get { objc_UploadFrequency(swiftType: sdkConfiguration.uploadFrequency) }
        set { sdkConfiguration.uploadFrequency = newValue.swiftType }
    }

    /// 
    public var batchProcessingLevel: objc_BatchProcessingLevel {
        get { objc_BatchProcessingLevel(swiftType: sdkConfiguration.batchProcessingLevel) }
        set { sdkConfiguration.batchProcessingLevel = newValue.swiftType }
    }

    /// Proxy configuration attributes.
    /// This can be used to a enable a custom proxy for uploading tracked data to Datadog's intake.
    public var proxyConfiguration: [AnyHashable: Any]? {
        get { sdkConfiguration.proxyConfiguration }
        set { sdkConfiguration.proxyConfiguration = newValue }
    }

    /// Sets Data encryption to use for on-disk data persistency by providing an object
    /// complying with `DataEncryption` protocol.
    public func setEncryption(_ encryption: objc_DataEncryption) {
        sdkConfiguration.encryption = DDDataEncryptionBridge(objcEncryption: encryption)
    }

    /// A custom NTP synchronization interface.
    ///
    /// By default, the Datadog SDK synchronizes with dedicated NTP pools provided by the
    /// https://www.ntppool.org/ . Using different pools or setting a no-op `ServerDateProvider`
    /// implementation will result in desynchronization of the SDK instance and the Datadog servers.
    /// This can lead to significant time shift in RUM sessions or distributed traces.
    public func setServerDateProvider(_ serverDateProvider: objc_ServerDateProvider) {
        sdkConfiguration.serverDateProvider = DDServerDateProviderBridge(objcProvider: serverDateProvider)
    }

    /// The bundle object that contains the current executable.
    public var bundle: Bundle {
        get { sdkConfiguration.bundle }
        set { sdkConfiguration.bundle = newValue }
    }

    /// Sets additional configuration attributes.
    /// This can be used to tweak internal features of the SDK and shouldn't be considered as a part of public API.
    public var additionalConfiguration: [String: Any] {
        get { sdkConfiguration._internal.additionalConfiguration }
        set { sdkConfiguration._internal_mutation { $0.additionalConfiguration = newValue } }
    }

    /// The `source` sent with all events, such as `flutter` or `react-native`.
    /// Replaces the default `ios`. RUM and Session Replay send `ios` instead of a value they don't know.
    /// It is intended for cross-platform SDKs only.
    public var source: String? {
        get { sdkConfiguration._internal.source }
        set { sdkConfiguration._internal_mutation { $0.source = newValue } }
    }

    /// The application version sent with all events. When the SDK is initialized, it takes precedence
    /// over `version` and the version read from `Info.plist`.
    /// It is intended for cross-platform SDKs only.
    public var appVersion: String? {
        get { sdkConfiguration._internal.appVersion }
        set { sdkConfiguration._internal_mutation { $0.appVersion = newValue } }
    }

    /// The SDK version sent with all events, usually the version of the cross-platform SDK.
    /// Replaces the version of the native SDK.
    /// It is intended for cross-platform SDKs only.
    public var sdkVersion: String? {
        get { sdkConfiguration._internal.sdkVersion }
        set { sdkConfiguration._internal_mutation { $0.sdkVersion = newValue } }
    }

    /// The build variant (flavor) of the application, added to event tags as `variant`.
    /// iOS has no native equivalent.
    /// It is intended for cross-platform SDKs only.
    public var variant: String? {
        get { sdkConfiguration._internal.variant }
        set { sdkConfiguration._internal_mutation { $0.variant = newValue } }
    }

    /// A unique ID for this build of the application, used for symbolication and deobfuscation.
    /// It is sent in addition to the version and build number.
    /// It is intended for cross-platform SDKs only.
    public var buildId: String? {
        get { sdkConfiguration._internal.buildId }
        set { sdkConfiguration._internal_mutation { $0.buildId = newValue } }
    }

    /// Replaces the default `ios` `error.source_type` of fatal errors (crashes, fatal app hangs and watchdog terminations).
    /// Used by platforms that add their own information to native crashes, such as Unity IL2CPP (`ios+il2cpp`).
    /// The value must be a known RUM error source type.
    /// It is intended for cross-platform SDKs only.
    public var nativeSourceType: String? {
        get { sdkConfiguration._internal.nativeSourceType }
        set { sdkConfiguration._internal_mutation { $0.nativeSourceType = newValue } }
    }

    #if !os(macOS)
    /// Flag that determines if UIApplication methods [`beginBackgroundTask(expirationHandler:)`](https://developer.apple.com/documentation/uikit/uiapplication/1623031-beginbackgroundtaskwithexpiratio) and [`endBackgroundTask:`](https://developer.apple.com/documentation/uikit/uiapplication/1622970-endbackgroundtask)
    /// are utilized to perform background uploads. It may extend the amount of time the app is operating in background by 30 seconds.
    ///
    /// Tasks are normally stopped when there's nothing to upload or when encountering any upload blocker such us no internet connection or low battery.
    ///
    /// `false` by default.
    public var backgroundTasksEnabled: Bool {
        get { sdkConfiguration.backgroundTasksEnabled }
        set { sdkConfiguration.backgroundTasksEnabled = newValue }
    }
    #endif

    /// Sets the remote configuration used to fetch SDK settings from the Datadog CDN at startup.
    ///
    /// When set, the SDK asynchronously fetches and caches the remote configuration document.
    /// By default, no remote configuration is set and no fetch is performed.
    public func setRemoteConfiguration(_ remoteConfiguration: objc_RemoteConfiguration?) {
        sdkConfiguration.remoteConfiguration = remoteConfiguration?.swiftType
    }

    /// Creates a Datadog SDK Configuration object.
    ///
    /// - Parameters:
    ///   - clientToken:    Either the RUM client token (which supports RUM, Logging and APM) or regular client token,
    ///                     only for Logging and APM.
    ///
    ///   - env:    The environment name which will be sent to Datadog. This can be used
    ///             To filter events on different environments (e.g. "staging" or "production").
    public init(clientToken: String, env: String) {
        sdkConfiguration = .init(clientToken: clientToken, env: env)
    }
}
