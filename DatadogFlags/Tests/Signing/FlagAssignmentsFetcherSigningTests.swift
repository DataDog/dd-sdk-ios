/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
import DatadogInternal
import TestUtilities
@_spi(Internal) @testable import DatadogFlags

/// SPIKE: the `SignedPayloadVerifier` hook in `FlagAssignmentsFetcher`.
/// The full path runs: fetch, verify the body bytes, then decode.
final class FlagAssignmentsFetcherSigningTests: XCTestCase {
    private let valid = Fixtures.validCase()
    private static let payloadKeys: Set<String> = ["checkout-redesign", "paywall-copy"]

    private func response(signature: Data?) -> HTTPURLResponse {
        var headers: [String: String] = [:]
        if let signature {
            headers[FlagAssignmentsFetcher.detachedSignatureHeader] = signature.base64EncodedString()
        }
        return HTTPURLResponse(url: URL(string: "https://preview.ff-cdn.datadoghq.com")!, statusCode: 200, httpVersion: nil, headerFields: headers)!
    }

    private func fetch(body: Data, signature: Data?, verifier: SignedPayloadVerifier?) -> Result<FlagAssignmentsResponse, FlagsError> {
        let fetcher = FlagAssignmentsFetcher(
            customEndpoint: nil,
            customHeaders: nil,
            flagSelection: nil,
            featureScope: FeatureScopeMock(),
            signedPayloadVerifier: verifier,
            fetch: { [response] _, complete in complete(.success((body, response(signature)))) }
        )
        var result: Result<FlagAssignmentsResponse, FlagsError>?
        let done = expectation(description: "fetched")
        fetcher.flagAssignments(for: .mockAny()) { result = $0; done.fulfill() }
        wait(for: [done], timeout: 5)
        return result!
    }

    private func verifier() throws -> SignedPayloadVerifier {
        try Fixtures.verifier(for: valid)
    }

    func testValidSignedResponseIsDecoded() throws {
        let result = fetch(body: valid.payload, signature: valid.detachedSignature, verifier: try verifier())
        XCTAssertEqual(Set(try result.get().decodedKeys), Self.payloadKeys)
    }

    func testAcceptedPayloadDecodesWithNoFailedFlags() throws {
        let response = try fetch(body: valid.payload, signature: valid.detachedSignature, verifier: try verifier()).get()
        XCTAssertEqual(Set(response.flags.keys), Self.payloadKeys)
        XCTAssertTrue(response.failedFlags.isEmpty, "\(response.failedFlags)")
        XCTAssertEqual(response.flags["checkout-redesign"]?.variation, .boolean(true))
        XCTAssertEqual(response.flags["paywall-copy"]?.variation, .string("Try 7 days free"))
    }

    func testTamperedResponseIsDropped() throws {
        let tampered = Fixtures.data("payloads/ffe_precomputed_tampered.json")
        let result = fetch(body: tampered, signature: valid.detachedSignature, verifier: try verifier())
        XCTAssertThrowsError(try result.get()) { error in
            guard case .invalidResponse = error as? FlagsError else { return XCTFail("\(error)") }
        }
    }

    func testMissingOrBadSignatureHeaderIsDropped() throws {
        for signature in [nil, Data("not a signature".utf8)] as [Data?] {
            let result = fetch(body: valid.payload, signature: signature, verifier: try verifier())
            XCTAssertThrowsError(try result.get()) { error in
                guard case .invalidResponse = error as? FlagsError else { return XCTFail("\(error)") }
            }
        }
    }

    func testEveryRejectVectorIsDropped() throws {
        for c in Fixtures.cases where !c.expectedAccept {
            let result = fetch(body: c.payload, signature: c.detachedSignature, verifier: try Fixtures.verifier(for: c))
            XCTAssertThrowsError(try result.get(), c.name)
        }
    }

    /// Without a verifier (the default), the fetcher does not need a signature.
    func testNoVerifierKeepsTheCurrentBehavior() throws {
        let result = fetch(body: valid.payload, signature: nil, verifier: nil)
        XCTAssertEqual(Set(try result.get().decodedKeys), Self.payloadKeys)
    }
}

private extension FlagAssignmentsResponse {
    /// The keys that reached the decoder: decoded flags and flags that failed to decode.
    var decodedKeys: [String] { Array(flags.keys) + Array(failedFlags.keys) }
}
