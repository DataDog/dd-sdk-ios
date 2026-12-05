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
@_spi(Internal)
@testable import DatadogFlags

/// Response signing v1 in the flags fetch: the request that `FlagsResponseVerifier` builds, and the response check of
/// `verify`, which joins the RFC 9421 verifier, the chain verifier and the client state. The rules of each verifier
/// have their own tests (`FlagsResponseSignatureTests`, `FlagsSigningChainVerifierTests`). The test signer builds the
/// signature base on its own, from the profile text.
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
            headers["signature-input"] = "feature-flags=" + list
            headers["signature"] = "feature-flags=:" + signature.base64EncodedString() + ":"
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
            XCTAssertEqual(FlagsSigningRejection.of(error), FlagsSigningRejection(reason, rule), file: file, line: line)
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
        // `Flags.Configuration.expireAfter` limits the age from the request. The signing configuration has no stale limit.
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
            #"feature-flags=("@status" "content-type" "x-datadog-feature-flags-content-digest" "#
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

    // MARK: - Accepted response and the signature base

    func testValidResponseIsAcceptedAndTheBaseMatchesTheProfile() throws {
        let verifier = try makeVerifier()
        let request = try makeRequest(verifier, url: "https://Preview.FF-CDN.datad0g.com:443/precompute-assignments")
        let signed = try Signer().sign(request, body: body)
        let proof = try FlagsResponseSignature.checkResponse(
            request: request,
            response: response(request, signed.headers),
            body: body,
            now: Date(timeIntervalSince1970: SigningChainFixture.now)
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

    // MARK: - Rule 8, 9, 10: v1 chain, time and client state

    func testRule8RootOutsideItsWindowIsAnExpiredProof() throws {
        let rootNotBefore = try FlagsSigningCertificate(der: SigningChainFixture.root("root-a")).notBefore
        let verifier = try makeVerifier()
        let request = try makeRequest(verifier)
        let early = rootNotBefore - 1
        XCTAssertThrowsError(try verify(verifier, request, Signer(now: early), at: early)) { error in
            XCTAssertEqual(FlagsSigningRejection.of(error), FlagsSigningRejection(.expiredProof, "certificate-time"))
        }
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

/// Conformance of the full response check (the RFC 9421 verifier, then the chain verifier) with the shared corpus
/// (`corpus.json` in ffe-system-test-data). Each case must give the corpus verdict, reason and rule code.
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
        let differences = try run(.native)
        XCTAssertEqual(differences, [:], differences.values.sorted().joined(separator: "\n"))
    }

    /// The same cases through the libdd-rc verify core. It must give the same verdict, reason and rule code.
    func testEveryResponseCaseOfThePinnedCorpusWithTheRustCore() throws {
        try RustVerifyCore.load()
        let differences = try run(.rust)
        XCTAssertEqual(differences, [:], differences.values.sorted().joined(separator: "\n"))
    }

    /// The case ID of each difference from the corpus, with a description.
    // swiftlint:disable:next function_body_length cyclomatic_complexity
    private func run(_ implementation: Flags.ResponseSigningConfiguration.VerifierImplementation) throws -> [String: String] {
        let data = try Data(contentsOf: SharedSigningFixtures.url("response-signing-v1", "corpus", "json"))
        let manifest = try JSONSerialization.jsonObject(
            with: Data(contentsOf: SharedSigningFixtures.url("response-signing-v1", "manifest", "json"))
        ) as? [String: Any]
        let entry = (manifest?["files"] as? [String: Any])?["corpus.json"] as? [String: Any]
        XCTAssertEqual(entry?["sha256"] as? String, SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
        let corpus = try JSONDecoder().decode(Corpus.self, from: data)
        XCTAssertEqual(corpus.cases.count, entry?["response_cases"] as? Int)
        XCTAssertEqual(corpus.cases.filter(\.expected_accept).count, entry?["accepted"] as? Int)

        var differences: [String: String] = [:]
        var acceptedCount = 0
        var rejected = 0
        for vector in corpus.cases {
            func differ(_ description: String) { differences[vector.id] = "\(vector.id): \(description)" }
            let anchor = try XCTUnwrap(Data(base64Encoded: vector.anchor_der_base64 ?? corpus.anchor_der_base64))
            var configuration = Flags.ResponseSigningConfiguration(mode: .required, trustedRootCertificates: [anchor])
            configuration.verifierImplementation = implementation
            let verifier = FlagsResponseVerifier(configuration: configuration)
            let request = try request(vector.request)
            let response = try response(vector.response, url: try XCTUnwrap(request.url))
            let body = try XCTUnwrap(Data(base64Encoded: vector.response.body_base64))
            let now = Date(timeIntervalSince1970: vector.now)
            do {
                let verification = try verifier.verify(request: request, response: response, body: body, now: now)
                guard vector.expected_accept else {
                    differ("accepted, expected \(vector.sdk_reason ?? "") \(vector.rejection_reason ?? "")")
                    continue
                }
                acceptedCount += 1
                let proof = try FlagsResponseSignature.checkResponse(request: request, response: response, body: body, now: now)
                var verified: [String: String] = [:]
                for case let (name, value?) in verification.verifiedResponseHeaders {
                    verified[name] = value
                }
                if proof.signatureBase != vector.signature_base || verified != vector.verified_response_headers ?? [:] {
                    differ("the signature base or the verified headers differ")
                }
            } catch {
                guard !vector.expected_accept else {
                    differ("rejected with \(error), expected accept")
                    continue
                }
                rejected += 1
                // A repeated capabilities line is not visible on iOS. The case asserts only the rejection.
                guard vector.platform_dependent != true else {
                    continue
                }
                let rejection = FlagsSigningRejection.of(error)
                if rejection?.reason.rawValue != vector.sdk_reason {
                    differ("reason \(rejection?.reason.rawValue ?? "\(error)"), expected \(vector.sdk_reason ?? "") \(vector.rejection_reason ?? "")")
                } else if vector.rule_code_informative != true, rejection?.rule != vector.rejection_reason {
                    // A repeated field line arrives joined, so its rule code is informative.
                    differ("rule \(rejection?.rule ?? "none"), expected \(vector.rejection_reason ?? "")")
                }
            }
        }
        print("RFC 9421 corpus (\(implementation)): \(acceptedCount) accepted, \(rejected) rejected, \(differences.count) differences")
        XCTAssertEqual(acceptedCount, 59)
        XCTAssertEqual(rejected, 205)
        return differences
    }
}

/// The libdd-rc verify core for the tests: the simulator dylib of `DatadogFlags/RustVerifier/build-xcframework.sh`.
enum RustVerifyCore {
    static let dylib = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // Client
        .deletingLastPathComponent() // Tests
        .deletingLastPathComponent() // DatadogFlags
        .appendingPathComponent("RustVerifier/build/sim/libddrc_webpki.dylib")

    /// Loads the core before the first `.rust` verification. Skips the test when the dylib is not built.
    static func load() throws {
        guard isLoaded else {
            throw XCTSkip("Run `DatadogFlags/RustVerifier/build-xcframework.sh` to build the Rust verify core")
        }
        XCTAssertNotNil(FlagsRustVerifyCore.entry)
    }

    private static let isLoaded: Bool = dlopen(dylib.path, RTLD_NOW | RTLD_GLOBAL) != nil
}
