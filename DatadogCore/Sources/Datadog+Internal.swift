/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import DatadogInternal

extension Datadog: InternalExtended {}

/// This extension exposes internal methods that are used by other Datadog modules and cross platform
/// frameworks. It is not meant for public use.
///
/// DO NOT USE this extension or its methods if you are not working on the internals of the Datadog SDK
/// or one of the cross platform frameworks.
///
/// Methods, members, and functionality of this class  are subject to change without notice, as they
/// are not considered part of the public interface of the Datadog SDK.
extension InternalExtension where ExtendedType == Datadog {
    /// Internal telemetry proxy.
    public static var telemetry: _TelemetryProxy {
        .init(telemetry: CoreRegistry.default.telemetry)
    }

    /// Changes the `version` used for [Unified Service Tagging](https://docs.datadoghq.com/getting_started/tagging/unified_service_tagging).
    public static func set(customVersion: String) {
        guard let core = CoreRegistry.default as? DatadogCore else {
            return
        }

        core.applicationVersionPublisher.version = customVersion
    }
}

public struct _TelemetryProxy {
    let telemetry: Telemetry

    /// See Telementry.debug
    public func debug(id: String, message: String) {
        telemetry.debug(id: id, message: message)
    }

    /// See Telementry.error
    public func error(id: String, message: String, kind: String?, stack: String?) {
        telemetry.error(id: id, message: message, kind: kind ?? "unknown", stack: stack ?? "unknown")
    }
}

extension Datadog.Configuration: InternalExtended { }
extension InternalExtension where ExtendedType == Datadog.Configuration {
    /// Sets additional configuration attributes.
    /// This can be used to tweak internal features of the SDK.
    public var additionalConfiguration: [String: Any] {
        get { type.additionalConfiguration }
        set { type.additionalConfiguration = newValue}
    }

    /// The `source` sent with all events, such as `flutter` or `react-native`.
    /// Replaces the default `ios`. RUM and Session Replay send `ios` instead of a value they don't know.
    public var source: String? {
        get { type.crossPlatform.source }
        set { type.crossPlatform.source = newValue }
    }

    /// The application version sent with all events. When the SDK is initialized, it takes precedence
    /// over `Datadog.Configuration.version` and the version read from `Info.plist`.
    public var appVersion: String? {
        get { type.crossPlatform.appVersion }
        set { type.crossPlatform.appVersion = newValue }
    }

    /// The SDK version sent with all events, usually the version of the cross-platform SDK.
    /// Replaces the version of the native SDK.
    public var sdkVersion: String? {
        get { type.crossPlatform.sdkVersion }
        set { type.crossPlatform.sdkVersion = newValue }
    }

    /// The build variant (flavor) of the application, added to event tags as `variant`.
    /// iOS has no native equivalent.
    public var variant: String? {
        get { type.crossPlatform.variant }
        set { type.crossPlatform.variant = newValue }
    }

    /// A unique ID for this build of the application, used for symbolication and deobfuscation.
    /// It is sent in addition to the version and build number.
    public var buildId: String? {
        get { type.crossPlatform.buildId }
        set { type.crossPlatform.buildId = newValue }
    }

    /// Replaces the default `ios` `error.source_type` of fatal errors (crashes, fatal app hangs and watchdog terminations).
    /// Used by platforms that add their own information to native crashes, such as Unity IL2CPP (`ios+il2cpp`).
    /// The value must be a known RUM error source type.
    public var nativeSourceType: String? {
        get { type.crossPlatform.nativeSourceType }
        set { type.crossPlatform.nativeSourceType = newValue }
    }
}

/// Values that cross-platform SDKs set on `Datadog.Configuration` to describe themselves.
/// See the matching properties of `Datadog.Configuration._internal`.
internal struct CrossPlatformConfiguration {
    var source: String?
    var appVersion: String?
    var sdkVersion: String?
    var variant: String?
    var buildId: String?
    var nativeSourceType: String?
}
