/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import XCTest
@testable import DatadogFlags

/// Records what `SecTrust` alone does with each vector chain. The setup is
/// `SecPolicyCreateBasicX509`, the fixture root as the only anchor
/// (`SecTrustSetAnchorCertificatesOnly`), and `SecTrustSetVerifyDate` at
/// `verification_time_unix`. The payload signature and the DC pin are not part of `SecTrust`.
///
/// A case where `SecTrust` accepts but libdd-rc rejects is a gap. The verifier
/// closes each gap with an explicit check.
final class SecTrustProbeTests: XCTestCase {
    /// The chain-level cases. SecTrust result: true = accepted.
    /// Cases that fail only on the payload signature or on cert_id are left out.
    static let observed: [String: Bool] = [
        "valid": true,
        "valid_no_eku": true,
        "valid_eu": true,
        "missing_intermediate": false,
        "leaf_expired": false,
        "leaf_not_yet_valid": false,
        "untrusted_root": false,
        "issuer_not_ca": false,
        "forged_issuer_signature": false,
        "leaf_outside_name_constraint": false,
        // Gaps: SecTrust with the basic X.509 policy accepts these chains.
        "leaf_eku_server_auth": true,
        "leaf_is_ca": true,
        "eu_leaf_for_us1_endpoint": true,
    ]

    func testSecTrustBehaviorOnVectorChains() throws {
        var rows: [String] = []
        var mismatches: [String] = []
        for c in Fixtures.cases {
            guard let leafIndex = c.certs.firstIndex(where: { der in
                guard let cert = try? Certificate(der: [UInt8](der)) else { return false }
                return Reader(cert.der).equals(cert.ski, [UInt8](c.certID))
            }) else { continue }
            var others = c.certs
            let leaf = others.remove(at: leafIndex)
            let result = PlatformTrust.evaluate(
                leaf: [UInt8](leaf),
                intermediates: others.map { [UInt8]($0) },
                anchors: Fixtures.trustedRoots.map { [UInt8]($0) },
                date: Fixtures.verificationTime
            )
            rows.append("\(c.name): SecTrust \(result.trusted ? "ACCEPT" : "reject"), libdd-rc \(c.libddRcError ?? "accept") — \(result.message)")
            if let want = Self.observed[c.name], want != result.trusted {
                mismatches.append("\(c.name): recorded \(want), observed \(result.trusted)")
            }
        }
        print("SecTrust probe:\n" + rows.joined(separator: "\n"))
        XCTAssertTrue(mismatches.isEmpty, mismatches.joined(separator: "\n"))
    }

    /// `SecTrustSetVerifyDate` controls the validity check: the valid chain is
    /// rejected before 2025-01-01 and after 2034-01-01.
    func testSecTrustUsesVerifyDate() throws {
        let c = Fixtures.validCase()
        func evaluate(_ date: Date) -> Bool {
            PlatformTrust.evaluate(
                leaf: [UInt8](c.certs[0]),
                intermediates: [[UInt8](c.certs[1])],
                anchors: Fixtures.trustedRoots.map { [UInt8]($0) },
                date: date
            ).trusted
        }
        XCTAssertTrue(evaluate(Fixtures.verificationTime))
        XCTAssertFalse(evaluate(Date(timeIntervalSince1970: 1_700_000_000))) // 2023
        XCTAssertFalse(evaluate(Date(timeIntervalSince1970: 2_100_000_000))) // 2036
    }

    /// Without the custom anchor, the test root is not trusted.
    func testSecTrustNeedsTheCustomAnchor() {
        let c = Fixtures.validCase()
        let result = PlatformTrust.evaluate(
            leaf: [UInt8](c.certs[0]),
            intermediates: [[UInt8](c.certs[1])],
            anchors: [],
            date: Fixtures.verificationTime
        )
        XCTAssertFalse(result.trusted)
    }
}
