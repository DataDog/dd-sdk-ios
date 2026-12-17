/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
import CryptoKit
@testable import DatadogFlags

/// The request building of PR C, for tests: trims the signed request headers, and adds `Accept-Signature` with a new
/// nonce and `Content-Digest`. The values come from the profile text, not from the verifier.
private func signedRequestCopy(_ original: URLRequest) throws -> URLRequest {
    var request = original
    for name in FlagsResponseSignature.requestHeaders where name != "content-digest" {
        if let value = request.value(forHTTPHeaderField: name) {
            request.setValue(value.trimmingCharacters(in: CharacterSet(charactersIn: " \t")), forHTTPHeaderField: name)
        }
    }
    let nonce = (0..<16).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
    request.setValue(
        #"feature-flags=("@status" "content-type" "x-datadog-feature-flags-content-digest" "#
            + #""x-datadog-feature-flags-signing-certificate" "x-datadog-feature-flags-signing-chain" "@method";req "#
            + #""@authority";req "@path";req "@query";req "content-digest";req "dd-client-token";req);nonce=""#
            + nonce + #"";tag="datadog.feature-flags.precomputed-assignments.v1";alg="ecdsa-p256-sha256""#,
        forHTTPHeaderField: "Accept-Signature"
    )
    request.setValue(contentDigest(request.httpBody ?? Data()), forHTTPHeaderField: "Content-Digest")
    _ = try FlagsResponseSignature.signedRequest(request)
    return request
}

/// `sha-256=:<base64>:`, the RFC 9530 syntax.
private func contentDigest(_ body: Data) -> String {
    "sha-256=:" + Data(SHA256.hash(data: body)).base64EncodedString() + ":"
}

/// Response signing v1: the FFE profile of RFC 9421 (`PROFILE.md` in ffe-system-test-data). One test group for each
/// verifier rule. The test signer builds the signature base on its own, from the profile text. It signs with a new
/// key, and its certificate headers carry placeholder bytes: this verifier does not parse certificates.
final class FlagsResponseSignatureTests: XCTestCase {
    private typealias Signature = FlagsResponseSignature
    private static let now: TimeInterval = 1_795_089_600
    private let body = Data(#"{"data":{"attributes":{"flags":{}}}}"#.utf8)
    private let key = P256.Signing.PrivateKey()

    // MARK: - Fixtures

    private func makeRequest(
        url: String = "https://preview.ff-cdn.datad0g.com/precompute-assignments",
        headers: [String: String] = [:]
    ) throws -> URLRequest {
        var request = URLRequest(url: try XCTUnwrap(URL(string: url)))
        request.httpMethod = "POST"
        request.httpBody = Data(#"{"subject":"one"}"#.utf8)
        request.setValue("fixture-token", forHTTPHeaderField: "dd-client-token")
        request.setValue("application/vnd.api+json", forHTTPHeaderField: "content-type")
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        return try signedRequestCopy(request)
    }

    private static func nonce(_ request: URLRequest) throws -> String {
        let accept = try XCTUnwrap(request.value(forHTTPHeaderField: "Accept-Signature"))
        let start = try XCTUnwrap(accept.range(of: #"nonce=""#)).upperBound
        return String(accept[start...].prefix(32))
    }

    /// The edge signer of the profile: covered components, parameters, and the raw `r || s` signature.
    private struct Signer {
        let key: P256.Signing.PrivateKey
        var leaf = Data("leaf certificate DER".utf8)
        var intermediates = [Data("intermediate certificate DER".utf8)]
        var now = FlagsResponseSignatureTests.now
        /// `nil` uses the reference signer list: the `Accept-Signature` list, then each allowed request header that
        /// the request has, then the act-on headers that the response has.
        var components: [String]?
        /// `nil` uses `created`, `expires`, `nonce`, `keyid`, `alg` and `tag`, in that order.
        var parameters: String?
        var responseHeaders: [String: String] = ["content-type": "application/json"]
        /// Changes the signed headers after signing.
        var tamper: ((inout [String: String]) -> Void)?
        /// Changes the signature bytes after signing.
        var signatureBytes: ((Data) -> Data)?

        init(key: P256.Signing.PrivateKey) {
            self.key = key
        }

        static let allowedRequestHeaders = [
            "content-digest", "dd-client-token", "authorization", "content-type", "dd-application-id",
            "dd-assignment-token", "dd-service", "x-rkyv", "x-dd-feature-flags-capabilities"
        ]
        /// The required set and the content type that every test request sends.
        static let minimal = required + [#""content-type";req"#]
        static let required = [
            #""@status""#, #""content-type""#, #""x-datadog-feature-flags-content-digest""#,
            #""x-datadog-feature-flags-signing-certificate""#, #""x-datadog-feature-flags-signing-chain""#,
            #""@method";req"#, #""@authority";req"#, #""@path";req"#, #""@query";req"#, #""content-digest";req"#,
            #""dd-client-token";req"#
        ]

        func defaultComponents(_ request: URLRequest, headers: [String: String]) -> [String] {
            var result = Self.required
            for name in Self.allowedRequestHeaders where request.value(forHTTPHeaderField: name) != nil {
                let identifier = "\"\(name)\";req"
                if !result.contains(identifier) { result.append(identifier) }
            }
            for name in ["dd-flag-selection-ignored", "x-datadog-feature-flags-minimum-leaf-not-before"]
            where headers[name] != nil {
                result.append("\"\(name)\"")
            }
            return result
        }

        /// The value of one component, from the profile text. Independent of the SDK code.
        static func value(_ identifier: String, request: URLRequest, headers: [String: String]) throws -> String {
            let isRequest = identifier.hasSuffix(";req")
            let name = String(identifier.dropFirst().prefix { $0 != "\"" })
            let url = try XCTUnwrap(request.url)
            let parts = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
            switch (name, isRequest) {
            case ("@method", true): return "POST"
            case ("@authority", true):
                var host = (parts.host ?? "").lowercased()
                if host.contains(":"), !host.hasPrefix("[") { host = "[\(host)]" }
                return host + (parts.port.flatMap { $0 == 443 ? nil : ":\($0)" } ?? "")
            case ("@path", true): return parts.percentEncodedPath
            case ("@query", true): return "?" + (parts.percentEncodedQuery ?? "")
            case ("@status", false): return "200"
            // A component that the message does not have: the signer signs an empty value, the verifier rejects.
            case (_, true): return request.value(forHTTPHeaderField: name) ?? ""
            default: return headers[name] ?? ""
            }
        }

        func sign(_ request: URLRequest, body: Data) throws -> (headers: [String: String], base: String) {
            let prefix = "x-datadog-feature-flags-"
            var headers = responseHeaders
            headers[prefix + "signing-certificate"] = leaf.base64EncodedString()
            headers[prefix + "signing-chain"] = intermediates.map { $0.base64EncodedString() }.joined(separator: ",")
            headers[prefix + "content-digest"] = "sha-256=:" + Data(SHA256.hash(data: body)).base64EncodedString() + ":"
            let covered = components ?? defaultComponents(request, headers: headers)
            let keyID = SHA256.hash(data: leaf).map { String(format: "%02x", $0) }.joined()
            let created = UInt64(now)
            let requestNonce = parameters == nil ? try FlagsResponseSignatureTests.nonce(request) : ""
            let params = parameters ?? (
                ";created=\(created);expires=\(created + 300);nonce=\"\(requestNonce)\";keyid=\"\(keyID)\""
                    + ";alg=\"ecdsa-p256-sha256\";tag=\"datadog.feature-flags.precomputed-assignments.v1\""
            )
            let list = "(" + covered.joined(separator: " ") + ")" + params
            // The base has the canonical serialization: `;req=?1` is `;req`.
            let canonical = covered.map { $0.replacingOccurrences(of: ";req=?1", with: ";req") }
            var lines = try canonical.map { "\($0): " + (try Self.value($0, request: request, headers: headers)) }
            lines.append("\"@signature-params\": " + "(" + canonical.joined(separator: " ") + ")" + params)
            let base = lines.joined(separator: "\n")
            var signature = Self.lowS(try key.signature(for: Data(base.utf8)).rawRepresentation)
            signature = signatureBytes?(signature) ?? signature
            headers["signature-input"] = "feature-flags=" + list
            headers["signature"] = "feature-flags=:" + signature.base64EncodedString() + ":"
            tamper?(&headers)
            return (headers, base)
        }

        static let curveOrder: [UInt8] = [
            0xFF, 0xFF, 0xFF, 0xFF, 0x00, 0x00, 0x00, 0x00, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF,
            0xBC, 0xE6, 0xFA, 0xAD, 0xA7, 0x17, 0x9E, 0x84, 0xF3, 0xB9, 0xCA, 0xC2, 0xFC, 0x63, 0x25, 0x51
        ]

        /// Returns `r || (n - s)`: the other valid encoding of a raw P-256 signature.
        static func flipS(_ raw: Data) -> Data {
            let bytes = [UInt8](raw)
            var s = [UInt8](repeating: 0, count: 32)
            var borrow = 0
            for index in (0..<32).reversed() {
                var digit = Int(curveOrder[index]) - Int(bytes[32 + index]) - borrow
                borrow = digit < 0 ? 1 : 0
                if digit < 0 { digit += 256 }
                s[index] = UInt8(digit)
            }
            return Data(bytes[0..<32] + s)
        }

        /// The low-S form of a raw P-256 signature, as the profile requires.
        static func lowS(_ raw: Data) -> Data {
            let s = [UInt8](raw)[32..<64]
            return [UInt8](flipS(raw))[32..<64].lexicographicallyPrecedes(s) ? flipS(raw) : raw
        }
    }

    private func signer() -> Signer { Signer(key: key) }

    private func signer(_ change: (inout Signer) -> Void) -> Signer {
        var signer = Signer(key: key)
        change(&signer)
        return signer
    }

    private func response(_ request: URLRequest, _ headers: [String: String], status: Int = 200) throws -> HTTPURLResponse {
        try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers))
    }

    private func proof(_ request: URLRequest, _ signer: Signer) throws -> Signature.Proof {
        try Signature.signedProof(
            request: request,
            sent: Signature.signedRequest(request),
            response: response(request, signer.sign(request, body: body).headers)
        )
    }

    @discardableResult
    private func verify(
        _ request: URLRequest,
        _ signer: Signer? = nil,
        body: Data? = nil,
        status: Int = 200,
        at now: TimeInterval = FlagsResponseSignatureTests.now
    ) throws -> Signature.Proof {
        let signed = try (signer ?? self.signer()).sign(request, body: self.body)
        let body = body ?? self.body
        let proof = try Signature.checkResponse(
            request: request,
            response: try response(request, signed.headers, status: status),
            body: body,
            now: Date(timeIntervalSince1970: now)
        )
        try Signature.verifySignature(proof, body: body, leafPublicKey: key.publicKey)
        return proof
    }

    /// Asserts a rejection with its rule code and its reason code.
    private func assertRejects(
        _ rule: String,
        _ reason: Signature.Reason,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ body: () throws -> Void
    ) {
        XCTAssertThrowsError(try body(), file: file, line: line) { error in
            XCTAssertEqual(error as? Signature.Failure, Signature.Failure(reason, rule), file: file, line: line)
        }
    }

    // MARK: - Request

    func testRequestCopyRejectsACommaOrANonASCIIValueInASignedRequestHeader() throws {
        for (name, value, rule) in [
            ("dd-service", "a,b", "combined-semantic-header"),
            ("dd-assignment-token", "t\u{e9}", "request-header-not-ascii"),
            ("dd-client-token", "a,b", "combined-semantic-header")
        ] {
            assertRejects(rule, .unsupportedRequest) { _ = try self.makeRequest(headers: [name: value]) }
        }
        // The capabilities value is a list, so a comma is allowed.
        XCTAssertNoThrow(try makeRequest(headers: ["x-dd-feature-flags-capabilities": "a,b"]))
    }

    func testRequestCopyMustAskForExactlyTheProfileRequiredSet() throws {
        let request = try makeRequest()
        let accept = try XCTUnwrap(request.value(forHTTPHeaderField: "Accept-Signature"))
        for changed in [
            accept.replacingOccurrences(of: #" "dd-client-token";req"#, with: ""),
            accept.replacingOccurrences(of: #""dd-client-token";req"#, with: #""dd-client-token";req "dd-service";req"#),
            accept.replacingOccurrences(of: #""dd-client-token";req"#, with: #""dd-client-token";req "@method";req"#),
            accept + #";keyid="x""#,
            accept + ", " + accept
        ] {
            var copy = request
            copy.setValue(changed, forHTTPHeaderField: "Accept-Signature")
            assertRejects("accept-signature", .unsupportedRequest) { try verify(copy) }
        }
    }

    func testVerifyRejectsAChangedRequestCopy() throws {
        var copy = try makeRequest()
        copy.httpBody = Data("{}".utf8)
        assertRejects("request-digest", .unsupportedRequest) { try verify(copy) }
        // The first failed rule gives the code: a changed body and a repeated header line are `request-digest`.
        copy.addValue("a", forHTTPHeaderField: "dd-service")
        copy.addValue("b", forHTTPHeaderField: "dd-service")
        assertRejects("request-digest", .unsupportedRequest) { try verify(copy) }
        copy = try makeRequest()
        copy.setValue(nil, forHTTPHeaderField: "Accept-Signature")
        assertRejects("accept-signature", .unsupportedRequest) { try verify(copy, signer { $0.parameters = ";created=1" }) }
    }

    func testStep1RequestShape() throws {
        let request = try makeRequest()
        var changes: [(String, (inout URLRequest) -> Void)] = [
            ("GET", { $0.httpMethod = "GET" }),
            ("http", { $0.url = URL(string: "http://preview.ff-cdn.datad0g.com/precompute-assignments") }),
            ("user", { $0.url = URL(string: "https://user@preview.ff-cdn.datad0g.com/precompute-assignments") }),
            ("password", { $0.url = URL(string: "https://user:secret@preview.ff-cdn.datad0g.com/p") }),
            ("fragment", { $0.url = URL(string: "https://preview.ff-cdn.datad0g.com/precompute-assignments#f") })
        ]
        changes.append(("body over 1 MiB", { request in
            request.httpBody = Data(count: 1_024 * 1_024 + 1)
            request.setValue(contentDigest(Data(count: 1_024 * 1_024 + 1)), forHTTPHeaderField: "Content-Digest")
        }))
        for (name, change) in changes {
            var copy = request
            change(&copy)
            XCTAssertThrowsError(try Signature.signedRequest(copy), name) { error in
                XCTAssertEqual(error as? Signature.Failure, Signature.Failure(.unsupportedRequest, "request-shape"), name)
            }
        }
        // The body limit is 1 MiB, inclusive.
        var largest = request
        largest.httpBody = Data(count: 1_024 * 1_024)
        largest.setValue(contentDigest(Data(count: 1_024 * 1_024)), forHTTPHeaderField: "Content-Digest")
        XCTAssertNoThrow(try Signature.signedRequest(largest))
        // The token is not part of the request shape. A request without it fails when the signature covers it.
        var blank = request
        blank.setValue("   ", forHTTPHeaderField: "dd-client-token")
        XCTAssertNoThrow(try Signature.signedRequest(blank))
        var noToken = request
        noToken.setValue(nil, forHTTPHeaderField: "dd-client-token")
        XCTAssertNoThrow(try Signature.signedRequest(noToken))
        assertRejects("covered-component-absent", .invalidProof) { try verify(noToken, signer()) }
    }

    func testStep1AcceptSignatureAndRequestDigestBoundaries() throws {
        let request = try makeRequest()
        let accept = try XCTUnwrap(request.value(forHTTPHeaderField: "Accept-Signature"))
        let nonce = try Self.nonce(request)
        for changed in [
            accept.replacingOccurrences(of: nonce, with: String(nonce.dropLast())),
            accept.replacingOccurrences(of: nonce, with: nonce + "0"),
            accept.replacingOccurrences(of: nonce, with: "z" + nonce.dropFirst()),
            accept.replacingOccurrences(of: "feature-flags=", with: "sig="),
            accept.replacingOccurrences(of: #";alg="ecdsa-p256-sha256""#, with: ""),
            accept.replacingOccurrences(of: "precomputed-assignments.v1", with: "precomputed-assignments.v2"),
            accept.replacingOccurrences(of: #""@method";req"#, with: #""@method";req;bs"#),
            accept + #";nonce="\#(nonce)""#,
            "feature-flags=\"x\""
        ] {
            var copy = request
            copy.setValue(changed, forHTTPHeaderField: "Accept-Signature")
            XCTAssertThrowsError(try Signature.signedRequest(copy), changed) { error in
                XCTAssertEqual(error as? Signature.Failure, Signature.Failure(.unsupportedRequest, "accept-signature"))
            }
        }
        // Any order of the required set is accepted.
        var reordered = request
        reordered.setValue(
            accept.replacingOccurrences(of: #""@status" "content-type""#, with: #""content-type" "@status""#),
            forHTTPHeaderField: "Accept-Signature"
        )
        XCTAssertNoThrow(try Signature.signedRequest(reordered))
        for digest in [nil, "sha-256=:AAAA:", "sha-512=:\(Data(count: 32).base64EncodedString()):", contentDigest(Data())] {
            var copy = request
            copy.setValue(digest, forHTTPHeaderField: "Content-Digest")
            XCTAssertThrowsError(try Signature.signedRequest(copy), digest ?? "nil") { error in
                XCTAssertEqual(error as? Signature.Failure, Signature.Failure(.unsupportedRequest, "request-digest"))
            }
        }
        // The request headers that the profile allows are read in any letter case and trimmed.
        let sent = try Signature.signedRequest(try makeRequest(headers: ["DD-Service": "  checkout\t"]))
        XCTAssertEqual(sent.sentHeaders, ["content-digest", "dd-client-token", "content-type", "dd-service"])
        XCTAssertEqual(sent.nonce.count, 32)
    }

    func testResponseBodyLimitIsTwoMiBInclusive() throws {
        let request = try makeRequest()
        let largest = Data(count: 2 * 1_024 * 1_024)
        let signed = try signer().sign(request, body: largest)
        XCTAssertNoThrow(
            try Signature.checkResponse(request: request, response: response(request, signed.headers), body: largest, now: Date(timeIntervalSince1970: Self.now))
        )
        assertRejects("response-too-large", .responseTooLarge) { try verify(request, body: largest + Data([0])) }
    }

    // MARK: - Accepted response and the signature base

    func testValidResponseIsAcceptedAndTheBaseMatchesTheProfile() throws {
        let request = try makeRequest(url: "https://Preview.FF-CDN.datad0g.com:443/precompute-assignments")
        let signer = signer()
        let lines = try proof(request, signer).signatureBase.split(separator: "\n").map(String.init)
        XCTAssertEqual(Array(lines.prefix(1)), [#""@status": 200"#])
        XCTAssertTrue(lines.contains(#""@authority";req: preview.ff-cdn.datad0g.com"#), "Lowercase, no default port")
        XCTAssertTrue(lines.contains(#""@path";req: /precompute-assignments"#))
        XCTAssertTrue(lines.contains(#""@query";req: ?"#), "An absent query is \"?\"")
        XCTAssertTrue(lines.contains(#""dd-client-token";req: fixture-token"#))
        XCTAssertTrue(try XCTUnwrap(lines.last).hasPrefix(#""@signature-params": ("@status" "content-type" "#))
        XCTAssertEqual(lines.joined(separator: "\n"), try signer.sign(request, body: body).base)
        let proof = try verify(request)
        XCTAssertEqual(proof.created, UInt64(Self.now))
        XCTAssertEqual(proof.expires, UInt64(Self.now) + 300)
        XCTAssertEqual(proof.leafDER, signer.leaf)
        XCTAssertEqual(proof.intermediateDERs, signer.intermediates)
        XCTAssertEqual(proof.keyID, SHA256.hash(data: signer.leaf).map { String(format: "%02x", $0) }.joined())
        XCTAssertTrue(proof.verifiedResponseHeaders.isEmpty)
        XCTAssertNil(proof.minimumNotBefore)
    }

    func testOnlyTheGivenPublicKeyVerifies() throws {
        let request = try makeRequest()
        let signed = try signer().sign(request, body: body)
        // A malformed point cannot become a key, so it cannot reach `verifySignature`.
        XCTAssertThrowsError(try P256.Signing.PublicKey(x963Representation: Data(count: 65)))
        for key in [P256.Signing.PrivateKey().publicKey] {
            let proof = try Signature.checkResponse(
                request: request,
                response: try response(request, signed.headers),
                body: body,
                now: Date(timeIntervalSince1970: Self.now)
            )
            XCTAssertThrowsError(try Signature.verifySignature(proof, body: body, leafPublicKey: key)) { error in
                XCTAssertEqual(error as? Signature.Failure, Signature.Failure(.invalidSignature, "signature-mismatch"))
            }
        }
    }

    func testQueryKeepsTheRequestEscapingAndAnEmptyQueryIsAQuestionMark() throws {
        for (url, expected) in [
            ("https://preview.ff-cdn.datad0g.com/precompute-assignments?", "?"),
            ("https://preview.ff-cdn.datad0g.com/precompute-assignments?dd_env=a%20b&x=1", "?dd_env=a%20b&x=1"),
            ("https://[::1]:8443/p%2Fq", "?")
        ] {
            let request = try makeRequest(url: url)
            let base = try proof(request, signer { $0.components = Signer.minimal }).signatureBase
            XCTAssertTrue(base.contains("\"@query\";req: \(expected)\n"), url)
        }
        let ipv6 = try makeRequest(url: "https://[::1]:8443/p%2Fq")
        let base = try proof(ipv6, signer { $0.components = Signer.minimal }).signatureBase
        XCTAssertTrue(base.contains("\"@authority\";req: [::1]:8443\n"))
        XCTAssertTrue(base.contains("\"@path\";req: /p%2Fq\n"))
    }

    // MARK: - Rule 1, 2: required and allowed components

    func testRule1EveryRequiredComponentMustBeCovered() throws {
        let request = try makeRequest()
        let all = signer().defaultComponents(request, headers: [:])
        for removed in Signer.required {
            assertRejects("required-component-missing", .invalidProof) {
                try verify(request, signer { $0.components = all.filter { $0 != removed } })
            }
        }
        // Any order is accepted.
        XCTAssertNoThrow(try verify(request, signer { $0.components = all.reversed() }))
    }

    func testRule2OnlyTheAllowedSetAndTheBareReqParameterAreAccepted() throws {
        let request = try makeRequest()
        let base = signer().defaultComponents(request, headers: [:])
        // `;req=?1` is the same parsed value as `;req`.
        XCTAssertNoThrow(try verify(request, signer { $0.components = base.map { $0.replacingOccurrences(of: ";req", with: ";req=?1") } }))
        let extras = [
            #""@scheme";req"#, #""x-use-cache";req"#, #""@status";req"#, #""@method""#, #""dd-client-token""#,
            #""content-type";sf"#, #""content-type";req;bs"#, #""Content-Type""#, #""signature""#
        ]
        for extra in extras {
            assertRejects("component-not-allowed", .invalidProof) { try verify(request, signer { $0.components = base + [extra] }) }
        }
        assertRejects("component-duplicate", .invalidProof) {
            try verify(request, signer { $0.components = base + [#""@method";req"#] })
        }
    }

    // MARK: - Rule 3: bind what you sent

    func testRule3EverySentRequestHeaderMustBeCovered() throws {
        let request = try makeRequest(headers: ["dd-service": "checkout"])
        let all = signer().defaultComponents(request, headers: [:])
        XCTAssertTrue(all.contains(#""dd-service";req"#))
        XCTAssertNoThrow(try verify(request))
        assertRejects("request-header-not-covered", .invalidProof) {
            try verify(request, signer { $0.components = all.filter { $0 != #""dd-service";req"# } })
        }
        // A covered request header that the request does not have.
        assertRejects("covered-component-absent", .invalidProof) {
            try verify(request, signer { $0.components = all + [#""x-rkyv";req"#] })
        }
    }

    // MARK: - Rule 4: act only on covered headers

    func testRule4ActOnHeadersAreUsedOnlyWhenCovered() throws {
        let request = try makeRequest()
        var signer = signer()
        signer.responseHeaders["dd-flag-selection-ignored"] = "invalid"
        signer.responseHeaders["x-datadog-feature-flags-minimum-leaf-not-before"] = "1795000000"
        let covered = try verify(request, signer)
        XCTAssertEqual(covered.verifiedResponseHeaders.map(\.name), ["dd-flag-selection-ignored", "x-datadog-feature-flags-minimum-leaf-not-before"])
        XCTAssertEqual(covered.verifiedResponseHeaders.map(\.value), ["invalid", "1795000000"])
        XCTAssertEqual(covered.minimumNotBefore, 1_795_000_000)

        signer.components = Signer.minimal
        let uncovered = try verify(try makeRequest(), signer)
        XCTAssertTrue(uncovered.verifiedResponseHeaders.isEmpty)
        XCTAssertNil(uncovered.minimumNotBefore)

        // `UInt64(_:)` accepts "+1" and "-0", so these check the first-byte rule.
        for value in ["0123", "-1", "-0", "+1", "+0", "9007199254740992", "12345678901234567", ""] {
            assertRejects("minimum-leaf-not-before-syntax", .invalidProof) {
                try verify(try makeRequest(), self.signer { $0.responseHeaders["x-datadog-feature-flags-minimum-leaf-not-before"] = value })
            }
        }
    }

    // MARK: - Rule 5: single values only

    func testRule5RepeatedOrNonASCIICoveredResponseHeaderIsRejected() throws {
        let request = try makeRequest()
        // `HTTPURLResponse` joins repeated lines with ", ".
        assertRejects("combined-response-header", .invalidProof) {
            try verify(request, signer { $0.responseHeaders = ["content-type": "application/json, text/plain"] })
        }
        assertRejects("header-value-not-ascii", .invalidProof) {
            try verify(request, signer { $0.responseHeaders = ["content-type": "application/js\u{f6}n"] })
        }
        // A repeated chain line arrives as "<chain>, <chain>": the space fails the chain encoding.
        assertRejects("chain-encoding", .invalidProof) {
            try verify(request, signer { $0.tamper = { $0["x-datadog-feature-flags-signing-chain"]! += ", AAAA" } })
        }
    }

    // MARK: - Rule 6: parameters

    func testRule6EveryParameterIsChecked() throws {
        let request = try makeRequest()
        let keyID = SHA256.hash(data: signer().leaf).map { String(format: "%02x", $0) }.joined()
        let requestNonce = try Self.nonce(request)
        let now = UInt64(Self.now)
        func params(
            created: String? = "\(now)",
            expires: String? = "\(now + 300)",
            nonce: String? = nil,
            keyid: String? = nil,
            alg: String? = #""ecdsa-p256-sha256""#,
            tag: String? = #""datadog.feature-flags.precomputed-assignments.v1""#
        ) -> String {
            let pairs = [
                ("created", created), ("expires", expires), ("nonce", nonce ?? "\"\(requestNonce)\""), ("keyid", keyid ?? "\"\(keyID)\""),
                ("alg", alg), ("tag", tag)
            ]
            return pairs
                .compactMap { key, value in value.map { ";\(key)=\($0)" } }
                .joined()
        }
        let cases: [(String, String)] = [
            (params(alg: nil), "parameter-alg"),
            (params(alg: #""ecdsa-p256-sha512""#), "parameter-alg"),
            (params(alg: "ecdsa-p256-sha256"), "parameter-alg"),
            (params(tag: nil), "parameter-tag"),
            (params(tag: #""datadog.feature-flags.precomputed-assignments.v2""#), "parameter-tag"),
            (params(nonce: #""00000000000000000000000000000000""#), "parameter-nonce"),
            (params(nonce: "1"), "parameter-nonce"),
            (params(keyid: "\"" + String(repeating: "0", count: 64) + "\""), "parameter-keyid"),
            (params(keyid: "\"" + keyID.uppercased() + "\""), "parameter-keyid"),
            (params(created: nil), "parameter-created"),
            (params(created: "-1"), "parameter-created"),
            (params(created: "\"\(now)\""), "parameter-created"),
            (params(expires: nil), "parameter-expires"),
            (params(expires: "1.5"), "parameter-expires")
        ]
        for (parameters, rule) in cases {
            assertRejects(rule, .invalidProof) { try verify(request, signer { $0.parameters = parameters }) }
        }
        // A parameter that rule 6 does not name is rejected.
        assertRejects("parameter-unknown", .invalidProof) {
            try verify(request, signer { $0.parameters = params() + #";ext="x""# })
        }
        // The six named parameters come first: a wrong `alg` with an unknown parameter is `parameter-alg`.
        assertRejects("parameter-alg", .invalidProof) {
            try verify(request, signer { $0.parameters = params(alg: #""ed25519""#) + #";ext="x""# })
        }
        // A parameter key that occurs twice is a syntax error.
        assertRejects("signature-input-syntax", .invalidProof) {
            try verify(request, signer { $0.parameters = params() + ";created=\(now)" })
        }
    }

    // MARK: - Rule 7: one signature

    func testRule7ExactlyOneFFELabelAndOtherLabelsAreIgnored() throws {
        let request = try makeRequest()
        let otherLabel = signer {
            $0.tamper = { headers in
                headers["signature-input"] = #"sig1=("@status");created=1, "# + headers["signature-input"]!
                headers["signature"] = "sig1=:AAAA:, " + headers["signature"]!
            }
        }
        XCTAssertNoThrow(try verify(request, otherLabel))
        // A repeated field line arrives joined with ", ".
        assertRejects("duplicate-proof", .invalidProof) {
            try verify(request, signer { $0.tamper = { $0["signature-input"] = $0["signature-input"]! + ", " + $0["signature-input"]! } })
        }
        assertRejects("duplicate-proof", .invalidProof) {
            try verify(request, signer { $0.tamper = { $0["signature"] = $0["signature"]! + ", " + $0["signature"]! } })
        }
        assertRejects("missing-proof", .missingProof) {
            try verify(request, signer { $0.tamper = { $0["signature-input"] = #"other=("@status")"# } })
        }
        assertRejects("missing-proof", .missingProof) { try verify(request, signer { $0.tamper = { $0["signature"] = nil } }) }
        assertRejects("missing-proof", .missingProof) {
            try verify(request, signer { $0.tamper = { $0["x-datadog-feature-flags-content-digest"] = nil } })
        }
        // An empty proof header counts as absent.
        for name in [
            "x-datadog-feature-flags-signing-certificate",
            "x-datadog-feature-flags-signing-chain",
            "x-datadog-feature-flags-content-digest",
        ] {
            assertRejects("missing-proof", .missingProof) { try verify(request, signer { $0.tamper = { $0[name] = " " } }) }
        }
        assertRejects("signature-input-syntax", .invalidProof) {
            try verify(request, signer { $0.tamper = { $0["signature-input"] = $0["signature-input"]! + "," } })
        }
        assertRejects("signature-input-syntax", .invalidProof) {
            try verify(request, signer { $0.tamper = { $0["signature-input"] = #"feature-flags=("@status" @method);created=1"# } })
        }
        assertRejects("signature-syntax", .invalidProof) {
            try verify(request, signer { $0.tamper = { $0["signature"] = #"feature-flags="AAAA""# } })
        }
        assertRejects("signature-syntax", .invalidProof) {
            try verify(request, signer { $0.tamper = { $0["signature"] = "feature-flags=:AAA:" } })
        }
        assertRejects("response-status", .invalidProof) { try verify(request, status: 203) }
    }

    // MARK: - Certificate headers (encoding only)

    func testCertificateHeadersAreCheckedForTheirEncodingOnly() throws {
        let request = try makeRequest()
        assertRejects("certificate-base64", .invalidProof) {
            try verify(request, signer { $0.tamper = { $0["x-datadog-feature-flags-signing-certificate"] = "AAA" } })
        }
        // `certificate-size` and `chain-count` are `invalid-proof` for the leaf and for each intermediate.
        assertRejects("certificate-size", .invalidProof) { try verify(request, signer { $0.leaf = Data(count: 4_097) }) }
        for index in 0..<6 {
            var intermediates = Array(repeating: Data([1]), count: 6)
            intermediates[index] = Data(count: 4_097)
            assertRejects("certificate-size", .invalidProof) { try verify(request, signer { $0.intermediates = intermediates }) }
        }
        XCTAssertNoThrow(try verify(request, signer { $0.leaf = Data(count: 4_096) }))
        XCTAssertNoThrow(try verify(request, signer { $0.intermediates = Array(repeating: Data(count: 4_096), count: 6) }))
        assertRejects("chain-count", .invalidProof) { try verify(request, signer { $0.intermediates = Array(repeating: Data([1]), count: 7) }) }
        assertRejects("chain-count", .invalidProof) { try verify(request, signer { $0.tamper = { $0["x-datadog-feature-flags-signing-chain"] = Array(repeating: "AQ==", count: 7).joined(separator: ",") } }) }
        // One oversized entry is `certificate-size`, not `chain-count`: the count is valid.
        assertRejects("certificate-size", .invalidProof) {
            try verify(request, signer { $0.tamper = { $0["x-datadog-feature-flags-signing-chain"] = String(repeating: "A", count: 17_000) } })
        }
        assertRejects("chain-encoding", .invalidProof) {
            try verify(request, signer { $0.tamper = { $0["x-datadog-feature-flags-signing-chain"] = "AQ==,," } })
        }
        // The key ID binds the leaf bytes.
        assertRejects("parameter-keyid", .invalidProof) {
            try verify(request, signer { $0.tamper = { $0["x-datadog-feature-flags-signing-certificate"] = Data([1]).base64EncodedString() } })
        }
        XCTAssertNoThrow(try verify(request, signer { $0.intermediates = [Data([1]), Data([2]), Data([3])] }))
    }

    // MARK: - Rule 9: time

    func testRule9CreatedAndExpiresAreCheckedAtNow() throws {
        let request = try makeRequest()
        XCTAssertNoThrow(try verify(request, at: Self.now + 299))
        XCTAssertNoThrow(try verify(request, at: Self.now - 30), "`created` can be up to 30 s in the future")
        assertRejects("response-time", .expiredProof) { try verify(request, at: Self.now + 300) }
        assertRejects("response-time", .expiredProof) { try verify(request, at: Self.now - 31) }
        let created = UInt64(Self.now)
        let nonce = try Self.nonce(request)
        let keyID = SHA256.hash(data: signer().leaf).map { String(format: "%02x", $0) }.joined()
        for expires in [created, created + 301] {
            let parameters = ";created=\(created);expires=\(expires);nonce=\"\(nonce)\";keyid=\"\(keyID)\""
                + ";alg=\"ecdsa-p256-sha256\";tag=\"datadog.feature-flags.precomputed-assignments.v1\""
            assertRejects("response-time", .expiredProof) { try verify(request, signer { $0.parameters = parameters }) }
        }
    }

    // MARK: - Rule 11: signature

    func testRule11SignatureIsRawRAndSOfExactly64BytesInRange() throws {
        let request = try makeRequest()
        let order = Data(Signer.curveOrder)
        assertRejects("signature-length", .invalidProof) {
            try verify(request, signer { $0.signatureBytes = { $0.prefix(63) } })
        }
        assertRejects("signature-length", .invalidProof) {
            try verify(request, signer { $0.signatureBytes = { (try? P256.Signing.ECDSASignature(rawRepresentation: $0))!.derRepresentation } })
        }
        assertRejects("signature-encoding", .invalidProof) {
            try verify(request, signer { $0.signatureBytes = { $0.prefix(32) + Data(count: 32) } })
        }
        assertRejects("signature-encoding", .invalidProof) {
            try verify(request, signer { $0.signatureBytes = { order + $0.suffix(32) } })
        }
        assertRejects("signature-mismatch", .invalidSignature) {
            try verify(request, signer { $0.signatureBytes = { var data = $0; data[10] ^= 1; return data } })
        }
        // A high-S signature (n - s) is a second encoding of the same signature. The profile requires low-S.
        assertRejects("signature-high-s", .invalidProof) {
            try verify(request, signer { $0.signatureBytes = Signer.flipS })
        }
        // The high-S check runs before the signature check: a high-S value that does not verify is `signature-high-s`.
        assertRejects("signature-high-s", .invalidProof) {
            try verify(request, signer { $0.signatureBytes = { var data = Signer.flipS($0); data[10] ^= 1; return data } })
        }
        // `s = (n - 1) / 2` is the largest low-S value: the check accepts it, and the signature check rejects it.
        let half = Data([
            0x7F, 0xFF, 0xFF, 0xFF, 0x80, 0x00, 0x00, 0x00, 0x7F, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF,
            0xDE, 0x73, 0x7D, 0x56, 0xD3, 0x8B, 0xCF, 0x42, 0x79, 0xDC, 0xE5, 0x61, 0x7E, 0x31, 0x92, 0xA8
        ])
        assertRejects("signature-mismatch", .invalidSignature) {
            try verify(request, signer { $0.signatureBytes = { $0.prefix(32) + half } })
        }
        var halfPlusOne = [UInt8](half)
        halfPlusOne[31] += 1
        assertRejects("signature-high-s", .invalidProof) {
            try verify(request, signer { $0.signatureBytes = { $0.prefix(32) + halfPlusOne } })
        }
        XCTAssertNoThrow(try verify(request))
    }

    // MARK: - Rule 12: body

    func testRule12BodyMustMatchTheResponseDigest() throws {
        let request = try makeRequest()
        assertRejects("response-digest", .invalidSignature) { try verify(request, body: Data("{}".utf8)) }
        for value in ["sha-512=:AAAA:", "sha-256=:AAAA:", "sha-256=AAAA", "sha-256=:\(Data(count: 32).base64EncodedString()):;x"] {
            assertRejects("response-digest-syntax", .invalidProof) {
                try verify(request, signer { $0.tamper = { $0["x-datadog-feature-flags-content-digest"] = value } })
            }
        }
        assertRejects("response-too-large", .responseTooLarge) { try verify(request, body: Data(count: 2 * 1_024 * 1_024 + 1)) }
    }

    // MARK: - Step order

    func testTheDigestAndTheSignatureBytesAreCheckedAfterTheChain() throws {
        let request = try makeRequest()
        let now = Date(timeIntervalSince1970: Self.now)
        let leafKey = key.publicKey
        // Entry point 1 (steps 1 to 8) accepts a wrong body and a high-S signature: steps 10 and 11 decide them.
        let highS = try signer { $0.signatureBytes = Signer.flipS }.sign(request, body: body)
        let proof = try Signature.checkResponse(request: request, response: response(request, highS.headers), body: Data("{}".utf8), now: now)
        assertRejects("response-digest", .invalidSignature) { try Signature.verifySignature(proof, body: Data("{}".utf8), leafPublicKey: leafKey) }
        assertRejects("signature-high-s", .invalidProof) { try Signature.verifySignature(proof, body: self.body, leafPublicKey: leafKey) }
        // The digest check (step 10) runs before the signature checks (step 11).
        assertRejects("response-digest", .invalidSignature) { try Signature.verifySignature(proof, body: Data(), leafPublicKey: P256.Signing.PrivateKey().publicKey) }
        // The time check (step 8) is in entry point 1.
        assertRejects("response-time", .expiredProof) {
            _ = try Signature.checkResponse(request: request, response: self.response(request, highS.headers), body: self.body, now: now + 300)
        }
    }
}

/// Conformance with the shared corpus (`corpus.json` in ffe-system-test-data). This verifier has no certificate code,
/// so the test takes the leaf public key from the leaf certificate of each case.
final class FlagsResponseSignatureCorpusTests: XCTestCase {
    private struct Corpus: Decodable {
        let cases: [Case]
    }

    private struct Message: Decodable {
        let method: String?
        let url: String?
        let status: Int?
        let headers: [[String]]
        let body_base64: String
    }

    private struct Case: Decodable {
        let id: String
        let now: TimeInterval
        let request: Message
        let response: Message
        let expected_accept: Bool
        let rejection_reason: String?
        let sdk_reason: String?
        let signature_base: String?
        let verified_response_headers: [String: String]?
        let rule_code_informative: Bool?
        let platform_dependent: Bool?
    }

    /// The chain rule codes (step 9 of the profile). The certificate chain verifier decides these cases.
    static let chainRuleCodes: Set<String> = [
        "certificate-time", "certificate-encoding", "chain-root", "chain-link", "chain-name", "leaf-eku", "root-eku",
        "root-path-length", "intermediate-path-length", "leaf-basic-constraints", "leaf-key-usage", "leaf-lifetime",
        "intermediate-basic-constraints", "intermediate-key-usage", "intermediate-eku", "critical-extension",
        "unsupported-constraint", "key-identifier", "validity-containment", "leaf-site-host", "name-constraints",
        "certificate-serial"
    ]

    /// The cases of the pinned corpus whose expected rejection is a chain rule. This verifier must accept them.
    static let chainCases = 41

    /// The SDK's own request copy. `URLRequest` joins repeated lines with ",".
    private func request(_ message: Message) throws -> URLRequest {
        var request = URLRequest(url: try XCTUnwrap(URL(string: XCTUnwrap(message.url))))
        request.httpMethod = message.method
        request.httpBody = try XCTUnwrap(Data(base64Encoded: message.body_base64))
        for header in message.headers {
            request.addValue(header[1], forHTTPHeaderField: header[0])
        }
        return request
    }

    /// `HTTPURLResponse` joins repeated lines with ", ", as `URLSession` does.
    private func response(_ message: Message, url: URL) throws -> HTTPURLResponse {
        var names: [String: String] = [:]
        var fields: [String: String] = [:]
        for header in message.headers {
            let name = names[header[0].lowercased(), default: header[0]]
            names[header[0].lowercased()] = name
            fields[name] = fields[name].map { $0 + ", " + header[1] } ?? header[1]
        }
        return try XCTUnwrap(HTTPURLResponse(url: url, statusCode: XCTUnwrap(message.status), httpVersion: "HTTP/1.1", headerFields: fields))
    }

    /// The key of the SEC1 point that follows the P-256 `SubjectPublicKeyInfo` prefix in the leaf DER of the case,
    /// if any. A test shortcut for the chain verifier, which gives this key in production.
    private func leafPublicKey(_ message: Message) -> P256.Signing.PublicKey? {
        let spkiPrefix: [UInt8] = [
            0x30, 0x59, 0x30, 0x13, 0x06, 0x07, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01, 0x06, 0x08, 0x2A, 0x86, 0x48,
            0xCE, 0x3D, 0x03, 0x01, 0x07, 0x03, 0x42, 0x00
        ]
        guard let value = message.headers.first(where: { $0[0].lowercased() == FlagsResponseSignature.certificateHeader })?[1],
            let der = Data(base64Encoded: value.trimmingCharacters(in: .whitespaces))
        else {
            return nil
        }
        let bytes = [UInt8](der)
        guard bytes.count >= spkiPrefix.count + 65 else {
            return nil
        }
        for start in 0...(bytes.count - spkiPrefix.count - 65) where Array(bytes[start..<start + spkiPrefix.count]) == spkiPrefix {
            return try? P256.Signing.PublicKey(x963Representation: bytes[(start + spkiPrefix.count)..<(start + spkiPrefix.count + 65)])
        }
        return nil
    }

    // swiftlint:disable:next function_body_length cyclomatic_complexity
    func testEveryResponseCaseOfThePinnedCorpus() throws {
        let data = try Data(contentsOf: Self.fixture("corpus.json"))
        let manifest = try JSONSerialization.jsonObject(with: Data(contentsOf: Self.fixture("manifest.json"))) as? [String: Any]
        let entry = (manifest?["files"] as? [String: Any])?["corpus.json"] as? [String: Any]
        XCTAssertEqual(entry?["sha256"] as? String, SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
        let corpus = try JSONDecoder().decode(Corpus.self, from: data)
        XCTAssertEqual(corpus.cases.count, entry?["response_cases"] as? Int)
        XCTAssertEqual(corpus.cases.filter(\.expected_accept).count, entry?["accepted"] as? Int)

        var differences: [String] = []
        var accepted = 0
        var rejected = 0
        var chainCases: [String] = []
        for vector in corpus.cases {
            func differ(_ description: String) { differences.append("\(vector.id): \(description)") }
            let request = try request(vector.request)
            let isChainCase = Self.chainRuleCodes.contains(vector.rejection_reason ?? "")
            // Entry point 1, then (the chain verifier decides a chain case here) entry point 2 with the leaf key.
            let response = try response(vector.response, url: try XCTUnwrap(request.url))
            let body = try XCTUnwrap(Data(base64Encoded: vector.response.body_base64))
            let result: Result<FlagsResponseSignature.Proof, FlagsResponseSignature.Failure>
            do {
                let proof = try FlagsResponseSignature.checkResponse(
                    request: request,
                    response: response,
                    body: body,
                    now: Date(timeIntervalSince1970: vector.now)
                )
                if !isChainCase {
                    try FlagsResponseSignature.verifySignature(proof, body: body, leafPublicKey: XCTUnwrap(leafPublicKey(vector.response), vector.id))
                }
                result = .success(proof)
            } catch let failure as FlagsResponseSignature.Failure {
                result = .failure(failure)
            }
            switch result {
            case .success(let proof):
                if isChainCase {
                    // The chain verifier rejects this case. This verifier must not reject it for a reason of its own.
                    chainCases.append(vector.id)
                    continue
                }
                guard vector.expected_accept else {
                    differ("accepted, expected \(vector.sdk_reason ?? "") \(vector.rejection_reason ?? "")")
                    continue
                }
                accepted += 1
                let verified = Dictionary(proof.verifiedResponseHeaders.map { ($0.name, $0.value) }) { first, _ in first }
                if proof.signatureBase != vector.signature_base || verified != vector.verified_response_headers ?? [:] {
                    differ("the signature base or the verified headers differ")
                }
            case .failure(let failure):
                guard !vector.expected_accept, !isChainCase else {
                    differ("rejected with \(failure.reason.rawValue) \(failure.rule), expected \(isChainCase ? "accept by this verifier" : "accept")")
                    continue
                }
                rejected += 1
                // A repeated capabilities line is not visible on iOS. The case asserts only the rejection.
                guard vector.platform_dependent != true else {
                    continue
                }
                if failure.reason.rawValue != vector.sdk_reason {
                    differ("reason \(failure.reason.rawValue) \(failure.rule), expected \(vector.sdk_reason ?? "") \(vector.rejection_reason ?? "")")
                } else if vector.rule_code_informative != true, failure.rule != vector.rejection_reason {
                    // A repeated field line arrives joined, so its rule code is informative.
                    differ("rule \(failure.rule), expected \(vector.rejection_reason ?? "")")
                }
            }
        }
        print("RFC 9421 corpus: \(accepted) accepted, \(rejected) rejected, \(chainCases.count) chain cases passed to the chain verifier")
        print("Chain cases: \(chainCases.joined(separator: " "))")
        XCTAssertEqual(differences, [], differences.joined(separator: "\n"))
        XCTAssertEqual(accepted, 75)
        XCTAssertEqual(rejected, 203 - Self.chainCases)
        XCTAssertEqual(chainCases.count, Self.chainCases)
    }

    /// The fixtures are git-ignored and fetched by `make feature-flags-fixtures-pull`, like the precomputed corpus.
    private static func fixture(_ name: String) throws -> URL {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // Client
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // DatadogFlags
            .appendingPathComponent("Fixtures/response-signing-v1")
            .appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else {
            XCTFail("Shared fixture response-signing-v1/\(name) is missing. Run `make feature-flags-fixtures-pull`.")
            throw CocoaError(.fileNoSuchFile)
        }
        return url
    }
}

/// The strict RFC 8941 parser and serializer.
final class FlagsStructuredFieldsTests: XCTestCase {
    private typealias SF = FlagsStructuredFields

    private func roundTrip(_ value: String) throws -> String {
        try SF.parseDictionary(value)
            .map { key, member in
                switch member {
                case .item(let item):
                    return item.value == .boolean(true) ? key + SF.serialize(parameters: item.parameters) : key + "=" + SF.serialize(item: item)
                case let .innerList(items, parameters):
                    return key + "=" + SF.serialize(innerList: items, parameters: parameters)
                }
            }
            .joined(separator: ", ")
    }

    func testParsesAndSerializesEveryBareItemType() throws {
        XCTAssertEqual(
            try roundTrip(#"a=1, b=-2, c=1.50, d="x\"y\\z", e=tok/en:1, f=:AAEC:, g=?0, h, i;p=?1;q=0.0"#),
            #"a=1, b=-2, c=1.5, d="x\"y\\z", e=tok/en:1, f=:AAEC:, g=?0, h, i;p;q=0.0"#
        )
        XCTAssertEqual(try roundTrip(#"sig=("@a";req "b"  "c");created=1;k="v""#), #"sig=("@a";req "b" "c");created=1;k="v""#)
        XCTAssertEqual(try roundTrip("  a=1 ,\tb=2  "), "a=1, b=2")
        XCTAssertTrue(try SF.parseDictionary("").isEmpty)
    }

    /// The parse time grows linearly with the field size. A quadratic parser takes many seconds on these values.
    func testParseTimeIsLinearInTheFieldSize() throws {
        let size = 256 * 1_024
        let shapes: [(String, (Int) -> String)] = [
            ("inner list", { "feature-flags=(" + Array(repeating: #""@status";req"#, count: $0 / 14).joined(separator: " ") + ")" }),
            ("members", { Array(repeating: "a=1", count: $0 / 5).joined(separator: ", ") }),
            ("parameters", { "a" + String(repeating: ";k=?1", count: $0 / 5) }),
            ("byte sequence", { "a=:" + Data(count: $0 / 4 * 3).base64EncodedString() + ":" }),
            ("string", { "a=\"" + String(repeating: "x\\\"", count: $0 / 3) + "\"" }),
            ("token", { "a=" + String(repeating: "t", count: $0) }),
            ("spaces", { String(repeating: " ", count: $0) + "a=1" + String(repeating: " ", count: $0) })
        ]
        for (name, make) in shapes {
            let small = make(size / 8)
            let large = make(size)
            XCTAssertGreaterThanOrEqual(large.utf8.count, size - 64, name)
            let start = Date()
            XCTAssertNoThrow(try SF.parseDictionary(small), name)
            let smallTime = Date().timeIntervalSince(start)
            let middle = Date()
            XCTAssertNoThrow(try SF.parseDictionary(large), name)
            let largeTime = Date().timeIntervalSince(middle)
            XCTAssertLessThan(largeTime, 1, "\(name): \(largeTime) s for \(large.utf8.count) bytes")
            // 8 times the size takes about 8 times as long. A quadratic parser takes about 64 times as long.
            XCTAssertLessThan(largeTime, max(smallTime, 0.005) * 32, "\(name): \(smallTime) s, then \(largeTime) s")
        }
    }

    func testAResponseWithALargeSignatureInputIsRejectedQuickly() throws {
        var request = URLRequest(url: try XCTUnwrap(URL(string: "https://preview.ff-cdn.datad0g.com/p")))
        request.httpMethod = "POST"
        request.setValue("token", forHTTPHeaderField: "dd-client-token")
        request = try signedRequestCopy(request)
        let list = Array(repeating: #""@method";req"#, count: 20_000).joined(separator: " ")
        let response = try XCTUnwrap(HTTPURLResponse(
            url: try XCTUnwrap(request.url),
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: ["signature-input": "feature-flags=(\(list));created=1", "signature": "feature-flags=:AAAA:"]
        ))
        let start = Date()
        XCTAssertThrowsError(try FlagsResponseSignature.checkResponse(request: request, response: response, body: Data(), now: Date()))
        XCTAssertLessThan(Date().timeIntervalSince(start), 1)
    }

    func testKeepsDuplicateKeysSoTheCallerCanRejectThem() throws {
        XCTAssertEqual(try SF.parseDictionary("a=1, a=2").map(\.key), ["a", "a"])
    }

    func testRejectsEverythingOutsideRFC8941() {
        for value in [
            "a=1,", "A=1", "a=@1", #"a=%"x""#, "a=1234567890123456", "a=1.2345", "a=1234567890123.1", "a=:AAA:",
            "a=:AA=A:", #"a="\x""#, "a=\"x", "a=(1 2", "a=(1,2)", "a=?2", "a=1 b=2", "a=\u{e9}", "a=\"\u{1}\"", ",a=1",
            "a=1;", "a=-", "a=1.", "a=\"x\"y"
        ] {
            XCTAssertThrowsError(try SF.parseDictionary(value), value)
        }
    }
}
