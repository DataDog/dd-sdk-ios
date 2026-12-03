/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import CryptoKit

/// The ffe-v1 certificate chain verifier of response signing: the "Chain and certificate rules" of `PROFILE.md`
/// in ffe-system-test-data, with the RC certificate profile. Nothing calls it yet. A later change connects it to the
/// flags fetch, with the RFC 9421 response verifier.
internal enum FlagsSigningChainVerifier {
    /// The pinned roots of an environment and its site. The expected leaf SAN host is `ff-cdn.` + the site.
    struct Trust: Equatable {
        let roots: [Data]
        let site: String

        var leafHost: String { "ff-cdn." + site.lowercased() }
    }

    /// An environment that serves signed assignments: its assignment endpoint host and its trust.
    struct Environment {
        let endpointHost: String
        let trust: Trust
    }

    /// A leaf and its intermediates that chain to `anchor`, a pinned root.
    struct VerifiedChain: Equatable {
        /// The uncompressed P-256 point of the leaf, for the response signature.
        let leafPublicKey: Data
        let leafNotBefore: TimeInterval
        /// The DER of the root that anchors the chain.
        let anchor: Data
    }

    static let maximumIntermediates = 3
    static let maximumCertificateSize = FlagsSigningDER.maximumSize
    /// The longest leaf validity, `notAfter - notBefore`: 72 hours and 5 minutes, as the edge and the issuance policy.
    static let maximumLeafLifetime: TimeInterval = 259_500

    /// One entry for each environment. Only staging (`datad0g.com`) serves signed assignments. An environment can
    /// have more than one root, so a new root can be added before the old root is removed.
    static let environments: [Environment] = [
        Environment(endpointHost: "preview.ff-cdn.datad0g.com", trust: Trust(roots: [stagingRoot], site: "datad0g.com"))
    ]

    /// The trust of an `https` endpoint on the default port, with no user or password. `nil` for every other endpoint.
    static func trust(for endpoint: URL?) -> Trust? {
        guard let endpoint = endpoint,
            let parts = URLComponents(url: endpoint, resolvingAgainstBaseURL: false),
            parts.scheme?.lowercased() == "https", let host = parts.host?.lowercased(),
            parts.port == nil || parts.port == 443, parts.user == nil, parts.password == nil
        else {
            return nil
        }
        return environments.first { $0.endpointHost == host }?.trust
    }

    /// `CN=Datadog Customer Signing Root CA - staging`, the built-in staging anchor.
    /// SHA-256 of the DER: `0e469f3cecc9cd51fd64373879636540512d56e99eecd70361c78b98c47ea934`.
    /// Subject key identifier: `aa5e91e52cdb130d175eed1010a501c0ef45d60d`. Valid until 2036-11-16.
    /// Leaf and intermediate certificates rotate on the server and are never pinned.
    static let stagingRoot: Data = {
        let base64 =
            "MIIB0TCCAXigAwIBAgIUeuKLTmp+6/G7at2Gdr8kEvQXr+MwCgYIKoZIzj0EAwIwNTEzMDEGA1UEAxMqRGF0YWRvZyBDdXN0b21l" +
            "ciBTaWduaW5nIFJvb3QgQ0EgLSBzdGFnaW5nMB4XDTI2MTExOTIzNTYzOVoXDTM2MTExNjIzNTcwOVowNTEzMDEGA1UEAxMqRGF0" +
            "YWRvZyBDdXN0b21lciBTaWduaW5nIFJvb3QgQ0EgLSBzdGFnaW5nMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEnqgqgmas0ot4" +
            "6nCUq418zkd+SCG5EzGmtxKAFSAT4rGTtmylNee/9Asw5nKeV5eLN5Ki7zZ/3wBgIBL/owvov6NmMGQwDgYDVR0PAQH/BAQDAgEG" +
            "MBIGA1UdEwEB/wQIMAYBAf8CAQIwHQYDVR0OBBYEFKpekeUs2xMNF17tEBClAcDvRdYNMB8GA1UdIwQYMBaAFKpekeUs2xMNF17t" +
            "EBClAcDvRdYNMAoGCCqGSM49BAMCA0cAMEQCIC6R3Cx6TgUbrKOr+jG2wvrbmNLt97tVUqEOne3nKrdtAiAXfSsjQefOVfiEFg+5" +
            "G3ksGZzZTkfOPxf0Zl1WOqmrgA=="
        // swiftlint:disable:next force_unwrapping
        return Data(base64Encoded: base64)!
    }()

    // MARK: - Entry points

    /// Verifies the chain of a response from `endpoint` with the built-in trust of its environment. An endpoint
    /// with no environment is `unsupported-site`.
    static func verifyChain(
        leaf: Data,
        intermediates: [Data],
        endpoint: URL?,
        issuedAt: UInt64,
        expiresAt: UInt64,
        now: TimeInterval
    ) -> Result<VerifiedChain, FlagsSigningRuleFailure> {
        guard let trust = trust(for: endpoint) else {
            return .failure(FlagsSigningRuleFailure(.unsupportedSite))
        }
        return verifyChain(leaf: leaf, intermediates: intermediates, trust: trust, issuedAt: issuedAt, expiresAt: expiresAt, now: now)
    }

    /// Verifies `leaf -> intermediates[0] -> ... -> intermediates[n-1] -> a root of trust` at the effective time
    /// `now`, for a proof valid from `issuedAt` to `expiresAt` (Unix seconds). The failure has the reason code and,
    /// when the SDK reports one, the rule code of the corpus.
    static func verifyChain(
        leaf: Data,
        intermediates: [Data],
        trust: Trust,
        issuedAt: UInt64,
        expiresAt: UInt64,
        now: TimeInterval
    ) -> Result<VerifiedChain, FlagsSigningRuleFailure> {
        do {
            guard !trust.roots.isEmpty else {
                throw FlagsSigningError.missingAnchor
            }
            // The v1 header limits: 1 to 3 intermediates and at most 4,096 bytes for each certificate.
            guard (1...maximumIntermediates).contains(intermediates.count) else {
                throw FlagsSigningRuleFailure(.invalidProof, "chain-count")
            }
            guard ([leaf] + intermediates).allSatisfy({ !$0.isEmpty && $0.count <= maximumCertificateSize }) else {
                throw FlagsSigningRuleFailure(.invalidProof, "certificate-size")
            }
            return .success(
                try checkChain(
                    leafDER: leaf,
                    intermediateDERs: intermediates,
                    roots: trust.roots,
                    expectedHost: trust.leafHost,
                    issuedAt: issuedAt,
                    expiresAt: expiresAt,
                    at: now
                )
            )
        } catch {
            return .failure(FlagsSigningRuleFailure(error: error) ?? FlagsSigningRuleFailure(.invalidCertificate))
        }
    }

    /// Verifies a raw `r || s` signature of the leaf of `chain` over `message`. `nil` when it is valid.
    static func verifyLeafSignature(_ signature: Data, message: Data, chain: VerifiedChain) -> FlagsSigningRuleFailure? {
        do {
            try verifyRawSignature(signature, message: message, key: chain.leafPublicKey)
            return nil
        } catch {
            return FlagsSigningRuleFailure(error: error) ?? FlagsSigningRuleFailure(.invalidSignature)
        }
    }

    // MARK: - Chain rules

    /// F16: a leaf never spans more than the issuance policy, as the edge checks before it signs.
    static func isAllowedLeafLifetime(notBefore: TimeInterval, notAfter: TimeInterval) -> Bool {
        notAfter - notBefore <= maximumLeafLifetime
    }

    /// The chain rules, in the corpus order: the certificate profiles, the chain links, the nameConstraints of
    /// each intermediate, the site host, the leaf lifetime, then the time rules. A root that issued the chain but
    /// is outside its validity window is `expired-proof`, as in the browser and Android.
    // swiftlint:disable:next function_parameter_count
    static func checkChain(
        leafDER: Data,
        intermediateDERs: [Data],
        roots: [Data],
        expectedHost: String,
        issuedAt: UInt64,
        expiresAt: UInt64,
        at seconds: TimeInterval
    ) throws -> VerifiedChain {
        let leaf = try FlagsSigningCertificate(der: leafDER, role: .leaf)
        let intermediates = try intermediateDERs.map { try FlagsSigningCertificate(der: $0, role: .intermediate) }
        // libdd-rc finds the leaf by its SKI, so no other certificate of the chain can have the same SKI.
        guard !intermediates.contains(where: { $0.subjectKeyID == leaf.subjectKeyID }) else {
            throw FlagsSigningError.invalidCertificate
        }
        // Path: leaf -> intermediate[0] -> ... -> intermediate[n-1] -> pinned root.
        var child = leaf
        for (index, intermediate) in intermediates.enumerated() {
            guard let pathLength = intermediate.pathLength, pathLength >= index else {
                throw FlagsSigningError.invalidCertificate
            }
            try verifyChild(child, parent: intermediate)
            child = intermediate
        }
        guard let last = intermediates.last else {
            throw FlagsSigningError.invalidProof
        }
        var anchor: Data?
        var issuerOutsideWindow = false
        var rootFailure: FlagsSigningRuleFailure?
        for data in roots {
            // The 4,096-byte limit applies to the pinned root too, and it is `invalid-proof` there as well.
            guard data.count <= maximumCertificateSize else {
                rootFailure = rootFailure ?? FlagsSigningRuleFailure(.invalidProof, "certificate-size")
                continue
            }
            let root: FlagsSigningCertificate
            do {
                root = try FlagsSigningCertificate(der: data, role: .anchor)
            } catch {
                // The rule failure of a root that the anchor rules reject, for example a root with nameConstraints.
                rootFailure = rootFailure ?? (error as? FlagsSigningRuleFailure)
                continue
            }
            guard root.pathLength.map({ $0 >= intermediates.count }) ?? true,
                (try? verifyChild(last, parent: root)) != nil
            else {
                continue
            }
            guard root.notBefore <= seconds, seconds < root.notAfter,
                Double(issuedAt) >= root.notBefore, Double(expiresAt) <= root.notAfter
            else {
                issuerOutsideWindow = true
                continue
            }
            guard root.subjectKeyID != leaf.subjectKeyID else {
                continue
            }
            anchor = data
            break
        }
        guard let anchor else {
            if !issuerOutsideWindow, let rootFailure {
                throw rootFailure
            }
            throw issuerOutsideWindow ? FlagsSigningError.expiredProof : FlagsSigningError.invalidCertificate
        }
        // Each name-constrained intermediate applies. Its permitted subtrees are a union.
        for subtrees in intermediates.compactMap(\.permittedSubtrees) {
            guard leaf.dnsNames.allSatisfy({ name in subtrees.contains { FlagsSigningCertificate.isInside(name, subtree: $0) } }) else {
                throw FlagsSigningRuleFailure(.invalidCertificate, "name-constraints-permitted")
            }
        }
        guard leaf.dnsNames.contains(expectedHost.lowercased()) else {
            throw FlagsSigningRuleFailure(.invalidCertificate, "leaf-site-host")
        }
        guard isAllowedLeafLifetime(notBefore: leaf.notBefore, notAfter: leaf.notAfter) else {
            throw FlagsSigningError.invalidCertificate
        }
        for certificate in [leaf] + intermediates {
            guard certificate.notBefore <= seconds, seconds < certificate.notAfter,
                Double(issuedAt) >= certificate.notBefore, Double(expiresAt) <= certificate.notAfter
            else {
                throw FlagsSigningError.expiredProof
            }
        }
        return VerifiedChain(leafPublicKey: leaf.publicKey, leafNotBefore: leaf.notBefore, anchor: anchor)
    }

    /// The link rules and the certificate signature of `child`, by the key of `parent`.
    static func verifyChild(_ child: FlagsSigningCertificate, parent: FlagsSigningCertificate) throws {
        try child.validateLink(to: parent)
        do {
            try verifyCertificateSignature(child.signature, bytes: child.tbs, key: parent.publicKey)
        } catch FlagsSigningError.invalidSignature {
            // A certificate that its issuer did not sign is a chain failure, as in the browser verifier.
            throw FlagsSigningError.invalidCertificate
        }
    }

    /// `ecdsa-with-SHA256` over the TBS certificate, with a DER `Ecdsa-Sig-Value`.
    static func verifyCertificateSignature(_ signature: Data, bytes: Data, key: Data) throws {
        try FlagsSigningCertificate.validateSignature(signature)
        guard let publicKey = try? P256.Signing.PublicKey(x963Representation: key),
            let parsed = try? P256.Signing.ECDSASignature(derRepresentation: signature),
            publicKey.isValidSignature(parsed, for: bytes)
        else {
            throw FlagsSigningError.invalidSignature
        }
    }

    // MARK: - Leaf signature

    /// The order of the P-256 group.
    private static let curveOrder: [UInt8] = [
        0xFF, 0xFF, 0xFF, 0xFF, 0x00, 0x00, 0x00, 0x00, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF,
        0xBC, 0xE6, 0xFA, 0xAD, 0xA7, 0x17, 0x9E, 0x84, 0xF3, 0xB9, 0xCA, 0xC2, 0xFC, 0x63, 0x25, 0x51
    ]

    /// `(n - 1) / 2`. A signature with a larger `s` is a high-S signature.
    private static let halfCurveOrder: [UInt8] = [
        0x7F, 0xFF, 0xFF, 0xFF, 0x80, 0x00, 0x00, 0x00, 0x7F, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF,
        0xDE, 0x73, 0x7D, 0x56, 0xD3, 0x8B, 0xCF, 0x42, 0x79, 0xDC, 0xE5, 0x61, 0x7E, 0x31, 0x92, 0xA8
    ]

    /// `ecdsa-p256-sha256` with a raw `r || s` signature (RFC 9421 section 3.3.4). `r` and `s` are in
    /// `[1, n - 1]`, and `s` is at most `(n - 1) / 2` (low-S). A high-S signature is a second encoding of the same
    /// signature, so the verifier rejects it.
    static func verifyRawSignature(_ signature: Data, message: Data, key: Data) throws {
        try checkRawSignatureEncoding(signature)
        guard let publicKey = try? P256.Signing.PublicKey(x963Representation: key),
            let parsed = try? P256.Signing.ECDSASignature(rawRepresentation: signature),
            publicKey.isValidSignature(parsed, for: message)
        else {
            throw FlagsSigningRuleFailure(.invalidSignature, "signature-mismatch")
        }
    }

    /// The checks before the signature math: the length, `r` and `s` in `[1, n - 1]`, and low-S.
    static func checkRawSignatureEncoding(_ signature: Data) throws {
        guard signature.count == 64 else {
            throw FlagsSigningRuleFailure(.invalidProof, "signature-length")
        }
        let bytes = [UInt8](signature)
        for half in [bytes[0..<32], bytes[32..<64]] {
            guard half.contains(where: { $0 != 0 }), half.lexicographicallyPrecedes(curveOrder) else {
                throw FlagsSigningRuleFailure(.invalidProof, "signature-encoding")
            }
        }
        guard !halfCurveOrder.lexicographicallyPrecedes(bytes[32..<64]) else {
            throw FlagsSigningRuleFailure(.invalidProof, "signature-high-s")
        }
    }
}
