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
        "leaf-san", "name-constraints", "name-constraints-permitted", "leaf-site-host"
    ]

    /// nil for accept, else a short description of the reject.
    private func verify(_ c: [String: Any], implementation: Flags.ResponseSigningConfiguration.VerifierImplementation) throws -> String? {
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
            return failure.rule
        } catch {
            return FlagsSigningError.reason(of: error)?.rawValue ?? "\(error)"
        }
    }

    func testEveryFFEV1ChainCase() throws {
        let differences = try run(.native)
        XCTAssertEqual(differences, [:], differences.values.sorted().joined(separator: "\n"))
    }

    /// The same cases through the libdd-rc verify core. A case where the core gives another verdict or rule
    /// code is a known Rust gap: it is in `RustVerifyCore.knownFFEV1Gaps`, and the test fails if the list changes.
    func testEveryFFEV1ChainCaseWithTheRustCore() throws {
        try RustVerifyCore.load()
        let differences = try run(.rust)
        let report = differences.sorted { $0.key < $1.key }.map(\.value).joined(separator: "\n")
        XCTAssertEqual(Set(differences.keys), Set(RustVerifyCore.knownFFEV1Gaps.keys), report)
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
                let description = "\(name): expected \(expected["verdict"] ?? "?") \(expected["rule_code"] ?? ""), got \(got ?? "accept")"
                if (got == nil) != wantAccept {
                    groupDifferences += 1
                    differences[name] = description
                } else if let got, Self.profileRuleCodes.contains(got), got != expected["rule_code"] as? String {
                    differences[name] = description
                }
            }
            total += cases.count
            report.append("\(group["group"] ?? file): \(cases.count) cases, \(accepted) accepted, \(groupDifferences) verdict differences")
        }
        print("ffe-v1 chain cases (\(implementation)):\n" + report.joined(separator: "\n") + "\ntotal: \(total) cases, \(differences.count) differences")
        XCTAssertEqual(total, 1_041)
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

    // The causes of the known Rust gaps (libdd-rc `fb5bacc`).
    static let rootWithoutSKI =
        "SETUP_ROOT_REJECTED (19): the root has no extensions, so the core cannot find it by SKI."
    static let leafSKI =
        "MALFORMED_ENVELOPE (1): the leaf SKI is missing or not 16 to 64 bytes. The core finds the leaf by its SKI."
    static let keyIdentifier =
        "MISSING_LEAF_CERT (2): an SKI or AKI is missing or not 16 to 64 bytes. The core needs both on the leaf and each intermediate."
    static let codeSigningOnly =
        "REQUIRED_EKU (13): webpki requires codeSigning on each certificate that has an EKU. The profile also accepts the FFE OID and anyEKU."
    static let pathLenAbove255 =
        "CERT_MALFORMED (4): webpki rejects a pathLen above 255."
    static let duplicateSKI =
        "SIGNER_IS_CA (6): the leaf and an intermediate have the same SKI. The core selects the intermediate as the leaf."

    /// The ffe-v1 cases where the core does not give the corpus verdict or rule code, with the cause. Reported to
    /// the no_std core session. The corpus and its expected values do not change.
    static let knownFFEV1Gaps: [String: String] = [
        "v1-integers/intermediate_path_length_256": pathLenAbove255,
        "v1-integers/intermediate_path_length_2_31": pathLenAbove255,
        "v1-integers/intermediate_path_length_2_31_minus_1": pathLenAbove255,
        "v1-integers/intermediate_path_length_2_32": pathLenAbove255,
        "v1-integers/intermediate_path_length_2_32_plus_1": pathLenAbove255,
        "v1-integers/intermediate_path_length_2_63": pathLenAbove255,
        "v1-integers/intermediate_path_length_2_64": pathLenAbove255,
        "v1-integers/intermediate_path_length_2_64_plus_1": pathLenAbove255,
        "v1-integers/intermediate_ski_and_leaf_aki_15_bytes": keyIdentifier,
        "v1-integers/intermediate_ski_and_leaf_aki_1_bytes": keyIdentifier,
        "v1-integers/intermediate_ski_and_leaf_aki_65_bytes": keyIdentifier,
        "v1-integers/leaf_ski_15_bytes": leafSKI,
        "v1-integers/leaf_ski_1_bytes": leafSKI,
        "v1-integers/leaf_ski_65_bytes": leafSKI,
        "v1-integers/leaf_ski_missing": leafSKI,
        "v1-rc-profile/rc_issuer_eku_any": codeSigningOnly,
        "v1-rc-profile/rc_issuer_eku_ffe": codeSigningOnly,
        "v1-rc-profile/rc_leaf_eku_ffe": codeSigningOnly,
        "v1-rules/intermediate_eku_any": codeSigningOnly,
        "v1-rules/intermediate_eku_ffe": codeSigningOnly,
        "v1-rules/leaf_aki_missing": keyIdentifier,
        "v1-rules/leaf_eku_ffe_only": codeSigningOnly
    ]

    /// The RFC 9421 corpus cases where the core does not give the corpus verdict, reason or rule code, with the cause.
    static let knownCorpusGaps: [String: String] = [
        "absent-optional-key-identifiers": leafSKI,
        "canonical-subject-integer": duplicateSKI,
        "chain-differs-from-signed-chain": codeSigningOnly,
        "extension-profile-valid": duplicateSKI,
        "intermediate-pathlen-one": codeSigningOnly,
        "isolated-valid": rootWithoutSKI,
        "leaf-expires-in-299-seconds": codeSigningOnly,
        "leaf-expires-in-301-seconds": codeSigningOnly,
        "valid-2032-rotated-intermediate-no-history": codeSigningOnly,
        "valid-cross-issued-lower-intermediate": codeSigningOnly,
        "valid-intermediate-eku-any": codeSigningOnly,
        "valid-intermediate-eku-code-signing": codeSigningOnly,
        "valid-intermediate-eku-ffe": codeSigningOnly,
        "valid-leaf-lifetime-at-limit": codeSigningOnly,
        "valid-nested-integer": rootWithoutSKI,
        "valid-root-pathlen-equals-chain-length": codeSigningOnly,
        "valid-rotated-leaf": codeSigningOnly,
        "valid-three-intermediates": codeSigningOnly
    ]
}
