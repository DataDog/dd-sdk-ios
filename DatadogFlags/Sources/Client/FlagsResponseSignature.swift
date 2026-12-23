/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import CryptoKit
import Security
import DatadogInternal

/// Response signing v1: the FFE profile of RFC 9421 HTTP Message Signatures. See `PROFILE.md` in ffe-system-test-data.
///
/// This verifies that the leaf key signed an assignment response: the request and response headers, the
/// signature base, the body digest, the `created` and `expires` times and the ECDSA P-256 signature.
/// It does not read certificates. The caller verifies the certificate chain and gives the leaf public key.
internal enum FlagsResponseSignature {
    typealias StructuredFields = FlagsStructuredFields

    /// The shared kebab-case reason codes that this verifier returns.
    enum Reason: String {
        case unsupportedRequest = "unsupported-request"
        case missingProof = "missing-proof"
        case invalidProof = "invalid-proof"
        case responseTooLarge = "response-too-large"
        case invalidSignature = "invalid-signature"
        case expiredProof = "expired-proof"
    }

    /// A rejection. `reason` is the shared reason code. `rule` is the rule code of the shared corpus (`rejection_reason`).
    struct Failure: Error, Equatable {
        let reason: Reason
        let rule: String

        init(_ reason: Reason, _ rule: String) {
            self.reason = reason
            self.rule = rule
        }
    }

    static let prefix = "x-datadog-feature-flags-"
    static let maximumResponseBytes = 2 * 1_024 * 1_024
    static let maximumIntermediates = FlagsSigningChainVerifier.maximumIntermediates
    static let signatureLabel = "feature-flags"
    static let signatureTag = "datadog.feature-flags.precomputed-assignments.v1"
    static let signatureAlgorithm = "ecdsa-p256-sha256"
    static let acceptSignatureHeader = "accept-signature"
    static let requestDigestHeader = "content-digest"
    /// The digest of the response body after content decoding, in the RFC 9530 syntax.
    static let responseDigestHeader = prefix + "content-digest"
    static let certificateHeader = prefix + "signing-certificate"
    static let chainHeader = prefix + "signing-chain"
    static let minimumNotBeforeHeader = prefix + "minimum-leaf-not-before"
    static let flagSelectionIgnoredHeader = "dd-flag-selection-ignored"

    /// A covered component: a name, and `request` for the `;req` parameter.
    struct Component: Hashable {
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
    static let requiredComponents: [Component] = [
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

    static func isAllowed(_ component: Component) -> Bool {
        component.request
            ? requestDerivedComponents.contains(component.name) || requestHeaders.contains(component.name)
            : responseComponents.contains(component.name)
    }

    // MARK: - Entry points

    /// What `checkResponse` read from a response: the parsed proof, the signature base and the certificate bytes.
    struct Proof {
        let created: UInt64
        let expires: UInt64
        /// The `keyid` parameter: the lowercase hex SHA-256 of `leafDER`.
        let keyID: String
        /// The DER of the leaf and the intermediates, as the headers give them. The verifier does not parse them.
        let leafDER: Data
        let intermediateDERs: [Data]
        /// The raw `r || s` signature.
        let signature: Data
        let responseDigest: String
        /// The exact signature base. Never log it: it contains the client token in clear text.
        let signatureBase: String
        /// Rule 4: the act-on response headers that the signature covers, with their values.
        let verifiedResponseHeaders: [(name: String, value: String)]
        let minimumNotBefore: UInt64?
    }

    /// Entry point 1, the steps before the certificate chain. Checks a response to `request`, the SDK's own copy of the
    /// signed request, and throws a `Failure` with the reason and the rule code of the corpus.
    ///
    /// Steps 1 to 8 run in the order of the shared corpus: the request copy, the body size (`response-too-large`,
    /// after the request copy and before the proof), the proof headers and the signature base, then the `created`
    /// and `expires` times at `now`. `now` is the time of the time rules.
    /// The caller can raise it to a clock floor.
    ///
    /// The caller then verifies the certificate chain of `Proof.leafDER` and `Proof.intermediateDERs` (step 9), and
    /// calls `verifySignature(_:body:leafPublicKey:)` with the leaf key.
    static func checkResponse(request: URLRequest, response: HTTPURLResponse, body: Data, now: Date) throws -> Proof {
        let sent = try signedRequest(request)
        guard body.count <= maximumResponseBytes else {
            throw Failure(.responseTooLarge, "response-too-large")
        }
        let proof = try signedProof(request: request, sent: sent, response: response)
        try checkTime(created: proof.created, expires: proof.expires, at: now.timeIntervalSince1970)
        return proof
    }

    /// Entry point 2, the steps after the certificate chain: the body digest (step 10, rule 12), then the encoding of
    /// the signature and the signature over the signature base (step 11, rule 11). `leafPublicKey` must be the key
    /// of `proof.leafDER`, as the chain verifier parsed it. It is a parsed key, so a caller cannot give a malformed
    /// point that would fail as `signature-mismatch`. `body` is the same bytes that the caller gave to
    /// `checkResponse`. `Proof` holds only what the headers give, so the caller gives the body again for step 10.
    static func verifySignature(_ proof: Proof, body: Data, leafPublicKey: P256.Signing.PublicKey) throws {
        try checkBody(proof, body: body)
        try verifySignature(proof.signature, message: Data(proof.signatureBase.utf8), key: leafPublicKey)
    }

    // MARK: - Request

    /// What the SDK asked for in its own request copy.
    struct SignedRequest {
        let nonce: String
        /// The components of the SDK's `Accept-Signature` (rule 1).
        let required: [Component]
        /// The request headers of the allowed set that the SDK sent (rule 3).
        let sentHeaders: [String]
    }

    /// Step 1: checks the SDK's own request copy. Every failure is `unsupported-request`.
    static func signedRequest(_ request: URLRequest) throws -> SignedRequest {
        try checkRequestShape(request)
        let (nonce, required) = try acceptSignature(request)
        // The body hash right after the digest syntax, so a changed body is `request-digest` before a header rule.
        try checkRequestDigest(request)
        let sentHeaders = try sentRequestHeaders(request)
        return SignedRequest(nonce: nonce, required: required, sentHeaders: sentHeaders)
    }

    /// A `POST` to an `https` URL with a host, no user info and no fragment, and a body of at most 1 MiB.
    private static func checkRequestShape(_ request: URLRequest) throws {
        guard request.httpMethod == "POST", let url = request.url,
            let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
            parts.scheme?.lowercased() == "https", parts.user == nil, parts.password == nil, parts.fragment == nil,
            parts.host.map({ !$0.isEmpty }) == true,
            (request.httpBody?.count ?? 0) <= 1_024 * 1_024
        else {
            throw Failure(.unsupportedRequest, "request-shape")
        }
    }

    /// The `feature-flags` member of `Accept-Signature`: its nonce and its components.
    private static func acceptSignature(_ request: URLRequest) throws -> (nonce: String, required: [Component]) {
        let fail = Failure(.unsupportedRequest, "accept-signature")
        guard let accept = request.value(forHTTPHeaderField: acceptSignatureHeader),
            let dictionary = try? StructuredFields.parseDictionary(accept),
            dictionary.count == 1, dictionary[0].key == signatureLabel,
            case let .innerList(items, parameters) = dictionary[0].member
        else {
            throw fail
        }
        // Rule 1: the profile fixes the required set. The SDK sends exactly that set, each component once.
        guard let required = try? components(items), required.count == requiredComponents.count,
            Set(required) == Set(requiredComponents)
        else {
            throw fail
        }
        guard hasUniqueKeys(parameters), parameters.count == 3,
            case .string(let nonce)? = parameter("nonce", parameters), isLowercaseHex(nonce, count: 32),
            parameter("tag", parameters) == .string(signatureTag), parameter("alg", parameters) == .string(signatureAlgorithm)
        else {
            throw fail
        }
        return (nonce, required)
    }

    /// The request `content-digest` is one `sha-256` member that matches the request body.
    private static func checkRequestDigest(_ request: URLRequest) throws {
        guard let digestValue = request.value(forHTTPHeaderField: requestDigestHeader),
            let sent = try? sha256Digest(digestValue), sent == digest(request.httpBody ?? Data())
        else {
            throw Failure(.unsupportedRequest, "request-digest")
        }
    }

    /// The request headers of the allowed set that the SDK sent, after rule 5 for the request.
    private static func sentRequestHeaders(_ request: URLRequest) throws -> [String] {
        // `URLRequest` joins repeated lines with ",", so a comma is a repeated line.
        var sentHeaders = [requestDigestHeader]
        for name in requestHeaders where name != requestDigestHeader {
            guard let value = request.value(forHTTPHeaderField: name) else {
                continue
            }
            guard isPrintableASCII(value) else {
                throw Failure(.unsupportedRequest, "request-header-not-ascii")
            }
            guard name == "x-dd-feature-flags-capabilities" || !value.contains(",") else {
                throw Failure(.unsupportedRequest, "combined-semantic-header")
            }
            sentHeaders.append(name)
        }
        return sentHeaders
    }

    // MARK: - Response

    /// The `feature-flags` member of `Signature-Input`: the covered components and the signature parameters.
    typealias SignatureInput = (items: [StructuredFields.Item], parameters: StructuredFields.Parameters)

    /// The proof headers of step 3, one of each.
    private struct ProofHeaders {
        let input: SignatureInput
        let signature: Data
        let certificate: String
        let chain: String
        let digest: String
    }

    /// The signature parameters of step 5.
    private struct SignatureParameters {
        let keyID: String
        let created: UInt64
        let expires: UInt64
    }

    /// The signature base of step 7, and the act-on response headers that it covers.
    private struct SignatureBase {
        let base: String
        let verifiedResponseHeaders: [(name: String, value: String)]
        let minimumNotBefore: UInt64?
    }

    /// Steps 2 to 7: everything that the verifier reads from the response, and the signature base.
    /// Each step uses only what the steps before it returned, so the first failing rule is the corpus rule.
    static func signedProof(request: URLRequest, sent: SignedRequest, response: HTTPURLResponse) throws -> Proof {
        try checkStatus(response)
        let headers = try proofHeaders(response)
        let covered = try coveredComponents(headers.input.items, sent: sent)
        let parameters = try checkedParameters(headers.input.parameters, nonce: sent.nonce)
        let leafDER = try certificate(headers.certificate)
        let intermediateDERs = try signingChain(headers.chain)
        guard parameters.keyID == hex(digest(leafDER)) else {
            throw Failure(.invalidProof, "parameter-keyid")
        }
        let base = try signatureBase(covered, input: headers.input, request: request, response: response)
        return Proof(
            created: parameters.created,
            expires: parameters.expires,
            keyID: parameters.keyID,
            leafDER: leafDER,
            intermediateDERs: intermediateDERs,
            signature: headers.signature,
            responseDigest: headers.digest,
            signatureBase: base.base,
            verifiedResponseHeaders: base.verifiedResponseHeaders,
            minimumNotBefore: base.minimumNotBefore
        )
    }

    /// Step 2.
    private static func checkStatus(_ response: HTTPURLResponse) throws {
        guard response.statusCode == 200 else {
            throw Failure(.invalidProof, "response-status")
        }
    }

    /// Step 3: the proof headers. Other labels are ignored (rule 7), but a syntax error in any line rejects.
    private static func proofHeaders(_ response: HTTPURLResponse) throws -> ProofHeaders {
        // Both headers parse before either shape check, so a syntax error in `Signature` wins over a bad input shape.
        let inputMembers = try labelMembers(response, "signature-input", syntaxRule: "signature-input-syntax")
        let signatureMembers = try labelMembers(response, "signature", syntaxRule: "signature-syntax")
        let inputs = try parseSignatureInputs(inputMembers)
        let signatures = try parseSignatures(signatureMembers)
        let certificateValues = headerValues(response, certificateHeader)
        let chainValues = headerValues(response, chainHeader)
        let digestValues = headerValues(response, responseDigestHeader)
        // An empty proof header counts as absent.
        guard let input = inputs.first, let signature = signatures.first,
            let certificateValue = certificateValues.first, !trimmed(certificateValue).isEmpty,
            let chainValue = chainValues.first, !trimmed(chainValue).isEmpty,
            let digestValue = digestValues.first, !trimmed(digestValue).isEmpty
        else {
            throw Failure(.missingProof, "missing-proof")
        }
        // `HTTPURLResponse` joins repeated lines with ", ", so a repeated proof header usually arrives as one value.
        // Then a later step rejects it: `certificate-base64`, `chain-encoding` or `combined-response-header`.
        guard inputs.count == 1, signatures.count == 1,
            [certificateValues, chainValues, digestValues].allSatisfy({ $0.count == 1 })
        else {
            throw Failure(.invalidProof, "duplicate-proof")
        }
        return ProofHeaders(
            input: input,
            signature: signature,
            certificate: trimmed(certificateValue),
            chain: trimmed(chainValue),
            digest: trimmed(digestValue)
        )
    }

    /// Every `feature-flags` member of `Signature-Input`: an inner list of strings with unique parameter keys.
    private static func parseSignatureInputs(_ members: [StructuredFields.Member]) throws -> [SignatureInput] {
        let fail = Failure(.invalidProof, "signature-input-syntax")
        return try members.map { member in
            guard case let .innerList(items, parameters) = member,
                items.allSatisfy(isStringItem),
                hasUniqueKeys(parameters), items.allSatisfy({ hasUniqueKeys($0.parameters) })
            else {
                throw fail
            }
            return (items, parameters)
        }
    }

    /// Every `feature-flags` member of `Signature`: a byte sequence with no parameters.
    private static func parseSignatures(_ members: [StructuredFields.Member]) throws -> [Data] {
        let fail = Failure(.invalidProof, "signature-syntax")
        return try members.map { member in
            guard case let .item(item) = member, case let .bytes(bytes) = item.value, item.parameters.isEmpty else {
                throw fail
            }
            return bytes
        }
    }

    /// Step 4: the covered components (rules 1, 2 and 3).
    private static func coveredComponents(_ items: [StructuredFields.Item], sent: SignedRequest) throws -> [Component] {
        let covered = try items.map { item -> Component in
            guard case let .string(name) = item.value,
                item.parameters.allSatisfy({ $0.key == "req" && $0.value == .boolean(true) })
            else {
                throw Failure(.invalidProof, "component-not-allowed")
            }
            let component = Component(name, request: !item.parameters.isEmpty)
            guard isAllowed(component) else {
                throw Failure(.invalidProof, "component-not-allowed")
            }
            return component
        }
        guard Set(covered).count == covered.count else {
            throw Failure(.invalidProof, "component-duplicate")
        }
        // Rule 1: check against the profile list, not only against the list that the SDK sent.
        guard requiredComponents.allSatisfy(covered.contains), sent.required.allSatisfy(covered.contains) else {
            throw Failure(.invalidProof, "required-component-missing")
        }
        guard sent.sentHeaders.allSatisfy({ covered.contains(Component($0, request: true)) }) else {
            throw Failure(.invalidProof, "request-header-not-covered")
        }
        return covered
    }

    /// Step 5: the signature parameters (rule 6).
    private static func checkedParameters(
        _ parameters: StructuredFields.Parameters,
        nonce: String
    ) throws -> SignatureParameters {
        guard parameter("alg", parameters) == .string(signatureAlgorithm) else {
            throw Failure(.invalidProof, "parameter-alg")
        }
        guard parameter("tag", parameters) == .string(signatureTag) else {
            throw Failure(.invalidProof, "parameter-tag")
        }
        guard parameter("nonce", parameters) == .string(nonce) else {
            throw Failure(.invalidProof, "parameter-nonce")
        }
        guard case .string(let keyID)? = parameter("keyid", parameters), isLowercaseHex(keyID, count: 64) else {
            throw Failure(.invalidProof, "parameter-keyid")
        }
        guard case .integer(let created)? = parameter("created", parameters), created >= 0 else {
            throw Failure(.invalidProof, "parameter-created")
        }
        guard case .integer(let expires)? = parameter("expires", parameters), expires >= 0 else {
            throw Failure(.invalidProof, "parameter-expires")
        }
        guard parameters.allSatisfy({ signatureParameters.contains($0.key) }) else {
            throw Failure(.invalidProof, "parameter-unknown")
        }
        return SignatureParameters(keyID: keyID, created: UInt64(created), expires: UInt64(expires))
    }

    /// Step 7: the component values (rule 5) and the signature base (RFC 9421 section 2.5).
    private static func signatureBase(
        _ covered: [Component],
        input: SignatureInput,
        request: URLRequest,
        response: HTTPURLResponse
    ) throws -> SignatureBase {
        var lines: [String] = []
        var verifiedResponseHeaders: [(name: String, value: String)] = []
        var minimumNotBefore: UInt64?
        for component in covered {
            let value: String
            if component.request {
                guard let requestValue = try requestComponentValue(component.name, request) else {
                    throw Failure(.invalidProof, "covered-component-absent")
                }
                value = requestValue
            } else if component.name == "@status" {
                value = String(response.statusCode)
            } else {
                value = try responseComponentValue(component.name, response)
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
            "\"@signature-params\": " + StructuredFields.serialize(innerList: input.items, parameters: input.parameters)
        )
        return SignatureBase(
            base: lines.joined(separator: "\n"),
            verifiedResponseHeaders: verifiedResponseHeaders,
            minimumNotBefore: minimumNotBefore
        )
    }

    /// The value of a covered response header: one field line, no combined lines, printable ASCII (rule 5).
    private static func responseComponentValue(_ name: String, _ response: HTTPURLResponse) throws -> String {
        let values = headerValues(response, name)
        guard let first = values.first else {
            throw Failure(.invalidProof, "covered-component-absent")
        }
        guard values.count == 1 else {
            throw Failure(.invalidProof, "multiple-field-lines")
        }
        // `HTTPURLResponse` joins repeated lines with ", ", so two field lines also fail here.
        guard name == chainHeader || !first.contains(",") else {
            throw Failure(.invalidProof, "combined-response-header")
        }
        let value = trimmed(first)
        guard isPrintableASCII(value) else {
            throw Failure(.invalidProof, "header-value-not-ascii")
        }
        return value
    }

    /// Step 8, rule 9: `created` is at most 30 s after `seconds`, `expires` is after `seconds`, and the proof is valid
    /// for at most 300 s.
    static func checkTime(created: UInt64, expires: UInt64, at seconds: TimeInterval) throws {
        guard Double(created) <= seconds + 30, Double(expires) > seconds,
            expires > created, expires - created <= 300
        else {
            throw Failure(.expiredProof, "response-time")
        }
    }

    /// Rule 12: the body matches the response digest. The SDK parses the same bytes that it hashed.
    static func checkBody(_ proof: Proof, body: Data) throws {
        guard let responseDigest = try? sha256Digest(proof.responseDigest) else {
            throw Failure(.invalidProof, "response-digest-syntax")
        }
        guard responseDigest == digest(body) else {
            throw Failure(.invalidSignature, "response-digest")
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
    static func verifySignature(_ signature: Data, message: Data, key: P256.Signing.PublicKey) throws {
        try checkSignatureEncoding(signature)
        guard let parsed = try? P256.Signing.ECDSASignature(rawRepresentation: signature),
            key.isValidSignature(parsed, for: message)
        else {
            throw Failure(.invalidSignature, "signature-mismatch")
        }
    }

    /// The rule 11 checks before the signature math: the length, `r` and `s` in `[1, n - 1]`, and low-S.
    static func checkSignatureEncoding(_ signature: Data) throws {
        guard signature.count == 64 else {
            throw Failure(.invalidProof, "signature-length")
        }
        let bytes = [UInt8](signature)
        for half in [bytes[0..<32], bytes[32..<64]] {
            guard half.contains(where: { $0 != 0 }), half.lexicographicallyPrecedes(curveOrder) else {
                throw Failure(.invalidProof, "signature-encoding")
            }
        }
        guard !halfCurveOrder.lexicographicallyPrecedes(bytes[32..<64]) else {
            throw Failure(.invalidProof, "signature-high-s")
        }
    }

    // MARK: - Helpers

    /// The value of a request component from the SDK's own request copy, or `nil` when the header is absent.
    private static func requestComponentValue(_ name: String, _ request: URLRequest) throws -> String? {
        guard let url = request.url, let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw Failure(.unsupportedRequest, "request-shape")
        }
        switch name {
        case "@method":
            return request.httpMethod
        case "@authority":
            guard let scheme = parts.scheme?.lowercased(), var host = parts.host?.lowercased() else {
                throw Failure(.unsupportedRequest, "request-shape")
            }
            if host.contains(":"), !host.hasPrefix("[") { host = "[\(host)]" }
            // The authority omits the default port of the scheme.
            if let port = parts.port, port != (scheme == "https" ? 443 : 80) { host += ":\(port)" }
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

    /// The members with the label `feature-flags` of every line of a dictionary header.
    /// A syntax error in any line throws `syntaxRule`.
    private static func labelMembers(
        _ response: HTTPURLResponse,
        _ name: String,
        syntaxRule: String
    ) throws -> [StructuredFields.Member] {
        do {
            return try headerValues(response, name).flatMap { value in
                try StructuredFields.parseDictionary(value).filter { $0.key == signatureLabel }.map(\.member)
            }
        } catch {
            throw Failure(.invalidProof, syntaxRule)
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
            throw Failure(.invalidProof, "certificate-size")
        }
        guard let decoded = Data(base64Encoded: value), !decoded.isEmpty, decoded.base64EncodedString() == value else {
            throw Failure(.invalidProof, "certificate-base64")
        }
        guard decoded.count <= 4_096 else {
            throw Failure(.invalidProof, "certificate-size")
        }
        return decoded
    }

    /// The chain header rules: 1 to 3 standard base64 DER entries joined by "," with no spaces.
    private static func signingChain(_ value: String) throws -> [Data] {
        // The split stops after one entry more than the limit, so a long header costs no more than four entries, and
        // one oversized entry reaches the size check below.
        let entries = value.split(separator: ",", maxSplits: maximumIntermediates, omittingEmptySubsequences: false)
        guard (1...maximumIntermediates).contains(entries.count) else {
            throw Failure(.invalidProof, "chain-count")
        }
        return try entries.map { entry in
            guard entry.utf8.count <= 4 * ((4_096 + 2) / 3) else {
                throw Failure(.invalidProof, "certificate-size")
            }
            guard let decoded = Data(base64Encoded: String(entry)), !decoded.isEmpty,
                decoded.base64EncodedString() == entry
            else {
                throw Failure(.invalidProof, "chain-encoding")
            }
            guard decoded.count <= 4_096 else {
                throw Failure(.invalidProof, "certificate-size")
            }
            return decoded
        }
    }

    /// Unix seconds: 1 to 16 digits, no leading zero, at most 2^53 - 1.
    /// `UInt64(_:)` checks the digits, but it also accepts a leading "+" or "-". So the first byte must be a digit.
    private static func seconds(_ string: String) throws -> UInt64 {
        guard let first = string.utf8.first, (48...57).contains(first), string.utf8.count <= 16,
            string == "0" || first != 48, let value = UInt64(string), value <= 9_007_199_254_740_991
        else {
            throw Failure(.invalidProof, "minimum-leaf-not-before-syntax")
        }
        return value
    }

    private static func components(_ items: [StructuredFields.Item]) throws -> [Component] {
        try items.map { item in
            guard case let .string(name) = item.value,
                item.parameters.allSatisfy({ $0.key == "req" && $0.value == .boolean(true) }), item.parameters.count <= 1
            else {
                throw StructuredFields.SyntaxError()
            }
            return Component(name, request: !item.parameters.isEmpty)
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

    static func digest(_ data: Data) -> Data { Data(SHA256.hash(data: data)) }
    static func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }
}

// MARK: - Response signing in the flags fetch

extension Flags {
    /// Experimental. The API can change or be removed in a minor release, based on customer feedback.
    ///
    /// Controls optional verification of assignment responses. New modes can be added in a minor release.
    public enum ResponseSigningMode {
        /// Preserve ordinary request and cache behavior without signing work.
        case off
        /// Accept otherwise-valid assignments when verification fails. Intended for initial rollout.
        case observe
        /// Require verification. Verified flags stay in memory only. When the proof of the last verified response
        /// expires, the client state changes to `error` and evaluations return defaults.
        case required
    }

    /// Experimental. The API can change or be removed in a minor release, based on customer feedback.
    ///
    /// Optional response signing.
    ///
    /// The SDK pins the Remote Config root R1 for the Datadog flags endpoints of each site:
    /// `https://compute.ff-cdn.<site>` (the default endpoint when `customFlagsEndpoint` is not set) and
    /// `https://preview.ff-cdn.<site>`.
    /// For a custom or proxy endpoint, `observe` has no effect: the SDK logs a warning and sends the ordinary request.
    /// For a custom or proxy endpoint, `required` fails closed: the SDK logs an error, sends no assignment request,
    /// and returns `FlagsError.responseSigningFailed(reason: .unsupportedSite)` on every fetch.
    ///
    /// A proof is valid for at most 5 minutes, and the SDK does not refresh on its own: set the evaluation context more
    /// often than that. In `required` mode, when a proof expires, the client state changes to `error` and evaluations
    /// return defaults. When a refresh of the same context fails while its verified flags are still current, the
    /// client keeps them and its state changes to `stale`. A new verified response returns the state to `ready`.
    public struct ResponseSigningConfiguration {
        public var mode: ResponseSigningMode
        /// Test-only trust anchors in DER form. Production code never sets them, and a response never supplies them.
        internal var trustedRootCertificates: [Data]
        /// Test-only site of `trustedRootCertificates`. The expected leaf SAN host is `ff-cdn.` + this site.
        internal var trustedSite: String
        /// The lowest time, in Unix seconds, that the verifier uses as the device clock. See `FlagsResponseVerifier.buildFloor`.
        internal var buildFloor: UInt64

        public init(mode: ResponseSigningMode = .off) {
            self.init(
                mode: mode,
                trustedRootCertificates: [],
                buildFloor: FlagsResponseVerifier.buildFloor
            )
        }

        /// Tests verify fixtures at their own clock, which is before the build floor. So this initializer
        /// turns the floor off unless a test sets it.
        internal init(
            mode: ResponseSigningMode,
            trustedRootCertificates: [Data],
            trustedSite: String = "datad0g.com",
            buildFloor: UInt64 = 0
        ) {
            self.mode = mode
            self.trustedRootCertificates = trustedRootCertificates
            self.trustedSite = trustedSite
            self.buildFloor = buildFloor
        }

        /// True for an endpoint in `FlagsSigningChainVerifier.environments`.
        internal static func hasBuiltInTrust(_ endpoint: URL?) -> Bool {
            FlagsSigningChainVerifier.trust(for: endpoint) != nil
        }

        /// Returns the configuration that the feature applies to `customFlagsEndpoint`. Without a custom endpoint, the
        /// SDK uses the Datadog flags endpoint of the site, which has a built-in root.
        /// For a custom or proxy endpoint, `observe` is a no-op: the result is `off`, so requests and responses stay
        /// unchanged. `required` stays `required`. No root applies, so every fetch fails closed before a request.
        internal func effective(customFlagsEndpoint: URL?) -> ResponseSigningConfiguration {
            guard mode != .off, let customFlagsEndpoint, !Self.hasBuiltInTrust(customFlagsEndpoint) else {
                return self
            }
            if mode == .required {
                DD.logger.error(
                    """
                    Flags response signing is supported only on the Datadog flags endpoints (`https://compute.ff-cdn.<site>`). \
                    A custom or proxy `customFlagsEndpoint` has no built-in root. \
                    The `required` mode fails closed: the SDK sends no assignment request and evaluations return defaults. \
                    Remove `required`, or use `observe`.
                    """
                )
                return self
            }
            DD.logger.warn(
                """
                Flags response signing is supported only on the Datadog flags endpoints (`https://compute.ff-cdn.<site>`). \
                A custom or proxy `customFlagsEndpoint` has no built-in root. \
                Response signing is disabled for this configuration, and flags are not verified.
                """
            )
            return ResponseSigningConfiguration()
        }

        /// The pinned roots and the site of `endpoint`: the test roots when a test sets them, else the built-in trust
        /// of the environment of `endpoint`. `nil` for an endpoint with no environment.
        internal func trust(for endpoint: URL?) -> FlagsSigningChainVerifier.Trust? {
            if !trustedRootCertificates.isEmpty {
                return FlagsSigningChainVerifier.Trust(roots: trustedRootCertificates, site: trustedSite)
            }
            return FlagsSigningChainVerifier.trust(for: endpoint)
        }

        internal func roots(for endpoint: URL?) -> [Data] {
            trust(for: endpoint)?.roots ?? []
        }
    }
}

extension FlagsSigningError {
    /// What failed, for the user log.
    var failure: String {
        switch self {
        case .unsupportedRequest: return "the SDK cannot sign this request shape"
        case .unavailableCrypto: return "the platform crypto API is not available"
        case .missingAnchor: return "no trusted root is available to verify the response"
        case .missingProof: return "the response has no signature headers"
        case .invalidProof: return "the signature headers are present but not valid"
        case .responseTooLarge: return "the body is larger than the signed size limit"
        case .invalidCertificate:
            return "the certificate chain does not chain to the pinned root, or a chain rule fails"
        case .invalidSignature: return "the signature does not match the request and response"
        case .expiredProof: return "the proof is expired or not yet valid"
        case .unsupportedSite: return "signing is not available on this endpoint"
        case .revokedCertificate: return "the leaf certificate is older than the minimum leaf not-before value"
        case .unavailableClientState: return "the stored signing floors cannot be read, for example before the first unlock"
        }
    }

    /// How to fix it, for the user log.
    var hint: String {
        switch self {
        case .unsupportedRequest: return "Use the default flags endpoint and request options"
        case .unavailableCrypto: return "Use a supported OS version"
        case .missingAnchor: return "Contact Datadog support"
        case .missingProof:
            return "A proxy, CDN or custom endpoint removed the signature headers, or the organization is not enrolled"
        case .invalidProof: return "A proxy or CDN changed the response headers"
        case .responseTooLarge: return "Contact Datadog support"
        case .invalidCertificate:
            return "The response did not come from Datadog, or the network intercepts TLS. Contact Datadog support"
        case .invalidSignature: return "The response changed in transit"
        case .expiredProof: return "Check the device clock"
        case .unsupportedSite:
            return "A custom or proxy endpoint has no built-in root. Use the Datadog flags endpoint of the site"
        case .revokedCertificate: return "The draft revocation rule rejected this certificate"
        case .unavailableClientState: return "The next fetch reads the Keychain again"
        }
    }

    /// The public reason of `FlagsError.responseSigningFailed`, with the same code.
    var publicReason: Flags.ResponseSigningFailureReason { .init(rawValue: rawValue) }

    /// `Flag response signing failed (<code>): <what failed>. <fix hint>.`
    var logMessage: String { "Flag response signing failed (\(rawValue)): \(failure). \(hint)." }
}

/// Created by verification in this fetcher only. Deliberately never serialized to disk.
internal struct FlagsResponseVerification: Equatable {
    let scope: UUID
    let verifiedAt: TimeInterval
    let expiresAt: TimeInterval
    var cacheScope: String? = nil
    /// The telemetry context of the request of this response, for an `expired-proof` that the repository decides.
    var telemetry: FlagAssignmentsFetcher.SigningTelemetryContext? = nil
    /// The base64 anchor id (`anchorID`) of the pinned root that validated the chain, for telemetry.
    var anchor: String? = nil
    /// The verified response carried a minimum leaf not-before value that the SDK ignored.
    var ignoredMinimumNotBefore = false
    /// The response headers that the signed response list names, with their verified values. `nil` is an absent header.
    /// The SDK acts on these values only, never on a second read of the raw response headers.
    var verifiedResponseHeaders: [String: String?] = [:]

    /// The later of the effective time at the verification (`max(now, timeFloor)`) and `issued-at`, and the monotonic
    /// time of the verification.
    /// A wall clock step back during the process cannot extend the proof: its time is at least `monotonicBaseline`
    /// plus the monotonic time since. The baseline keeps the age that the proof had at the verification.
    var monotonicBaseline: TimeInterval? = nil
    var verifiedUptime: TimeInterval = 0
    /// The build floor and the high-water mark at the verification. The time of the proof is never lower.
    var timeFloor: TimeInterval = 0

    func verifiedResponseHeader(_ name: String) -> String? {
        verifiedResponseHeaders[name] ?? nil
    }

    /// The largest backward clock step after verification that keeps the proof fresh, like the `issued-at` allowance.
    static let backwardClockTolerance: TimeInterval = 30

    /// The time for the expiry of this proof: `max(now, timeFloor, monotonicBaseline + monotonic time since)`.
    func effectiveTime(at now: Date, uptime: TimeInterval = FlagsMonotonicClock.now()) -> TimeInterval {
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
    /// The effective time includes the monotonic time since the verification, so a wall clock step back cannot
    /// extend the proof window.
    func isValid(
        at now: Date,
        scope: UUID,
        uptime: TimeInterval = FlagsMonotonicClock.now()
    ) -> Bool {
        let time = effectiveTime(at: now, uptime: uptime)
        let fresh = verifiedAt - Self.backwardClockTolerance <= now.timeIntervalSince1970 && expiresAt > time
        return self.scope == scope && fresh
    }
}

/// Persists the signing floors for each trust anchor: the highest accepted minimum leaf not-before value
/// (the leaf floor, DRAFT wire) and the high-water mark of verified `issued-at` values.
/// This is the only data that `required` mode persists. It holds no flag data.
/// A store keeps the highest value for each key: a lower value never replaces a stored one.
internal protocol FlagsSigningFloorStore: AnyObject {
    /// `waitForRead` (`required`) waits for the first persistent read with no time limit. If the Keychain read fails,
    /// it throws `FlagsSigningError.unavailableClientState`: `required` must never skip a floor. Without `waitForRead`
    /// (`observe`), a failed Keychain read gives the value in memory. A read of the file store (no Keychain
    /// entitlement) waits up to 0.5 s. If it is not done, the result is the in-memory value, and a later lookup reads
    /// the file again. A failed file read is also read again later: `required` throws
    /// `FlagsSigningError.unavailableClientState`, and `observe` gives the in-memory value.
    func value(forKey key: String, waitForRead: Bool) throws -> UInt64?
    func store(_ value: UInt64, forKey key: String)
}

/// Keeps values in memory only. The verifier uses it when no persistent store is given.
internal final class InMemorySigningFloorStore: FlagsSigningFloorStore {
    @ReadWriteLock
    private var values: [String: UInt64] = [:]

    func value(forKey key: String, waitForRead: Bool) -> UInt64? { values[key] }

    func store(_ value: UInt64, forKey key: String) {
        _values.mutate { $0[key] = max($0[key] ?? 0, value) }
    }
}

/// The file store in the Flags feature data store, in `Library/Caches`. The OS can delete that folder, so the SDK uses
/// it only when the app has no Keychain entitlement.
internal final class DataStoreSigningFloorStore: FlagsSigningFloorStore {
    static let keyPrefix = "response-signing-"
    private let dataStore: any DataStore
    private let readTimeout: TimeInterval
    private let lock = NSLock()
    /// Keys that were read from disk or written, with their value. `nil` means "read, no value".
    private var values: [String: UInt64?] = [:]

    init(dataStore: any DataStore, readTimeout: TimeInterval = 0.5) {
        self.dataStore = dataStore
        self.readTimeout = readTimeout
    }

    func value(forKey key: String, waitForRead: Bool) throws -> UInt64? {
        if let read = try read(forKey: key, waitForRead: waitForRead) {
            return read
        }
        lock.lock()
        defer { lock.unlock() }
        return values[key] ?? nil
    }

    /// Returns `.none` when the read did not finish in time or failed (`observe` only), and `.some(nil)` when no value
    /// is stored. A failed read is not kept, so the next lookup reads the file again. With `waitForRead` (`required`),
    /// a failed read throws `FlagsSigningError.unavailableClientState`: `required` must never skip a floor.
    func read(forKey key: String, waitForRead: Bool) throws -> UInt64?? {
        lock.lock()
        if let cached = values[key] {
            lock.unlock()
            return .some(cached)
        }
        lock.unlock()
        // Verification runs on the assignment fetch queue, never on the data store queue, so waiting is safe.
        // `required` waits for the read: it must never skip a floor. `observe` waits a short time.
        let group = DispatchGroup()
        group.enter()
        var read: UInt64??
        var failed = false
        dataStore.value(forKey: Self.keyPrefix + key) { [lock] result in
            lock.lock()
            if case .error = result {
                // An I/O error or a file in a format that the data store cannot read. The data store logs it.
                failed = true
            } else {
                read = .some(result.data().flatMap { String(data: $0, encoding: .utf8) }.flatMap(UInt64.init))
            }
            lock.unlock()
            group.leave()
        }
        if waitForRead {
            group.wait()
        } else {
            _ = group.wait(timeout: .now() + readTimeout)
        }
        lock.lock()
        defer { lock.unlock() }
        if failed && waitForRead {
            throw FlagsSigningError.unavailableClientState
        }
        guard let read else {
            // `observe` only: the read did not finish in time or failed. Try again on the next verification.
            return .none
        }
        let merged = [values[key] ?? nil, read].compactMap { $0 }.max()
        values[key] = .some(merged)
        return .some(merged)
    }

    func store(_ value: UInt64, forKey key: String) {
        lock.lock()
        defer { lock.unlock() }
        if let stored = values[key] ?? nil, stored >= value {
            return
        }
        values[key] = .some(value)
        dataStore.setValue(Data(String(value).utf8), forKey: Self.keyPrefix + key, version: dataStoreDefaultKeyVersion)
    }
}

/// Reads and writes generic password items of the response signing service.
internal protocol FlagsKeychain {
    func read(account: String) throws -> Data?
    func write(_ data: Data, account: String) throws
}

internal struct SystemFlagsKeychain: FlagsKeychain {
    static let service = "com.datadoghq.flags.response-signing"

    struct Failure: Error {
        let status: OSStatus
    }

    private func query(_ account: String) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: account
        ]
        #if os(macOS)
        query[kSecUseDataProtectionKeychain as String] = true
        #endif
        return query
    }

    func read(account: String) throws -> Data? {
        var query = query(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw Failure(status: status)
        }
        return result as? Data
    }

    func write(_ data: Data, account: String) throws {
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        var status = SecItemUpdate(query(account) as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query(account).merging(attributes) { $1 } as CFDictionary, nil)
            if status == errSecDuplicateItem {
                // Another writer added the item after the update. Update it now.
                status = SecItemUpdate(query(account) as CFDictionary, attributes as CFDictionary)
            }
        }
        guard status == errSecSuccess else {
            throw Failure(status: status)
        }
    }

    /// Tests only: removes an item.
    func delete(account: String) {
        SecItemDelete(query(account) as CFDictionary)
    }
}

/// Persists the signing floors in the Keychain (service `com.datadoghq.flags.response-signing`, account = key,
/// `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`). The items stay after a reinstall and a `Library/Caches` cleanup.
/// - A failed Keychain read (for example before the first unlock) is retried on the next read. In the meantime,
///   `required` rejects the response, and `observe` uses the values in memory, which stay a lower bound.
/// - A write reads the stored value, compares and writes under one lock for all instances, so two SDK instances
///   never lower a value.
/// - Without a Keychain entitlement (`errSecMissingEntitlement`), the store uses the file store from then on.
/// - When another Keychain call fails, the store keeps the value in memory for the process, and logs the status.
internal final class KeychainSigningFloorStore: FlagsSigningFloorStore {
    /// The highest value known for each key, shared by all stores over the same Keychain items. It is a lower bound
    /// of the stored value. Its lock also serializes read-compare-write of the Keychain items.
    final class SharedValues {
        /// All stores over the system Keychain in this process, for example of two SDK cores, share these values.
        static let process = SharedValues()
        fileprivate let lock = NSLock()
        fileprivate var values: [String: UInt64] = [:]
    }

    private let keychain: any FlagsKeychain
    private let fileStore: DataStoreSigningFloorStore?
    private let shared: SharedValues
    private let lock = NSLock()
    /// Keys whose stored value this store read completely. A failed read is retried.
    private var readKeys: Set<String> = []
    /// `true` after a Keychain call returned `errSecMissingEntitlement`.
    private var usesFileStore = false
    /// The Keychain statuses that this store already logged. `keychainLock` guards it.
    private var reportedFailureStatuses: Set<String> = []
    private var keychainLock: NSLock { shared.lock }
    private var values: [String: UInt64] {
        get { shared.values }
        set { shared.values = newValue }
    }

    /// Production uses the system Keychain and the shared values of the process. A test Keychain gets its own values,
    /// unless the test gives shared values.
    init(fileStore: DataStoreSigningFloorStore?, keychain: (any FlagsKeychain)? = nil, shared: SharedValues? = nil) {
        self.keychain = keychain ?? SystemFlagsKeychain()
        self.fileStore = fileStore
        self.shared = shared ?? (keychain == nil ? .process : SharedValues())
    }

    func value(forKey key: String, waitForRead: Bool) throws -> UInt64? {
        lock.lock()
        let wasRead = readKeys.contains(key)
        let useFile = usesFileStore
        lock.unlock()
        if useFile {
            return try fileValue(forKey: key, waitForRead: waitForRead)
        }
        keychainLock.lock()
        if wasRead {
            defer { keychainLock.unlock() }
            return values[key]
        }
        do {
            let stored = try keychain.read(account: key).flatMap(Self.decode)
            defer { keychainLock.unlock() }
            let merged = [values[key], stored].compactMap { $0 }.max()
            if let merged {
                values[key] = merged
            }
            lock.lock()
            readKeys.insert(key)
            lock.unlock()
            return merged
        } catch let failure as SystemFlagsKeychain.Failure where failure.status == errSecMissingEntitlement {
            keychainLock.unlock()
            useFileStore()
            return try fileValue(forKey: key, waitForRead: waitForRead)
        } catch {
            let known = values[key]
            keychainLock.unlock()
            let status = Self.status(of: error)
            // Before the first unlock the read fails with `errSecInteractionNotAllowed`. The next read retries it.
            if status != errSecInteractionNotAllowed {
                DD.logger.debug("Flag response signing: the Keychain read returned \(Self.describe(status)).")
            }
            if waitForRead {
                throw FlagsSigningError.unavailableClientState
            }
            return known
        }
    }

    func store(_ value: UInt64, forKey key: String) {
        lock.lock()
        let useFile = usesFileStore
        lock.unlock()
        if useFile {
            return storeInFile(value, forKey: key)
        }
        keychainLock.lock()
        var target = max(values[key] ?? 0, value)
        var failedStatus: OSStatus??
        do {
            let stored = try keychain.read(account: key).flatMap(Self.decode)
            // Never write a lower value: another instance or process can have written a higher one.
            if stored.map({ $0 < target }) ?? true {
                try keychain.write(Self.encode(target), account: key)
            }
            target = max(target, stored ?? 0)
        } catch let failure as SystemFlagsKeychain.Failure where failure.status == errSecMissingEntitlement {
            keychainLock.unlock()
            useFileStore()
            return storeInFile(value, forKey: key)
        } catch {
            // A failed Keychain call keeps the value in memory for this process. The response is still accepted.
            failedStatus = .some(Self.status(of: error))
        }
        values[key] = max(values[key] ?? 0, target)
        // Log each Keychain status once for this store, so a repeated failure does not log on every fetch.
        let logFailure = failedStatus.map { reportedFailureStatuses.insert(Self.describe($0)).inserted } ?? false
        keychainLock.unlock()
        if logFailure, let failedStatus {
            DD.logger.warn(
                "Flag response signing: the Keychain returned \(Self.describe(failedStatus)), so signing floors are kept in memory only."
            )
        }
    }

    /// The `OSStatus` of a Keychain failure, or `nil` for another error.
    private static func status(of error: Error) -> OSStatus? {
        (error as? SystemFlagsKeychain.Failure)?.status
    }

    private static func describe(_ status: OSStatus?) -> String {
        status.map { "status \($0)" } ?? "an unexpected error"
    }

    private func useFileStore() {
        lock.lock()
        usesFileStore = true
        lock.unlock()
    }

    private func fileValue(forKey key: String, waitForRead: Bool) throws -> UInt64? {
        let read = try fileStore?.value(forKey: key, waitForRead: waitForRead)
        keychainLock.lock()
        defer { keychainLock.unlock() }
        let merged = [values[key], read].compactMap { $0 }.max()
        if let merged {
            values[key] = merged
        }
        return merged
    }

    private func storeInFile(_ value: UInt64, forKey key: String) {
        // The file is the store. Write it only after its value was read, so a lower value never replaces it.
        // `observe` waits for that read at most the short read timeout. The write is the maximum in memory, so a floor
        // that only memory kept after a read timeout is not lost.
        // Without `waitForRead`, a failed read gives `.none`, so the file is not written.
        let read = try? fileStore?.read(forKey: key, waitForRead: false)
        keychainLock.lock()
        defer { keychainLock.unlock() }
        let target = max(values[key] ?? 0, value)
        values[key] = target
        if case .some = read {
            fileStore?.store(target, forKey: key)
        }
    }

    private static func encode(_ value: UInt64) -> Data { Data(String(value).utf8) }
    private static func decode(_ data: Data) -> UInt64? { String(data: data, encoding: .utf8).flatMap(UInt64.init) }
}

internal final class FlagsResponseVerifier {
    /// The build floor (2026-11-25T00:00:00Z), in Unix seconds. The verifier never uses a device clock before it, so a
    /// leaf that expired before this release never verifies again. The release process sets it to the release date
    /// or shortly before it. It must never be later than the release build time.
    static let buildFloor: UInt64 = 1_795_564_800

    static func leafFloorKey(_ anchorKey: String) -> String { "minimum-leaf-not-before-" + anchorKey }
    static func highWaterMarkKey(_ anchorKey: String) -> String { "issued-at-high-water-mark-" + anchorKey }
    let scope = UUID()
    let configuration: Flags.ResponseSigningConfiguration
    let floorStore: any FlagsSigningFloorStore
    let uptime: () -> TimeInterval

    init(
        configuration: Flags.ResponseSigningConfiguration,
        floorStore: any FlagsSigningFloorStore = InMemorySigningFloorStore(),
        uptime: @escaping () -> TimeInterval = FlagsMonotonicClock.now
    ) {
        self.configuration = configuration
        self.floorStore = floorStore
        self.uptime = uptime
    }
    /// Hash only configuration/identity, excluding nonce and subject. Subject matching is a separate repository gate.
    func cacheScope(
        request: URLRequest,
        environment: String,
        customHeaderNames: [String],
        flagSelection: CanonicalFlagSelection? = nil
    ) -> String {
        var data = Data("datadog.flags.response-signing.cache.v1\0".utf8)
        func append(_ value: Data) {
            Self.appendInteger(UInt64(value.count), to: &data)
            data.append(value)
        }
        append(Data(String(describing: configuration.mode).utf8))
        // The RFC 9421 profile. A scope of the earlier transcript protocol never matches.
        append(Data("rfc9421".utf8))
        append(Data((request.url?.absoluteString ?? "").utf8))
        append(Data(environment.utf8))
        data.append(flagSelection == nil ? 0 : 1)
        if let flagSelection {
            for values in [flagSelection.tags, flagSelection.keyPatterns] {
                Self.appendInteger(UInt64(values.count), to: &data)
                for value in values { append(Data(value.utf8)) }
            }
        }
        // The RUM application ID is not in the scope: RUM can start, stop or change during a session.
        // Each response signature still covers `dd-application-id` when the request has it.
        let candidateNames = customHeaderNames.map { $0.lowercased() } + [
            "dd-client-token", "authorization", "content-type", "x-rkyv", "x-use-cache",
            "x-dd-feature-flags-capabilities"
        ]
        let names = Set(candidateNames)
            .subtracting(["dd-application-id", "accept-signature", "content-digest"])
            .sorted()
        for name in names {
            append(Data(name.utf8))
            if let value = request.value(forHTTPHeaderField: name) {
                data.append(1)
                append(Data(value.trimmingCharacters(in: CharacterSet(charactersIn: " \t")).utf8))
            } else {
                data.append(0)
            }
        }
        for root in configuration.roots(for: request.url) {
            append(root)
        }
        return Self.hex(Self.digest(data))
    }

    static func cacheKey(clientName: String) -> String {
        // Keep one observe entry per client. The encoded entry carries its trust scope.
        "response-signing-v1-observe-" + hex(digest(Data(clientName.utf8)))
    }

    func prepare(_ original: URLRequest) throws -> URLRequest {
        let roots = configuration.roots(for: original.url)
        if configuration.mode == .required && roots.isEmpty {
            // Only the Datadog flags endpoints have a built-in root.
            throw FlagsSigningError.unsupportedSite
        }
        guard roots.count <= 4,
            roots.allSatisfy({ !$0.isEmpty && $0.count <= 4_096 })
        else {
            throw FlagsSigningError.invalidCertificate
        }
        return try prepareSigned(original)
    }

    /// 16 bytes from the system CSPRNG, as 32 lowercase hex digits. A new value for each request.
    static func randomNonce() throws -> String {
        var nonce = [UInt8](repeating: 0, count: 16)
        let status = nonce.withUnsafeMutableBytes { bytes in
            guard let address = bytes.baseAddress else {
                return errSecParam
            }
            return SecRandomCopyBytes(kSecRandomDefault, bytes.count, address)
        }
        guard status == errSecSuccess else {
            throw FlagsSigningError.unavailableCrypto
        }
        return hex(Data(nonce))
    }

    /// The device clock and the time that the verifier uses for every time check.
    struct ProofClock {
        let deviceNow: TimeInterval
        /// The build floor and the high-water marks of the configured roots.
        let timeFloor: TimeInterval
        /// `effectiveNow = max(now, timeFloor)`.
        let seconds: TimeInterval
    }

    /// effectiveNow = max(now, build floor, high-water mark). A clock set back cannot make an older proof or leaf
    /// valid again. The marks of all configured roots apply: each one is a time that a trusted signer reached.
    func proofClock(roots: [Data], now: Date) throws -> ProofClock {
        let deviceNow = now.timeIntervalSince1970
        var timeFloor = Double(configuration.buildFloor)
        for data in roots {
            let key = Self.highWaterMarkKey(Self.hex(Self.digest(data)))
            if let mark = try floorStore.value(forKey: key, waitForRead: configuration.mode == .required) {
                timeFloor = max(timeFloor, Double(mark))
            }
        }
        return ProofClock(deviceNow: deviceNow, timeFloor: timeFloor, seconds: max(deviceNow, timeFloor))
    }

    /// Runs after the signature check: applies the leaf floor, moves the client state and builds the proof.
    func admit(
        chain: FlagsSigningChainVerifier.VerifiedChain,
        created: UInt64,
        expires: UInt64,
        clock: ProofClock,
        responseHeaders: [(name: String, value: String)],
        minimumNotBefore: UInt64?
    ) throws -> FlagsResponseVerification {
        // The floor applies to the leaf only. It is never compared with an intermediate.
        let anchorKey = Self.hex(Self.digest(chain.anchor))
        let required = configuration.mode == .required
        if let stored = try floorStore.value(forKey: Self.leafFloorKey(anchorKey), waitForRead: required),
            chain.leafNotBefore < Double(stored) {
            throw FlagsSigningError.revokedCertificate
        }
        // Every check passed. One response moves the mark at most 30 s past the device clock, so a leaked key
        // cannot move it far into the future.
        let deviceNow = clock.deviceNow
        if deviceNow + 30 >= 0 {
            floorStore.store(min(created, UInt64(deviceNow + 30)), forKey: Self.highWaterMarkKey(anchorKey))
        }
        var verification = FlagsResponseVerification(scope: scope, verifiedAt: deviceNow, expiresAt: Double(expires))
        // A proof that arrives late in its window keeps its deadline: `verify` accepts `created` up to 30 s after
        // the effective time, and the proof is never fresh longer than `expires - created`.
        verification.monotonicBaseline = max(clock.seconds, Double(created))
        verification.verifiedUptime = uptime()
        verification.timeFloor = clock.timeFloor
        verification.anchor = chain.anchorID
        for (name, value) in responseHeaders {
            verification.verifiedResponseHeaders[name] = .some(value)
        }
        if let minimumNotBefore {
            // A response must never revoke its own leaf.
            if Double(minimumNotBefore) > chain.leafNotBefore {
                verification.ignoredMinimumNotBefore = true
            } else {
                floorStore.store(minimumNotBefore, forKey: Self.leafFloorKey(anchorKey))
            }
        }
        return verification
    }

    static func digest(_ data: Data) -> Data { FlagsResponseSignature.digest(data) }
    static func hex(_ data: Data) -> String { FlagsResponseSignature.hex(data) }
    static func appendInteger<T: FixedWidthInteger>(_ value: T, to output: inout Data) {
        var bigEndian = value.bigEndian
        withUnsafeBytes(of: &bigEndian) { output.append(contentsOf: $0) }
    }
}

// MARK: - The chain and signature verifiers

extension FlagsResponseVerifier {
    /// Step 9, the chain rules of `FlagsSigningChainVerifier`. Then steps 10 and 11 of `FlagsResponseSignature`: the
    /// body digest and the leaf signature over the signature base.
    func checkChainAndSignature(
        proof: FlagsResponseSignature.Proof,
        body: Data,
        trust: FlagsSigningChainVerifier.Trust,
        at seconds: TimeInterval
    ) throws -> FlagsSigningChainVerifier.VerifiedChain {
        let result = FlagsSigningChainVerifier.verifyChain(
            leaf: proof.leafDER,
            intermediates: proof.intermediateDERs,
            trust: trust,
            created: proof.created,
            expires: proof.expires,
            now: seconds
        )
        let chain = try result.get()
        try FlagsResponseSignature.verifySignature(proof, body: body, leafPublicKey: chain.leafPublicKey)
        return chain
    }
}

// MARK: - Response signing request and response check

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
        let clock = try proofClock(roots: trust.roots, now: now)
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
