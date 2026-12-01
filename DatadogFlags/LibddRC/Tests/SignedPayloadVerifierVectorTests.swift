/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

#if os(iOS)
import DatadogFlagsLibddRC
import XCTest

/// Runs every case in `Fixtures/libdd-rc-vectors/vectors.json` through `SignedPayloadVerifier`.
final class SignedPayloadVerifierVectorTests: XCTestCase {
    struct Vectors: Decodable {
        let trusted_roots: [String]
        let cases: [Case]
    }

    struct Case: Decodable {
        let name: String
        let certs: [String]
        let endpoint_hostname: String
        let payload_file: String
        let envelope: Envelope
        let expected: String
        let libdd_rc_error: String?
    }

    struct Envelope: Decodable {
        let cert_id_hex: String
        let signature_b64: String
        let detached_signature_proto_b64: String
    }

    static let fixtures = Bundle.module.url(forResource: "libdd-rc-vectors", withExtension: nil)!

    static func read(_ path: String) throws -> Data {
        try Data(contentsOf: fixtures.appendingPathComponent(path))
    }

    static let vectors: Vectors = try! JSONDecoder().decode(Vectors.self, from: read("vectors.json"))

    func run(_ c: Case) throws -> VerifyResult {
        let roots = try Self.vectors.trusted_roots.map(Self.read)
        let verifier = try SignedPayloadVerifier(trustedRootsDER: roots, endpointHostname: c.endpoint_hostname)
        try verifier.addCertificates(c.certs.map(Self.read))
        let envelope = try XCTUnwrap(Data(base64Encoded: c.envelope.detached_signature_proto_b64))
        return verifier.verify(payload: try Self.read(c.payload_file), detachedSignature: envelope)
    }

    func testVectorCount() {
        XCTAssertEqual(Self.vectors.cases.count, 20)
        XCTAssertEqual(Self.vectors.cases.filter { $0.expected == "accept" }.count, 5)
    }

    /// One XCTest activity per case, so the log shows each case name.
    func testAllVectors() throws {
        var pass = 0
        var fail = 0
        for c in Self.vectors.cases {
            try XCTContext.runActivity(named: c.name) { _ in
                let got = try run(c)
                let ok: Bool
                switch (c.expected, got) {
                case ("accept", .accepted):
                    ok = c.libdd_rc_error == nil
                case ("reject", .rejected(let kind, _)):
                    ok = kind.libddRCError == c.libdd_rc_error
                default:
                    ok = false
                }
                print("VECTOR \(ok ? "PASS" : "FAIL") \(c.name): want=\(c.libdd_rc_error ?? "accept") got=\(got)")
                XCTAssertTrue(ok, "\(c.name): want \(c.libdd_rc_error ?? "accept"), got \(got)")
                if ok { pass += 1 } else { fail += 1 }
            }
        }
        print("VECTOR SUMMARY pass=\(pass) fail=\(fail) total=\(Self.vectors.cases.count)")
    }

    /// The (certID, signature) overload gives the same result as the envelope.
    func testSplitEnvelopeOverload() throws {
        for c in Self.vectors.cases {
            let roots = try Self.vectors.trusted_roots.map(Self.read)
            let v = try SignedPayloadVerifier(trustedRootsDER: roots, endpointHostname: c.endpoint_hostname)
            try v.addCertificates(c.certs.map(Self.read))
            let hex = Array(c.envelope.cert_id_hex.utf8)
            let certID = Data(stride(from: 0, to: hex.count, by: 2).map {
                UInt8(String(decoding: hex[$0..<$0 + 2], as: UTF8.self), radix: 16)!
            })
            let sig = try XCTUnwrap(Data(base64Encoded: c.envelope.signature_b64))
            let payload = try Self.read(c.payload_file)
            XCTAssertEqual(v.verify(payload: payload, certID: certID, signature: sig), try run(c), c.name)
        }
    }

    func testRejectKindMapping() {
        XCTAssertEqual(VerifyResult.rejected(kind: .chainVerify(reason: "CertExpired"), message: "").isAccepted, false)
        XCTAssertEqual(RejectKind.chainVerify(reason: "CertExpired").libddRCError, "ChainVerify:CertExpired")
    }

    func testBadInputs() throws {
        XCTAssertThrowsError(try SignedPayloadVerifier(trustedRootsDER: [], endpointHostname: "config.datadoghq.com"))
        let root = try Self.read("certs/root.der")
        XCTAssertThrowsError(try SignedPayloadVerifier(trustedRootsDER: [root], endpointHostname: "not a host!"))
        let v = try SignedPayloadVerifier(trustedRootsDER: [root], endpointHostname: "config.datadoghq.com")
        XCTAssertThrowsError(try v.addCertificates([Data([1, 2, 3])]))
        guard case .rejected(.invalidEnvelope, _) = v.verify(payload: Data(), detachedSignature: Data([0x0a, 0x05])) else {
            return XCTFail("truncated envelope must give invalidEnvelope")
        }
        guard case .rejected(.invalidCertID, _) = v.verify(payload: Data(), detachedSignature: Data([0x0a, 0x01, 0x00])) else {
            return XCTFail("short cert_id must give invalidCertID")
        }
    }
}
#endif
