/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import CryptoKit

/// A signing rejection from any step: the reason code, and the corpus rule code when the step has one. It joins the
/// failures of the RFC 9421 verifier, the chain verifier and the client state, for the debug log and telemetry.
internal struct FlagsSigningRejection: Error, Equatable {
    let reason: FlagsSigningError
    let rule: String?

    init(_ reason: FlagsSigningError, _ rule: String? = nil) {
        self.reason = reason
        self.rule = rule
    }

    /// The rejection of a signing error, or `nil` for another error.
    static func of(_ error: Error) -> FlagsSigningRejection? {
        switch error {
        case let rejection as FlagsSigningRejection:
            return rejection
        case let failure as FlagsSigningRuleFailure:
            return FlagsSigningRejection(failure.reason, failure.rule.rawValue)
        case let failure as FlagsResponseSignature.Failure:
            return FlagsSigningError(rawValue: failure.reason.rawValue).map { FlagsSigningRejection($0, failure.rule) }
        case let reason as FlagsSigningError:
            return FlagsSigningRejection(reason)
        default:
            return nil
        }
    }
}

/// Response signing v1 in the flags fetch: the request that asks for a signature, and the response check. The RFC 9421
/// rules are in `FlagsResponseSignature`, and the chain rules are in `FlagsSigningChainVerifier`. This file connects
/// them to the time floor and the client state.
extension FlagsResponseVerifier {
    typealias Signature = FlagsResponseSignature

    /// The `Accept-Signature` value of a signed request: the required components and the parameters of the profile.
    static func acceptSignature(nonce: String) -> String {
        Signature.signatureLabel + "=" + FlagsStructuredFields.serialize(
            innerList: Signature.requiredComponents.map(\.item),
            parameters: [
                ("nonce", .string(nonce)), ("tag", .string(Signature.signatureTag)), ("alg", .string(Signature.signatureAlgorithm))
            ]
        )
    }

    /// `sha-256=:<base64>:`, the RFC 9530 syntax.
    static func contentDigest(_ body: Data) -> String {
        "sha-256=" + FlagsStructuredFields.serialize(bareItem: .bytes(Signature.digest(body)))
    }

    /// The `anchors` member of `x-dd-feature-flags-signing`, for telemetry: the anchor id of each root, in pin order.
    static func anchorsValue(trust: FlagsSigningChainVerifier.Trust?) -> String? {
        guard let anchorIDs = trust?.anchorIDs, !anchorIDs.isEmpty else {
            return nil
        }
        return "(" + anchorIDs.map { ":\($0):" }.joined(separator: " ") + ")"
    }

    // MARK: - Request

    func prepareSigned(_ original: URLRequest) throws -> URLRequest {
        var request = original
        for name in Signature.requestHeaders where name != Signature.requestDigestHeader {
            if let value = request.value(forHTTPHeaderField: name) {
                request.setValue(Signature.trimmed(value), forHTTPHeaderField: name)
            }
        }
        let nonce = try Self.randomNonce()
        request.setValue(Self.acceptSignature(nonce: nonce), forHTTPHeaderField: "Accept-Signature")
        // The SDK does not compress the request body, so this is the digest of the bytes on the wire.
        request.setValue(Self.contentDigest(request.httpBody ?? Data()), forHTTPHeaderField: "Content-Digest")
        _ = try Signature.signedRequest(request)
        // Not a covered component: the SDK verifies against its own pins, so a changed hint can only fail closed.
        if let hint = FlagsSigningChainVerifier.signingHeaderValue(for: request.url) {
            request.setValue(hint, forHTTPHeaderField: FlagsSigningChainVerifier.signingHeaderName)
        }
        return request
    }

    // MARK: - Response

    /// Verifies a response to `request`, the SDK's own copy of the signed request. The time rules of the RFC 9421 and
    /// chain verifiers use the effective time of the time floor. Then the leaf floor and the high-water mark apply.
    func verify(request: URLRequest, response: HTTPURLResponse, body: Data, now: Date) throws
        -> FlagsResponseVerification {
        guard let trust = configuration.trust(for: request.url), !trust.roots.isEmpty else {
            throw FlagsSigningError.missingAnchor
        }
        let clock = proofClock(roots: trust.roots, now: now)
        // Steps 1 to 8: the request copy, the body size, the proof headers, the signature base and the proof time.
        let proof = try Signature.checkResponse(
            request: request,
            response: response,
            body: body,
            now: Date(timeIntervalSince1970: clock.seconds)
        )
        // Step 9: the chain rules. Steps 10 and 11: the body digest and the signature over the signature base.
        let chain = try checkChainAndSignature(proof: proof, body: body, trust: trust, at: clock.seconds)
        // Rule 10: the leaf floor and the high-water mark, with `created` in place of `issued-at`.
        return try admit(
            chain: chain,
            created: proof.created,
            expires: proof.expires,
            clock: clock,
            responseHeaders: proof.verifiedResponseHeaders,
            minimumNotBefore: proof.minimumNotBefore
        )
    }
}
