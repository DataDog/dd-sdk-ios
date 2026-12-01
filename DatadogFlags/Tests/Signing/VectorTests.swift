/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import XCTest
@testable import DatadogFlags

/// Runs every case in `fixtures/vectors.json` with `verification_time_unix` as the clock.
final class VectorTests: XCTestCase {
    func testVectorFileHasTwentyCases() {
        XCTAssertEqual(Fixtures.cases.count, 20)
        XCTAssertEqual(Fixtures.cases.filter(\.expectedAccept).count, 5)
    }

    func testAllVectorsWithDetachedSignatureProto() throws {
        try runAll(usePlatformTrust: true) { v, c in
            v.verify(payload: c.payload, detachedSignature: c.detachedSignature)
        }
    }

    func testAllVectorsWithDecodedFields() throws {
        try runAll(usePlatformTrust: true) { v, c in
            v.verify(payload: c.payload, certID: c.certID, signature: c.signature)
        }
    }

    /// The explicit checks alone must give the libdd-rc result for every case.
    /// This shows that no vector depends on the SecTrust gate.
    func testAllVectorsWithoutSecTrustGate() throws {
        try runAll(usePlatformTrust: false) { v, c in
            v.verify(payload: c.payload, detachedSignature: c.detachedSignature)
        }
    }

    func testProtoMatchesDecodedFields() throws {
        for c in Fixtures.cases {
            let envelope = try DetachedSignature(protobuf: [UInt8](c.detachedSignature))
            XCTAssertEqual(envelope.certID, [UInt8](c.certID), c.name)
            XCTAssertEqual(envelope.signature, [UInt8](c.signature), c.name)
        }
    }

    /// Every reject kind in the vectors maps to exactly one `libdd_rc_error`.
    func testRejectKindMappingIsComplete() {
        let wanted = Set(Fixtures.cases.compactMap(\.libddRcError))
        let mapped = Set(RejectKind.allCases.compactMap(libddRcErrorName))
        XCTAssertTrue(wanted.isSubset(of: mapped), "unmapped: \(wanted.subtracting(mapped))")
        XCTAssertEqual(mapped.count, RejectKind.allCases.compactMap(libddRcErrorName).count, "the mapping must be one to one")
    }

    private func runAll(
        usePlatformTrust: Bool,
        _ body: (SignedPayloadVerifier, Fixtures.Case) -> VerifyResult
    ) throws {
        var passed = 0, failed: [String] = []
        for c in Fixtures.cases {
            let v = try Fixtures.verifier(for: c, usePlatformTrust: usePlatformTrust)
            let result = body(v, c)
            let got: String? = result.kind.map { libddRcErrorName($0) ?? "unmapped:\($0)" }
            let ok = result.isAccepted == c.expectedAccept && got == c.libddRcError
            if ok {
                passed += 1
            } else {
                failed.append("\(c.name): want \(c.libddRcError ?? "accept"), got \(result)")
            }
        }
        print("vectors (SecTrust gate \(usePlatformTrust ? "on" : "off")): \(passed) passed, \(failed.count) failed")
        XCTAssertTrue(failed.isEmpty, failed.joined(separator: "\n"))
        XCTAssertEqual(passed, Fixtures.cases.count)
    }
}
