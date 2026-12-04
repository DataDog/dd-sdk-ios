/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

#if os(iOS)
import XCTest
import TestUtilities
import DatadogInternal
import DatadogFlagsLibddRC

@_spi(Internal)
@testable import DatadogFlags

/// Connects the libdd-rc verifier to the `FlagAssignmentsFetcher` seam.
private struct LibddRCPayloadVerifier: FlagsSignedPayloadVerifying {
    let verifier: SignedPayloadVerifier

    func addCertificates(_ certificatesDER: [Data]) throws {
        try verifier.addCertificates(certificatesDER)
    }

    func rejection(payload: Data, detachedSignature: Data) -> String? {
        switch verifier.verify(payload: payload, detachedSignature: detachedSignature) {
        case .accepted: return nil
        case .rejected(let kind, _): return kind.libddRCError
        }
    }
}

/// Runs every vector through the real precompute fetch path: the fake server returns the vector payload,
/// with the envelope and the certificates in the prototype headers.
final class LibddRCFetcherIntegrationTests: XCTestCase {
    private let featureScope = FeatureScopeMock()

    private func fetch(
        _ c: SignedPayloadVerifierVectorTests.Case,
        mode: FlagsSignedPayloadCheck.Mode
    ) throws -> Result<FlagAssignmentsResponse, FlagsError> {
        let read = SignedPayloadVerifierVectorTests.read
        let roots = try SignedPayloadVerifierVectorTests.vectors.trusted_roots.map(read)
        let verifier = try SignedPayloadVerifier(trustedRootsDER: roots, endpointHostname: c.endpoint_hostname)
        let body = try read(c.payload_file)
        let chain = try c.certs.map(read).map { $0.base64EncodedString() }.joined(separator: ",")
        let headers = [
            FlagsSignedPayloadCheck.signatureHeader: c.envelope.detached_signature_proto_b64,
            FlagsSignedPayloadCheck.certificateChainHeader: chain,
        ]
        let response = HTTPURLResponse(url: URL(string: "https://preview.ff-cdn.datadoghq.com")!, statusCode: 200, httpVersion: nil, headerFields: headers)!
        let fetcher = FlagAssignmentsFetcher(
            customEndpoint: nil,
            customHeaders: nil,
            flagSelection: nil,
            featureScope: featureScope,
            fetch: { _, complete in complete(.success((body, response))) },
            signedPayloadCheck: FlagsSignedPayloadCheck(mode: mode, verifier: LibddRCPayloadVerifier(verifier: verifier))
        )
        let done = expectation(description: c.name)
        var result: Result<FlagAssignmentsResponse, FlagsError>!
        fetcher.flagAssignments(for: FlagsEvaluationContext(targetingKey: "user-1")) {
            result = $0
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        return result
    }

    /// Required mode: accepted vectors decode, rejected vectors give `invalidResponse`.
    /// `valid_empty_payload` is a valid signature over an empty body, so the JSON decoder rejects it.
    func testRequiredModeFollowsTheVectors() throws {
        var pass = 0
        for c in SignedPayloadVerifierVectorTests.vectors.cases {
            let result = try fetch(c, mode: .required)
            let ok: Bool
            switch (c.expected, result) {
            case ("accept", .success(let response)):
                // The shared payload has 2 flags. All of them must decode.
                ok = c.name != "valid_empty_payload" && response.flags.count == 2 && response.failedFlags.isEmpty
            case ("accept", .failure(.invalidResponse)): ok = c.name == "valid_empty_payload"
            case ("reject", .failure(.invalidResponse)): ok = true
            default: ok = false
            }
            XCTAssertTrue(ok, "\(c.name): \(result)")
            if ok { pass += 1 }
        }
        print("FETCHER VECTOR SUMMARY pass=\(pass) total=\(SignedPayloadVerifierVectorTests.vectors.cases.count)")
    }

    /// Observe mode: a payload that fails verification (here, changed after signing) is still used.
    func testObserveModeKeepsTamperedPayload() throws {
        let c = try XCTUnwrap(SignedPayloadVerifierVectorTests.vectors.cases.first { $0.name == "tampered_payload" })
        guard case .success = try fetch(c, mode: .observe) else {
            return XCTFail("observe mode must not reject")
        }
        XCTAssertTrue(featureScope.telemetryMock.messages.contains { $0.asDebug?.message == "Signed payload verification failed" })
    }
}
#endif
