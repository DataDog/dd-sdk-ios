/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
@testable import DatadogFlags

/// The chain-only ffe-v1 cases of ffe-system-test-data (`response-signing/rc-detached/ffe-v1/`), pinned in
/// `ci/feature-flags-precomputed-fixtures.json`. Each case runs the v1 header limits (1 to 3 intermediates,
/// 4,096 bytes for each certificate), the v1 chain rules (`checkChain`) and, when the case has one, the leaf
/// signature (rule 11). The verdict is normative and must match. The expected leaf SAN host is `ff-cdn.` + the
/// case `site`. Most chain rules report `invalid-certificate` or `expired-proof` without a rule code. When the SDK
/// reports a rule code of the RC certificate profile, it must equal the case rule code.
final class FFEV1ChainCasesTests: XCTestCase {
    private static func folder() throws -> URL {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // Client
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // DatadogFlags
            .appendingPathComponent("Fixtures/ffe-v1-chain")
        guard FileManager.default.fileExists(atPath: url.appendingPathComponent("SOURCE.json").path) else {
            throw XCTSkip("Run `make feature-flags-fixtures-pull` to fetch the ffe-v1 cases")
        }
        return url
    }

    /// The rule codes of the RC certificate profile, which the SDK reports with the reason `invalid-certificate`.
    private static let profileRuleCodes: Set<String> = [
        "leaf-san", "name-constraints", "name-constraints-permitted", "leaf-site-host"
    ]

    /// nil for accept, else a short description of the reject.
    private func verify(_ c: [String: Any]) throws -> String? {
        func bytes(_ key: String) throws -> Data { try XCTUnwrap(Data(base64Encoded: try XCTUnwrap(c[key] as? String))) }
        func seconds(_ key: String) throws -> UInt64 { try XCTUnwrap((c[key] as? NSNumber)?.uint64Value) }
        let intermediates = try (XCTUnwrap(c["intermediates_b64"] as? [String])).map { try XCTUnwrap(Data(base64Encoded: $0)) }
        let leafDER = try bytes("leaf_b64"), root = try bytes("root_b64")
        // The header rules of `signingChain` and `certificate`.
        guard (1...3).contains(intermediates.count) else {
            return "chain-count"
        }
        guard ([leafDER] + intermediates).allSatisfy({ $0.count <= 4_096 }) else {
            return "certificate-size"
        }
        let site = try XCTUnwrap(c["site"] as? String)
        let verifier = FlagsResponseVerifier(
            configuration: .init(mode: .required, trustedRootCertificates: [root], trustedSite: site)
        )
        do {
            let chain = try verifier.checkChain(
                leafDER: leafDER,
                intermediateDERs: intermediates,
                roots: [root],
                expectedHost: "ff-cdn." + site,
                issuedAt: try seconds("created"),
                expiresAt: try seconds("expires"),
                at: TimeInterval(try seconds("now"))
            )
            if let signed = c["leaf_signature"] as? [String: Any] {
                let message = try XCTUnwrap(Data(base64Encoded: try XCTUnwrap(signed["message_b64"] as? String)))
                let signature = try XCTUnwrap(Data(base64Encoded: try XCTUnwrap(signed["signature_b64"] as? String)))
                try FlagsResponseVerifier.verifyRawSignature(signature, message: message, key: chain.leaf.publicKey)
            }
            return nil
        } catch let failure as FlagsSigningRuleFailure {
            return failure.rule
        } catch {
            return FlagsSigningError.reason(of: error)?.rawValue ?? "\(error)"
        }
    }

    func testEveryFFEV1ChainCase() throws {
        let folder = try Self.folder()
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("v1-") }.sorted()
        XCTAssertEqual(files.count, 10)
        var total = 0, differences = 0
        var report: [String] = []
        for file in files {
            let group = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent(file))) as? [String: Any])
            let cases = try XCTUnwrap(group["cases"] as? [[String: Any]])
            var accepted = 0, groupDifferences = 0
            for c in cases {
                let name = c["name"] as? String ?? "?"
                let expected = try XCTUnwrap((c["expected"] as? [String: Any])?["ffe-v1"] as? [String: Any])
                let wantAccept = expected["verdict"] as? String == "accept"
                let got = try verify(c)
                if got == nil { accepted += 1 }
                if let got, Self.profileRuleCodes.contains(got), wantAccept == false {
                    XCTAssertEqual(got, expected["rule_code"] as? String, "\(group["group"] ?? file)/\(name)")
                }
                if (got == nil) != wantAccept {
                    groupDifferences += 1
                    XCTFail("\(group["group"] ?? file)/\(name): expected \(expected["verdict"] ?? "?") \(expected["rule_code"] ?? ""), got \(got ?? "accept")")
                }
            }
            total += cases.count
            differences += groupDifferences
            report.append("\(group["group"] ?? file): \(cases.count) cases, \(accepted) accepted, \(groupDifferences) verdict differences")
        }
        print("ffe-v1 chain cases:\n" + report.joined(separator: "\n") + "\ntotal: \(total) cases, \(differences) verdict differences")
        XCTAssertEqual(total, 1_041)
    }
}
