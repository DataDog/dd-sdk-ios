/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
@_spi(Internal)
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
        "leaf-san", "name-constraints", "name-constraints-permitted", "leaf-site-host", "intermediate-san"
    ]

    /// The SDK reason of each rule code (ffe-v1 README): `chain-count`, `certificate-size` and the signature encoding
    /// codes are `invalid-proof`, `certificate-time` is `expired-proof`, `signature-mismatch` is `invalid-signature`,
    /// and every other chain and certificate code is `invalid-certificate`.
    private static func sdkReason(of ruleCode: String) -> String {
        switch ruleCode {
        case "chain-count", "certificate-size", "signature-length", "signature-encoding", "signature-high-s":
            return "invalid-proof"
        case "certificate-time":
            return "expired-proof"
        case "signature-mismatch":
            return "invalid-signature"
        default:
            return "invalid-certificate"
        }
    }

    /// A reject: the SDK reason, and the SDK rule code when the SDK reports one.
    private struct Reject {
        let reason: String
        let rule: String?
        var description: String { rule.map { "\(reason) \($0)" } ?? reason }
    }

    /// nil for accept, else the reject.
    private func verify(_ c: [String: Any], implementation: Flags.ResponseSigningConfiguration.VerifierImplementation) throws -> Reject? {
        func bytes(_ key: String) throws -> Data { try XCTUnwrap(Data(base64Encoded: try XCTUnwrap(c[key] as? String))) }
        func seconds(_ key: String) throws -> UInt64 { try XCTUnwrap((c[key] as? NSNumber)?.uint64Value) }
        let intermediates = try (XCTUnwrap(c["intermediates_b64"] as? [String])).map { try XCTUnwrap(Data(base64Encoded: $0)) }
        let leafDER = try bytes("leaf_b64"), root = try bytes("root_b64")
        // The header rules of `signingChain` and `certificate`.
        guard (1...3).contains(intermediates.count) else {
            return Reject(reason: "invalid-proof", rule: "chain-count")
        }
        guard ([leafDER] + intermediates).allSatisfy({ $0.count <= 4_096 }) else {
            return Reject(reason: "invalid-proof", rule: "certificate-size")
        }
        let site = try XCTUnwrap(c["site"] as? String)
        var configuration = Flags.ResponseSigningConfiguration(mode: .required, trustedRootCertificates: [root], trustedSite: site)
        configuration.verifierImplementation = implementation
        let verifier = FlagsResponseVerifier(configuration: configuration)
        let signed = c["leaf_signature"] as? [String: Any]
        let message = try signed.map { try XCTUnwrap(Data(base64Encoded: try XCTUnwrap($0["message_b64"] as? String))) }
        let signature = try signed.map { try XCTUnwrap(Data(base64Encoded: try XCTUnwrap($0["signature_b64"] as? String))) }
        do {
            _ = try verifier.checkChainAndSignature(
                leafDER: leafDER,
                intermediateDERs: intermediates,
                roots: [root],
                expectedHost: "ff-cdn." + site,
                issuedAt: try seconds("created"),
                expiresAt: try seconds("expires"),
                at: TimeInterval(try seconds("now")),
                message: message,
                signature: signature
            )
            return nil
        } catch let failure as FlagsSigningRuleFailure {
            return Reject(reason: failure.reason.rawValue, rule: failure.rule)
        } catch {
            return Reject(reason: FlagsSigningError.reason(of: error)?.rawValue ?? "\(error)", rule: nil)
        }
    }

    func testEveryFFEV1ChainCase() throws {
        let differences = try run(.native)
        XCTAssertEqual(differences, [:], differences.values.sorted().joined(separator: "\n"))
    }

    /// The same cases through the libdd-rc verify core. The profile follows the libdd-rc and webpki rules, so the
    /// core must give the same verdict and rule code on every case.
    func testEveryFFEV1ChainCaseWithTheRustCore() throws {
        try RustVerifyCore.load()
        let differences = try run(.rust)
        XCTAssertEqual(differences, [:], differences.values.sorted().joined(separator: "\n"))
    }

    /// The case name of each difference from the expected verdict or rule code, with a description.
    private func run(_ implementation: Flags.ResponseSigningConfiguration.VerifierImplementation) throws -> [String: String] {
        let folder = try Self.folder()
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("v1-") }.sorted()
        XCTAssertEqual(files.count, 10)
        var total = 0
        var differences: [String: String] = [:]
        var report: [String] = []
        for file in files {
            let group = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent(file))) as? [String: Any])
            let cases = try XCTUnwrap(group["cases"] as? [[String: Any]])
            var accepted = 0, groupDifferences = 0
            for c in cases {
                let name = "\(group["group"] ?? file)/\(c["name"] as? String ?? "?")"
                let expected = try XCTUnwrap((c["expected"] as? [String: Any])?["ffe-v1"] as? [String: Any])
                let wantAccept = expected["verdict"] as? String == "accept"
                let got = try verify(c, implementation: implementation)
                if got == nil { accepted += 1 }
                let ruleCode = expected["rule_code"] as? String
                let description = "\(name): expected \(expected["verdict"] ?? "?") \(ruleCode ?? ""), got \(got?.description ?? "accept")"
                if (got == nil) != wantAccept {
                    groupDifferences += 1
                    differences[name] = description
                } else if let got, let ruleCode {
                    // The reason must be the reason of the rule code. A profile rule code must be the case rule code.
                    if got.reason != Self.sdkReason(of: ruleCode) || (got.rule.map(Self.profileRuleCodes.contains) == true && got.rule != ruleCode) {
                        differences[name] = description
                    }
                }
            }
            total += cases.count
            report.append("\(group["group"] ?? file): \(cases.count) cases, \(accepted) accepted, \(groupDifferences) verdict differences")
        }
        print("ffe-v1 chain cases (\(implementation)):\n" + report.joined(separator: "\n") + "\ntotal: \(total) cases, \(differences.count) differences")
        XCTAssertEqual(total, 1_135)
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
