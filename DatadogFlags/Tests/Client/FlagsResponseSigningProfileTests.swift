/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
import CryptoKit
import TestUtilities
import DatadogInternal

@_spi(Internal)
@testable import DatadogFlags

/// Response signing v1: the FFE profile of RFC 9421 (`PROFILE.md` in ffe-system-test-data). One test group for each
/// verifier rule. The test signer builds the signature base on its own, from the profile text.
final class FlagsResponseSigningProfileTests: XCTestCase {
    private typealias Verifier = FlagsResponseVerifier
    private let body = Data.mockAnyFlagAssignmentsResponse()

    // MARK: - Fixtures

    private func makeVerifier(
        mode: Flags.ResponseSigningMode = .required,
        root: String = "root-a",
        store: any FlagsSigningFloorStore = InMemorySigningFloorStore()
    ) throws -> Verifier {
        Verifier(
            configuration: .init(
                mode: mode,
                trustedRootCertificates: [try SigningChainFixture.root(root)]
            ),
            floorStore: store
        )
    }

    private func makeRequest(
        _ verifier: Verifier,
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
        return try verifier.prepare(request)
    }

    private static func nonce(_ request: URLRequest) throws -> String {
        let accept = try XCTUnwrap(request.value(forHTTPHeaderField: "Accept-Signature"))
        let start = try XCTUnwrap(accept.range(of: #"nonce=""#)).upperBound
        return String(accept[start...].prefix(32))
    }

    /// The edge signer of the profile: covered components, parameters, and the raw `r || s` signature.
    private struct Signer {
        var credential = "two-intermediates"
        var now = SigningChainFixture.now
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
            let fixture = try SigningChainFixture.credential(credential)
            let prefix = "x-datadog-feature-flags-"
            var headers = responseHeaders
            headers[prefix + "signing-certificate"] = fixture.leaf.base64EncodedString()
            headers[prefix + "signing-chain"] = fixture.intermediates.map { $0.base64EncodedString() }.joined(separator: ",")
            headers[prefix + "content-digest"] = "sha-256=:" + Data(SHA256.hash(data: body)).base64EncodedString() + ":"
            let covered = components ?? defaultComponents(request, headers: headers)
            let keyID = SHA256.hash(data: fixture.leaf).map { String(format: "%02x", $0) }.joined()
            let created = UInt64(now)
            let requestNonce = parameters == nil ? try nonce(request) : ""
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
            var signature = SigningChainFixture.lowS(try fixture.key.signature(for: Data(base.utf8)).rawRepresentation)
            signature = signatureBytes?(signature) ?? signature
            headers["signature-input"] = "ffe=" + list
            headers["signature"] = "ffe=:" + signature.base64EncodedString() + ":"
            tamper?(&headers)
            return (headers, base)
        }

        private func nonce(_ request: URLRequest) throws -> String { try FlagsResponseSigningProfileTests.nonce(request) }
    }

    private func response(_ request: URLRequest, _ headers: [String: String], status: Int = 200) throws -> HTTPURLResponse {
        try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers))
    }

    @discardableResult
    private func verify(
        _ verifier: Verifier,
        _ request: URLRequest,
        _ signer: Signer = Signer(),
        body: Data? = nil,
        status: Int = 200,
        at now: TimeInterval = SigningChainFixture.now
    ) throws -> FlagsResponseVerification {
        let signed = try signer.sign(request, body: self.body)
        return try verifier.verify(
            request: request,
            response: response(request, signed.headers, status: status),
            body: body ?? self.body,
            now: Date(timeIntervalSince1970: now)
        )
    }

    /// Asserts a rejection with its rule code and its public reason code.
    private func assertRejects(
        _ rule: String,
        _ reason: FlagsSigningError,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ body: () throws -> Void
    ) {
        XCTAssertThrowsError(try body(), file: file, line: line) { error in
            XCTAssertEqual(error as? FlagsSigningRuleFailure, FlagsSigningRuleFailure(reason, rule), file: file, line: line)
        }
    }

    // MARK: - Request

    func testPublicFailureReasonsUseTheSharedCodes() {
        let reasons: [(FlagsSigningError, Flags.ResponseSigningFailureReason)] = [
            (.unsupportedRequest, .unsupportedRequest), (.unavailableCrypto, .unavailableCrypto),
            (.missingAnchor, .missingAnchor), (.missingProof, .missingProof), (.invalidProof, .invalidProof),
            (.responseTooLarge, .responseTooLarge), (.invalidCertificate, .invalidCertificate),
            (.invalidSignature, .invalidSignature), (.expiredProof, .expiredProof),
            (.unsupportedSite, .unsupportedSite), (.revokedCertificate, .revokedCertificate)
        ]
        for (internalReason, publicReason) in reasons {
            XCTAssertEqual(internalReason.publicReason, publicReason)
            XCTAssertEqual(publicReason.rawValue, internalReason.rawValue)
        }
        XCTAssertEqual(Flags.ResponseSigningFailureReason(rawValue: "missing-proof"), .missingProof)
    }

    func testRequiredStaleHasNoLimitOfItsOwn() {
        // `Flags.Configuration.maxStaleAge` limits the age from receipt. The signing configuration has no stale limit.
        XCTAssertEqual(Flags.ResponseSigningConfiguration(mode: .required).effectiveStaleAge, .infinity)
        XCTAssertEqual(Flags.ResponseSigningConfiguration(mode: .required, expireVerifiedFlags: true).effectiveStaleAge, 0)
        XCTAssertEqual(Flags.ResponseSigningConfiguration(mode: .observe).effectiveStaleAge, 0)
        XCTAssertEqual(Flags.ResponseSigningConfiguration(mode: .off).effectiveStaleAge, 0)
    }

    func testPrepareSendsAcceptSignatureAndContentDigestInPlaceOfTheV1Headers() throws {
        let verifier = try makeVerifier()
        let first = try makeRequest(verifier)
        let nonce = try Self.nonce(first)
        XCTAssertEqual(
            first.value(forHTTPHeaderField: "Accept-Signature"),
            #"ffe=("@status" "content-type" "x-datadog-feature-flags-content-digest" "#
                + #""x-datadog-feature-flags-signing-certificate" "x-datadog-feature-flags-signing-chain" "@method";req "#
                + #""@authority";req "@path";req "@query";req "content-digest";req "dd-client-token";req);nonce=""#
                + nonce + #"";tag="datadog.feature-flags.precomputed-assignments.v1";alg="ecdsa-p256-sha256""#
        )
        XCTAssertTrue(nonce.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) })
        XCTAssertEqual(nonce.count, 32)
        XCTAssertEqual(
            first.value(forHTTPHeaderField: "Content-Digest"),
            "sha-256=:" + Data(SHA256.hash(data: Data(#"{"subject":"one"}"#.utf8))).base64EncodedString() + ":"
        )
        for name in ["signature-version", "request-nonce", "signed-headers"] {
            XCTAssertNil(first.value(forHTTPHeaderField: "x-datadog-feature-flags-" + name))
        }
        XCTAssertNil(first.value(forHTTPHeaderField: "x-dd-feature-flags-capabilities"))
        XCTAssertNotEqual(try Self.nonce(makeRequest(verifier)), nonce, "Each request has a new nonce")
    }

    func testPrepareRejectsACommaOrANonASCIIValueInASignedRequestHeader() throws {
        let verifier = try makeVerifier()
        for (name, value, rule) in [
            ("dd-service", "a,b", "combined-semantic-header"),
            ("dd-assignment-token", "t\u{e9}", "request-header-not-ascii"),
            ("dd-client-token", "a,b", "combined-semantic-header")
        ] {
            assertRejects(rule, .unsupportedRequest) { _ = try self.makeRequest(verifier, headers: [name: value]) }
        }
        // The capabilities value is a list, so a comma is allowed.
        XCTAssertNoThrow(try makeRequest(verifier, headers: ["x-dd-feature-flags-capabilities": "a,b"]))
    }

    func testRequestCopyMustAskForExactlyTheProfileRequiredSet() throws {
        let verifier = try makeVerifier()
        let request = try makeRequest(verifier)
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
            assertRejects("accept-signature", .unsupportedRequest) { try verify(verifier, copy) }
        }
    }

    func testVerifyRejectsAChangedRequestCopy() throws {
        let verifier = try makeVerifier()
        var copy = try makeRequest(verifier)
        copy.httpBody = Data("{}".utf8)
        assertRejects("request-digest", .unsupportedRequest) { try verify(verifier, copy) }
        copy = try makeRequest(verifier)
        copy.setValue(nil, forHTTPHeaderField: "Accept-Signature")
        assertRejects("accept-signature", .unsupportedRequest) { try verify(verifier, copy, Signer(parameters: ";created=1")) }
    }

    // MARK: - Accepted response and the signature base

    func testValidResponseIsAcceptedAndTheBaseMatchesTheProfile() throws {
        let verifier = try makeVerifier()
        let request = try makeRequest(verifier, url: "https://Preview.FF-CDN.datad0g.com:443/precompute-assignments")
        let signed = try Signer().sign(request, body: body)
        let proof = try Verifier.signedProof(
            request: request,
            sent: Verifier.signedRequest(request),
            response: response(request, signed.headers)
        )
        let lines = proof.signatureBase.split(separator: "\n").map(String.init)
        XCTAssertEqual(Array(lines.prefix(1)), [#""@status": 200"#])
        XCTAssertTrue(lines.contains(#""@authority";req: preview.ff-cdn.datad0g.com"#), "Lowercase, no default port")
        XCTAssertTrue(lines.contains(#""@path";req: /precompute-assignments"#))
        XCTAssertTrue(lines.contains(#""@query";req: ?"#), "An absent query is \"?\"")
        XCTAssertTrue(lines.contains(#""dd-client-token";req: fixture-token"#))
        XCTAssertTrue(try XCTUnwrap(lines.last).hasPrefix(#""@signature-params": ("@status" "content-type" "#))
        let verification = try verify(verifier, request)
        XCTAssertEqual(verification.expiresAt, SigningChainFixture.now + 300)
        XCTAssertTrue(verification.verifiedResponseHeaders.isEmpty)
    }

    func testQueryKeepsTheRequestEscapingAndAnEmptyQueryIsAQuestionMark() throws {
        let verifier = try makeVerifier()
        for (url, expected) in [
            ("https://preview.ff-cdn.datad0g.com/precompute-assignments?", "?"),
            ("https://preview.ff-cdn.datad0g.com/precompute-assignments?dd_env=a%20b&x=1", "?dd_env=a%20b&x=1"),
            ("https://[::1]:8443/p%2Fq", "?")
        ] {
            let request = try makeRequest(verifier, url: url)
            let proof = try Verifier.signedProof(
                request: request,
                sent: Verifier.signedRequest(request),
                response: response(request, Signer(components: Signer.minimal).sign(request, body: body).headers)
            )
            XCTAssertTrue(proof.signatureBase.contains("\"@query\";req: \(expected)\n"), url)
        }
        let ipv6 = try makeRequest(verifier, url: "https://[::1]:8443/p%2Fq")
        let base = try Verifier.signedProof(
            request: ipv6,
            sent: Verifier.signedRequest(ipv6),
            response: response(ipv6, Signer(components: Signer.minimal).sign(ipv6, body: body).headers)
        ).signatureBase
        XCTAssertTrue(base.contains("\"@authority\";req: [::1]:8443\n"))
        XCTAssertTrue(base.contains("\"@path\";req: /p%2Fq\n"))
    }

    func testSignatureParamsLineIsTheCanonicalSerialization() throws {
        let verifier = try makeVerifier()
        let request = try makeRequest(verifier)
        // RFC 8941 allows more spaces between inner list items and after a dictionary comma.
        var signer = Signer()
        signer.tamper = { headers in
            let input = headers["signature-input"]!
            headers["signature-input"] = "other=(\"@status\");created=1,   " + input.replacingOccurrences(of: "\" \"", with: "\"   \"")
        }
        XCTAssertNoThrow(try verify(verifier, request, signer))
    }

    // MARK: - Rule 1, 2: required and allowed components

    func testRule1EveryRequiredComponentMustBeCovered() throws {
        let verifier = try makeVerifier()
        let request = try makeRequest(verifier)
        for removed in Signer.required {
            var signer = Signer()
            signer.components = Signer().defaultComponents(request, headers: [:]).filter { $0 != removed }
            assertRejects("required-component-missing", .invalidProof) { try verify(verifier, request, signer) }
        }
        // Any order is accepted.
        XCTAssertNoThrow(try verify(verifier, request, Signer(components: Signer().defaultComponents(request, headers: [:]).reversed())))
    }

    func testRule2OnlyTheAllowedSetAndTheBareReqParameterAreAccepted() throws {
        let verifier = try makeVerifier()
        let request = try makeRequest(verifier)
        let base = Signer().defaultComponents(request, headers: [:])
        // `;req=?1` is the same parsed value as `;req`.
        XCTAssertNoThrow(try verify(verifier, request, Signer(components: base.map { $0.replacingOccurrences(of: ";req", with: ";req=?1") })))
        let extras = [
            #""@scheme";req"#, #""x-use-cache";req"#, #""@status";req"#, #""@method""#, #""dd-client-token""#,
            #""content-type";sf"#, #""content-type";req;bs"#, #""Content-Type""#, #""signature""#
        ]
        for extra in extras {
            assertRejects("component-not-allowed", .invalidProof) { try verify(verifier, request, Signer(components: base + [extra])) }
        }
        assertRejects("component-duplicate", .invalidProof) {
            try verify(verifier, request, Signer(components: base + [#""@method";req"#]))
        }
    }

    // MARK: - Rule 3: bind what you sent

    func testRule3EverySentAllowedRequestHeaderMustBeCoveredWithReq() throws {
        let verifier = try makeVerifier()
        let names = [
            "dd-service", "dd-assignment-token", "dd-application-id", "authorization", "x-rkyv",
            "x-dd-feature-flags-capabilities"
        ]
        for name in names {
            let request = try makeRequest(verifier, headers: [name: "value"])
            XCTAssertNoThrow(try verify(verifier, request), name)
            assertRejects("request-header-not-covered", .invalidProof) {
                try verify(verifier, request, Signer(components: Signer.minimal))
            }
        }
    }

    func testCoveredRequestHeaderThatTheSDKDidNotSendIsRejected() throws {
        let verifier = try makeVerifier()
        let request = try makeRequest(verifier)
        let signer = Signer(components: Signer.minimal + [#""dd-service";req"#])
        // The MITM added the header to the request that the edge received. The SDK copy does not have it.
        var edgeCopy = request
        edgeCopy.setValue("added", forHTTPHeaderField: "dd-service")
        let headers = try signer.sign(edgeCopy, body: body).headers
        assertRejects("covered-component-absent", .invalidProof) {
            _ = try verifier.verify(request: request, response: response(request, headers), body: body, now: Date(timeIntervalSince1970: SigningChainFixture.now))
        }
    }

    // MARK: - Rule 4: act only on covered headers

    func testRule4ActOnHeadersAreUsedOnlyWhenCovered() throws {
        let store = InMemorySigningFloorStore()
        let verifier = try makeVerifier(store: store)
        let request = try makeRequest(verifier)
        let leafNotBefore = try SigningChainFixture.credential("two-intermediates").leafNotBefore()
        var signer = Signer()
        signer.responseHeaders["dd-flag-selection-ignored"] = "invalid"
        signer.responseHeaders["x-datadog-feature-flags-minimum-leaf-not-before"] = String(leafNotBefore)
        let covered = try verify(verifier, request, signer)
        XCTAssertEqual(covered.verifiedResponseHeader("dd-flag-selection-ignored"), "invalid")
        XCTAssertEqual(store.value(forKey: Verifier.leafFloorKey(try anchorKey()), waitForRead: true), leafNotBefore)

        let otherStore = InMemorySigningFloorStore()
        let other = try self.makeVerifier(store: otherStore)
        let otherRequest = try self.makeRequest(other)
        signer.components = Signer.minimal
        let uncovered = try verify(other, otherRequest, signer)
        XCTAssertNil(uncovered.verifiedResponseHeaders["dd-flag-selection-ignored"] ?? nil)
        XCTAssertNil(otherStore.value(forKey: Verifier.leafFloorKey(try anchorKey()), waitForRead: true))
    }

    func testRule4ChangedCoveredActOnHeaderFailsTheSignature() throws {
        let verifier = try makeVerifier()
        let request = try makeRequest(verifier)
        var signer = Signer()
        signer.responseHeaders["dd-flag-selection-ignored"] = "invalid"
        signer.tamper = { $0["dd-flag-selection-ignored"] = "other" }
        assertRejects("signature-mismatch", .invalidSignature) { try verify(verifier, request, signer) }
        signer.tamper = { $0["dd-flag-selection-ignored"] = nil }
        assertRejects("covered-component-absent", .invalidProof) { try verify(verifier, request, signer) }
    }

    // MARK: - Rule 5: single values only

    func testRule5RepeatedOrNonASCIICoveredResponseHeaderIsRejected() throws {
        let verifier = try makeVerifier()
        let request = try makeRequest(verifier)
        // `HTTPURLResponse` joins repeated lines with ", ".
        assertRejects("combined-response-header", .invalidProof) {
            try verify(verifier, request, Signer(responseHeaders: ["content-type": "application/json, text/plain"]))
        }
        assertRejects("header-value-not-ascii", .invalidProof) {
            try verify(verifier, request, Signer(responseHeaders: ["content-type": "application/js\u{f6}n"]))
        }
        // A repeated chain line arrives as "<chain>, <chain>": the space fails the chain encoding.
        assertRejects("chain-encoding", .invalidProof) {
            try verify(verifier, request, Signer(tamper: { $0["x-datadog-feature-flags-signing-chain"]! += ", AAAA" }))
        }
    }

    // MARK: - Rule 6: parameters

    func testRule6EveryParameterIsChecked() throws {
        let verifier = try makeVerifier()
        let request = try makeRequest(verifier)
        let fixture = try SigningChainFixture.credential("two-intermediates")
        let keyID = SHA256.hash(data: fixture.leaf).map { String(format: "%02x", $0) }.joined()
        let requestNonce = try Self.nonce(request)
        let now = UInt64(SigningChainFixture.now)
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
            assertRejects(rule, .invalidProof) { try verify(verifier, request, Signer(parameters: parameters)) }
        }
        // A parameter that rule 6 does not name is rejected.
        assertRejects("parameter-unknown", .invalidProof) {
            try verify(verifier, request, Signer(parameters: params() + #";ext="x""#))
        }
        // A parameter key that occurs twice is a syntax error.
        assertRejects("signature-input-syntax", .invalidProof) {
            try verify(verifier, request, Signer(parameters: params() + ";created=\(now)"))
        }
    }

    // MARK: - Rule 7: one signature

    func testRule7ExactlyOneFFELabelAndOtherLabelsAreIgnored() throws {
        let verifier = try makeVerifier()
        let request = try makeRequest(verifier)
        XCTAssertNoThrow(try verify(verifier, request, Signer(tamper: { headers in
            headers["signature-input"] = #"sig1=("@status");created=1, "# + headers["signature-input"]!
            headers["signature"] = "sig1=:AAAA:, " + headers["signature"]!
        })))
        // A repeated field line arrives joined with ", ".
        assertRejects("duplicate-proof", .invalidProof) {
            try verify(verifier, request, Signer(tamper: { $0["signature-input"] = $0["signature-input"]! + ", " + $0["signature-input"]! }))
        }
        assertRejects("duplicate-proof", .invalidProof) {
            try verify(verifier, request, Signer(tamper: { $0["signature"] = $0["signature"]! + ", " + $0["signature"]! }))
        }
        assertRejects("missing-proof", .missingProof) {
            try verify(verifier, request, Signer(tamper: { $0["signature-input"] = #"other=("@status")"# }))
        }
        assertRejects("missing-proof", .missingProof) { try verify(verifier, request, Signer(tamper: { $0["signature"] = nil })) }
        assertRejects("missing-proof", .missingProof) {
            try verify(verifier, request, Signer(tamper: { $0["x-datadog-feature-flags-content-digest"] = nil }))
        }
        assertRejects("signature-input-syntax", .invalidProof) {
            try verify(verifier, request, Signer(tamper: { $0["signature-input"] = $0["signature-input"]! + "," }))
        }
        assertRejects("signature-input-syntax", .invalidProof) {
            try verify(verifier, request, Signer(tamper: { $0["signature-input"] = #"ffe=("@status" @method);created=1"# }))
        }
        assertRejects("signature-syntax", .invalidProof) {
            try verify(verifier, request, Signer(tamper: { $0["signature"] = #"ffe="AAAA""# }))
        }
        assertRejects("signature-syntax", .invalidProof) {
            try verify(verifier, request, Signer(tamper: { $0["signature"] = "ffe=:AAA:" }))
        }
    }

    func testStatusOtherThan200IsRejected() throws {
        let verifier = try makeVerifier()
        let request = try makeRequest(verifier)
        assertRejects("response-status", .invalidProof) { try verify(verifier, request, status: 203) }
    }

    // MARK: - Rule 8, 9, 10: v1 chain, time and client state

    func testRule8ChainUnderAnotherRootIsAnInvalidCertificate() throws {
        let verifier = try makeVerifier(root: "root-b")
        let request = try makeRequest(verifier)
        XCTAssertThrowsError(try verify(verifier, request)) { error in
            XCTAssertEqual(error as? FlagsSigningError, .invalidCertificate)
        }
        XCTAssertNoThrow(try verify(verifier, request, Signer(credential: "backup-root")))
    }

    func testRule8RootOutsideItsWindowIsAnExpiredProof() throws {
        let rootNotBefore = try FlagsSigningCertificate(der: SigningChainFixture.root("root-a"), role: .anchor).notBefore
        let verifier = try makeVerifier()
        let request = try makeRequest(verifier)
        let early = rootNotBefore - 1
        XCTAssertThrowsError(try verify(verifier, request, Signer(now: early), at: early)) { error in
            XCTAssertEqual(FlagsSigningError.reason(of: error), .expiredProof)
        }
    }

    func testRule9TimeRulesUseCreatedAndExpires() throws {
        let verifier = try makeVerifier()
        let request = try makeRequest(verifier)
        let now = SigningChainFixture.now
        assertRejects("response-time", .expiredProof) { try verify(verifier, request, at: now + 300) }
        assertRejects("response-time", .expiredProof) { try verify(verifier, request, at: now - 31) }
        XCTAssertNoThrow(try verify(verifier, request, at: now - 30))
        let keyID = SHA256.hash(data: try SigningChainFixture.credential("two-intermediates").leaf)
            .map { String(format: "%02x", $0) }
            .joined()
        let created = UInt64(now)
        let longLived = ";created=\(created);expires=\(created + 301);nonce=\"\(try Self.nonce(request))\";keyid=\"\(keyID)\""
            + #";alg="ecdsa-p256-sha256";tag="datadog.feature-flags.precomputed-assignments.v1""#
        assertRejects("response-time", .expiredProof) { try verify(verifier, request, Signer(parameters: longLived)) }
    }

    func testRule10HighWaterMarkUsesCreatedAndTheLeafFloorRevokesAnOlderLeaf() throws {
        let store = InMemorySigningFloorStore()
        let verifier = try makeVerifier(store: store)
        try verify(verifier, try makeRequest(verifier))
        XCTAssertEqual(store.value(forKey: Verifier.highWaterMarkKey(try anchorKey()), waitForRead: true), UInt64(SigningChainFixture.now))
        // A clock set back by more than 30 s cannot make an older proof valid again.
        let older = try makeRequest(verifier)
        var signer = Signer()
        signer.now = SigningChainFixture.now - 400
        assertRejects("response-time", .expiredProof) { try verify(verifier, older, signer, at: SigningChainFixture.now - 400) }

        let leafNotBefore = try SigningChainFixture.credential("two-intermediates").leafNotBefore()
        store.store(leafNotBefore + 1, forKey: Verifier.leafFloorKey(try anchorKey()))
        XCTAssertThrowsError(try verify(verifier, try makeRequest(verifier))) { error in
            XCTAssertEqual(error as? FlagsSigningError, .revokedCertificate)
        }
    }

    // MARK: - Rule 11: signature

    func testRule11SignatureIsRawRAndSOfExactly64BytesInRange() throws {
        let verifier = try makeVerifier()
        let request = try makeRequest(verifier)
        let order = Data([
            0xFF, 0xFF, 0xFF, 0xFF, 0x00, 0x00, 0x00, 0x00, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF,
            0xBC, 0xE6, 0xFA, 0xAD, 0xA7, 0x17, 0x9E, 0x84, 0xF3, 0xB9, 0xCA, 0xC2, 0xFC, 0x63, 0x25, 0x51
        ])
        assertRejects("signature-length", .invalidProof) {
            try verify(verifier, request, Signer(signatureBytes: { $0.prefix(63) }))
        }
        assertRejects("signature-length", .invalidProof) {
            try verify(verifier, request, Signer(signatureBytes: { (try? P256.Signing.ECDSASignature(rawRepresentation: $0))!.derRepresentation }))
        }
        assertRejects("signature-encoding", .invalidProof) {
            try verify(verifier, request, Signer(signatureBytes: { $0.prefix(32) + Data(count: 32) }))
        }
        assertRejects("signature-encoding", .invalidProof) {
            try verify(verifier, request, Signer(signatureBytes: { order + $0.suffix(32) }))
        }
        assertRejects("signature-mismatch", .invalidSignature) {
            try verify(verifier, request, Signer(signatureBytes: { var data = $0; data[10] ^= 1; return data }))
        }
        // A high-S signature (n - s) is a second encoding of the same signature. The profile requires low-S.
        assertRejects("signature-high-s", .invalidProof) {
            try verify(verifier, request, Signer(signatureBytes: SigningChainFixture.flipS))
        }
        // The high-S check runs before the signature check: a high-S value that does not verify is `signature-high-s`.
        assertRejects("signature-high-s", .invalidProof) {
            try verify(verifier, request, Signer(signatureBytes: { var data = SigningChainFixture.flipS($0); data[10] ^= 1; return data }))
        }
        // `s = (n - 1) / 2` is the largest low-S value: the check accepts it, and the signature check rejects it.
        let half = Data([
            0x7F, 0xFF, 0xFF, 0xFF, 0x80, 0x00, 0x00, 0x00, 0x7F, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF,
            0xDE, 0x73, 0x7D, 0x56, 0xD3, 0x8B, 0xCF, 0x42, 0x79, 0xDC, 0xE5, 0x61, 0x7E, 0x31, 0x92, 0xA8
        ])
        assertRejects("signature-mismatch", .invalidSignature) {
            try verify(verifier, request, Signer(signatureBytes: { $0.prefix(32) + half }))
        }
        var halfPlusOne = [UInt8](half)
        halfPlusOne[31] += 1
        assertRejects("signature-high-s", .invalidProof) {
            try verify(verifier, request, Signer(signatureBytes: { $0.prefix(32) + halfPlusOne }))
        }
        XCTAssertNoThrow(try verify(verifier, request))
    }

    // MARK: - Rule 12: body

    func testRule12BodyMustMatchTheResponseDigest() throws {
        let verifier = try makeVerifier()
        let request = try makeRequest(verifier)
        assertRejects("response-digest", .invalidSignature) { try verify(verifier, request, body: Data("{}".utf8)) }
        for value in ["sha-512=:AAAA:", "sha-256=:AAAA:", "sha-256=AAAA", "sha-256=:\(Data(count: 32).base64EncodedString()):;x"] {
            var signer = Signer()
            signer.tamper = { $0["x-datadog-feature-flags-content-digest"] = value }
            XCTAssertThrowsError(try verify(verifier, request, signer)) { error in
                XCTAssertEqual(FlagsSigningError.reason(of: error), .invalidProof, value)
            }
        }
        XCTAssertThrowsError(try verify(verifier, request, Signer(responseHeaders: ["content-type": "application/json"]), body: Data(count: 2 * 1_024 * 1_024 + 1))) { error in
            XCTAssertEqual(error as? FlagsSigningError, .responseTooLarge)
        }
    }

    // MARK: - Fetcher

    func testFetcherSendsTheProfileRequestAndReportsTheRuleCode() throws {
        let scope = FeatureScopeMock(context: .mockWith(source: "ios", sdkVersion: "1.2.3"))
        var sent: URLRequest?
        let fetcher = FlagAssignmentsFetcher(
            customEndpoint: URL(string: "https://preview.ff-cdn.datad0g.com/precompute-assignments"),
            customHeaders: nil,
            flagSelection: nil,
            featureScope: scope,
            responseSigning: .init(mode: .observe, trustedRootCertificates: [try SigningChainFixture.root("root-a")]),
            dateProvider: DateProviderMock(now: Date(timeIntervalSince1970: SigningChainFixture.now)),
            floorStore: InMemorySigningFloorStore(),
            signingFetch: { [body] request, complete in
                sent = request
                var signer = Signer()
                signer.parameters = ";created=1"
                let headers = (try? signer.sign(request, body: body).headers) ?? [:]
                complete(.success((body, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: headers)!)))
            },
            fetch: { _, _ in XCTFail("Observe sends a signed request") }
        )
        let done = expectation(description: "fetch")
        var result: Result<FlagAssignmentsResponse, FlagsError>?
        fetcher.flagAssignments(for: FlagsEvaluationContext(targetingKey: "subject")) {
            result = $0
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
        XCTAssertNotNil(sent?.value(forHTTPHeaderField: "Accept-Signature"))
        XCTAssertNotNil(sent?.value(forHTTPHeaderField: "Content-Digest"))
        // Observe accepts the unverified response.
        XCTAssertNotNil(try result?.get())
        let event = scope.telemetryMock.messages.compactMap { message -> (String, [String: String])? in
            guard case .debug(let id, "flags.response_signing", let attributes) = message else {
                return nil
            }
            return (id, (attributes ?? [:]).mapValues { "\($0)" })
        }.first
        XCTAssertEqual(event?.0, "flags.response_signing:observe:unverified:invalid-proof:parameter-alg")
        XCTAssertEqual(event?.1["rule"], "parameter-alg")
        XCTAssertEqual(event?.1["reason"], "invalid-proof")
    }

    private func anchorKey() throws -> String {
        SHA256.hash(data: try SigningChainFixture.root("root-a")).map { String(format: "%02x", $0) }.joined()
    }
}

/// Conformance with the shared corpus (`corpus.json` in ffe-system-test-data).
final class FlagsResponseSigningCorpusTests: XCTestCase {
    private struct Corpus: Decodable {
        let anchor_der_base64: String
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
        let anchor_der_base64: String?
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

    /// The chain rule codes (step 9). The SDK reports their reason code and no rule code.
    private static let chainRuleCodes: Set<String> = [
        "certificate-time", "certificate-encoding", "chain-root", "chain-link", "chain-name", "leaf-eku", "root-eku",
        "root-path-length", "intermediate-path-length", "leaf-basic-constraints", "leaf-key-usage", "leaf-lifetime",
        "intermediate-basic-constraints", "intermediate-key-usage", "intermediate-eku", "critical-extension",
        "unsupported-constraint", "key-identifier", "validity-containment"
    ]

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

    func testEveryResponseCaseOfThePinnedCorpus() throws {
        let data = try Data(contentsOf: SharedSigningFixtures.url("response-signing-v1", "corpus", "json"))
        let manifest = try JSONSerialization.jsonObject(
            with: Data(contentsOf: SharedSigningFixtures.url("response-signing-v1", "manifest", "json"))
        ) as? [String: Any]
        let entry = (manifest?["files"] as? [String: Any])?["corpus.json"] as? [String: Any]
        XCTAssertEqual(entry?["sha256"] as? String, SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
        let corpus = try JSONDecoder().decode(Corpus.self, from: data)
        XCTAssertEqual(corpus.cases.count, entry?["response_cases"] as? Int)
        XCTAssertEqual(corpus.cases.filter(\.expected_accept).count, entry?["accepted"] as? Int)

        var acceptedCount = 0
        var rejected = 0
        for vector in corpus.cases {
            let anchor = try XCTUnwrap(Data(base64Encoded: vector.anchor_der_base64 ?? corpus.anchor_der_base64))
            let verifier = FlagsResponseVerifier(
                configuration: .init(mode: .required, trustedRootCertificates: [anchor])
            )
            let request = try request(vector.request)
            let response = try response(vector.response, url: try XCTUnwrap(request.url))
            let body = try XCTUnwrap(Data(base64Encoded: vector.response.body_base64))
            let now = Date(timeIntervalSince1970: vector.now)
            do {
                let verification = try verifier.verify(request: request, response: response, body: body, now: now)
                XCTAssertTrue(vector.expected_accept, "\(vector.id): accepted, expected \(vector.rejection_reason ?? "")")
                guard vector.expected_accept else {
                    continue
                }
                acceptedCount += 1
                let proof = try FlagsResponseVerifier.signedProof(
                    request: request,
                    sent: FlagsResponseVerifier.signedRequest(request),
                    response: response
                )
                XCTAssertEqual(proof.signatureBase, vector.signature_base, vector.id)
                var verified: [String: String] = [:]
                for case let (name, value?) in verification.verifiedResponseHeaders {
                    verified[name] = value
                }
                XCTAssertEqual(verified, vector.verified_response_headers ?? [:], vector.id)
            } catch {
                XCTAssertFalse(vector.expected_accept, "\(vector.id): rejected with \(error)")
                guard !vector.expected_accept else {
                    continue
                }
                rejected += 1
                // A repeated capabilities line is not visible on iOS. The case asserts only the rejection.
                guard vector.platform_dependent != true else {
                    continue
                }
                XCTAssertEqual(FlagsSigningError.reason(of: error)?.rawValue, vector.sdk_reason, vector.id)
                if let failure = error as? FlagsSigningRuleFailure {
                    // A repeated field line arrives joined, so its rule code is informative.
                    if vector.rule_code_informative != true {
                        XCTAssertEqual(failure.rule, vector.rejection_reason, vector.id)
                    }
                } else {
                    XCTAssertTrue(
                        Self.chainRuleCodes.contains(vector.rejection_reason ?? ""),
                        "\(vector.id): reason \(error) for rule \(vector.rejection_reason ?? "")"
                    )
                }
            }
        }
        XCTAssertEqual(acceptedCount, 56)
        XCTAssertEqual(rejected, 189)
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
