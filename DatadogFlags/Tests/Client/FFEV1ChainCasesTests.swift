/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
@testable import DatadogFlags

/// The chain-only ffe-v1 cases of ffe-system-test-data (`response-signing/rc-detached/ffe-v1/`), pinned in
/// `ci/feature-flags-precomputed-fixtures.json`. Each case runs `FlagsSigningChainVerifier.verifyChain` and, when the
/// case has one, the leaf signature. The verdict is normative and must match. The expected leaf SAN host is
/// `ff-cdn.` + the case `site`. The SDK reason of a reject must equal the `sdk_reason` of the case rule code, from
/// the rule table of `response-signing/v1/README.md`. Most chain rules report a reason code with no rule code. When
/// the SDK reports a rule code, it must equal the case rule code.
final class FFEV1ChainCasesTests: XCTestCase {
    func testEveryFFEV1ChainCase() throws {
        let folder = try FFEV1ChainCorpus.folder()
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("v1-") }.sorted()
        XCTAssertEqual(files.count, 10)
        var total = 0
        var differences: [String: String] = [:]
        var report: [String] = []
        for file in files {
            let group = try FFEV1ChainCorpus.group(file)
            var accepted = 0, groupDifferences = 0
            for c in group.cases {
                let name = "\(group.name)/\(c.name)"
                let got = c.verify()
                if got == nil { accepted += 1 }
                let description = "\(name): expected \(c.verdict) \(c.ruleCode ?? ""), got \(got.map { "\($0.reason.rawValue) \($0.rule ?? "")" } ?? "accept")"
                if (got == nil) != c.expectsAccept {
                    groupDifferences += 1
                    differences[name] = description
                } else if let got, got.reason != c.ruleCode.flatMap(FFEV1ChainCorpus.sdkReason) {
                    differences[name] = description + " (sdk_reason \(c.ruleCode.flatMap(FFEV1ChainCorpus.sdkReason)?.rawValue ?? "unknown"))"
                } else if let rule = got?.rule, rule != c.ruleCode {
                    differences[name] = description
                }
            }
            total += group.cases.count
            report.append("\(group.name): \(group.cases.count) cases, \(accepted) accepted, \(groupDifferences) verdict differences")
        }
        print("ffe-v1 chain cases:\n" + report.joined(separator: "\n") + "\ntotal: \(total) cases, \(differences.count) differences")
        XCTAssertEqual(total, 1_135)
        XCTAssertEqual(differences, [:], differences.values.sorted().joined(separator: "\n"))
    }
}

/// The pinned ffe-v1 chain cases. The fixtures are git-ignored and fetched by `make feature-flags-fixtures-pull`.
internal enum FFEV1ChainCorpus {
    /// The `sdk_reason` of each chain and leaf-signature rule code (`response-signing/v1/README.md`, rules 6, 9
    /// and 11). Every other chain and certificate rule code is `invalid-certificate`.
    static func sdkReason(_ rule: String) -> FlagsSigningError? {
        switch rule {
        case "certificate-size", "chain-count", "signature-length", "signature-encoding", "signature-high-s":
            return .invalidProof
        case "certificate-time":
            return .expiredProof
        case "signature-mismatch":
            return .invalidSignature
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
        /// The leaf signature (`message`, raw `r || s`), for the cases that have one.
        let leafSignature: (message: Data, signature: Data)?
        let verdict: String
        let ruleCode: String?

        var expectsAccept: Bool { verdict == "accept" }
        var trust: FlagsSigningChainVerifier.Trust { .init(roots: [root], site: site) }

        /// `nil` for accept, else the failure.
        func verify() -> FlagsSigningRuleFailure? {
            let result = FlagsSigningChainVerifier.verifyChain(
                leaf: leaf,
                intermediates: intermediates,
                trust: trust,
                issuedAt: created,
                expiresAt: expires,
                now: TimeInterval(now)
            )
            switch result {
            case .failure(let failure):
                return failure
            case .success(let chain):
                return leafSignature.flatMap {
                    FlagsSigningChainVerifier.verifyLeafSignature($0.signature, message: $0.message, chain: chain)
                }
            }
        }
    }

    struct Group {
        let name: String
        let cases: [Case]
    }

    static func folder() throws -> URL {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // Client
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // DatadogFlags
            .appendingPathComponent("Fixtures/ffe-v1-chain")
        #if targetEnvironment(simulator) || os(macOS)
        // Missing fixtures fail, as in `CanonicalPrecomputedTests`: a skip would hide every signing test.
        guard FileManager.default.fileExists(atPath: url.appendingPathComponent("SOURCE.json").path) else {
            XCTFail("Run `make feature-flags-fixtures-pull` to fetch the ffe-v1 cases")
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
        return Group(name: json["group"] as? String ?? file, cases: cases)
    }

    /// One case of a group file, for example `case("v1-rules.json", "chain_2_intermediates")`.
    static func `case`(_ file: String, _ name: String) throws -> Case {
        try XCTUnwrap(group(file).cases.first { $0.name == name }, "\(file): \(name)")
    }

    private static func decode(_ c: [String: Any]) throws -> Case {
        func bytes(_ value: Any?) throws -> Data { try XCTUnwrap(Data(base64Encoded: try XCTUnwrap(value as? String))) }
        func seconds(_ key: String) throws -> UInt64 { try XCTUnwrap((c[key] as? NSNumber)?.uint64Value) }
        let expected = try XCTUnwrap((c["expected"] as? [String: Any])?["ffe-v1"] as? [String: Any])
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
