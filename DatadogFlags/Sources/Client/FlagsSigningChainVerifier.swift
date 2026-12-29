/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import CryptoKit

/// The feature-flags-v1 certificate chain verifier of response signing: the "Chain and certificate rules" of `PROFILE.md`
/// in ffe-system-test-data, with the RC certificate profile. Nothing calls it yet. A later change connects it to the
/// flags fetch, with the RFC 9421 response verifier.
internal enum FlagsSigningChainVerifier {
    /// The pinned roots of an environment and its site. The expected leaf SAN host is `ff-cdn.` + the site.
    struct Trust: Equatable {
        let roots: [Data]
        let site: String

        var leafHost: String { "ff-cdn." + site.lowercased() }

        /// The anchor id of each root that parses, in pin order.
        var anchorIDs: [String] {
            roots.compactMap { try? FlagsSigningCertificate(der: $0) }.map { anchorID(of: $0.subjectPublicKeyInfo) }
        }
    }

    /// An environment that serves signed assignments: its assignment endpoint host and its trust.
    struct Environment {
        let endpointHost: String
        let trust: Trust
    }

    /// A leaf and its intermediates that chain to `anchor`, a pinned root.
    struct VerifiedChain: Equatable {
        /// The P-256 key of the leaf, the key input of the response signature check. It is a parsed key, so a
        /// malformed point fails here as `certificate-encoding`, not later as a signature mismatch.
        let leafPublicKey: P256.Signing.PublicKey
        let leafNotBefore: TimeInterval
        /// The DER of the root that anchors the chain.
        let anchor: Data
        /// The anchor id of `anchor`, for telemetry.
        let anchorID: String

        static func == (lhs: VerifiedChain, rhs: VerifiedChain) -> Bool {
            lhs.leafPublicKey.x963Representation == rhs.leafPublicKey.x963Representation
                && lhs.leafNotBefore == rhs.leafNotBefore && lhs.anchor == rhs.anchor && lhs.anchorID == rhs.anchorID
        }
    }

    /// libdd-rc `MAX_INTERMEDIATES`: the chain header has at most 6 entries, and a built path has at most 6
    /// intermediates.
    static let maximumIntermediates = 6
    static let maximumCertificateSize = FlagsSigningDER.maximumSize
    /// The longest leaf validity, `notAfter - notBefore`: 120 days and 5 minutes, as in the profile.
    static let maximumLeafLifetime: TimeInterval = 120 * 86_400 + 300

    /// The sites with Datadog flags endpoints that serve signed assignments, as in the browser SDK.
    static let signingSites = [
        "datad0g.com", "ap1.datadoghq.com", "ap2.datadoghq.com", "uk1.datadoghq.com", "datadoghq.eu",
        "us5.datadoghq.com", "us3.datadoghq.com", "datadoghq.com"
    ]
    /// The host prefixes of the flags endpoints of a site: the precompute host (the default) and the legacy host. They
    /// share the signing leaf of their DC.
    static let endpointPrefixes = ["compute.", "preview."]

    /// One entry for each Datadog flags endpoint that serves signed assignments, as in the browser SDK. Each one pins
    /// the Remote Config root R1. An environment can have more than one root, so a new root can be added before the
    /// old root is removed. A custom or proxy endpoint has no entry (fail closed).
    static let environments: [Environment] = signingSites.flatMap { site in
        endpointPrefixes.map { Environment(endpointHost: $0 + "ff-cdn." + site, trust: Trust(roots: [remoteConfigRootR1], site: site)) }
    }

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

    /// `CN=Attestation Root R1, O=Datadog Inc., OU=Remote Config`, the built-in anchor of every environment.
    /// SHA-256 of the DER: `dd6943ca4f8395eb7ea2cccae04cab3274db9b4b5808d66ad89665ea2a04c681`.
    /// Subject key identifier: `45165290ae19fe0ccb95f015e2921362d1bc26e6`. Valid until 2046-05-21.
    /// Leaf and intermediate certificates rotate on the server and are never pinned.
    static let remoteConfigRootR1: Data = {
        let base64 =
            "MIICADCCAaWgAwIBAgIUBk5sIl4XbuauwyNzh1hevGPnc/swCgYIKoZIzj0EAwIwTTEcMBoGA1UEAwwTQXR0ZXN0YXRpb24gUm9v" +
            "dCBSMTEVMBMGA1UECgwMRGF0YWRvZyBJbmMuMRYwFAYDVQQLDA1SZW1vdGUgQ29uZmlnMB4XDTI2MDUyNjA5MTUwOFoXDTQ2MDUy" +
            "MTA5MTUwOFowTTEcMBoGA1UEAwwTQXR0ZXN0YXRpb24gUm9vdCBSMTEVMBMGA1UECgwMRGF0YWRvZyBJbmMuMRYwFAYDVQQLDA1S" +
            "ZW1vdGUgQ29uZmlnMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEZIvKNQvhd0NlUA8NgBKaa20DZ6Pqf7s7uP8AJIxzihgIpAi5" +
            "G3v+t8+ecB58wWoiGwXbkgFW+ox5heVjBmoDXaNjMGEwHQYDVR0OBBYEFEUWUpCuGf4My5XwFeKSE2LRvCbmMB8GA1UdIwQYMBaA" +
            "FEUWUpCuGf4My5XwFeKSE2LRvCbmMA4GA1UdDwEB/wQEAwIBBjAPBgNVHRMBAf8EBTADAQH/MAoGCCqGSM49BAMCA0kAMEYCIQDz" +
            "DN/Aub8HLlbWQIYfwvdDKJBx7eCQjMvuQqOmFHOVcwIhAL6LmT+gT/cGnErlagI9JR7lCo3gpPBxZ4XCEI9QPRG6"
        // swiftlint:disable:next force_unwrapping
        return Data(base64Encoded: base64)!
    }()

    // MARK: - Signing request header

    /// The name of the request header that tells the server which profiles and anchors the client accepts.
    static let signingHeaderName = "x-dd-feature-flags-signing"
    /// The profile tag of this verifier.
    static let profile = "feature-flags-v1"

    /// The base64 SHA-256 of the DER SubjectPublicKeyInfo of a root, the HPKP `pin-sha256` form.
    static func anchorID(of subjectPublicKeyInfo: Data) -> String {
        Data(SHA256.hash(data: subjectPublicKeyInfo)).base64EncodedString()
    }

    /// The `x-dd-feature-flags-signing` value for `endpoint`: an RFC 9651 dictionary with the profile tags and the
    /// anchor id of each pinned root, in pin order. `nil` for an endpoint with no environment. The value is the same
    /// for every install of one build. It is a hint only, and is not a covered component of the response signature:
    /// the client verifies against its own pins, so a changed value can only cause a fail-closed result.
    static func signingHeaderValue(for endpoint: URL?) -> String? {
        trust(for: endpoint).flatMap { signingHeaderValue(for: $0) }
    }

    /// The `x-dd-feature-flags-signing` value for `trust`. `nil` when no root of `trust` parses, as on Android and
    /// the browser: the client then has no anchor to offer.
    static func signingHeaderValue(for trust: Trust) -> String? {
        let anchorIDs = trust.anchorIDs
        guard !anchorIDs.isEmpty else {
            return nil
        }
        let anchors = anchorIDs.map { ":\($0):" }.joined(separator: " ")
        return "profiles=(\"\(profile)\"), anchors=(\(anchors))"
    }

    // MARK: - Entry points

    /// Verifies the chain of a response from `endpoint` with the built-in trust of its environment. An endpoint
    /// with no environment is `unsupported-site`.
    static func verifyChain(
        leaf: Data,
        intermediates: [Data],
        endpoint: URL?,
        created: UInt64,
        expires: UInt64,
        now: TimeInterval
    ) -> Result<VerifiedChain, FlagsSigningRuleFailure> {
        guard let trust = trust(for: endpoint) else {
            return .failure(FlagsSigningRuleFailure(.unsupportedSite))
        }
        return verifyChain(leaf: leaf, intermediates: intermediates, trust: trust, created: created, expires: expires, now: now)
    }

    /// Verifies `leaf -> intermediates[0] -> ... -> intermediates[n-1] -> a root of trust` at the effective time
    /// `now`, for a proof valid from `created` to `expires` (Unix seconds, the RFC 9421 signature parameters). The
    /// failure has the corpus rule code of the first rule that failed, and its reason code.
    static func verifyChain(
        leaf: Data,
        intermediates: [Data],
        trust: Trust,
        created: UInt64,
        expires: UInt64,
        now: TimeInterval
    ) -> Result<VerifiedChain, FlagsSigningRuleFailure> {
        guard (1...maximumIntermediates).contains(intermediates.count) else {
            return .failure(FlagsSigningRuleFailure(.chainCount))
        }
        // A new root can come before the old root is removed. The first root that verifies the chain wins. Else the
        // result is the first failure that is not `chain-root`, and `chain-root` only when every root gives it, as on
        // Android. With several roots, that failure can come from a root that did not issue the chain.
        var failures: [FlagsSigningRuleFailure] = []
        for root in trust.roots {
            do {
                return .success(
                    try checkChain(
                        leafDER: leaf,
                        intermediateDERs: intermediates,
                        rootDER: root,
                        expectedHost: trust.leafHost,
                        created: created,
                        expires: expires,
                        at: now
                    )
                )
            } catch {
                failures.append((error as? FlagsSigningRuleFailure) ?? FlagsSigningRuleFailure(.certificateEncoding))
            }
        }
        guard let first = failures.first else {
            return .failure(FlagsSigningRuleFailure(.missingAnchor))
        }
        return .failure(failures.first { $0.rule != .chainRoot } ?? first)
    }

    // MARK: - Chain rules

    /// A leaf never spans more than the issuance policy, as the edge checks before it signs.
    static func isAllowedLeafLifetime(notBefore: TimeInterval, notAfter: TimeInterval) -> Bool {
        notAfter - notBefore <= maximumLeafLifetime
    }

    /// The chain rules under one pinned root, on the path that libdd-rc builds, in the order of the corpus reference
    /// verifier (`validate_chain`), so the first rule that fails gives the corpus rule code.
    ///
    /// libdd-rc caches each sent certificate by its SKI (a later one replaces an earlier one with the same SKI). From
    /// the leaf, it follows each AKI to the cached certificate with that SKI, until an AKI is the SKI of the pinned
    /// root. So the sent order does not matter. A certificate that is not on the path gets only the libdd-rc read
    /// (`cacheIdentifier(der:)`) and the SKI and AKI checks.
    // swiftlint:disable:next function_parameter_count
    static func checkChain(
        leafDER: Data,
        intermediateDERs: [Data],
        rootDER: Data,
        expectedHost: String,
        created: UInt64,
        expires: UInt64,
        at seconds: TimeInterval
    ) throws -> VerifiedChain {
        var leaf = try FlagsSigningCertificate(der: leafDER)
        try leaf.checkProfile(.leaf, index: 0)
        var root = try FlagsSigningCertificate(der: rootDER, anchor: true)
        var cache: [Data: Data] = [:]
        var undecoded: Error?
        for data in intermediateDERs where data != leafDER {
            // libdd-rc caches a byte-identical copy of the leaf as the leaf itself.
            do {
                if let identifier = try FlagsSigningCertificate.cacheIdentifier(der: data) {
                    cache[identifier] = data
                }
            } catch {
                // libdd-rc does not cache it. The path may need it: report it if no cached certificate has the next AKI.
                undecoded = undecoded ?? error
            }
        }
        let rootSKI = try root.rawSubjectKeyIdentifier()
        // libdd-rc selects the leaf by its SKI, so no cached certificate can have it.
        try signingCheck(leaf.subjectKeyID.map { cache[$0] == nil } ?? true, .keyIdentifier)
        var intermediates: [FlagsSigningCertificate] = []
        var onPath: Set<Data> = []
        var current = leaf
        while current.authorityKeyID != rootSKI {
            try signingCheck(intermediates.count < maximumIntermediates, .chainCount)
            guard let aki = current.authorityKeyID, let data = cache[aki] else {
                if let undecoded {
                    throw undecoded
                }
                throw FlagsSigningRuleFailure(.keyIdentifier)
            }
            var next = try FlagsSigningCertificate(der: data)
            try next.checkProfile(.intermediate, index: intermediates.count)
            intermediates.append(next)
            onPath.insert(data)
            current = next
        }
        try root.checkProfile(.anchor, index: intermediates.count)
        let path = [leaf] + intermediates + [root]
        for index in 1..<path.count {
            try checkLink(path[index - 1], issuer: path[index], isRoot: index == path.count - 1)
        }
        // The nameConstraints of each intermediate and of the pinned root apply to every certificate below it, as in
        // webpki: to each SAN entry and to the subject, a directoryName.
        for (index, issuer) in (intermediates + [root]).enumerated() {
            guard let constraints = issuer.nameConstraints else {
                continue
            }
            for (position, certificate) in ([leaf] + intermediates.prefix(index)).enumerated() {
                let names = try failing(.nameConstraintsPermitted) { try certificate.generalNames() } + [.directoryName]
                // webpki skips a malformed leaf dNSName, except under a dNSName subtree.
                if position == 0 && constraints.hasDNSSubtree {
                    try signingCheck(
                        names.allSatisfy {
                            if case let .dnsName(name) = $0 {
                                return FlagsSigningCertificate.isDNSName(name)
                            }
                            return true
                        },
                        .leafSAN
                    )
                }
                try signingCheck(names.allSatisfy(constraints.permits), .nameConstraintsPermitted)
            }
        }
        try signingCheck(try hasSiteHost(leaf, expectedHost.lowercased()), .leafSiteHost)
        try signingCheck(isAllowedLeafLifetime(notBefore: leaf.notBefore, notAfter: leaf.notAfter), .leafLifetime)
        // webpki does not check the validity of the pinned root. RFC 5280 section 4.1.2.5: the validity includes
        // notAfter.
        for certificate in path.dropLast() {
            try signingCheck(
                certificate.notBefore <= seconds && seconds <= certificate.notAfter
                    && Double(created) >= certificate.notBefore && Double(expires) <= certificate.notAfter,
                .certificateTime
            )
        }
        // libdd-rc parses every sent entry before it builds the path, and a parse error rejects the whole cert push.
        // So an entry that is not on the path, or that a later entry replaced, must pass the libdd-rc read and have an
        // SKI and an AKI keyIdentifier. A read failure throws its own rule code.
        for data in intermediateDERs where !onPath.contains(data) {
            try signingCheck(try FlagsSigningCertificate.cacheIdentifier(der: data) != nil, .keyIdentifier)
        }
        try signingCheck(path.allSatisfy { FlagsSigningCertificate.isValidSerial($0.serial) }, .certificateSerial)
        // The leaf point must be on the curve. The issuer points are checked by the link signatures.
        guard let leafPublicKey = try? P256.Signing.PublicKey(x963Representation: leaf.publicKey) else {
            throw FlagsSigningRuleFailure(.certificateEncoding)
        }
        return VerifiedChain(
            leafPublicKey: leafPublicKey,
            leafNotBefore: leaf.notBefore,
            anchor: rootDER,
            anchorID: anchorID(of: root.subjectPublicKeyInfo)
        )
    }

    /// True if a leaf SAN dNSName equals `host`. As in webpki, the entries are read in order until that one, and an
    /// entry of an unknown type before it is a reject. Unlike webpki, a wildcard entry does not match (an SDK rule).
    static func hasSiteHost(_ leaf: FlagsSigningCertificate, _ host: String) throws -> Bool {
        for entry in leaf.subjectAltNames ?? [] {
            if try failing(.leafSiteHost, { try FlagsSigningCertificate.GeneralName(entry) }) == .dnsName(host) {
                return true
            }
        }
        return false
    }

    /// The result of `body`, or the failure of `rule` when it throws.
    private static func failing<T>(_ rule: FlagsSigningRule, _ body: () throws -> T) throws -> T {
        do {
            return try body()
        } catch {
            throw FlagsSigningRuleFailure(rule)
        }
    }

    /// The link rules of `child` and its issuer: the certificate signature and the names. The path follows the key
    /// identifiers, so they match. A signature or name failure at the pinned root is `chain-root`. libdd-rc does not
    /// require that the validity periods nest.
    static func checkLink(_ child: FlagsSigningCertificate, issuer: FlagsSigningCertificate, isRoot: Bool) throws {
        try signingCheck(isSigned(child, by: issuer.publicKey), isRoot ? .chainRoot : .chainLink)
        try signingCheck(child.issuer == issuer.subject, isRoot ? .chainRoot : .chainName)
    }

    /// `ecdsa-with-SHA256` over the TBS certificate of `child`, with a strict DER `Ecdsa-Sig-Value`.
    static func isSigned(_ child: FlagsSigningCertificate, by key: Data) -> Bool {
        guard FlagsSigningCertificate.isStrictSignature(child.signature),
            let publicKey = try? P256.Signing.PublicKey(x963Representation: key),
            let signature = try? P256.Signing.ECDSASignature(derRepresentation: child.signature)
        else {
            return false
        }
        return publicKey.isValidSignature(signature, for: child.tbs)
    }
}
