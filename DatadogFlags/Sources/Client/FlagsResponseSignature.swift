/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import CryptoKit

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
