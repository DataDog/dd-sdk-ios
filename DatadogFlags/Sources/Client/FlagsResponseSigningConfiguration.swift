/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import DatadogInternal

extension Flags {
    /// Experimental. Response signing is in preview and works only on the Datadog staging endpoint. The API can change or be removed in a minor release, based on customer feedback.
    ///
    /// Controls optional verification of assignment responses.
    public enum ResponseSigningMode {
        /// Preserve ordinary request and cache behavior without signing work.
        case off
        /// Accept otherwise-valid assignments when verification fails. Intended for initial rollout.
        case observe
        /// Require verification. Verified flags stay in memory only; see expireVerifiedFlags for proof expiry.
        case required
    }

    /// Experimental. Response signing is in preview and works only on the Datadog staging endpoint. The API can change or be removed in a minor release, based on customer feedback.
    ///
    /// Optional response signing. Staging only; production is not supported yet.
    ///
    /// The verifier is in the separate `DatadogFlagsSigning` module, so an app that does not use response signing
    /// does not link it. `DatadogFlags` only has the `off` configuration, `init()`. To turn signing on, link
    /// `DatadogFlagsSigning`, import it, and use its `init(mode:expireVerifiedFlags:maxStaleAge:)`.
    ///
    /// The SDK pins one built-in root: the staging root. Production support comes in a later release.
    /// For any other endpoint, `observe` has no effect: the SDK logs a warning and sends the ordinary request.
    /// For any other endpoint, `required` fails closed: the SDK logs an error, sends no assignment request,
    /// and returns `FlagsError.responseSigningFailed(reason: "unsupported-site")` on every fetch.
    public struct ResponseSigningConfiguration {
        /// Set by the `DatadogFlagsSigning` initializer. It is `off` for `init()`.
        public private(set) var mode: ResponseSigningMode
        /// Experimental. Controls what `required` mode does when the proof of the last verified response expires.
        ///
        /// - `false` (default): the client keeps serving the last verified flags for at most `maxStaleAge`, and its
        ///   state changes to `stale`. A network attacker can block refreshes and keep the flags at their last verified
        ///   values for that time. The attacker cannot forge values. The guarantee is "verified once", not "fresh".
        ///   After `maxStaleAge`, the state changes to `error`, and evaluations return defaults.
        /// - `true`: the client state changes to `error`, and evaluations return defaults. This is the strict guarantee.
        ///   It is the same as a `maxStaleAge` of 0.
        ///
        /// A new verified response returns the state to `ready` in both settings. `required` mode persists no flag data,
        /// so after a restart evaluations return defaults until the first verified response. No effect in `observe` or `off`.
        public var expireVerifiedFlags: Bool
        /// Experimental. In `required` mode, the longest time after proof expiry that the client serves the last
        /// verified flags as `stale`. The default is 8 hours. The SDK measures it on the monotonic clock, so a change
        /// of the device clock cannot extend it. `.infinity` removes the limit. A negative value or NaN is 0.
        /// No effect when `expireVerifiedFlags` is `true`, or in `observe` or `off`.
        public var maxStaleAge: TimeInterval
        /// The default `maxStaleAge`: 8 hours.
        public static let defaultMaxStaleAge: TimeInterval = 8 * 60 * 60
        /// Test-only trust anchors in DER form. Production code never sets them, and a response never supplies them.
        @_spi(Internal)
        public var trustedRootCertificates: [Data]
        /// The lowest time, in Unix seconds, that the verifier uses as the device clock.
        @_spi(Internal)
        public var buildFloor: UInt64
        /// Makes the verifier. `DatadogFlagsSigning` sets it. `nil` means that no verifier is linked, so signing is off.
        @_spi(Internal)
        public var makeEngine: ((ResponseSigningConfiguration, any DataStore) -> any FlagsResponseSigningEngine)?

        /// Response signing off. This is the only configuration that `DatadogFlags` can make on its own.
        public init() {
            self.mode = .off
            self.expireVerifiedFlags = false
            self.maxStaleAge = Self.defaultMaxStaleAge
            self.trustedRootCertificates = []
            self.buildFloor = 0
            self.makeEngine = nil
        }

        /// For `DatadogFlagsSigning` only. A mode other than `off` always has a verifier.
        @_spi(Internal)
        public init(
            mode: ResponseSigningMode,
            expireVerifiedFlags: Bool,
            maxStaleAge: TimeInterval,
            trustedRootCertificates: [Data],
            buildFloor: UInt64,
            makeEngine: @escaping (ResponseSigningConfiguration, any DataStore) -> any FlagsResponseSigningEngine
        ) {
            self.mode = mode
            self.expireVerifiedFlags = expireVerifiedFlags
            self.maxStaleAge = maxStaleAge
            self.trustedRootCertificates = trustedRootCertificates
            self.buildFloor = buildFloor
            self.makeEngine = makeEngine
        }

        /// The only endpoint that serves signed assignments: the staging (`datad0g.com`) assignment edge.
        /// `DatadogSite` has no staging case, so staging is selected with `customFlagsEndpoint`.
        @_spi(Internal)
        public static func isStagingEndpoint(_ endpoint: URL?) -> Bool {
            guard let endpoint = endpoint,
                let parts = URLComponents(url: endpoint, resolvingAgainstBaseURL: false),
                parts.scheme?.lowercased() == "https", parts.host?.lowercased() == "preview.ff-cdn.datad0g.com",
                parts.port == nil || parts.port == 443, parts.user == nil, parts.password == nil
            else {
                return false
            }
            return true
        }

        /// Returns the configuration that the feature applies to `customFlagsEndpoint`.
        /// Outside staging, `observe` is a no-op: the result is `off`, so requests and responses stay unchanged.
        /// Outside staging, `required` stays `required`. No root applies, so every fetch fails closed before a request.
        internal func effective(customFlagsEndpoint: URL?) -> ResponseSigningConfiguration {
            guard mode != .off, !Self.isStagingEndpoint(customFlagsEndpoint) else {
                return self
            }
            if mode == .required {
                DD.logger.error(
                    """
                    Flags response signing is supported only on the Datadog staging endpoint \
                    `https://preview.ff-cdn.datad0g.com` in this SDK version. Production support comes in a later release. \
                    The `required` mode fails closed: the SDK sends no assignment request and evaluations return defaults. \
                    Remove `required`, or use `observe`.
                    """
                )
                return self
            }
            DD.logger.warn(
                """
                Flags response signing is supported only on the Datadog staging endpoint \
                `https://preview.ff-cdn.datad0g.com` in this SDK version. Production support comes in a later release. \
                Response signing is disabled for this configuration, and flags are not verified.
                """
            )
            return ResponseSigningConfiguration()
        }

        /// The time after proof expiry that `required` mode serves the last verified flags: 0 in `observe` and `off`,
        /// and 0 when `expireVerifiedFlags` is set.
        @_spi(Internal)
        public var effectiveStaleAge: TimeInterval {
            guard mode == .required, !expireVerifiedFlags, maxStaleAge > 0 else {
                return 0
            }
            return maxStaleAge
        }
    }
}
