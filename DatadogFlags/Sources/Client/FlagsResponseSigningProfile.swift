/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import CryptoKit

/// A signing rejection. `reason` is the public reason code. `rule` is the rule code of the shared corpus
/// (`rejection_reason`), for the debug log and the tests.
internal struct FlagsSigningRuleFailure: Error, Equatable {
    let reason: FlagsSigningError
    let rule: String

    init(_ reason: FlagsSigningError, _ rule: String) {
        self.reason = reason
        self.rule = rule
    }
}

extension FlagsSigningError {
    /// The public reason code of a signing error, or `nil` for another error.
    static func reason(of error: Error) -> FlagsSigningError? {
        (error as? FlagsSigningError) ?? (error as? FlagsSigningRuleFailure)?.reason
    }
}

/// Response signing v1: the FFE profile of RFC 9421 HTTP Message Signatures. See `PROFILE.md` in ffe-system-test-data.
/// The chain rules, the time rules and the client state are shared code.
extension FlagsResponseVerifier {
    typealias StructuredFields = FlagsStructuredFields

    static let signatureLabel = "ffe"
    static let signatureTag = "datadog.feature-flags.precomputed-assignments.v1"
    static let signatureAlgorithm = "ecdsa-p256-sha256"
    static let acceptSignatureHeader = "accept-signature"
    static let requestDigestHeader = "content-digest"
    /// The digest of the response body after content decoding, in the RFC 9530 syntax.
    static let responseDigestHeader = prefix + "content-digest"
    static let certificateHeader = prefix + "signing-certificate"
    static let chainHeader = prefix + "signing-chain"
    static let minimumNotBeforeHeader = prefix + "minimum-leaf-not-before"
    /// The request hint of the profiles and the pinned roots of this build. It is not a covered component.
    static let signingHintHeader = "x-dd-feature-flags-signing"
    static let signingProfiles = ["ffe-v1"]

    /// A covered component: a name, and `request` for the `;req` parameter.
    struct SignatureComponent: Hashable {
        let name: String
        let request: Bool

        init(_ name: String, request: Bool = false) {
            self.name = name
            self.request = request
        }

        /// The component identifier in the signature base, for example `"@method";req`.
        var identifier: String {
            StructuredFields.serialize(item: item)
        }

        var item: StructuredFields.Item {
            StructuredFields.Item(value: .string(name), parameters: request ? [("req", .boolean(true))] : [])
        }
    }

    /// Rule 1: the required set. The profile fixes it, and the SDK asks for it in `Accept-Signature`.
    static let requiredComponents: [SignatureComponent] = [
        .init("@status"), .init("content-type"), .init(responseDigestHeader), .init(certificateHeader), .init(chainHeader),
        .init("@method", request: true), .init("@authority", request: true), .init("@path", request: true),
        .init("@query", request: true), .init(requestDigestHeader, request: true), .init("dd-client-token", request: true)
    ]

    /// Rule 6: the only signature parameters.
    static let signatureParameters: Set<String> = ["created", "expires", "nonce", "keyid", "alg", "tag"]

    /// Rule 2: the request components (`;req`).
    static let requestDerivedComponents: Set<String> = ["@method", "@authority", "@path", "@query"]
    static let requestHeaders: [String] = [
        requestDigestHeader, "dd-client-token", "authorization", "content-type", "dd-application-id",
        "dd-assignment-token", "dd-service", "x-rkyv", "x-dd-feature-flags-capabilities"
    ]
    /// Rule 2: the response components.
    static let responseComponents: Set<String> = [
        "@status", "content-type", responseDigestHeader, certificateHeader, chainHeader, minimumNotBeforeHeader,
        flagSelectionIgnoredHeader
    ]

    static func isAllowed(_ component: SignatureComponent) -> Bool {
        component.request
            ? requestDerivedComponents.contains(component.name) || requestHeaders.contains(component.name)
            : responseComponents.contains(component.name)
    }

    /// The `Accept-Signature` value of a signed request.
    static func acceptSignature(nonce: String) -> String {
        signatureLabel + "=" + StructuredFields.serialize(
            innerList: requiredComponents.map(\.item),
            parameters: [("nonce", .string(nonce)), ("tag", .string(signatureTag)), ("alg", .string(signatureAlgorithm))]
        )
    }

    /// The `x-dd-feature-flags-signing` value, an RFC 9651 dictionary: `profiles=("ffe-v1"), anchors=(:<base64>:)`. `anchors` has
    /// one `anchorID` for each pinned root, in pin order. The value is the same for every install of one build.
    /// `nil` when no root has an anchor id, so the SDK does not send the header.
    static func signingHintHeaderValue(roots: [Data]) -> String? {
        guard let anchors = anchorsValue(roots: roots) else {
            return nil
        }
        let profiles = StructuredFields.serialize(
            innerList: signingProfiles.map { StructuredFields.Item(value: .string($0), parameters: []) },
            parameters: []
        )
        return "profiles=" + profiles + ", anchors=" + anchors
    }

    /// The `anchors` member of `x-dd-feature-flags-signing`, an inner list of byte sequences. It also goes to telemetry.
    static func anchorsValue(roots: [Data]) -> String? {
        let anchors = roots.compactMap(anchorID)
        guard !anchors.isEmpty else {
            return nil
        }
        return StructuredFields.serialize(
            innerList: anchors.map { StructuredFields.Item(value: .bytes($0), parameters: []) },
            parameters: []
        )
    }

    /// The SHA-256 of the DER SubjectPublicKeyInfo of a root, the HPKP `pin-sha256` form. `nil` when the DER is not
    /// a certificate.
    static func anchorID(_ rootDER: Data) -> Data? {
        guard let outer = try? FlagsSigningDER.parse(rootDER), outer.tag == 48, outer.children.count == 3 else {
            return nil
        }
        let fields = outer.children[0].children
        guard outer.children[0].tag == 48, fields.count >= 7, fields[0].tag == 0xA0, fields[6].tag == 48 else {
            return nil
        }
        return digest(fields[6].raw)
    }

    /// `sha-256=:<base64>:`, the RFC 9530 syntax.
    static func contentDigest(_ body: Data) -> String {
        "sha-256=" + StructuredFields.serialize(bareItem: .bytes(digest(body)))
    }

    // MARK: - Request

    func prepareSigned(_ original: URLRequest) throws -> URLRequest {
        var request = original
        for name in Self.requestHeaders where name != Self.requestDigestHeader {
            if let value = request.value(forHTTPHeaderField: name) {
                request.setValue(Self.trimmed(value), forHTTPHeaderField: name)
            }
        }
        let nonce = try Self.randomNonce()
        request.setValue(Self.acceptSignature(nonce: nonce), forHTTPHeaderField: "Accept-Signature")
        // The SDK does not compress the request body, so this is the digest of the bytes on the wire.
        request.setValue(Self.contentDigest(request.httpBody ?? Data()), forHTTPHeaderField: "Content-Digest")
        _ = try Self.signedRequest(request)
        // Not a covered component: the SDK verifies against its own pins, so a changed hint can only fail closed.
        if let hint = Self.signingHintHeaderValue(roots: configuration.roots(for: request.url)) {
            request.setValue(hint, forHTTPHeaderField: Self.signingHintHeader)
        }
        return request
    }

    /// What the SDK asked for in its own request copy.
    struct SignedRequest {
        let nonce: String
        /// The components of the SDK's `Accept-Signature` (rule 1).
        let required: [SignatureComponent]
        /// The request headers of the allowed set that the SDK sent (rule 3).
        let sentHeaders: [String]
    }

    /// Step 1: checks the SDK's own request copy. Every failure is `unsupported-request`.
    static func signedRequest(_ request: URLRequest) throws -> SignedRequest {
        func fail(_ rule: String) -> FlagsSigningRuleFailure { FlagsSigningRuleFailure(.unsupportedRequest, rule) }
        guard request.httpMethod == "POST", let url = request.url,
            let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
            parts.scheme?.lowercased() == "https", parts.user == nil, parts.password == nil, parts.fragment == nil,
            parts.host.map({ !$0.isEmpty }) == true,
            (request.httpBody?.count ?? 0) <= 1_024 * 1_024
        else {
            throw fail("request-shape")
        }
        // Rule 5 for the request: `URLRequest` joins repeated lines with ",", so a comma is a repeated line.
        var sentHeaders: [String] = []
        for name in requestHeaders where name != requestDigestHeader {
            guard let value = request.value(forHTTPHeaderField: name) else {
                continue
            }
            guard isPrintableASCII(value) else {
                throw fail("request-header-not-ascii")
            }
            guard name == "x-dd-feature-flags-capabilities" || !value.contains(",") else {
                throw fail("combined-semantic-header")
            }
            sentHeaders.append(name)
        }
        guard let token = request.value(forHTTPHeaderField: "dd-client-token"), !trimmed(token).isEmpty else {
            throw fail("request-shape")
        }
        guard let accept = request.value(forHTTPHeaderField: acceptSignatureHeader),
            let dictionary = try? StructuredFields.parseDictionary(accept),
            dictionary.count == 1, dictionary[0].key == signatureLabel,
            case let .innerList(items, parameters) = dictionary[0].member,
            // Rule 1: the profile fixes the required set. The SDK sends exactly that set, each component once.
            let required = try? components(items), required.count == requiredComponents.count,
            Set(required) == Set(requiredComponents),
            Set(parameters.map(\.key)).count == parameters.count, parameters.count == 3,
            case .string(let nonce)? = parameter("nonce", parameters), isLowercaseHex(nonce, count: 32),
            parameter("tag", parameters) == .string(signatureTag), parameter("alg", parameters) == .string(signatureAlgorithm)
        else {
            throw fail("accept-signature")
        }
        guard let digestValue = request.value(forHTTPHeaderField: requestDigestHeader),
            let sent = try? sha256Digest(digestValue), sent == digest(request.httpBody ?? Data())
        else {
            throw fail("request-digest")
        }
        sentHeaders.insert(requestDigestHeader, at: 0)
        return SignedRequest(nonce: nonce, required: required, sentHeaders: sentHeaders)
    }

    // MARK: - Response

    /// Steps 2 to 7: everything that the verifier reads from the response, and the signature base.
    struct SignedProof {
        let created: UInt64
        let expires: UInt64
        let leafDER: Data
        let intermediateDERs: [Data]
        let signature: Data
        let responseDigest: String
        /// The exact signature base. Never log it: it contains the client token in clear text.
        let signatureBase: String
        /// Rule 4: the act-on headers that the signature covers, with their values.
        let verifiedResponseHeaders: [(name: String, value: String?)]
        let minimumNotBefore: UInt64?
    }

    func verify(request: URLRequest, response: HTTPURLResponse, body: Data, now: Date) throws
        -> FlagsResponseVerification {
        let sent = try Self.signedRequest(request)
        guard body.count <= Self.maximumResponseBytes else {
            throw FlagsSigningError.responseTooLarge
        }
        let roots = configuration.roots(for: request.url)
        guard !roots.isEmpty, let expectedHost = configuration.signingHost(for: request.url) else {
            throw FlagsSigningError.missingAnchor
        }
        let proof = try Self.signedProof(request: request, sent: sent, response: response)
        // Step 8: rule 9, the v1 time rules.
        let clock = proofClock(roots: roots, now: now)
        do {
            try Self.checkProofTime(issuedAt: proof.created, expiresAt: proof.expires, at: clock.seconds)
        } catch {
            throw FlagsSigningRuleFailure(.expiredProof, "response-time")
        }
        // Step 9: rule 8, the v1 chain rules. Step 11: rule 11, the signature over the signature base.
        let chain = try checkChainAndSignature(
            leafDER: proof.leafDER,
            intermediateDERs: proof.intermediateDERs,
            roots: roots,
            expectedHost: expectedHost,
            issuedAt: proof.created,
            expiresAt: proof.expires,
            at: clock.seconds,
            message: Data(proof.signatureBase.utf8),
            signature: proof.signature
        ) {
            // Step 10: rule 12. The SDK parses the same bytes that it hashed, after every check.
            guard let responseDigest = try? Self.sha256Digest(proof.responseDigest) else {
                throw FlagsSigningRuleFailure(.invalidProof, "response-digest-syntax")
            }
            guard responseDigest == Self.digest(body) else {
                throw FlagsSigningRuleFailure(.invalidSignature, "response-digest")
            }
        }
        // Rule 10: the v1 leaf floor and high-water mark, with `created` in place of `issued-at`.
        return try admit(
            chain: chain,
            issuedAt: proof.created,
            expiresAt: proof.expires,
            clock: clock,
            responseHeaders: proof.verifiedResponseHeaders,
            minimumNotBefore: proof.minimumNotBefore
        )
    }

    // swiftlint:disable:next function_body_length cyclomatic_complexity
    static func signedProof(request: URLRequest, sent: SignedRequest, response: HTTPURLResponse) throws -> SignedProof {
        func fail(_ rule: String, _ reason: FlagsSigningError = .invalidProof) -> FlagsSigningRuleFailure {
            FlagsSigningRuleFailure(reason, rule)
        }
        // Step 2.
        guard response.statusCode == 200 else {
            throw fail("response-status")
        }
        // Step 3: the proof headers. Other labels are ignored (rule 7), but a syntax error in any line rejects.
        let inputMembers: [StructuredFields.Member]
        let signatureMembers: [StructuredFields.Member]
        do {
            inputMembers = try labelMembers(response, "signature-input")
        } catch {
            throw fail("signature-input-syntax")
        }
        do {
            signatureMembers = try labelMembers(response, "signature")
        } catch {
            throw fail("signature-syntax")
        }
        var inputs: [(items: [StructuredFields.Item], parameters: StructuredFields.Parameters)] = []
        for member in inputMembers {
            guard case let .innerList(items, parameters) = member,
                items.allSatisfy(isStringItem),
                hasUniqueKeys(parameters), items.allSatisfy({ hasUniqueKeys($0.parameters) })
            else {
                throw fail("signature-input-syntax")
            }
            inputs.append((items, parameters))
        }
        var signatures: [Data] = []
        for member in signatureMembers {
            guard case let .item(item) = member, case let .bytes(bytes) = item.value, item.parameters.isEmpty else {
                throw fail("signature-syntax")
            }
            signatures.append(bytes)
        }
        let certificateValues = headerValues(response, certificateHeader)
        let chainValues = headerValues(response, chainHeader)
        let digestValues = headerValues(response, responseDigestHeader)
        guard let input = inputs.first, let signature = signatures.first,
            let certificateValue = certificateValues.first, let chainValue = chainValues.first,
            let digestValue = digestValues.first
        else {
            throw fail("missing-proof", .missingProof)
        }
        // `HTTPURLResponse` joins repeated lines with ", ", so a repeated proof header usually arrives as one value.
        // Then a later step rejects it: `certificate-base64`, `chain-encoding` or `combined-response-header`.
        guard inputs.count == 1, signatures.count == 1,
            [certificateValues, chainValues, digestValues].allSatisfy({ $0.count == 1 })
        else {
            throw fail("duplicate-proof")
        }
        // Step 4: the covered components (rules 1, 2 and 3).
        var covered: [SignatureComponent] = []
        for item in input.items {
            guard case let .string(name) = item.value,
                item.parameters.allSatisfy({ $0.key == "req" && $0.value == .boolean(true) })
            else {
                throw fail("component-not-allowed")
            }
            let component = SignatureComponent(name, request: !item.parameters.isEmpty)
            guard isAllowed(component) else {
                throw fail("component-not-allowed")
            }
            covered.append(component)
        }
        guard Set(covered).count == covered.count else {
            throw fail("component-duplicate")
        }
        // Rule 1: check against the profile list, not only against the list that the SDK sent.
        guard requiredComponents.allSatisfy(covered.contains), sent.required.allSatisfy(covered.contains) else {
            throw fail("required-component-missing")
        }
        guard sent.sentHeaders.allSatisfy({ covered.contains(SignatureComponent($0, request: true)) }) else {
            throw fail("request-header-not-covered")
        }
        // Step 5: rule 6.
        let parameters = input.parameters
        guard parameter("alg", parameters) == .string(signatureAlgorithm) else {
            throw fail("parameter-alg")
        }
        guard parameter("tag", parameters) == .string(signatureTag) else {
            throw fail("parameter-tag")
        }
        guard parameter("nonce", parameters) == .string(sent.nonce) else {
            throw fail("parameter-nonce")
        }
        guard case .string(let keyID)? = parameter("keyid", parameters), isLowercaseHex(keyID, count: 64) else {
            throw fail("parameter-keyid")
        }
        guard case .integer(let created)? = parameter("created", parameters), created >= 0 else {
            throw fail("parameter-created")
        }
        guard case .integer(let expires)? = parameter("expires", parameters), expires >= 0 else {
            throw fail("parameter-expires")
        }
        guard parameters.allSatisfy({ signatureParameters.contains($0.key) }) else {
            throw fail("parameter-unknown")
        }
        // Step 6: the certificate headers.
        let leafDER = try certificate(trimmed(certificateValue))
        let intermediateDERs = try signingChain(trimmed(chainValue))
        guard keyID == hex(digest(leafDER)) else {
            throw fail("parameter-keyid")
        }
        // Step 7: the component values (rule 5) and the signature base (RFC 9421 section 2.5).
        var lines: [String] = []
        var verifiedResponseHeaders: [(name: String, value: String?)] = []
        var minimumNotBefore: UInt64?
        for component in covered {
            let value: String
            if component.request {
                guard let requestValue = try requestComponentValue(component.name, request) else {
                    throw fail("covered-component-absent")
                }
                value = requestValue
            } else if component.name == "@status" {
                value = String(response.statusCode)
            } else {
                let values = headerValues(response, component.name)
                guard let first = values.first else {
                    throw fail("covered-component-absent")
                }
                guard values.count == 1 else {
                    throw fail("multiple-field-lines")
                }
                // `HTTPURLResponse` joins repeated lines with ", ", so two field lines also fail here.
                guard component.name == chainHeader || !first.contains(",") else {
                    throw fail("combined-response-header")
                }
                value = trimmed(first)
                guard isPrintableASCII(value) else {
                    throw fail("header-value-not-ascii")
                }
                if component.name == flagSelectionIgnoredHeader {
                    verifiedResponseHeaders.append((component.name, value))
                } else if component.name == minimumNotBeforeHeader {
                    verifiedResponseHeaders.append((component.name, value))
                    minimumNotBefore = try seconds(value)
                }
            }
            lines.append(component.identifier + ": " + value)
        }
        lines.append(
            "\"@signature-params\": " + StructuredFields.serialize(innerList: input.items, parameters: parameters)
        )
        return SignedProof(
            created: UInt64(created),
            expires: UInt64(expires),
            leafDER: leafDER,
            intermediateDERs: intermediateDERs,
            signature: signature,
            responseDigest: trimmed(digestValue),
            signatureBase: lines.joined(separator: "\n"),
            verifiedResponseHeaders: verifiedResponseHeaders,
            minimumNotBefore: minimumNotBefore
        )
    }

    /// The value of a request component from the SDK's own request copy, or `nil` when the header is absent.
    private static func requestComponentValue(_ name: String, _ request: URLRequest) throws -> String? {
        guard let url = request.url, let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw FlagsSigningRuleFailure(.unsupportedRequest, "request-shape")
        }
        switch name {
        case "@method":
            return request.httpMethod
        case "@authority":
            guard let scheme = parts.scheme?.lowercased(), var host = parts.host?.lowercased() else {
                throw FlagsSigningRuleFailure(.unsupportedRequest, "request-shape")
            }
            if host.contains(":"), !host.hasPrefix("[") { host = "[\(host)]" }
            // The authority omits the default port of the scheme, as in v1.
            if let port = parts.port, port != defaultPort(scheme) { host += ":\(port)" }
            return host
        case "@path":
            return parts.percentEncodedPath.isEmpty ? "/" : parts.percentEncodedPath
        case "@query":
            // RFC 9421 section 2.2.7: "?" alone when the query is empty or absent.
            return "?" + (parts.percentEncodedQuery ?? "")
        default:
            return request.value(forHTTPHeaderField: name).map(trimmed)
        }
    }

    /// The members with the label `ffe` of every line of a dictionary header. Throws a syntax error.
    private static func labelMembers(_ response: HTTPURLResponse, _ name: String) throws -> [StructuredFields.Member] {
        try headerValues(response, name).flatMap { value in
            try StructuredFields.parseDictionary(value).filter { $0.key == signatureLabel }.map(\.member)
        }
    }

    /// Every value of a response header, in any letter case.
    private static func headerValues(_ response: HTTPURLResponse, _ name: String) -> [String] {
        response.allHeaderFields.compactMap { key, value -> String? in
            (key as? String)?.lowercased() == name ? value as? String : nil
        }
    }

    /// One `sha-256` member with a 32-byte byte sequence and no parameters.
    private static func sha256Digest(_ value: String) throws -> Data {
        let dictionary = try StructuredFields.parseDictionary(value)
        guard dictionary.count == 1, dictionary[0].key == "sha-256", case let .item(item) = dictionary[0].member,
            case let .bytes(bytes) = item.value, bytes.count == 32, item.parameters.isEmpty
        else {
            throw StructuredFields.SyntaxError()
        }
        return bytes
    }

    private static func certificate(_ value: String) throws -> Data {
        guard value.utf8.count <= 4 * ((4_096 + 2) / 3) else {
            throw FlagsSigningRuleFailure(.invalidProof, "certificate-size")
        }
        guard let decoded = Data(base64Encoded: value), !decoded.isEmpty, decoded.base64EncodedString() == value else {
            throw FlagsSigningRuleFailure(.invalidProof, "certificate-base64")
        }
        guard decoded.count <= 4_096 else {
            throw FlagsSigningRuleFailure(.invalidProof, "certificate-size")
        }
        return decoded
    }

    /// The v1 chain header rules: 1 to 3 standard base64 DER entries joined by "," with no spaces.
    private static func signingChain(_ value: String) throws -> [Data] {
        let entries = value.split(separator: ",", omittingEmptySubsequences: false)
        guard value.utf8.count <= maximumIntermediates * 5_465 - 1, (1...maximumIntermediates).contains(entries.count) else {
            throw FlagsSigningRuleFailure(.invalidProof, "chain-count")
        }
        return try entries.map { entry in
            guard let decoded = Data(base64Encoded: String(entry)), !decoded.isEmpty,
                decoded.base64EncodedString() == entry
            else {
                throw FlagsSigningRuleFailure(.invalidProof, "chain-encoding")
            }
            guard decoded.count <= 4_096 else {
                throw FlagsSigningRuleFailure(.invalidProof, "certificate-size")
            }
            return decoded
        }
    }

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

    /// Rule 11: `ecdsa-p256-sha256` with a raw `r || s` signature (RFC 9421 section 3.3.4). `r` and `s` are in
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

    /// The rule 11 checks before the signature math: the length, `r` and `s` in `[1, n - 1]`, and low-S.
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

    // MARK: - Helpers

    private static func components(_ items: [StructuredFields.Item]) throws -> [SignatureComponent] {
        try items.map { item in
            guard case let .string(name) = item.value,
                item.parameters.allSatisfy({ $0.key == "req" && $0.value == .boolean(true) }), item.parameters.count <= 1
            else {
                throw StructuredFields.SyntaxError()
            }
            return SignatureComponent(name, request: !item.parameters.isEmpty)
        }
    }

    private static func parameter(_ key: String, _ parameters: StructuredFields.Parameters) -> StructuredFields.BareItem? {
        parameters.first { $0.key == key }?.value
    }

    private static func isStringItem(_ item: StructuredFields.Item) -> Bool {
        guard case .string = item.value else {
            return false
        }
        return true
    }

    private static func hasUniqueKeys(_ parameters: StructuredFields.Parameters) -> Bool {
        Set(parameters.map(\.key)).count == parameters.count
    }

    private static func isLowercaseHex(_ value: String, count: Int) -> Bool {
        value.utf8.count == count && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    /// Rule 5: every character is in 0x20 to 0x7E.
    private static func isPrintableASCII(_ value: String) -> Bool {
        value.unicodeScalars.allSatisfy { (0x20...0x7E).contains($0.value) }
    }

    /// RFC 9421 section 2.1: leading and trailing spaces and tabs are removed.
    static func trimmed(_ value: String) -> String {
        value.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
    }
}
