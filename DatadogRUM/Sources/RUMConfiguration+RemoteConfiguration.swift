/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import DatadogInternal

extension RUM.Configuration {
    /// Merges the remote configuration on top of this in-code configuration.
    ///
    /// The `rum` namespace overrides the supported behavioral parameters. Remote values take precedence,
    /// while most parameters the remote configuration omits keep their in-code value — the exceptions are
    /// the `longTaskThreshold` and `appHangThreshold`, whose absence disables the corresponding feature
    /// (see `apply(rum:)`). Passing `nil` (no remote configuration was fetched) leaves the configuration
    /// entirely unchanged.
    ///
    /// The `trace` namespace is not consumed here: it configures distributed tracing in the `URLSession`
    /// instrumentation shared by RUM and Trace, when the SDK is initialized
    /// (see `URLSessionInstrumentation.resolve(_:applying:)`).
    ///
    /// The merge happens once, at `RUM.enable(with:)` time; live updates after initialization are out
    /// of scope.
    ///
    /// - Parameter remoteConfiguration: The remote configuration to merge, or `nil` when none is
    ///   available (leaving this configuration unchanged).
    mutating func apply(remoteConfiguration: RemoteConfiguration?) {
        apply(rum: remoteConfiguration?.rum)
        apply(disallowList: remoteConfiguration?.rum?.disallowList)
    }

    /// Applies the remote `rum.disallowList` to RUM's URLSession instrumentation.
    ///
    /// A present list replaces the in-code one (an empty list clears it), while an omitted list keeps
    /// the in-code value. Without URLSession instrumentation there is nothing to filter, so the list
    /// never enables resource tracking on its own.
    ///
    /// - Parameter disallowList: The remote disallow list, or `nil` when omitted.
    private mutating func apply(disallowList: [String]?) {
        if let disallowList {
            urlSessionTracking?.disallowList = disallowList
        }
    }

    /// Applies the `rum` namespace, overriding the supported behavioral parameters with their remote
    /// values.
    ///
    /// Scalar and enum settings (sample rates, tracking flags, vitals frequency) are overridden
    /// directly. `trackResources` and `trackUserInteractions` have no direct in-code equivalent — they
    /// are modeled as the presence of a tracking configuration / action predicate — so they are toggled
    /// through the `override(_:with:)` overloads instead.
    ///
    /// `longTaskThreshold` and `appHangThreshold` are overridden through `override(_:with:)` for
    /// `AppHang`/`LongTask`, which follows: an explicit `enabled == false` clears the in-code value
    /// (disabling the feature); otherwise a present `threshold` overrides it (converted from
    /// milliseconds to seconds); an omitted `threshold` (or an omitted `appHang`/`longTask` namespace)
    /// leaves the in-code value untouched.
    ///
    /// - Parameter rum: The `rum` namespace, or `nil` to leave the configuration unchanged.
    private mutating func apply(rum: RemoteConfiguration.RUM?) {
        guard let rum else {
            return
        }

        override(\.telemetrySampleRate, with: rum.telemetrySampleRate.map { SampleRate($0) })
        override(\.trackAnonymousUser, with: rum.trackAnonymousUser)
        override(\.trackFrustrations, with: rum.trackFrustrations)
        override(\.longTaskThreshold, with: rum.longTask)
        override(\.appHangThreshold, with: rum.appHang)
        #if !os(macOS)
        override(\.trackBackgroundEvents, with: rum.trackBackgroundEvents)
        override(\.trackSlowFrames, with: rum.trackSlowFrames)
        override(\.trackWatchdogTerminations, with: rum.trackWatchdogTerminations)
        #endif
        override(\.vitalsUpdateFrequency, with: rum.vitalsUpdateFrequency.map { VitalsFrequency($0) })
        override(\.urlSessionTracking, with: rum.trackResources)
        #if !os(watchOS)
        #if os(macOS)
        override(\.macOSActionsPredicate, with: rum.trackUserInteractions)
        #else
        override(\.trackMemoryWarnings, with: rum.trackMemoryWarnings)
        override(\.uiKitActionsPredicate, with: rum.trackUserInteractions)
        override(\.swiftUIActionsPredicate, with: rum.trackUserInteractions)
        #endif
        #endif
    }

    /// Overrides the value at `keyPath` with `remoteValue` when it is present.
    ///
    /// The merge primitive for a setting that maps one-to-one onto a stored property: a present remote
    /// value wins, an absent one (`nil`) leaves the in-code value untouched.
    ///
    /// - Parameters:
    ///   - keyPath: The configuration property to override.
    ///   - remoteValue: The remote value to apply, or `nil` when the remote configuration omits it.
    private mutating func override<Value>(_ keyPath: WritableKeyPath<Self, Value>, with remoteValue: Value?) {
        if let remoteValue {
            self[keyPath: keyPath] = remoteValue
        }
    }

    /// Overrides a threshold property (stored in seconds) with a remote `appHang`/`longTask` value.
    ///
    /// An explicit `enabled == false` clears the property, disabling the feature regardless of
    /// `threshold`. Otherwise, a present `threshold` (in milliseconds) overrides the property, converted
    /// to seconds. An omitted `threshold` — or an omitted `remote` namespace entirely — leaves the
    /// in-code value untouched.
    ///
    /// - Parameters:
    ///   - keyPath: The threshold property to override.
    ///   - remote: The remote `appHang` or `longTask` configuration, or `nil` when omitted.
    private mutating func override(_ keyPath: WritableKeyPath<Self, TimeInterval?>, with remote: RemoteThreshold?) {
        if remote?.enabled == false {
            self[keyPath: keyPath] = nil
        } else if let threshold = remote?.threshold {
            self[keyPath: keyPath] = .ddFromMilliseconds(.ddWithNoOverflow(threshold))
        }
    }

    /// Toggles resource tracking, which is modeled in-code as the presence of `urlSessionTracking`.
    ///
    /// - `true` keeps any developer-provided configuration, installing a default one only when none is
    ///   set (so it never discards existing settings).
    /// - `false` clears it, disabling resource tracking.
    /// - `nil` leaves the current value untouched.
    ///
    /// - Parameters:
    ///   - keyPath: The `urlSessionTracking` property to toggle.
    ///   - enabled: The remote `trackResources` flag, or `nil` when omitted.
    private mutating func override(_ keyPath: WritableKeyPath<Self, URLSessionTracking?>, with enabled: Bool?) {
        if let enabled {
            self[keyPath: keyPath] = enabled
                ? self[keyPath: keyPath] ?? URLSessionTracking()
                : nil
        }
    }

    #if os(macOS)
    /// Toggles MacOS user-interaction tracking, which is modeled in-code as the presence of a MacOS
    /// action predicate.
    ///
    /// - `true` keeps any developer-provided predicate, installing the default one only when none is
    ///   set.
    /// - `false` clears it, disabling MacOS action tracking.
    /// - `nil` leaves the current value untouched.
    ///
    /// - Parameters:
    ///   - keyPath: The `uiKitActionsPredicate` property to toggle.
    ///   - enabled: The remote `trackUserInteractions` flag, or `nil` when omitted.
    private mutating func override(_ keyPath: WritableKeyPath<Self, MacOSRUMActionsPredicate?>, with enabled: Bool?) {
        if let enabled {
            self[keyPath: keyPath] = enabled
                ? self[keyPath: keyPath] ?? DefaultMacOSRUMActionsPredicate()
                : nil
        }
    }
    #elseif !os(watchOS)
    /// Toggles UIKit user-interaction tracking, which is modeled in-code as the presence of a UIKit
    /// action predicate.
    ///
    /// - `true` keeps any developer-provided predicate, installing the default one only when none is
    ///   set.
    /// - `false` clears it, disabling UIKit action tracking.
    /// - `nil` leaves the current value untouched.
    ///
    /// - Parameters:
    ///   - keyPath: The `uiKitActionsPredicate` property to toggle.
    ///   - enabled: The remote `trackUserInteractions` flag, or `nil` when omitted.
    private mutating func override(_ keyPath: WritableKeyPath<Self, UIKitRUMActionsPredicate?>, with enabled: Bool?) {
        if let enabled {
            self[keyPath: keyPath] = enabled
                ? self[keyPath: keyPath] ?? DefaultUIKitRUMActionsPredicate()
                : nil
        }
    }

    /// Toggles SwiftUI user-interaction tracking, which is modeled in-code as the presence of a SwiftUI
    /// action predicate.
    ///
    /// - `true` keeps any developer-provided predicate, installing the default one only when none is
    ///   set.
    /// - `false` clears it, disabling SwiftUI action tracking.
    /// - `nil` leaves the current value untouched.
    ///
    /// - Parameters:
    ///   - keyPath: The `swiftUIActionsPredicate` property to toggle.
    ///   - enabled: The remote `trackUserInteractions` flag, or `nil` when omitted.
    private mutating func override(_ keyPath: WritableKeyPath<Self, SwiftUIRUMActionsPredicate?>, with enabled: Bool?) {
        if let enabled {
            self[keyPath: keyPath] = enabled
                ? self[keyPath: keyPath] ?? DefaultSwiftUIRUMActionsPredicate(isLegacyDetectionEnabled: true)
                : nil
        }
    }
    #endif
}

/// A remote `appHang`/`longTask` configuration: an `enabled` switch and a `threshold` in milliseconds.
private protocol RemoteThreshold {
    var enabled: Bool? { get }
    var threshold: Double? { get }
}

extension RemoteConfiguration.RUM.AppHang: RemoteThreshold {}
extension RemoteConfiguration.RUM.LongTask: RemoteThreshold {}

private extension RUM.Configuration.VitalsFrequency {
    /// Creates the in-code vitals frequency matching a remote `vitalsUpdateFrequency`.
    ///
    /// - Parameter remote: The remote vitals update frequency.
    /// - Returns: The matching `VitalsFrequency`, or `nil` for `.never` — which disables vitals
    ///   collection and has no in-code equivalent.
    init?(_ remote: RemoteConfiguration.RUM.VitalsUpdateFrequency) {
        switch remote {
        case .frequent: self = .frequent
        case .average: self = .average
        case .rare: self = .rare
        case .never: return nil
        }
    }
}
