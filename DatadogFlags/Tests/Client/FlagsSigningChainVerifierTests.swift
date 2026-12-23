/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
import CryptoKit
import DatadogInternal
@testable import DatadogFlags

final class FlagsSigningChainVerifierTests: XCTestCase {
    private typealias Verifier = FlagsSigningChainVerifier

    private func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }

    private func verify(
        _ c: FFEV1ChainCorpus.Case,
        leaf: Data? = nil,
        intermediates: [Data]? = nil,
        trust: Verifier.Trust? = nil,
        now: UInt64? = nil
    ) -> Result<Verifier.VerifiedChain, FlagsSigningRuleFailure> {
        let now = now ?? c.now
        return Verifier.verifyChain(
            leaf: leaf ?? c.leaf,
            intermediates: intermediates ?? c.intermediates,
            trust: trust ?? c.trust,
            created: now,
            expires: now + 60,
            now: TimeInterval(now)
        )
    }

    private func failure(_ result: Result<Verifier.VerifiedChain, FlagsSigningRuleFailure>) -> FlagsSigningRuleFailure? {
        guard case .failure(let failure) = result else {
            return nil
        }
        return failure
    }

    private func tlv(_ tag: UInt8, _ content: Data) -> Data {
        var length = Data()
        var count = content.count
        if count < 128 {
            length.append(UInt8(count))
        } else {
            var bytes: [UInt8] = []
            while count > 0 { bytes.insert(UInt8(count & 255), at: 0); count >>= 8 }
            length.append(128 | UInt8(bytes.count))
            length.append(contentsOf: bytes)
        }
        return Data([tag]) + length + content
    }

    /// Re-encodes `node`. `transform` replaces a node when it returns bytes. The signature is not updated.
    private func rebuild(_ node: FlagsSigningDER, _ transform: (FlagsSigningDER) -> Data?) -> Data {
        if let replaced = transform(node) {
            return replaced
        }
        guard !node.children.isEmpty else {
            return node.raw
        }
        return tlv(node.tag, node.children.map { rebuild($0, transform) }.reduce(Data(), +))
    }

    // MARK: - Endpoint table

    func testOnlyTheExactDatadogOriginsHaveBuiltInTrust() throws {
        for (endpoint, host) in [
            ("https://preview.ff-cdn.datad0g.com/precompute-assignments", "ff-cdn.datad0g.com"),
            ("https://PREVIEW.FF-CDN.DATAD0G.COM:443/precompute-assignments?dd_env=production", "ff-cdn.datad0g.com"),
            ("https://preview.ff-cdn.datadoghq.com/precompute-assignments", "ff-cdn.datadoghq.com"),
            ("https://preview.ff-cdn.us3.datadoghq.com/precompute-assignments", "ff-cdn.us3.datadoghq.com"),
            ("https://preview.ff-cdn.datadoghq.eu/precompute-assignments", "ff-cdn.datadoghq.eu")
        ] {
            let trust = try XCTUnwrap(Verifier.trust(for: URL(string: endpoint)), endpoint)
            XCTAssertEqual(trust.roots, [Verifier.remoteConfigRootR1], endpoint)
            // The expected leaf SAN host is `ff-cdn.` + the site, not the request host.
            XCTAssertEqual(trust.leafHost, host, endpoint)
        }
        for endpoint in [
            "https://preview.ff-cdn.datad0g.com.attacker.test/precompute-assignments",
            "https://attacker-preview.ff-cdn.datad0g.com/precompute-assignments",
            "https://preview.ff-cdn.datad0g.com:444/precompute-assignments",
            "https://preview.ff-cdn.datad0g.com:8443/precompute-assignments",
            "http://preview.ff-cdn.datad0g.com/precompute-assignments",
            "https://user@preview.ff-cdn.datad0g.com/precompute-assignments",
            "blob:https://preview.ff-cdn.datad0g.com/precompute-assignments",
            "https://flags-proxy.example.com/precompute-assignments"
        ] {
            XCTAssertNil(Verifier.trust(for: URL(string: endpoint)), endpoint)
        }
        XCTAssertNil(Verifier.trust(for: nil))
    }

    /// The same endpoints as the browser SDK. Each one pins only R1, and its host is `ff-cdn.` + its site.
    func testTheTableHasTheDatadogFlagsEndpoints() {
        let sites = [
            "datad0g.com", "ap1.datadoghq.com", "ap2.datadoghq.com", "uk1.datadoghq.com", "datadoghq.eu",
            "us5.datadoghq.com", "us3.datadoghq.com", "datadoghq.com"
        ]
        XCTAssertEqual(
            Verifier.environments.map(\.endpointHost),
            sites.flatMap { ["compute.ff-cdn." + $0, "preview.ff-cdn." + $0] }
        )
        for environment in Verifier.environments {
            XCTAssertEqual(environment.trust.roots, [Verifier.remoteConfigRootR1])
            XCTAssertTrue(["compute.", "preview."].map { $0 + environment.trust.leafHost }.contains(environment.endpointHost))
        }
    }

    /// Every `DatadogSite` default flags endpoint has built-in trust.
    func testEveryDefaultSiteEndpointHasBuiltInTrust() {
        for site in [DatadogSite.us1, .us3, .us5, .eu1, .ap1, .ap2, .uk1] {
            XCTAssertNotNil(Verifier.trust(for: site.flagsEndpoint().appendingPathComponent("precompute-assignments")), "\(site)")
        }
    }

    /// A chain that a Datadog edge serves (`DatadogFlags/Fixtures/datadog-chains`): the leaf, then A1 and S1.
    private func datadogChain(_ name: String) throws -> (leaf: Data, intermediates: [Data]) {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // Client
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // DatadogFlags
            .appendingPathComponent("Fixtures/datadog-chains/\(name)-chain.json")
        #if targetEnvironment(simulator) || os(macOS)
        // The chains are in the repository, so a missing file is a failure: a skip would hide the chain tests.
        guard FileManager.default.fileExists(atPath: url.path) else {
            XCTFail("Missing fixture `\(url.lastPathComponent)` in `DatadogFlags/Fixtures/datadog-chains`")
            throw CocoaError(.fileNoSuchFile)
        }
        #else
        throw XCTSkip("A physical device cannot read the build machine's checkout through `#filePath`.")
        #endif
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let leaf = try XCTUnwrap((object["leaf_b64"] as? String).flatMap { Data(base64Encoded: $0) })
        let intermediates = try XCTUnwrap(object["intermediates_b64"] as? [String]).compactMap { Data(base64Encoded: $0) }
        return (leaf, intermediates)
    }

    /// Each Datadog chain verifies under R1 for the two endpoints of its own site, fails at the leaf notAfter with
    /// `expired-proof`, and does not verify for another site: the A1 name constraints and the leaf SAN bind it to its DC.
    func testEachDatadogChainVerifiesOnlyForItsOwnEndpoint() throws {
        let chains = [
            ("staging-us1", "datad0g.com"), ("prod-ap1", "ap1.datadoghq.com"), ("prod-ap2", "ap2.datadoghq.com"),
            ("prod-uk1", "uk1.datadoghq.com"), ("prod-eu1", "datadoghq.eu"), ("prod-us5", "us5.datadoghq.com"),
            ("prod-us3", "us3.datadoghq.com"), ("prod-us1", "datadoghq.com")
        ]
        XCTAssertEqual(Set(chains.map(\.1)), Set(Verifier.signingSites))
        for (name, site) in chains {
            let chain = try datadogChain(name)
            let leaf = try FlagsSigningCertificate(der: chain.leaf, role: .leaf)
            func verify(_ site: String, prefix: String, at seconds: TimeInterval) -> Result<Verifier.VerifiedChain, FlagsSigningRuleFailure> {
                Verifier.verifyChain(
                    leaf: chain.leaf,
                    intermediates: chain.intermediates,
                    endpoint: URL(string: "https://\(prefix)ff-cdn.\(site)/precompute-assignments"),
                    created: UInt64(seconds),
                    expires: UInt64(seconds) + 300,
                    now: seconds
                )
            }
            let now = leaf.notBefore + 3_600
            for prefix in Verifier.endpointPrefixes {
                let verified = try verify(site, prefix: prefix, at: now).get()
                XCTAssertEqual(verified.anchor, Verifier.remoteConfigRootR1, name)
                XCTAssertEqual(failure(verify(site, prefix: prefix, at: leaf.notAfter)), FlagsSigningRuleFailure(.certificateTime), name)
                for other in Verifier.signingSites where other != site {
                    XCTAssertNotNil(failure(verify(other, prefix: prefix, at: now)), "\(name) for \(other)")
                }
            }
        }
    }

    func testAnEndpointWithNoEnvironmentIsAnUnsupportedSite() throws {
        let c = try FFEV1ChainCorpus.case("v1-rules.json", "v1_valid")
        let result = Verifier.verifyChain(
            leaf: c.leaf,
            intermediates: c.intermediates,
            endpoint: URL(string: "https://flags-proxy.example.com/precompute-assignments"),
            created: c.created,
            expires: c.expires,
            now: TimeInterval(c.now)
        )
        XCTAssertEqual(failure(result), FlagsSigningRuleFailure(.unsupportedSite))
    }

    func testTheStagingEndpointUsesTheStagingRootAndNotATestRoot() throws {
        // A corpus chain is issued by a test root, so the built-in staging trust rejects it.
        let c = try FFEV1ChainCorpus.case("v1-rules.json", "v1_valid")
        let result = Verifier.verifyChain(
            leaf: c.leaf,
            intermediates: c.intermediates,
            endpoint: URL(string: "https://preview.ff-cdn.datad0g.com/precompute-assignments"),
            created: c.created,
            expires: c.expires,
            now: TimeInterval(c.now)
        )
        XCTAssertEqual(failure(result)?.reason, .invalidCertificate)
        XCTAssertNotNil(try verify(c).get())
    }

    func testRemoteConfigRootR1IsAValidAnchor() throws {
        XCTAssertEqual(hex(Data(SHA256.hash(data: Verifier.remoteConfigRootR1))), "dd6943ca4f8395eb7ea2cccae04cab3274db9b4b5808d66ad89665ea2a04c681")
        let root = try FlagsSigningCertificate(der: Verifier.remoteConfigRootR1, role: .anchor)
        XCTAssertNil(root.pathLength)
        XCTAssertEqual(root.subjectKeyID.map(hex), "45165290ae19fe0ccb95f015e2921362d1bc26e6")
        // webpki does not read the validity of a trust anchor, but the dates are valid.
        XCTAssertEqual(try FlagsSigningCertificate(der: Verifier.remoteConfigRootR1).notAfter, try FlagsSigningCertificate.time(tag: 23, content: Data("460521091508Z".utf8)))
        XCTAssertEqual(root.authorityKeyID, root.subjectKeyID, "R1 names its own key as the AKI")
    }

    // MARK: - Signing request header

    func testSigningHeaderValueForTheStagingEndpoint() {
        XCTAssertEqual(Verifier.signingHeaderName, "x-dd-feature-flags-signing")
        // The pin-sha256 of R1, as `openssl x509 -pubkey | openssl pkey -pubin -outform der | sha256`.
        XCTAssertEqual(
            Verifier.signingHeaderValue(for: URL(string: "https://preview.ff-cdn.datad0g.com/precompute-assignments")),
            #"profiles=("feature-flags-v1"), anchors=(:twlRfpApRT3A+bC+jiK+aUHLEZyerKJ9KsNs1mUYDb4=:)"#
        )
        XCTAssertEqual(Verifier.environments[0].trust.anchorIDs, ["twlRfpApRT3A+bC+jiK+aUHLEZyerKJ9KsNs1mUYDb4="])
        XCTAssertNil(Verifier.signingHeaderValue(for: URL(string: "https://flags-proxy.example.com/")))
        XCTAssertNil(Verifier.signingHeaderValue(for: URL(string: "http://preview.ff-cdn.datad0g.com/")))
    }

    func testSigningHeaderListsEveryAnchorInPinOrder() throws {
        let c = try FFEV1ChainCorpus.case("v1-rules.json", "chain_2_intermediates")
        let trust = Verifier.Trust(roots: [Verifier.remoteConfigRootR1, c.root], site: c.site)
        let ids = trust.anchorIDs
        XCTAssertEqual(ids.count, 2)
        XCTAssertEqual(ids[0], "twlRfpApRT3A+bC+jiK+aUHLEZyerKJ9KsNs1mUYDb4=")
        // The verified chain reports the anchor id of the root that anchored it.
        XCTAssertEqual(try verify(c, trust: trust).get().anchorID, ids[1])
    }

    func testSigningHeaderIsNilWithoutAnAnchor() throws {
        let site = "datad0g.com"
        let broken = Data([48, 0])
        XCTAssertNil(Verifier.signingHeaderValue(for: Verifier.Trust(roots: [], site: site)))
        XCTAssertNil(Verifier.signingHeaderValue(for: Verifier.Trust(roots: [broken], site: site)))
        // A root that does not parse is left out. The other roots keep their pin order.
        XCTAssertEqual(
            Verifier.signingHeaderValue(for: Verifier.Trust(roots: [broken, Verifier.remoteConfigRootR1], site: site)),
            #"profiles=("feature-flags-v1"), anchors=(:twlRfpApRT3A+bC+jiK+aUHLEZyerKJ9KsNs1mUYDb4=:)"#
        )
    }

    // MARK: - Entry point

    func testAcceptedChainReturnsTheLeafKeyAndTheAnchor() throws {
        let c = try FFEV1ChainCorpus.case("v1-rules.json", "chain_2_intermediates")
        let chain = try verify(c).get()
        let leaf = try FlagsSigningCertificate(der: c.leaf, role: .leaf)
        let root = try FlagsSigningCertificate(der: c.root)
        XCTAssertEqual(
            chain,
            .init(
                leafPublicKey: try P256.Signing.PublicKey(x963Representation: leaf.publicKey),
                leafNotBefore: leaf.notBefore,
                anchor: c.root,
                anchorID: Data(SHA256.hash(data: root.subjectPublicKeyInfo)).base64EncodedString()
            )
        )
        XCTAssertEqual(chain.leafPublicKey.x963Representation, leaf.publicKey)
    }

    func testHeaderLimitsRunBeforeTheChainRules() throws {
        let c = try FFEV1ChainCorpus.case("v1-rules.json", "chain_3_intermediates")
        XCTAssertNotNil(try verify(c).get())
        XCTAssertEqual(failure(verify(c, intermediates: [])), FlagsSigningRuleFailure(.chainCount))
        XCTAssertEqual(
            // Seven entries: one more than libdd-rc `MAX_INTERMEDIATES`.
            failure(verify(c, intermediates: c.intermediates + Array(repeating: c.intermediates[0], count: 7 - c.intermediates.count))),
            FlagsSigningRuleFailure(.chainCount)
        )
        XCTAssertEqual(
            failure(verify(c, leaf: Data(count: Verifier.maximumCertificateSize + 1))),
            FlagsSigningRuleFailure(.certificateSize)
        )
        XCTAssertEqual(failure(verify(c, leaf: Data())), FlagsSigningRuleFailure(.certificateSize))
        XCTAssertEqual(
            failure(verify(c, trust: .init(roots: [], site: c.site))),
            FlagsSigningRuleFailure(.missingAnchor)
        )
        // The pinned root has the same 4,096-byte limit. Another root can still anchor the chain.
        let largeRoot = Data(count: Verifier.maximumCertificateSize + 1)
        XCTAssertEqual(
            failure(verify(c, trust: .init(roots: [largeRoot], site: c.site))),
            FlagsSigningRuleFailure(.certificateSize)
        )
        XCTAssertEqual(try verify(c, trust: .init(roots: [largeRoot, c.root], site: c.site)).get().anchor, c.root)
    }

    func testTheLeafMustNameTheSiteHost() throws {
        let c = try FFEV1ChainCorpus.case("v1-rc-profile.json", "rc_valid")
        XCTAssertNotNil(try verify(c).get())
        XCTAssertEqual(
            failure(verify(c, trust: .init(roots: [c.root], site: "datadoghq.com"))),
            FlagsSigningRuleFailure(.leafSiteHost)
        )
        // The site is compared in ASCII lowercase.
        XCTAssertNotNil(try verify(c, trust: .init(roots: [c.root], site: c.site.uppercased())).get())
    }

    func testAChainOutsideItsValidityIsAnExpiredProof() throws {
        let c = try FFEV1ChainCorpus.case("v1-rules.json", "v1_valid")
        let leaf = try FlagsSigningCertificate(der: c.leaf, role: .leaf)
        // RFC 5280 section 4.1.2.5: the validity includes notAfter, as in libdd-rc.
        XCTAssertEqual(failure(verify(c, now: UInt64(leaf.notAfter) + 1)), FlagsSigningRuleFailure(.certificateTime))
        XCTAssertEqual(failure(verify(c, now: UInt64(leaf.notBefore) - 1)), FlagsSigningRuleFailure(.certificateTime))
        // webpki does not read the validity of a trust anchor.
        XCTAssertEqual(try FlagsSigningCertificate(der: c.root, role: .anchor).notBefore, -.infinity)
        XCTAssertNotEqual(try FlagsSigningCertificate(der: c.root).notBefore, -.infinity)
        XCTAssertEqual(FlagsSigningRuleFailure(.certificateTime).reason, .expiredProof)
    }

    /// The path follows each AKI to the pinned root, as libdd-rc builds it. Under an unrelated root, the top AKI has no
    /// certificate, so the result is `key-identifier`.
    func testAnUnrelatedRootIsAKeyIdentifierFailure() throws {
        let c = try FFEV1ChainCorpus.case("v1-rules.json", "v1_valid")
        XCTAssertEqual(
            failure(verify(c, trust: .init(roots: [Verifier.remoteConfigRootR1], site: c.site))),
            FlagsSigningRuleFailure(.keyIdentifier)
        )
        // A second root that issued the chain anchors it, in any order.
        XCTAssertEqual(try verify(c, trust: .init(roots: [Verifier.remoteConfigRootR1, c.root], site: c.site)).get().anchor, c.root)
    }

    // MARK: - Chain rules

    func testLeafLifetimeLimitIs120DaysAnd5Minutes() throws {
        XCTAssertEqual(Verifier.maximumLeafLifetime, 10_368_300)
        let notBefore: TimeInterval = 1_795_564_800
        XCTAssertTrue(Verifier.isAllowedLeafLifetime(notBefore: notBefore, notAfter: notBefore + 10_368_300))
        XCTAssertFalse(Verifier.isAllowedLeafLifetime(notBefore: notBefore, notAfter: notBefore + 10_368_301))
        let c = try FFEV1ChainCorpus.case("v1-rules.json", "leaf_lifetime_10368300")
        XCTAssertNotNil(try verify(c).get())
    }

    func testCertificateNotSignedByItsIssuerIsAChainLinkFailure() throws {
        let c = try FFEV1ChainCorpus.case("v1-rules.json", "v1_valid")
        var leafDER = c.leaf
        leafDER[leafDER.count - 1] ^= 0x01 // the last byte of the leaf signature
        let leaf = try FlagsSigningCertificate(der: leafDER, role: .leaf)
        let issuer = try FlagsSigningCertificate(der: XCTUnwrap(c.intermediates.first), role: .intermediate)
        XCTAssertFalse(Verifier.isSigned(leaf, by: issuer.publicKey))
        XCTAssertThrowsError(try Verifier.checkLink(leaf, issuer: issuer, isRoot: false)) {
            XCTAssertEqual($0 as? FlagsSigningRuleFailure, FlagsSigningRuleFailure(.chainLink))
        }
        XCTAssertEqual(failure(verify(c, leaf: leafDER)), FlagsSigningRuleFailure(.chainLink))
        XCTAssertEqual(FlagsSigningRuleFailure(.chainLink).reason, .invalidCertificate)
    }

    func testChainProfileDecodesBasicConstraintsAndExtendedKeyUsage() throws {
        typealias Certificate = FlagsSigningCertificate
        func value(_ bytes: Data) throws -> FlagsSigningDER { try FlagsSigningDER.parse(tlv(4, bytes)) }
        func basicConstraints(_ bytes: Data) throws -> (isCA: Bool, pathLength: Int?) {
            try Certificate.basicConstraints(value(bytes), .intermediateBasicConstraints)
        }
        XCTAssertTrue(try basicConstraints(Data([48, 0])) == (false, nil))
        // DER omits the DEFAULT FALSE, but webpki accepts an encoded cA FALSE.
        XCTAssertTrue(try basicConstraints(Data([48, 3, 1, 1, 0])) == (false, nil))
        XCTAssertTrue(try basicConstraints(Data([48, 3, 1, 1, 255])) == (true, nil))
        XCTAssertTrue(try basicConstraints(Data([48, 6, 1, 1, 255, 2, 1, 0])) == (true, 0))
        XCTAssertTrue(try basicConstraints(Data([48, 6, 1, 1, 255, 2, 1, 3])) == (true, 3))
        XCTAssertTrue(try basicConstraints(Data([48, 7, 1, 1, 255, 2, 2, 0, 255])) == (true, 255))
        // pathLen 256 is above the webpki limit: the path length rule rejects `Int.max`.
        XCTAssertTrue(try basicConstraints(Data([48, 7, 1, 1, 255, 2, 2, 1, 0])) == (true, Int.max))
        for invalid in [
            Data([48, 6, 1, 1, 255, 2, 1, 255]), // negative pathLen
            Data([48, 9, 1, 1, 255, 2, 1, 0, 2, 1, 0]), // extra element
            Data([49, 0])
        ] {
            XCTAssertThrowsError(try basicConstraints(invalid), "\(Array(invalid))") {
                XCTAssertEqual($0 as? FlagsSigningRuleFailure, FlagsSigningRuleFailure(.intermediateBasicConstraints))
            }
        }
        let ffe = Data([6, 10, 43, 6, 1, 4, 1, 134, 141, 31, 1, 1])
        let any = Data([6, 4, 85, 29, 37, 0])
        let codeSigning = Data([6, 8, 43, 6, 1, 5, 5, 7, 3, 3])
        func sequence(_ items: Data...) -> Data {
            let content = items.reduce(Data(), +)
            return Data([48, UInt8(content.count)]) + content
        }
        func usages(_ bytes: Data) throws -> [Data] { try Certificate.extendedKeyUsages(value(bytes), .leafEKU) }
        // The sample OID 1.3.6.1.4.1.99999.1.1 of the corpus is another OID only.
        XCTAssertEqual(try usages(sequence(codeSigning, ffe)), [Certificate.codeSigningUsage, ffe.dropFirst(2)])
        XCTAssertEqual(try usages(sequence(any)), [Certificate.anyExtendedKeyUsage])
        for invalid in [sequence(), sequence(Data([2, 1, 1]))] {
            XCTAssertThrowsError(try usages(invalid)) {
                XCTAssertEqual($0 as? FlagsSigningRuleFailure, FlagsSigningRuleFailure(.leafEKU))
            }
        }
        XCTAssertEqual(Data([6, 4]) + Certificate.anyExtendedKeyUsage, any)
        XCTAssertEqual(Data([6, 8]) + Certificate.codeSigningUsage, codeSigning)
    }

    func testAnEKUIsOptionalAndContainsCodeSigningWhenPresent() throws {
        // libdd-rc `required_if_present(codeSigning)`: a leaf or an intermediate with no EKU is accepted.
        for (file, name) in [("v1-rules.json", "leaf_eku_missing"), ("v1-rc-profile.json", "rc_leaf_eku_missing")] {
            XCTAssertNoThrow(try verify(FFEV1ChainCorpus.case(file, name)).get(), name)
        }
        // libdd-rc does not check the EKU of the pinned root: the sample OID 1.3.6.1.4.1.99999.1.1 alone is accepted.
        XCTAssertNoThrow(try verify(FFEV1ChainCorpus.case("v1-rules.json", "root_eku_ffe")).get())
    }

    func testLibddRCDoesNotCheckTheLeafKeyUsage() throws {
        let leaf = try FFEV1ChainCorpus.case("v1-rules.json", "v1_valid").leaf
        XCTAssertNoThrow(try FlagsSigningCertificate(der: leaf, role: .leaf))
        let keyUsage = Data([6, 3, 85, 29, 15])
        let mutated = rebuild(try FlagsSigningDER.parse(leaf)) { node in
            guard node.tag == 48, node.children.first?.raw == keyUsage, let value = node.children.last else {
                return nil
            }
            XCTAssertEqual(value.content, Data([3, 2, 7, 128]))
            let items = node.children.dropLast().map(\.raw) + [tlv(4, Data([3, 3, 7, 128, 0]))]
            return tlv(48, items.reduce(Data(), +))
        }
        XCTAssertNotEqual(mutated, leaf)
        XCTAssertNoThrow(try FlagsSigningCertificate(der: mutated, role: .leaf))
        // The rebuild itself is exact: an identity transform returns the original bytes.
        XCTAssertEqual(rebuild(try FlagsSigningDER.parse(leaf)) { _ in nil }, leaf)
    }

    func testMalformedTimeValuesAreRejectedAnywhereInTheDER() {
        func sequence(_ tag: UInt8, _ value: String) -> Data {
            let time = [tag, UInt8(value.utf8.count)] + Array(value.utf8)
            return Data([48, UInt8(time.count)] + time)
        }
        XCTAssertNoThrow(try FlagsSigningDER.parse(sequence(23, "261121000000Z")))
        XCTAssertNoThrow(try FlagsSigningDER.parse(sequence(24, "20261121000000Z")))
        for (tag, value) in [
            (UInt8(23), "26112100000Z"), (23, "2611210000a0Z"), (23, "261321000000Z"), (24, "20261121000000"),
            (24, "2026112100000+Z"), (23, "691231235959Z"), (24, "19691231235959Z")
        ] {
            XCTAssertThrowsError(try FlagsSigningDER.parse(sequence(tag, value)), value)
            // libdd-rc does not read the time form inside an extension value or in the pinned root.
            XCTAssertNoThrow(try FlagsSigningDER.parse(sequence(tag, value), checksTimes: false), value)
        }
    }

    /// `der` with the id-ce extension `id` (2.5.29.`id`) replaced, or added at the end. A `nil` value removes it.
    private func withExtension(_ der: Data, id: UInt8, critical: Bool, value: Data?) throws -> Data {
        try withExtension(der, oid: Data([85, 29, id]), critical: critical, value: value)
    }

    /// `der` with the extension `oid` (OID content bytes) replaced, or added at the end. A `nil` value removes it.
    /// With `replacing` false, the extension is added next to a present one.
    private func withExtension(_ der: Data, oid: Data, critical: Bool, value: Data?, replacing: Bool = true) throws -> Data {
        let outer = try FlagsSigningDER.parse(der)
        let list = outer.children[0].children[7].children[0]
        let oid = tlv(6, oid)
        let kept = list.children.filter { !replacing || $0.children.first?.raw != oid }.map(\.raw)
        let item = value.map { tlv(48, oid + (critical ? Data([1, 1, 255]) : Data()) + tlv(4, $0)) }
        return rebuild(outer) { $0.start == list.start && $0.tag == 48 ? tlv(48, (kept + [item].compactMap { $0 }).reduce(Data(), +)) : nil }
    }

    /// `der` with the serial content `serial`.
    private func withSerial(_ der: Data, _ serial: Data) throws -> Data {
        let outer = try FlagsSigningDER.parse(der, checksIntegers: false)
        let field = outer.children[0].children[1]
        return rebuild(outer) { $0.start == field.start && $0.tag == 2 ? tlv(2, serial) : nil }
    }

    /// The value of the id-ce extension `id` of `der`.
    private func extensionValue(_ der: Data, id: UInt8) throws -> Data {
        try XCTUnwrap(FlagsSigningCertificate(der: der).extensions.first { $0.id == id }).value.content
    }

    func testARootAKIHas16To64Bytes() throws {
        let root = Verifier.remoteConfigRootR1
        func aki(_ count: Int) throws -> Data {
            try withExtension(root, id: 35, critical: false, value: tlv(48, tlv(0x80, Data(repeating: 1, count: count))))
        }
        for count in [16, 64] {
            XCTAssertNoThrow(try FlagsSigningCertificate(der: aki(count), role: .anchor), "\(count)")
        }
        for count in [15, 65] {
            XCTAssertThrowsError(try FlagsSigningCertificate(der: aki(count), role: .anchor), "\(count)") {
                XCTAssertEqual($0 as? FlagsSigningRuleFailure, FlagsSigningRuleFailure(.keyIdentifier))
            }
        }
    }

    func testLibddRCDoesNotCheckTheRootEKU() throws {
        func eku(_ oids: [Data]) throws -> Data {
            let value = tlv(48, oids.map { tlv(6, $0) }.reduce(Data(), +))
            return try withExtension(Verifier.remoteConfigRootR1, id: 37, critical: false, value: value)
        }
        let serverAuth = Data([43, 6, 1, 5, 5, 7, 3, 1])
        // The sample OID 1.3.6.1.4.1.99999.1.1.
        let sample = Data([43, 6, 1, 4, 1, 134, 141, 31, 1, 1])
        let codeSigning = FlagsSigningCertificate.codeSigningUsage, any = FlagsSigningCertificate.anyExtendedKeyUsage
        for oids in [[codeSigning, sample], [serverAuth, any], [any], [serverAuth], [sample], [serverAuth, sample]] {
            XCTAssertNoThrow(try FlagsSigningCertificate(der: eku(oids), role: .anchor), "\(oids)")
        }
        // The EKU is still DER with at least one OID.
        XCTAssertThrowsError(try FlagsSigningCertificate(der: eku([]), role: .anchor)) {
            XCTAssertEqual($0 as? FlagsSigningRuleFailure, FlagsSigningRuleFailure(.rootEKU))
        }
    }

    func testLibddRCDoesNotCheckTheIntermediateKeyUsage() throws {
        let intermediate = try XCTUnwrap(FFEV1ChainCorpus.case("v1-rules.json", "v1_valid").intermediates.first)
        func keyUsage(_ bits: [UInt8]) throws -> Data { try withExtension(intermediate, id: 15, critical: true, value: Data(bits)) }
        XCTAssertNoThrow(try FlagsSigningCertificate(der: keyUsage([3, 2, 1, 6]), role: .intermediate))
        for bits: [UInt8] in [[3, 2, 0, 6], [3, 2, 2, 4], [3, 2, 1, 2]] {
            XCTAssertNoThrow(try FlagsSigningCertificate(der: keyUsage(bits), role: .intermediate), "\(bits)")
        }
    }

    func testDNSNamesUseTheWebpkiSyntax() {
        let label63 = String(repeating: "a", count: 63)
        let name253 = [label63, label63, label63, String(repeating: "b", count: 61)].joined(separator: ".")
        XCTAssertEqual(name253.utf8.count, 253)
        for valid in ["ff-cdn.datad0g.com", "a", "A-1.b", "0.a", "a_b.com", "*.datad0g.com", label63, name253] {
            XCTAssertTrue(FlagsSigningCertificate.isDNSName(valid), valid)
        }
        for invalid in [
            "", "ff-cdn.datad0g.com.", ".datad0g.com", "a..b", "-a.com", "a-.com", "a*.com", "*",
            "a b.com", "\u{e9}.com", label63 + "a.com", name253 + "b", "0.0"
        ] {
            XCTAssertFalse(FlagsSigningCertificate.isDNSName(invalid), invalid)
        }
        // A nameConstraints subtree can be empty or start with a dot, but cannot have a wildcard.
        for valid in ["", ".datad0g.com", "datad0g.com"] {
            XCTAssertTrue(FlagsSigningCertificate.isDNSName(valid, constraint: true), valid)
        }
        XCTAssertFalse(FlagsSigningCertificate.isDNSName("*.datad0g.com", constraint: true))
        XCTAssertEqual(FlagsSigningCertificate.isInside("a.datad0g.com", subtree: ""), true)
        XCTAssertEqual(FlagsSigningCertificate.isInside("a.datad0g.com", subtree: ".datad0g.com"), true)
        XCTAssertEqual(FlagsSigningCertificate.isInside("datad0g.com", subtree: ".datad0g.com"), false)
        XCTAssertEqual(FlagsSigningCertificate.isInside("datad0g.com", subtree: "datad0g.com"), true)
    }

    func testAnIntermediateWithASubjectAltNameIsAccepted() throws {
        let intermediate = try XCTUnwrap(FFEV1ChainCorpus.case("v1-rules.json", "v1_valid").intermediates.first)
        XCTAssertNoThrow(try FlagsSigningCertificate(der: intermediate, role: .intermediate))
        func adding(_ extensionItem: Data) throws -> Data {
            rebuild(try FlagsSigningDER.parse(intermediate)) { node in
                guard node.tag == 0xA3, let extensions = node.children.first else {
                    return nil
                }
                return tlv(0xA3, tlv(48, extensions.children.map(\.raw).reduce(Data(), +) + extensionItem))
            }
        }
        let names = tlv(48, tlv(0x82, Data("ff-cdn.datad0g.com".utf8)))
        // A CA can have a SAN, critical or not. webpki reads it only for the name constraints of an issuer above.
        for critical in [Data(), Data([1, 1, 255])] {
            let mutated = try adding(tlv(48, Data([6, 3, 85, 29, 17]) + critical + tlv(4, names)))
            XCTAssertNoThrow(try FlagsSigningCertificate(der: mutated, role: .intermediate))
        }
        // webpki requires a SEQUENCE.
        XCTAssertThrowsError(try FlagsSigningCertificate(der: adding(tlv(48, Data([6, 3, 85, 29, 17]) + tlv(4, Data([5, 0])))), role: .intermediate)) {
            XCTAssertEqual($0 as? FlagsSigningRuleFailure, FlagsSigningRuleFailure(.certificateEncoding))
        }
        // DER omits a DEFAULT FALSE, but webpki accepts an encoded `critical FALSE`. The extension is then not critical.
        let explicitFalse = try adding(tlv(48, Data([6, 3, 85, 29, 99, 1, 1, 0]) + tlv(4, Data([5, 0]))))
        let certificate = try FlagsSigningCertificate(der: explicitFalse, role: .intermediate)
        XCTAssertEqual(certificate.extensions.last?.critical, false)
        // The critical flag is a BOOLEAN.
        let notBoolean = try adding(tlv(48, Data([6, 3, 85, 29, 99, 2, 1, 0]) + tlv(4, Data([5, 0]))))
        XCTAssertThrowsError(try FlagsSigningCertificate(der: notBoolean, role: .intermediate)) {
            XCTAssertEqual($0 as? FlagsSigningRuleFailure, FlagsSigningRuleFailure(.certificateEncoding))
        }
        XCTAssertNoThrow(try FlagsSigningCertificate(der: try adding(tlv(48, Data([6, 3, 85, 29, 99]) + tlv(4, Data([5, 0])))), role: .intermediate))
    }

    func testALeafWildcardSANAndALeafNameConstraintsAreAccepted() throws {
        let leaf = try FFEV1ChainCorpus.case("v1-rules.json", "v1_valid").leaf
        let sanOID = Data([6, 3, 85, 29, 17])
        let wildcard = tlv(48, sanOID + tlv(4, tlv(48, tlv(0x82, Data("*.datad0g.com".utf8)))))
        let constraints = tlv(48, Data([6, 3, 85, 29, 30, 1, 1, 255]) + tlv(4, tlv(48, tlv(0xA0, tlv(48, tlv(0x82, Data("datad0g.com".utf8)))))))
        func mutate(addingConstraints: Bool) throws -> Data {
            rebuild(try FlagsSigningDER.parse(leaf)) { node in
                guard node.tag == 0xA3, let extensions = node.children.first else {
                    return nil
                }
                let items = extensions.children.map { $0.children.first?.raw == sanOID ? wildcard : $0.raw }
                return tlv(0xA3, tlv(48, items.reduce(Data(), +) + (addingConstraints ? constraints : Data())))
            }
        }
        // libdd-rc does not apply the nameConstraints of the leaf.
        for addingConstraints in [false, true] {
            let leaf = try FlagsSigningCertificate(der: mutate(addingConstraints: addingConstraints), role: .leaf)
            XCTAssertEqual(leaf.dnsNames, ["*.datad0g.com"])
            XCTAssertNil(leaf.nameConstraints)
        }
    }

    // MARK: - libdd-rc parity

    /// `der` (a CA) with a nameConstraints of `permitted` and `excluded` dNSName subtrees. The pinned root is not
    /// signed again by anyone, so a root with an added extension still anchors the chain.
    private func withNameConstraints(_ der: Data, permitted: [String], excluded: [String]) throws -> Data {
        func subtrees(_ tag: UInt8, _ names: [String]) -> Data {
            names.isEmpty ? Data() : tlv(tag, names.map { tlv(48, tlv(0x82, Data($0.utf8))) }.reduce(Data(), +))
        }
        return try withExtension(der, id: 30, critical: true, value: tlv(48, subtrees(0xA0, permitted) + subtrees(0xA1, excluded)))
    }

    func testTheNameConstraintsOfThePinnedRootApplyWithTheirExcludedSubtrees() throws {
        let c = try FFEV1ChainCorpus.case("v1-rules.json", "v1_valid")
        let host = "ff-cdn.\(c.site)"
        func result(permitted: [String], excluded: [String]) throws -> FlagsSigningRuleFailure? {
            let root = try withNameConstraints(c.root, permitted: permitted, excluded: excluded)
            return failure(verify(c, trust: .init(roots: [root], site: c.site)))
        }
        XCTAssertNil(try result(permitted: [host], excluded: []))
        XCTAssertNil(try result(permitted: [c.site], excluded: ["preview." + host]))
        for (permitted, excluded) in [(["other.example"], []), ([], [host]), ([c.site], [host]), ([], ["." + c.site])] {
            XCTAssertEqual(
                try result(permitted: permitted, excluded: excluded),
                FlagsSigningRuleFailure(.nameConstraintsPermitted),
                "permitted \(permitted), excluded \(excluded)"
            )
        }
    }

    func testAnExcludedSubtreeIsParsedAndApplied() throws {
        let c = try FFEV1ChainCorpus.case("v1-rules.json", "v1_valid")
        let excluding = try XCTUnwrap(c.intermediates.first)
        let parsed = try FlagsSigningCertificate(
            der: withNameConstraints(excluding, permitted: [], excluded: ["Blocked.Example"]),
            role: .intermediate
        )
        XCTAssertEqual(parsed.nameConstraints?.excluded, [.dnsName("blocked.example")])
        XCTAssertNil(parsed.nameConstraints?.permitted)
        let both = FlagsSigningCertificate.NameConstraints(
            permitted: [.dnsName("ff-cdn.datad0g.com")],
            excluded: [.dnsName("preview.ff-cdn.datad0g.com")]
        )
        XCTAssertTrue(both.permits(.dnsName("ff-cdn.datad0g.com")))
        XCTAssertFalse(both.permits(.dnsName("preview.ff-cdn.datad0g.com")))
        XCTAssertFalse(both.permits(.dnsName("a.preview.ff-cdn.datad0g.com")))
    }

    /// The path follows AKI to SKI before any link signature is checked, so a sent certificate whose AKI is its own SKI
    /// must end the walk at the intermediate limit.
    func testAKeyIdentifierCycleEndsTheWalk() throws {
        let c = try FFEV1ChainCorpus.case("v1-rules.json", "v1_valid")
        let intermediate = try XCTUnwrap(c.intermediates.first)
        let ski = try XCTUnwrap(FlagsSigningCertificate(der: intermediate, role: .intermediate).subjectKeyID)
        // No path length, so only the intermediate limit can end the walk.
        let noPathLength = try withExtension(intermediate, id: 19, critical: true, value: tlv(48, Data([1, 1, 255])))
        let looping = try withExtension(noPathLength, id: 35, critical: false, value: tlv(48, tlv(0x80, ski)))
        XCTAssertEqual(failure(verify(c, intermediates: [looping])), FlagsSigningRuleFailure(.chainCount))
    }

    func testWebpkiMatchesAWildcardNameAndAnIPAddressWithASubtree() {
        // A permitted subtree has a wildcard name only when it has every name that the wildcard covers.
        XCTAssertEqual(FlagsSigningCertificate.isInside("*.datad0g.com", subtree: "datad0g.com"), true)
        XCTAssertEqual(FlagsSigningCertificate.isInside("*.datad0g.com", subtree: "ff-cdn.datad0g.com"), false)
        // An excluded subtree has a wildcard name when it has one name that the wildcard covers.
        for subtree in ["secret.blocked.datad0g.com", ".secret.blocked.datad0g.com", "blocked.datad0g.com", ".datad0g.com"] {
            XCTAssertEqual(FlagsSigningCertificate.isInside("*.blocked.datad0g.com", subtree: subtree, excluded: true), true, subtree)
        }
        for subtree in ["a.b.blocked.datad0g.com", "secret.other.datad0g.com", "blocked.datad0g.com.example"] {
            XCTAssertEqual(FlagsSigningCertificate.isInside("*.blocked.datad0g.com", subtree: subtree, excluded: true), false, subtree)
        }
        // A malformed name or subtree is a reject.
        XCTAssertNil(FlagsSigningCertificate.isInside("a.123", subtree: "datad0g.com"))
        XCTAssertNil(FlagsSigningCertificate.isInside("a.datad0g.com", subtree: "*.datad0g.com"))
        // iPAddress: an address and a range of the same family. Another length or a mask that is not contiguous is a reject.
        let range = Data([192, 168, 0, 0, 255, 255, 0, 0])
        XCTAssertEqual(FlagsSigningCertificate.isInside(Data([192, 168, 1, 1]), range: range), true)
        XCTAssertEqual(FlagsSigningCertificate.isInside(Data([10, 0, 0, 1]), range: range), false)
        XCTAssertEqual(FlagsSigningCertificate.isInside(Data(repeating: 1, count: 16), range: range), false)
        XCTAssertNil(FlagsSigningCertificate.isInside(Data([192, 168, 1, 1]), range: Data([192, 168, 0, 0, 255, 0, 255, 0])))
        XCTAssertNil(FlagsSigningCertificate.isInside(Data([192, 168, 1, 1]), range: Data([192, 168, 0, 0, 255])))
        XCTAssertNil(FlagsSigningCertificate.isInside(Data([192, 168, 1]), range: range))
    }

    func testDNSNamesFollowTheLastLabelAndWildcardRulesOfWebpki() {
        for invalid in ["a.123", "123", "*.com", "*.123.com.1"] {
            XCTAssertFalse(FlagsSigningCertificate.isDNSName(invalid), invalid)
        }
        XCTAssertFalse(FlagsSigningCertificate.isDNSName("123", constraint: true))
        for valid in ["123.com", "*.datad0g.com", "a.b1"] {
            XCTAssertTrue(FlagsSigningCertificate.isDNSName(valid), valid)
        }
    }

    private let rootKey = P256.Signing.PrivateKey()
    private let intermediateKey = P256.Signing.PrivateKey()
    private let leafKey = P256.Signing.PrivateKey()

    /// `der` with the public key of `key`, signed by `issuer`, with the outer `algorithm` if given.
    private func signed(_ der: Data, key: P256.Signing.PrivateKey, issuer: P256.Signing.PrivateKey, algorithm: Data? = nil) throws -> Data {
        let outer = try FlagsSigningDER.parse(der)
        let point = outer.children[0].children[6].children[1]
        let tbs = rebuild(outer.children[0]) { $0.start == point.start ? tlv(3, Data([0]) + key.publicKey.x963Representation) : nil }
        let signature = try issuer.signature(for: tbs).derRepresentation
        return tlv(48, tbs + (algorithm ?? outer.children[1].raw) + tlv(3, Data([0]) + signature))
    }

    /// The base corpus chain with a new key for each certificate, so a test can change any certificate. `leaf`,
    /// `intermediate` and `root` change a certificate before it is signed. `replacement` makes a second intermediate,
    /// with the same SKI, sent after the first one. The result is `nil` for an accepted chain, else the failure.
    private func resignedChain(
        leaf changeLeaf: (Data) throws -> Data = { $0 },
        intermediate changeIntermediate: (Data) throws -> Data = { $0 },
        root changeRoot: (Data) throws -> Data = { $0 },
        replacement: ((Data) throws -> Data)? = nil,
        replacementFirst: Bool = false
    ) throws -> FlagsSigningRuleFailure? {
        let c = try FFEV1ChainCorpus.case("v1-rules.json", "v1_valid")
        let base = try XCTUnwrap(c.intermediates.first)
        let root = try signed(changeRoot(c.root), key: rootKey, issuer: rootKey)
        var intermediates = [try signed(changeIntermediate(base), key: intermediateKey, issuer: rootKey)]
        if let replacement {
            let second = try replacement(base)
            intermediates.insert(second, at: replacementFirst ? 0 : 1)
        }
        let leaf = try signed(changeLeaf(c.leaf), key: leafKey, issuer: intermediateKey)
        return failure(verify(c, leaf: leaf, intermediates: intermediates, trust: .init(roots: [root], site: c.site)))
    }

    private func dns(_ name: String) -> Data { tlv(0x82, Data(name.utf8)) }

    /// A nameConstraints value. A `nil` field is absent.
    private func constraints(permitted: [Data]? = nil, excluded: [Data]? = nil) -> Data {
        func subtrees(_ tag: UInt8, _ bases: [Data]?) -> Data { bases.map { tlv(tag, $0.map { tlv(48, $0) }.reduce(Data(), +)) } ?? Data() }
        return tlv(48, subtrees(0xA0, permitted) + subtrees(0xA1, excluded))
    }

    func testNameConstraintsApplyToEveryNameTypeAsInWebpki() throws {
        let host = "ff-cdn.datad0g.com", site = "datad0g.com"
        let ip = { (bytes: [UInt8]) in self.tlv(0x87, Data(bytes)) }
        let uri = tlv(0x86, Data("https://blocked.example/x".utf8))
        let email = tlv(0x81, Data("a@x.example".utf8))
        let directoryName = tlv(0xA4, tlv(48, Data()))
        let unknownTag = tlv(0x89, Data([1]))
        let violation = FlagsSigningRuleFailure(.nameConstraintsPermitted)
        // (leaf SAN entries, the intermediate nameConstraints, the expected result)
        let cases: [(String, [Data], Data, FlagsSigningRuleFailure?)] = [
            ("the base chain", [dns(host)], constraints(permitted: [dns(site)]), nil),
            ("a wildcard SAN covers an excluded name", [dns(host), dns("*.blocked." + site)],
             constraints(permitted: [dns(site)], excluded: [dns("secret.blocked." + site)]), violation),
            ("a wildcard SAN covers a dotted excluded subtree", [dns(host), dns("*.blocked." + site)],
             constraints(permitted: [dns(site)], excluded: [dns(".secret.blocked." + site)]), violation),
            ("a wildcard SAN and an unrelated excluded name", [dns(host), dns("*.blocked." + site)],
             constraints(permitted: [dns(site)], excluded: [dns("a.b.blocked." + site)]), nil),
            ("an IP SAN in an excluded range", [dns(host), ip([10, 0, 0, 1])],
             constraints(permitted: [dns(site)], excluded: [ip([10, 0, 0, 0, 255, 0, 0, 0])]), violation),
            ("an IP SAN outside the excluded range", [dns(host), ip([11, 0, 0, 1])],
             constraints(permitted: [dns(site)], excluded: [ip([10, 0, 0, 0, 255, 0, 0, 0])]), nil),
            ("an IP SAN outside the permitted ranges", [dns(host), ip([10, 0, 0, 1])],
             constraints(permitted: [dns(site), ip([192, 168, 0, 0, 255, 255, 0, 0])]), violation),
            ("an IP SAN in a permitted range", [dns(host), ip([192, 168, 1, 1])],
             constraints(permitted: [dns(site), ip([192, 168, 0, 0, 255, 255, 0, 0])]), nil),
            ("an IP SAN and DNS subtrees only", [dns(host), ip([10, 0, 0, 1])], constraints(permitted: [dns(site)]), nil),
            ("an IP SAN and a mask that is not contiguous", [dns(host), ip([10, 0, 0, 1])],
             constraints(permitted: [dns(site)], excluded: [ip([10, 0, 0, 0, 0, 255, 0, 0])]), violation),
            ("a malformed IP subtree and no IP SAN", [dns(host)],
             constraints(permitted: [dns(site)], excluded: [ip([10, 0, 0, 0, 255])]), nil),
            ("a URI SAN and an excluded URI subtree", [dns(host), uri],
             constraints(permitted: [dns(site)], excluded: [tlv(0x86, Data("blocked.example".utf8))]), violation),
            ("a URI SAN and DNS subtrees only", [dns(host), uri], constraints(permitted: [dns(site)]), nil),
            ("a permitted directoryName", [dns(host)], constraints(permitted: [dns(site), directoryName]), violation),
            ("an excluded directoryName", [dns(host)], constraints(permitted: [dns(site)], excluded: [directoryName]), violation),
            ("an rfc822Name SAN and an rfc822Name subtree", [dns(host), email],
             constraints(permitted: [dns(site)], excluded: [tlv(0x81, Data("y.example".utf8))]), violation),
            ("an rfc822Name SAN and DNS subtrees only", [dns(host), email], constraints(permitted: [dns(site)]), nil),
            ("a SAN entry of an unknown type", [dns(host), unknownTag], constraints(permitted: [dns(site)]), violation),
            ("a malformed SAN and excluded subtrees only", [dns(host), dns("*.com")],
             constraints(excluded: [dns("blocked.example")]), FlagsSigningRuleFailure(.leafSAN)),
            ("a subtree of an unknown type", [dns(host)], constraints(permitted: [dns(site), unknownTag]), FlagsSigningRuleFailure(.nameConstraints)),
            ("two [0] fields", [dns(host)],
             tlv(48, tlv(0xA0, tlv(48, dns("other.example"))) + tlv(0xA0, tlv(48, dns(site)))), FlagsSigningRuleFailure(.nameConstraints)),
            ("[1] before [0]", [dns(host)],
             tlv(48, tlv(0xA1, tlv(48, dns("blocked.example"))) + tlv(0xA0, tlv(48, dns(site)))), FlagsSigningRuleFailure(.nameConstraints)),
            ("an empty [0] field", [dns(host)], tlv(48, tlv(0xA0, Data()) + tlv(0xA1, tlv(48, dns("blocked.example")))), nil),
        ]
        for (description, names, value, expected) in cases {
            let result = try resignedChain(
                leaf: { try self.withExtension($0, id: 17, critical: false, value: self.tlv(48, names.reduce(Data(), +))) },
                intermediate: { try self.withExtension($0, id: 30, critical: true, value: value) }
            )
            XCTAssertEqual(result, expected, description)
        }
    }

    func testTheNameConstraintsOfAnIssuerApplyToTheIntermediatesBelowIt() throws {
        let violation = FlagsSigningRuleFailure(.nameConstraintsPermitted)
        let cases: [(String, String, Data?, FlagsSigningRuleFailure?)] = [
            ("outside the root permitted subtrees", "evil.example", constraints(permitted: [dns("datad0g.com")]), violation),
            ("in the root excluded subtrees", "evil.example", constraints(excluded: [dns("evil.example")]), violation),
            ("inside the root permitted subtrees", "ca.datad0g.com", constraints(permitted: [dns("datad0g.com")]), nil),
            ("no root nameConstraints", "evil.example", nil, nil),
            // webpki checks a SAN of a CA only when it compares it.
            ("a malformed SAN and no root nameConstraints", "-bad-.example", nil, nil),
        ]
        for (description, name, rootConstraints, expected) in cases {
            let result = try resignedChain(
                intermediate: { try self.withExtension($0, id: 17, critical: false, value: self.tlv(48, self.dns(name))) },
                root: { try self.withExtension($0, id: 30, critical: true, value: rootConstraints) }
            )
            XCTAssertEqual(result, expected, description)
        }
    }

    func testALaterIntermediateWithTheSameSKIReplacesAnEarlierOneOnlyWhenLibddRCParsesIt() throws {
        let codeSigning = tlv(48, tlv(6, FlagsSigningCertificate.codeSigningUsage))
        let cases: [(String, (Data) throws -> Data, FlagsSigningRuleFailure?)] = [
            // x509-parser does not compare the two algorithms, so libdd-rc caches it, and webpki rejects it.
            ("an outer ecdsa-with-SHA384", { try self.signed($0, key: self.intermediateKey, issuer: self.rootKey, algorithm: self.tlv(48, self.tlv(6, Data([42, 134, 72, 206, 61, 4, 3, 3])))) },
             FlagsSigningRuleFailure(.certificateEncoding)),
            ("a critical SKI", { try self.signed(self.withExtension($0, id: 14, critical: true, value: self.extensionValue($0, id: 14)), key: self.intermediateKey, issuer: self.rootKey) },
             FlagsSigningRuleFailure(.criticalExtension)),
            // x509-parser rejects these, so libdd-rc rejects the whole cert push.
            ("two keyUsage extensions", { try self.signed(self.withExtension($0, oid: Data([85, 29, 15]), critical: false, value: Data([3, 2, 7, 128]), replacing: false), key: self.intermediateKey, issuer: self.rootKey) },
             FlagsSigningRuleFailure(.certificateEncoding)),
            ("a keyUsage NULL", { try self.signed(self.withExtension($0, id: 15, critical: false, value: Data([5, 0])), key: self.intermediateKey, issuer: self.rootKey) },
             FlagsSigningRuleFailure(.certificateEncoding)),
            // A valid one replaces the earlier one.
            ("an EKU codeSigning", { try self.signed(self.withExtension($0, oid: Data([85, 29, 37]), critical: false, value: codeSigning), key: self.intermediateKey, issuer: self.rootKey) }, nil),
        ]
        for (description, replacement, expected) in cases {
            XCTAssertEqual(try resignedChain(replacement: replacement), expected, description)
        }
        // Sent first, an invalid one is replaced by the valid one.
        XCTAssertNil(try resignedChain(replacement: cases[0].1, replacementFirst: true))
    }

    func testEveryEntryThatIsNotOnThePathPassesTheLibddRCRead() throws {
        let cases: [(String, (Data) throws -> Data, FlagsSigningRuleFailure?)] = [
            // libdd-rc does not cache it, and the push needs an SKI and an AKI keyIdentifier in every entry.
            ("an entry without an SKI", { try self.withExtension($0, id: 14, critical: false, value: nil) }, FlagsSigningRuleFailure(.keyIdentifier)),
            ("an entry with a trailing byte", { $0 + Data([0]) }, FlagsSigningRuleFailure(.certificateEncoding)),
            ("an entry with a serial of 21 bytes", { try self.withSerial($0, Data(repeating: 1, count: 21)) }, FlagsSigningRuleFailure(.certificateSerial)),
            ("an entry with another SKI", { try self.withExtension($0, id: 14, critical: false, value: self.tlv(4, Data(repeating: 7, count: 20))) }, nil),
        ]
        for (description, entry, expected) in cases {
            XCTAssertEqual(try resignedChain(replacement: entry), expected, description)
        }
    }

    func testWebpkiDoesNotReadTheValueOfAnExtensionThatItDoesNotKnow() throws {
        let unread = Data([48, 0x81, 1, 0]) // a SEQUENCE with a non-minimal length
        let cases: [(String, (Data) throws -> Data, FlagsSigningRuleFailure?)] = [
            ("an unknown extension that is not DER", { try self.withExtension($0, id: 99, critical: false, value: unread) }, nil),
            // webpki checks only that a cRLDistributionPoints value is one SEQUENCE.
            ("a cRLDistributionPoints with BER inside", { try self.withExtension($0, id: 31, critical: false, value: self.tlv(48, unread)) }, nil),
            ("a cRLDistributionPoints with a trailing byte", { try self.withExtension($0, id: 31, critical: false, value: self.tlv(48, Data()) + Data([0])) },
             FlagsSigningRuleFailure(.certificateEncoding)),
            ("a cRLDistributionPoints that is not a SEQUENCE", { try self.withExtension($0, id: 31, critical: false, value: Data([5, 0])) },
             FlagsSigningRuleFailure(.certificateEncoding)),
        ]
        for (description, change, expected) in cases {
            XCTAssertEqual(try resignedChain(intermediate: change), expected, description)
        }
    }

    func testWebpkiDoesNotCheckTheExtensionsOfThePinnedRoot() throws {
        let cases: [(UInt8, FlagsSigningRule)] = [(99, .criticalExtension), (36, .unsupportedConstraint)]
        for (id, rule) in cases {
            let root = try withExtension(Verifier.remoteConfigRootR1, id: id, critical: true, value: tlv(48, Data()))
            XCTAssertNoThrow(try FlagsSigningCertificate(der: root, role: .anchor), "\(id)")
            XCTAssertNil(try resignedChain(root: { try self.withExtension($0, id: id, critical: true, value: self.tlv(48, Data())) }), "\(id)")
            XCTAssertEqual(try resignedChain(intermediate: { try self.withExtension($0, id: id, critical: true, value: self.tlv(48, Data())) }), FlagsSigningRuleFailure(rule), "\(id)")
        }
    }

    func testTheLeafPathLengthIsAtMost255() throws {
        let cases: [(Data, FlagsSigningRuleFailure?)] = [
            (Data([2, 1, 0]), nil), (Data([2, 2, 0, 255]), nil), (Data([2, 2, 1, 0]), FlagsSigningRuleFailure(.leafBasicConstraints))
        ]
        for (pathLength, expected) in cases {
            XCTAssertEqual(try resignedChain(leaf: { try self.withExtension($0, id: 19, critical: false, value: self.tlv(48, pathLength)) }), expected, "\(Array(pathLength))")
        }
    }

    func testWebpkiSkipsAMalformedLeafDNSNameExceptUnderADNSNameSubtree() throws {
        let host = "ff-cdn.datad0g.com", site = "datad0g.com"
        let cases: [(String, [Data], Data?, FlagsSigningRuleFailure?)] = [
            ("no nameConstraints", [dns("-bad-.example"), dns(host)], nil, nil),
            ("an iPAddress subtree", [dns(host), dns("-bad-.example")], constraints(permitted: [tlv(0x87, Data([10, 0, 0, 0, 255, 0, 0, 0]))]), nil),
            ("a dNSName subtree", [dns(host), dns("-bad-.example")], constraints(permitted: [dns(site)]), FlagsSigningRuleFailure(.leafSAN)),
            // The malformed entry is not the site host.
            ("only a malformed name", [dns("-bad-." + site)], nil, FlagsSigningRuleFailure(.leafSiteHost)),
        ]
        for (description, names, value, expected) in cases {
            let result = try resignedChain(
                leaf: { try self.withExtension($0, id: 17, critical: false, value: self.tlv(48, names.reduce(Data(), +))) },
                intermediate: { try self.withExtension($0, id: 30, critical: true, value: value) }
            )
            XCTAssertEqual(result, expected, description)
        }
    }

    func testTheExtensionsThatWebpkiReadsCanBeCriticalAndHaveTheirValueType() throws {
        let sct = Data([43, 6, 1, 4, 1, 214, 121, 2, 4, 2])
        let distributionPoints = tlv(48, tlv(48, tlv(0xA0, tlv(0xA0, tlv(0x86, Data("http://crl.example/x".utf8))))))
        let cases: [(String, (Data) throws -> Data, FlagsSigningRuleFailure?)] = [
            ("a critical SKI", { try self.withExtension($0, id: 14, critical: true, value: self.extensionValue($0, id: 14)) }, FlagsSigningRuleFailure(.criticalExtension)),
            ("a critical AKI", { try self.withExtension($0, id: 35, critical: true, value: self.extensionValue($0, id: 35)) }, FlagsSigningRuleFailure(.criticalExtension)),
            ("a keyUsage NULL", { try self.withExtension($0, id: 15, critical: false, value: Data([5, 0])) }, FlagsSigningRuleFailure(.certificateEncoding)),
            ("a critical keyUsage", { try self.withExtension($0, id: 15, critical: true, value: Data([3, 2, 7, 128])) }, nil),
            ("a cRLDistributionPoints NULL", { try self.withExtension($0, id: 31, critical: false, value: Data([5, 0])) }, FlagsSigningRuleFailure(.certificateEncoding)),
            ("a critical cRLDistributionPoints", { try self.withExtension($0, id: 31, critical: true, value: distributionPoints) }, nil),
            ("a critical timestamp list", { try self.withExtension($0, oid: sct, critical: true, value: Data([4, 2, 0, 0])) }, nil),
            ("a timestamp list SEQUENCE", { try self.withExtension($0, oid: sct, critical: false, value: Data([48, 0])) }, FlagsSigningRuleFailure(.certificateEncoding)),
            ("a leaf nameConstraints NULL", { try self.withExtension($0, id: 30, critical: false, value: Data([5, 0])) }, FlagsSigningRuleFailure(.certificateEncoding)),
        ]
        for (description, change, expected) in cases {
            XCTAssertEqual(try resignedChain(leaf: change), expected, "leaf: \(description)")
        }
        // libdd-rc cannot parse an intermediate with a keyUsage NULL, so it is not in the cache.
        XCTAssertNotNil(try resignedChain(intermediate: { try self.withExtension($0, id: 15, critical: false, value: Data([5, 0])) }))
        XCTAssertEqual(
            try resignedChain(intermediate: { try self.withExtension($0, id: 31, critical: false, value: Data([5, 0])) }),
            FlagsSigningRuleFailure(.certificateEncoding)
        )
    }

    func testTheSiteHostIsAnExactSANEntryReadInOrder() throws {
        let host = dns("ff-cdn.datad0g.com"), unknownTag = tlv(0x89, Data([1]))
        func result(_ names: [Data], constrained: Bool = true) throws -> FlagsSigningRuleFailure? {
            try resignedChain(
                leaf: { try self.withExtension($0, id: 17, critical: false, value: self.tlv(48, names.reduce(Data(), +))) },
                intermediate: { try self.withExtension($0, id: 30, critical: true, value: constrained ? self.constraints(permitted: [self.dns("datad0g.com")]) : nil) }
            )
        }
        // libdd-rc accepts a wildcard entry for the host. The SDKs require the exact host (an SDK rule).
        XCTAssertEqual(try result([dns("*.datad0g.com")]), FlagsSigningRuleFailure(.leafSiteHost))
        // With no nameConstraints, webpki reads the SAN entries only until the host.
        XCTAssertNil(try result([host, unknownTag], constrained: false))
        XCTAssertEqual(try result([unknownTag, host], constrained: false), FlagsSigningRuleFailure(.leafSiteHost))
    }

    func testEachRuleHasTheReasonOfTheCorpusTable() {
        XCTAssertEqual(FlagsSigningRule.chainCount.reason, .invalidProof)
        XCTAssertEqual(FlagsSigningRule.certificateSize.reason, .invalidProof)
        XCTAssertEqual(FlagsSigningRule.certificateTime.reason, .expiredProof)
        XCTAssertEqual(FlagsSigningRule.unsupportedSite.reason, .unsupportedSite)
        XCTAssertEqual(FlagsSigningRule.missingAnchor.reason, .missingAnchor)
        for rule in [FlagsSigningRule.certificateEncoding, .leafSAN, .chainLink, .chainRoot, .keyIdentifier, .certificateSerial] {
            XCTAssertEqual(rule.reason, .invalidCertificate, rule.rawValue)
        }
        XCTAssertEqual(FlagsSigningError.reason(of: FlagsSigningError.expiredProof), .expiredProof)
        XCTAssertEqual(FlagsSigningError.reason(of: FlagsSigningRuleFailure(.leafSAN)), .invalidCertificate)
        XCTAssertNil(FlagsSigningError.reason(of: CocoaError(.fileNoSuchFile)))
    }
}
