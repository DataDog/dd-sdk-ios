/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import CryptoKit
import DatadogInternal

/// The response verifier, as `FlagAssignmentsFetcher` sees it. The `DatadogFlagsSigning` module has the only
/// implementation. `DatadogFlags` never refers to that type, so an app that does not link the module does not
/// carry the verifier, the certificate parser or the structured-field parser.
@_spi(Internal)
public protocol FlagsResponseSigningEngine: AnyObject {
    /// The trust scope of the proofs that this engine makes. A proof from another engine is never valid.
    var scope: UUID { get }
    /// A digest of the configuration and identity that a cached signed response depends on.
    func cacheScope(
        request: URLRequest,
        environment: String,
        customHeaderNames: [String],
        flagSelection: (tags: [String], keyPatterns: [String])?
    ) -> String
    /// Adds the signing request headers. Throws a `FlagsSigningError` or a `FlagsSigningRuleFailure`.
    func prepare(_ request: URLRequest) throws -> URLRequest
    /// Verifies a 2xx response to a prepared request. Throws a `FlagsSigningError` or a `FlagsSigningRuleFailure`.
    func verify(request: URLRequest, response: HTTPURLResponse, body: Data, now: Date) throws -> FlagsResponseVerification
}

/// The engine for a mode other than `off` without a verifier. Only SPI code can make that configuration. `prepare`
/// fails, so `required` fails closed and `observe` sends the ordinary request.
internal final class UnavailableResponseSigningEngine: FlagsResponseSigningEngine {
    let scope = UUID()

    init() {
        DD.logger.error("Flags response signing has no verifier. Link `DatadogFlagsSigning` and use its configuration initializer.")
    }

    func cacheScope(
        request: URLRequest,
        environment: String,
        customHeaderNames: [String],
        flagSelection: (tags: [String], keyPatterns: [String])?
    ) -> String {
        "unavailable"
    }

    func prepare(_ request: URLRequest) throws -> URLRequest {
        throw FlagsSigningError.unavailableCrypto
    }

    func verify(request: URLRequest, response: HTTPURLResponse, body: Data, now: Date) throws -> FlagsResponseVerification {
        throw FlagsSigningError.unavailableCrypto
    }
}

/// The prefix of the signing headers of the assignment edge.
internal let flagsSigningHeaderPrefix = "x-datadog-feature-flags-"

/// The data-store key of the `observe` cache entry of a client. The encoded entry carries its trust scope.
internal func flagsSigningCacheKey(clientName: String) -> String {
    "response-signing-v1-observe-" + Data(SHA256.hash(data: Data(clientName.utf8))).map { String(format: "%02x", $0) }.joined()
}

/// Response-signing reason codes. The raw values are the shared kebab-case codes of all Datadog flags SDKs.
@_spi(Internal)
public enum FlagsSigningError: String, Error {
    case unsupportedRequest = "unsupported-request"
    case unavailableCrypto = "unavailable-crypto"
    case missingAnchor = "missing-anchor"
    case missingProof = "missing-proof"
    case invalidProof = "invalid-proof"
    case responseTooLarge = "response-too-large"
    case invalidCertificate = "invalid-certificate"
    case invalidSignature = "invalid-signature"
    case expiredProof = "expired-proof"
    case unsupportedSite = "unsupported-site"
    /// DRAFT wire: the leaf is older than the stored minimum leaf not-before value (the leaf floor).
    case revokedCertificate = "revoked-certificate"

    /// What failed, for the user log.
    public var failure: String {
        switch self {
        case .unsupportedRequest: return "the SDK cannot sign this request shape"
        case .unavailableCrypto: return "the platform crypto API is not available"
        case .missingAnchor: return "no trusted root is configured for this site"
        case .missingProof: return "the response has no signature headers"
        case .invalidProof: return "the signature headers are present but not valid"
        case .responseTooLarge: return "the body is larger than the signed size limit"
        case .invalidCertificate:
            return "the certificate chain does not chain to the pinned root, or a chain rule fails"
        case .invalidSignature: return "the signature does not match the request and response"
        case .expiredProof: return "the proof is expired or not yet valid"
        case .unsupportedSite: return "signing is not available on this Datadog site"
        case .revokedCertificate: return "the leaf certificate is older than the minimum leaf not-before value"
        }
    }

    /// How to fix it, for the user log.
    public var hint: String {
        switch self {
        case .unsupportedRequest: return "Use the default flags endpoint and request options"
        case .unavailableCrypto: return "Use a supported OS version"
        case .missingAnchor: return "Response signing supports only the staging site in this release"
        case .missingProof:
            return "A proxy, CDN or custom endpoint removed the signature headers, or the organization is not enrolled"
        case .invalidProof: return "A proxy or CDN changed the response headers"
        case .responseTooLarge: return "Contact Datadog support"
        case .invalidCertificate:
            return "The response did not come from Datadog, or the network intercepts TLS. Contact Datadog support"
        case .invalidSignature: return "The response changed in transit"
        case .expiredProof: return "Check the device clock"
        case .unsupportedSite:
            return "Response signing supports only the staging site in this release. Production is not supported yet"
        case .revokedCertificate: return "The draft revocation rule rejected this certificate"
        }
    }

    /// `Flag response signing failed (<code>): <what failed>. <fix hint>.`
    public var logMessage: String { "Flag response signing failed (\(rawValue)): \(failure). \(hint)." }
}

/// A signing rejection. `reason` is the public reason code. `rule` is the rule code of the shared corpus
/// (`rejection_reason`), for the debug log and the tests.
@_spi(Internal)
public struct FlagsSigningRuleFailure: Error, Equatable {
    public let reason: FlagsSigningError
    public let rule: String

    public init(_ reason: FlagsSigningError, _ rule: String) {
        self.reason = reason
        self.rule = rule
    }
}

extension FlagsSigningError {
    /// The public reason code of a signing error, or `nil` for another error.
    public static func reason(of error: Error) -> FlagsSigningError? {
        (error as? FlagsSigningError) ?? (error as? FlagsSigningRuleFailure)?.reason
    }
}

/// Created by the verifier of `DatadogFlagsSigning` only. Deliberately never serialized to disk.
@_spi(Internal)
public struct FlagsResponseVerification: Equatable {
    public let scope: UUID
    public let verifiedAt: TimeInterval
    public let expiresAt: TimeInterval
    public var cacheScope: String? = nil
    /// The verified response carried a minimum leaf not-before value that the SDK ignored.
    public var ignoredMinimumNotBefore = false
    /// The response headers that the signed response list names, with their verified values. `nil` is an absent header.
    /// The SDK acts on these values only, never on a second read of the raw response headers.
    public var verifiedResponseHeaders: [String: String?] = [:]

    /// The effective time at the verification (`max(now, timeFloor)`), and the monotonic time of the verification.
    /// A wall clock step back during the process cannot extend the proof: its time is at least `monotonicBaseline`
    /// plus the monotonic time since. The baseline keeps the age that the proof had at the verification.
    public var monotonicBaseline: TimeInterval? = nil
    public var verifiedUptime: TimeInterval = 0
    /// The build floor and the high-water mark at the verification. The time of the proof is never lower.
    public var timeFloor: TimeInterval = 0

    public init(scope: UUID, verifiedAt: TimeInterval, expiresAt: TimeInterval, cacheScope: String? = nil) {
        self.scope = scope
        self.verifiedAt = verifiedAt
        self.expiresAt = expiresAt
        self.cacheScope = cacheScope
    }

    public func verifiedResponseHeader(_ name: String) -> String? {
        verifiedResponseHeaders[name] ?? nil
    }

    /// The largest backward clock step after verification that keeps the proof fresh, like the `issued-at` allowance.
    public static let backwardClockTolerance: TimeInterval = 30

    /// The time for the expiry of this proof: `max(now, timeFloor, monotonicBaseline + monotonic time since)`.
    public func effectiveTime(at now: Date, uptime: TimeInterval = FlagsMonotonicClock.now()) -> TimeInterval {
        var seconds = max(now.timeIntervalSince1970, timeFloor)
        if let monotonicBaseline {
            seconds = max(seconds, monotonicBaseline + max(0, uptime - verifiedUptime))
        }
        return seconds
    }

    /// A proof is fresh from `verifiedAt` (less a 30 s backward clock step) until `expiresAt` at its effective time.
    /// A larger backward step is handled as expiry. The 30 s allowance applies to the device clock only. It never
    /// lowers the effective time.
    ///
    /// `staleAge` keeps a proof that is not fresh usable until `expiresAt + staleAge` at its effective time: it was
    /// verified once in this scope, but it is not fresh. The effective time includes the monotonic time since the
    /// verification, so a wall clock step back cannot extend the stale period.
    public func isValid(
        at now: Date,
        scope: UUID,
        staleAge: TimeInterval = 0,
        uptime: TimeInterval = FlagsMonotonicClock.now()
    ) -> Bool {
        let time = effectiveTime(at: now, uptime: uptime)
        let fresh = verifiedAt - Self.backwardClockTolerance <= now.timeIntervalSince1970 && expiresAt > time
        let usableStale = staleAge > 0 && expiresAt + staleAge > time
        return self.scope == scope && (fresh || usableStale)
    }
}

/// A clock that the device owner cannot set. On Darwin, `CLOCK_MONOTONIC` also counts the time that the device sleeps.
@_spi(Internal)
public enum FlagsMonotonicClock {
    public static func now() -> TimeInterval {
        TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1_000_000_000
    }
}
