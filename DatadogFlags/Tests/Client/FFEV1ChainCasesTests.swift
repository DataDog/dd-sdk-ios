/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
@testable import DatadogFlags

/// The chain-only feature-flags-v1 cases of ffe-system-test-data (`response-signing/rc-detached/feature-flags-v1/`),
/// pinned in `ci/feature-flags-precomputed-fixtures.json`. Each case runs `FlagsSigningChainVerifier.verifyChain`. The
/// expected leaf SAN host is `ff-cdn.` + the case `site`. For a chain case, the verdict and the rule code must equal
/// the case verdict and `rule_code`, and the SDK reason must equal the `sdk_reason` of the rule code, from the rule
/// table of `response-signing/v1/README.md`. A case with a `leaf_signature` (the 262 Wycheproof P1363 cases) has a
/// valid chain: its chain must be accepted, and the RFC 9421 signature check of its message and signature with the
/// leaf key must give the case verdict and rule code.
final class FFEV1ChainCasesTests: XCTestCase {
    func testEveryFFEV1ChainCase() throws {
        let folder = try FFEV1ChainCorpus.folder()
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("v1-") }.sorted()
        XCTAssertEqual(files.count, 10)
        var total = 0, leafSignatureCases = 0, corpusAccepts = 0
        var differences: [String: String] = [:]
        var report: [String] = []
        for file in files {
            let group = try FFEV1ChainCorpus.group(file)
            XCTAssertEqual(group.profile, FlagsSigningChainVerifier.profile, file)
            var accepted = 0, signed = 0
            for c in group.cases {
                let name = "\(group.name)/\(c.name)"
                corpusAccepts += c.expectsAccept ? 1 : 0
                // The corpus verdict and rule code agree: an accept has no rule code, and a reject has one.
                XCTAssertEqual(c.expectsAccept, c.ruleCode == nil, name)
                let got = c.verify()
                if got == nil { accepted += 1 }
                // A leaf-signature case has a valid chain: the RFC 9421 verifier decides its verdict.
                let expectedRule = c.leafSignature == nil ? c.ruleCode : nil
                signed += c.leafSignature == nil ? 0 : 1
                if got?.rule.rawValue != expectedRule {
                    differences[name] = "\(name): expected \(expectedRule ?? "accept"), got \(got?.rule.rawValue ?? "accept")"
                } else if let got, got.reason != expectedRule.map(FFEV1ChainCorpus.sdkReason) {
                    differences[name] = "\(name): \(got.rule.rawValue) gives \(got.reason.rawValue), expected the sdk_reason \(FFEV1ChainCorpus.sdkReason(got.rule.rawValue).rawValue)"
                }
                // The RFC 9421 signature check decides a leaf-signature case: compare it with the corpus verdict.
                if let (message, signature) = c.leafSignature, case .success(let chain) = c.verifyChain() {
                    var rule: String?
                    do {
                        try FlagsResponseSignature.verifySignature(signature, message: message, key: chain.leafPublicKey)
                    } catch let failure as FlagsResponseSignature.Failure {
                        rule = failure.rule
                    } catch {
                        rule = "unexpected"
                    }
                    if rule != c.ruleCode {
                        differences[name] = "\(name): leaf signature expected \(c.ruleCode ?? "accept"), got \(rule ?? "accept")"
                    }
                }
            }
            total += group.cases.count
            leafSignatureCases += signed
            report.append("\(group.name): \(group.cases.count) cases, \(accepted) chains accepted, \(signed) with a leaf signature")
        }
        print("feature-flags-v1 chain cases:\n" + report.joined(separator: "\n") + "\ntotal: \(total) cases, \(differences.count) differences")
        XCTAssertEqual(total, 805)
        XCTAssertEqual(leafSignatureCases, 262)
        XCTAssertEqual(corpusAccepts, 306)
        XCTAssertEqual(differences, [:], differences.values.sorted().joined(separator: "\n"))
    }
}

/// The pinned feature-flags-v1 chain cases. The fixtures are git-ignored and fetched by `make feature-flags-fixtures-pull`.
internal enum FFEV1ChainCorpus {
    /// The `sdk_reason` of each chain rule code (`response-signing/v1/README.md`, rules 6 and 9). Every other chain
    /// and certificate rule code is `invalid-certificate`. This table is separate from `FlagsSigningRule.reason`, so
    /// the test checks the source map.
    static func sdkReason(_ rule: String) -> FlagsSigningError {
        switch rule {
        case "certificate-size", "chain-count":
            return .invalidProof
        case "certificate-time":
            return .expiredProof
        default:
            return .invalidCertificate
        }
    }

    struct Case {
        let name: String
        let leaf: Data
        let intermediates: [Data]
        let root: Data
        let site: String
        let now: UInt64
        let created: UInt64
        let expires: UInt64
        /// The leaf signature (`message`, raw `r || s`), for the cases that have one. The RFC 9421 verifier checks it.
        let leafSignature: (message: Data, signature: Data)?
        let verdict: String
        let ruleCode: String?

        var expectsAccept: Bool { verdict == "accept" }
        var trust: FlagsSigningChainVerifier.Trust { .init(roots: [root], site: site) }

        func verifyChain() -> Result<FlagsSigningChainVerifier.VerifiedChain, FlagsSigningRuleFailure> {
            FlagsSigningChainVerifier.verifyChain(
                leaf: leaf,
                intermediates: intermediates,
                trust: trust,
                created: created,
                expires: expires,
                now: TimeInterval(now)
            )
        }

        /// `nil` when the chain is accepted, else the failure.
        func verify() -> FlagsSigningRuleFailure? {
            guard case .failure(let failure) = verifyChain() else {
                return nil
            }
            return failure
        }
    }

    struct Group {
        let name: String
        let profile: String?
        let cases: [Case]
    }

    static func folder() throws -> URL {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // Client
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // DatadogFlags
            .appendingPathComponent("Fixtures/feature-flags-v1-chain")
        #if targetEnvironment(simulator) || os(macOS)
        // Missing fixtures fail, as in `CanonicalPrecomputedTests`: a skip would hide every signing test.
        guard FileManager.default.fileExists(atPath: url.appendingPathComponent("SOURCE.json").path) else {
            XCTFail("Run `make feature-flags-fixtures-pull` to fetch the feature-flags-v1 cases")
            throw CocoaError(.fileNoSuchFile)
        }
        #else
        throw XCTSkip("A physical device cannot read the build machine's checkout")
        #endif
        return url
    }

    static func group(_ file: String) throws -> Group {
        let data = try Data(contentsOf: folder().appendingPathComponent(file))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let cases = try XCTUnwrap(json["cases"] as? [[String: Any]]).map(decode)
        return Group(name: json["group"] as? String ?? file, profile: json["profile"] as? String, cases: cases)
    }

    /// One case of a group file, for example `case("v1-rules.json", "chain_2_intermediates")`.
    static func `case`(_ file: String, _ name: String) throws -> Case {
        try XCTUnwrap(group(file).cases.first { $0.name == name }, "\(file): \(name)")
    }

    private static func decode(_ c: [String: Any]) throws -> Case {
        func bytes(_ value: Any?) throws -> Data { try XCTUnwrap(Data(base64Encoded: try XCTUnwrap(value as? String))) }
        func seconds(_ key: String) throws -> UInt64 { try XCTUnwrap((c[key] as? NSNumber)?.uint64Value) }
        let expected = try XCTUnwrap((c["expected"] as? [String: Any])?[FlagsSigningChainVerifier.profile] as? [String: Any])
        let signed = c["leaf_signature"] as? [String: Any]
        return Case(
            name: try XCTUnwrap(c["name"] as? String),
            leaf: try bytes(c["leaf_b64"]),
            intermediates: try XCTUnwrap(c["intermediates_b64"] as? [String]).map(bytes),
            root: try bytes(c["root_b64"]),
            site: try XCTUnwrap(c["site"] as? String),
            now: try seconds("now"),
            created: try seconds("created"),
            expires: try seconds("expires"),
            leafSignature: try signed.map { (try bytes($0["message_b64"]), try bytes($0["signature_b64"])) },
            verdict: try XCTUnwrap(expected["verdict"] as? String),
            ruleCode: expected["rule_code"] as? String
        )
    }
}
