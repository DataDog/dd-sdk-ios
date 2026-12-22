/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation

/// An error that can occur during Flags SDK operations.
public enum FlagsError: Error {
    /// A network error occurred while communicating with the flags service.
    ///
    /// The associated value contains the underlying network error.
    ///
    /// - Parameter Error: The underlying network error that occurred.
    case networkError(Error)

    /// The flags service returned an invalid or unexpected response.
    ///
    /// This may indicate a service error or an incompatible API version.
    /// With experimentation opt-out enabled, this also reports a response that does not
    /// acknowledge the requested opt-out policy, or a superseded context request whose
    /// context and policy have no readable assignments.
    case invalidResponse

    /// The flags client was not properly initialized.
    ///
    /// This error occurs when attempting to use a client that has been deallocated
    /// or hasn't completed initialization.
    case clientNotInitialized

    /// The flags configuration is invalid.
    ///
    /// This may occur if required configuration parameters are missing or malformed.
    case invalidConfiguration

    /// The evaluation context is invalid.
    /// For example, experimentation opt-out is enabled and `dd_experimentation_opt_out_at`
    /// is not a string in the supported RFC3339 subset.
    /// The client sends no assignment request, and evaluations return application defaults.
    case invalidContext

    /// The first evaluation context did not become ready before the configured initialization timeout.
    case initializationTimedOut

    /// The flags service rejected subject authorization for the assignment download.
    ///
    /// This is returned only for an HTTP 401 response containing the JSON:API error code
    /// `ASSIGNMENT_AUTHORIZATION_FAILED`. The assignment token and response body are never exposed.
    case assignmentAuthorizationFailed

    /// Experimental. Response signing rejected the assignment response, or could not sign the request.
    ///
    /// `reason` is a ``Flags/ResponseSigningFailureReason``. Its `rawValue` is the stable kebab-case code that all
    /// Datadog flags SDKs share, for example `invalid-signature`, `missing-proof` or `unsupported-site`.
    /// The SDK also logs `Flag response signing failed (<reason>): <what failed>. <fix hint>.`
    /// The client applies no flags from the rejected response.
    case responseSigningFailed(reason: Flags.ResponseSigningFailureReason)

    /// The flags reached ``Flags/Configuration/expireAfter`` from the start of their request, so the client does not serve them.
    ///
    /// A context update completes with this error when its response is already over the limit (for example, when
    /// `expireAfter` is 0), or when it fails after the limit retired the flags. Evaluations return defaults until a
    /// new response arrives.
    case flagsExpired
}

extension Flags {
    /// Experimental. Why response signing rejected a response or could not sign the request.
    ///
    /// `rawValue` is the shared kebab-case code of all Datadog flags SDKs. New codes can be added in a minor release,
    /// so a `switch` over this type needs a `default` case.
    public struct ResponseSigningFailureReason: RawRepresentable, Hashable, Sendable {
        public let rawValue: String

        public init(rawValue: String) {
            self.rawValue = rawValue
        }

        /// The SDK cannot sign this request shape.
        public static let unsupportedRequest = Self(rawValue: "unsupported-request")
        /// The platform crypto API is not available.
        public static let unavailableCrypto = Self(rawValue: "unavailable-crypto")
        /// No trusted root is available to verify the response.
        public static let missingAnchor = Self(rawValue: "missing-anchor")
        /// The response has no signature headers.
        public static let missingProof = Self(rawValue: "missing-proof")
        /// The signature headers are present but not valid.
        public static let invalidProof = Self(rawValue: "invalid-proof")
        /// The body is larger than the signed size limit.
        public static let responseTooLarge = Self(rawValue: "response-too-large")
        /// The certificate chain does not chain to the pinned root, or a chain rule fails.
        public static let invalidCertificate = Self(rawValue: "invalid-certificate")
        /// The signature does not match the request and response.
        public static let invalidSignature = Self(rawValue: "invalid-signature")
        /// The proof is expired or not yet valid.
        public static let expiredProof = Self(rawValue: "expired-proof")
        /// Signing is not available on this endpoint (no built-in root applies, for example when `customFlagsEndpoint`
        /// is a custom or proxy URL).
        public static let unsupportedSite = Self(rawValue: "unsupported-site")
        /// Draft revocation rule: the leaf is older than the stored minimum leaf not-before value.
        public static let revokedCertificate = Self(rawValue: "revoked-certificate")
        /// The stored signing floors cannot be read, for example before the first unlock. `required` mode only.
        public static let unavailableClientState = Self(rawValue: "unavailable-client-state")
    }
}
