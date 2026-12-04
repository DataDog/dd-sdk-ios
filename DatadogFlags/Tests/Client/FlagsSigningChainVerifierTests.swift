/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
import CryptoKit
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
            issuedAt: now,
            expiresAt: now + 60,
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

    func testOnlyTheExactStagingOriginHasBuiltInTrust() throws {
        for endpoint in [
            "https://preview.ff-cdn.datad0g.com/precompute-assignments",
            "https://PREVIEW.FF-CDN.DATAD0G.COM:443/precompute-assignments?dd_env=production"
        ] {
            let trust = try XCTUnwrap(Verifier.trust(for: URL(string: endpoint)), endpoint)
            XCTAssertEqual(trust.roots, [Verifier.stagingRoot], endpoint)
            // The expected leaf SAN host is `ff-cdn.` + the site, not the request host.
            XCTAssertEqual(trust.leafHost, "ff-cdn.datad0g.com", endpoint)
        }
        for endpoint in [
            "https://preview.ff-cdn.datadoghq.com/precompute-assignments",
            "https://preview.ff-cdn.us3.datadoghq.com/precompute-assignments",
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

    func testTheTableHasOnlyTheStagingEnvironment() {
        XCTAssertEqual(Verifier.environments.map(\.endpointHost), ["preview.ff-cdn.datad0g.com"])
        XCTAssertEqual(Verifier.environments.flatMap(\.trust.roots), [Verifier.stagingRoot])
    }

    func testAnEndpointWithNoEnvironmentIsAnUnsupportedSite() throws {
        let c = try FFEV1ChainCorpus.case("v1-rules.json", "v1_valid")
        let result = Verifier.verifyChain(
            leaf: c.leaf,
            intermediates: c.intermediates,
            endpoint: URL(string: "https://flags-proxy.example.com/precompute-assignments"),
            issuedAt: c.created,
            expiresAt: c.expires,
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
            issuedAt: c.created,
            expiresAt: c.expires,
            now: TimeInterval(c.now)
        )
        XCTAssertEqual(failure(result)?.reason, .invalidCertificate)
        XCTAssertNotNil(try verify(c).get())
    }

    func testStagingRootIsAValidAnchor() throws {
        XCTAssertEqual(hex(Data(SHA256.hash(data: Verifier.stagingRoot))), "0e469f3cecc9cd51fd64373879636540512d56e99eecd70361c78b98c47ea934")
        let root = try FlagsSigningCertificate(der: Verifier.stagingRoot, role: .anchor)
        XCTAssertEqual(root.pathLength, 2)
        XCTAssertEqual(root.subjectKeyID.map(hex), "aa5e91e52cdb130d175eed1010a501c0ef45d60d")
        XCTAssertEqual(root.notAfter, try FlagsSigningCertificate.time(tag: 23, content: Data("361116235709Z".utf8)))
    }

    // MARK: - Entry point

    func testAcceptedChainReturnsTheLeafKeyAndTheAnchor() throws {
        let c = try FFEV1ChainCorpus.case("v1-rules.json", "chain_2_intermediates")
        let chain = try verify(c).get()
        let leaf = try FlagsSigningCertificate(der: c.leaf, role: .leaf)
        XCTAssertEqual(chain, .init(leafPublicKey: leaf.publicKey, leafNotBefore: leaf.notBefore, anchor: c.root))
        XCTAssertEqual(chain.leafPublicKey.count, 65)
    }

    func testHeaderLimitsRunBeforeTheChainRules() throws {
        let c = try FFEV1ChainCorpus.case("v1-rules.json", "chain_3_intermediates")
        XCTAssertNotNil(try verify(c).get())
        XCTAssertEqual(failure(verify(c, intermediates: [])), FlagsSigningRuleFailure(.invalidProof, "chain-count"))
        XCTAssertEqual(
            failure(verify(c, intermediates: c.intermediates + [c.intermediates[0]])),
            FlagsSigningRuleFailure(.invalidProof, "chain-count")
        )
        XCTAssertEqual(
            failure(verify(c, leaf: Data(count: Verifier.maximumCertificateSize + 1))),
            FlagsSigningRuleFailure(.invalidProof, "certificate-size")
        )
        XCTAssertEqual(failure(verify(c, leaf: Data())), FlagsSigningRuleFailure(.invalidProof, "certificate-size"))
        XCTAssertEqual(
            failure(verify(c, trust: .init(roots: [], site: c.site))),
            FlagsSigningRuleFailure(.missingAnchor)
        )
        // The pinned root has the same 4,096-byte limit. Another root can still anchor the chain.
        let largeRoot = Data(count: Verifier.maximumCertificateSize + 1)
        XCTAssertEqual(
            failure(verify(c, trust: .init(roots: [largeRoot], site: c.site))),
            FlagsSigningRuleFailure(.invalidProof, "certificate-size")
        )
        XCTAssertEqual(try verify(c, trust: .init(roots: [largeRoot, c.root], site: c.site)).get().anchor, c.root)
    }

    func testTheLeafMustNameTheSiteHost() throws {
        let c = try FFEV1ChainCorpus.case("v1-rc-profile.json", "rc_valid")
        XCTAssertNotNil(try verify(c).get())
        XCTAssertEqual(
            failure(verify(c, trust: .init(roots: [c.root], site: "datadoghq.com"))),
            FlagsSigningRuleFailure(.invalidCertificate, "leaf-site-host")
        )
        // The site is compared in ASCII lowercase.
        XCTAssertNotNil(try verify(c, trust: .init(roots: [c.root], site: c.site.uppercased())).get())
    }

    func testAChainOutsideItsValidityIsAnExpiredProof() throws {
        let c = try FFEV1ChainCorpus.case("v1-rules.json", "v1_valid")
        let leaf = try FlagsSigningCertificate(der: c.leaf, role: .leaf)
        let root = try FlagsSigningCertificate(der: c.root, role: .anchor)
        XCTAssertEqual(failure(verify(c, now: UInt64(leaf.notAfter))), FlagsSigningRuleFailure(.expiredProof))
        XCTAssertEqual(failure(verify(c, now: UInt64(root.notBefore) - 1)), FlagsSigningRuleFailure(.expiredProof))
    }

    func testAnUnrelatedRootIsAnInvalidCertificate() throws {
        let c = try FFEV1ChainCorpus.case("v1-rules.json", "v1_valid")
        XCTAssertEqual(
            failure(verify(c, trust: .init(roots: [Verifier.stagingRoot], site: c.site))),
            FlagsSigningRuleFailure(.invalidCertificate)
        )
        // A second root that issued the chain anchors it, in any order.
        XCTAssertEqual(try verify(c, trust: .init(roots: [Verifier.stagingRoot, c.root], site: c.site)).get().anchor, c.root)
    }

    // MARK: - Chain rules

    func testLeafLifetimeLimitIs72HoursAnd5Minutes() throws {
        XCTAssertEqual(Verifier.maximumLeafLifetime, 259_500)
        let notBefore: TimeInterval = 1_795_564_800
        XCTAssertTrue(Verifier.isAllowedLeafLifetime(notBefore: notBefore, notAfter: notBefore + 259_500))
        XCTAssertFalse(Verifier.isAllowedLeafLifetime(notBefore: notBefore, notAfter: notBefore + 259_501))
        let c = try FFEV1ChainCorpus.case("v1-rules.json", "leaf_lifetime_259500")
        XCTAssertNotNil(try verify(c).get())
    }

    func testCertificateNotSignedByItsIssuerIsAnInvalidCertificate() throws {
        let c = try FFEV1ChainCorpus.case("v1-rules.json", "v1_valid")
        var leafDER = c.leaf
        leafDER[leafDER.count - 1] ^= 0x01 // the last byte of the leaf signature
        let leaf = try FlagsSigningCertificate(der: leafDER, role: .leaf)
        let issuer = try FlagsSigningCertificate(der: XCTUnwrap(c.intermediates.first), role: .intermediate)
        XCTAssertThrowsError(try Verifier.verifyChild(leaf, parent: issuer)) {
            XCTAssertEqual(FlagsSigningError.reason(of: $0), .invalidCertificate)
        }
        XCTAssertEqual(failure(verify(c, leaf: leafDER)), FlagsSigningRuleFailure(.invalidCertificate))
    }

    func testChainProfileDecodesBasicConstraintsAndExtendedKeyUsage() throws {
        typealias Certificate = FlagsSigningCertificate
        XCTAssertTrue(try Certificate.basicConstraints(Data([48, 0])) == (false, nil))
        XCTAssertTrue(try Certificate.basicConstraints(Data([48, 3, 1, 1, 255])) == (true, nil))
        XCTAssertTrue(try Certificate.basicConstraints(Data([48, 6, 1, 1, 255, 2, 1, 0])) == (true, 0))
        XCTAssertTrue(try Certificate.basicConstraints(Data([48, 6, 1, 1, 255, 2, 1, 3])) == (true, 3))
        XCTAssertTrue(try Certificate.basicConstraints(Data([48, 7, 1, 1, 255, 2, 2, 0, 255])) == (true, 255))
        for invalid in [
            Data([48, 7, 1, 1, 255, 2, 2, 1, 0]), // pathLen 256, above the webpki limit
            Data([48, 3, 1, 1, 0]), // cA FALSE must be omitted in DER
            Data([48, 6, 1, 1, 255, 2, 1, 255]), // negative pathLen
            Data([48, 3, 2, 1, 0]), // pathLen without cA
            Data([48, 9, 1, 1, 255, 2, 1, 0, 2, 1, 0]), // extra element
            Data([49, 0])
        ] {
            XCTAssertThrowsError(try Certificate.basicConstraints(invalid), "\(Array(invalid))")
        }
        let ffe = Data([6, 10, 43, 6, 1, 4, 1, 134, 141, 31, 1, 1])
        let any = Data([6, 4, 85, 29, 37, 0])
        let codeSigning = Data([6, 8, 43, 6, 1, 5, 5, 7, 3, 3])
        func sequence(_ items: Data...) -> Data {
            let content = items.reduce(Data(), +)
            return Data([48, UInt8(content.count)]) + content
        }
        XCTAssertEqual(try Certificate.extendedKeyUsages(sequence(codeSigning, ffe)), [
            Certificate.codeSigningUsage, Certificate.assignmentSigningUsage
        ])
        XCTAssertEqual(try Certificate.extendedKeyUsages(sequence(any)), [Certificate.anyExtendedKeyUsage])
        XCTAssertThrowsError(try Certificate.extendedKeyUsages(sequence()))
        XCTAssertThrowsError(try Certificate.extendedKeyUsages(sequence(Data([2, 1, 1]))))
        XCTAssertEqual(Data([6, 10]) + Certificate.assignmentSigningUsage, ffe)
        XCTAssertEqual(Data([6, 4]) + Certificate.anyExtendedKeyUsage, any)
        XCTAssertEqual(Data([6, 8]) + Certificate.codeSigningUsage, codeSigning)
    }

    func testLeafKeyUsageMustBeCanonicalNamedBitList() throws {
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
        XCTAssertThrowsError(try FlagsSigningCertificate(der: mutated, role: .leaf))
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
        }
    }

    /// `der` with the id-ce extension `id` (2.5.29.`id`) replaced, or added at the end.
    private func withExtension(_ der: Data, id: UInt8, critical: Bool, value: Data) throws -> Data {
        let outer = try FlagsSigningDER.parse(der)
        let list = outer.children[0].children[7].children[0]
        let oid = Data([6, 3, 85, 29, id])
        let kept = list.children.filter { $0.children.first?.raw != oid }.map(\.raw)
        let item = tlv(48, oid + (critical ? Data([1, 1, 255]) : Data()) + tlv(4, value))
        return rebuild(outer) { $0.start == list.start && $0.tag == 48 ? tlv(48, (kept + [item]).reduce(Data(), +)) : nil }
    }

    func testARootAKIHas16To64BytesWhenPresent() throws {
        let root = Verifier.stagingRoot
        func aki(_ count: Int) throws -> Data {
            try withExtension(root, id: 35, critical: false, value: tlv(48, tlv(0x80, Data(repeating: 1, count: count))))
        }
        for count in [16, 64] {
            XCTAssertNoThrow(try FlagsSigningCertificate(der: aki(count), role: .anchor), "\(count)")
        }
        for count in [15, 65] {
            XCTAssertThrowsError(try FlagsSigningCertificate(der: aki(count), role: .anchor), "\(count)")
        }
    }

    func testAnIntermediateKeyUsageIsExactlyKeyCertSignAndCRLSign() throws {
        let intermediate = try XCTUnwrap(FFEV1ChainCorpus.case("v1-rules.json", "v1_valid").intermediates.first)
        func keyUsage(_ bits: [UInt8]) throws -> Data { try withExtension(intermediate, id: 15, critical: true, value: Data(bits)) }
        XCTAssertNoThrow(try FlagsSigningCertificate(der: keyUsage([3, 2, 1, 6]), role: .intermediate))
        for bits: [UInt8] in [[3, 2, 0, 6], [3, 3, 1, 6, 0], [3, 2, 1, 0x86], [3, 2, 2, 4], [3, 2, 1, 2]] {
            XCTAssertThrowsError(try FlagsSigningCertificate(der: keyUsage(bits), role: .intermediate), "\(bits)")
        }
    }

    func testDNSNamesUseRFC5280Syntax() {
        let label63 = String(repeating: "a", count: 63)
        let name253 = [label63, label63, label63, String(repeating: "b", count: 61)].joined(separator: ".")
        XCTAssertEqual(name253.utf8.count, 253)
        for valid in ["ff-cdn.datad0g.com", "a", "A-1.b", "0.0", label63, name253] {
            XCTAssertTrue(FlagsSigningCertificate.isDNSName(valid), valid)
        }
        for invalid in [
            "", "*.datad0g.com", "ff-cdn.datad0g.com.", ".datad0g.com", "a..b", "-a.com", "a-.com", "a_b.com",
            "a b.com", "\u{e9}.com", label63 + "a.com", name253 + "b"
        ] {
            XCTAssertFalse(FlagsSigningCertificate.isDNSName(invalid), invalid)
        }
    }

    func testAnIntermediateWithASubjectAltNameIsRejected() throws {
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
        // A SAN of dNSName entries or a DER NULL, critical or not.
        for (critical, value) in [(Data(), names), (Data([1, 1, 255]), names), (Data([1, 1, 255]), Data([5, 0]))] {
            let mutated = try adding(tlv(48, Data([6, 3, 85, 29, 17]) + critical + tlv(4, value)))
            XCTAssertThrowsError(try FlagsSigningCertificate(der: mutated, role: .intermediate)) {
                XCTAssertEqual(FlagsSigningRuleFailure(error: $0), FlagsSigningRuleFailure(.invalidCertificate, "intermediate-san"))
            }
        }
        // DER omits a DEFAULT FALSE, so an explicit `critical FALSE` is not DER.
        let explicitFalse = try adding(tlv(48, Data([6, 3, 85, 29, 99, 1, 1, 0]) + tlv(4, Data([5, 0]))))
        XCTAssertThrowsError(try FlagsSigningCertificate(der: explicitFalse, role: .intermediate))
        XCTAssertNoThrow(try FlagsSigningCertificate(der: try adding(tlv(48, Data([6, 3, 85, 29, 99]) + tlv(4, Data([5, 0])))), role: .intermediate))
    }

    func testNameConstraintsRunBeforeTheLeafSubjectAltName() throws {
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
        XCTAssertThrowsError(try FlagsSigningCertificate(der: mutate(addingConstraints: false), role: .leaf)) {
            XCTAssertEqual(FlagsSigningRuleFailure(error: $0), FlagsSigningRuleFailure(.invalidCertificate, "leaf-san"))
        }
        XCTAssertThrowsError(try FlagsSigningCertificate(der: mutate(addingConstraints: true), role: .leaf)) {
            XCTAssertEqual(FlagsSigningRuleFailure(error: $0), FlagsSigningRuleFailure(.invalidCertificate, "name-constraints"))
        }
    }

    // MARK: - Leaf signature

    func testLeafSignatureIsRawRAndSOfExactly64BytesInRangeAndLowS() throws {
        let key = P256.Signing.PrivateKey()
        let message = Data("signature base".utf8)
        let chain = Verifier.VerifiedChain(leafPublicKey: key.publicKey.x963Representation, leafNotBefore: 0, anchor: Data())
        let order = Data([
            0xFF, 0xFF, 0xFF, 0xFF, 0x00, 0x00, 0x00, 0x00, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF,
            0xBC, 0xE6, 0xFA, 0xAD, 0xA7, 0x17, 0x9E, 0x84, 0xF3, 0xB9, 0xCA, 0xC2, 0xFC, 0x63, 0x25, 0x51
        ])
        /// `r || (n - s)`: the other valid encoding of a raw P-256 signature.
        func flipS(_ raw: Data) -> Data {
            let bytes = [UInt8](raw)
            var s = [UInt8](repeating: 0, count: 32)
            var borrow = 0
            for index in (0..<32).reversed() {
                var digit = Int(order[index]) - Int(bytes[32 + index]) - borrow
                borrow = digit < 0 ? 1 : 0
                if digit < 0 { digit += 256 }
                s[index] = UInt8(digit)
            }
            return Data(bytes[0..<32] + s)
        }
        var signed = try key.signature(for: message).rawRepresentation
        if [UInt8](flipS(signed))[32..<64].lexicographicallyPrecedes([UInt8](signed)[32..<64]) {
            signed = flipS(signed)
        }
        func check(_ signature: Data) -> FlagsSigningRuleFailure? {
            Verifier.verifyLeafSignature(signature, message: message, chain: chain)
        }
        XCTAssertNil(check(signed))
        XCTAssertEqual(check(signed.prefix(63)), FlagsSigningRuleFailure(.invalidProof, "signature-length"))
        XCTAssertEqual(
            check(try P256.Signing.ECDSASignature(rawRepresentation: signed).derRepresentation),
            FlagsSigningRuleFailure(.invalidProof, "signature-length")
        )
        XCTAssertEqual(check(signed.prefix(32) + Data(count: 32)), FlagsSigningRuleFailure(.invalidProof, "signature-encoding"))
        XCTAssertEqual(check(order + signed.suffix(32)), FlagsSigningRuleFailure(.invalidProof, "signature-encoding"))
        var changed = signed
        changed[10] ^= 1
        XCTAssertEqual(check(changed), FlagsSigningRuleFailure(.invalidSignature, "signature-mismatch"))
        // A high-S signature (n - s) is a second encoding of the same signature. The profile requires low-S.
        XCTAssertEqual(check(flipS(signed)), FlagsSigningRuleFailure(.invalidProof, "signature-high-s"))
        // The high-S check runs before the signature check.
        var changedHigh = flipS(signed)
        changedHigh[10] ^= 1
        XCTAssertEqual(check(changedHigh), FlagsSigningRuleFailure(.invalidProof, "signature-high-s"))
        // `s = (n - 1) / 2` is the largest low-S value: the check accepts it, and the signature check rejects it.
        let half = Data([
            0x7F, 0xFF, 0xFF, 0xFF, 0x80, 0x00, 0x00, 0x00, 0x7F, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF,
            0xDE, 0x73, 0x7D, 0x56, 0xD3, 0x8B, 0xCF, 0x42, 0x79, 0xDC, 0xE5, 0x61, 0x7E, 0x31, 0x92, 0xA8
        ])
        XCTAssertEqual(check(signed.prefix(32) + half), FlagsSigningRuleFailure(.invalidSignature, "signature-mismatch"))
        var halfPlusOne = [UInt8](half)
        halfPlusOne[31] += 1
        XCTAssertEqual(check(signed.prefix(32) + halfPlusOne), FlagsSigningRuleFailure(.invalidProof, "signature-high-s"))
        // A signature by another key does not verify.
        let other = Verifier.VerifiedChain(leafPublicKey: P256.Signing.PrivateKey().publicKey.x963Representation, leafNotBefore: 0, anchor: Data())
        XCTAssertEqual(
            Verifier.verifyLeafSignature(signed, message: message, chain: other),
            FlagsSigningRuleFailure(.invalidSignature, "signature-mismatch")
        )
    }

    func testReasonOfAnErrorIsItsReasonCode() {
        XCTAssertEqual(FlagsSigningError.reason(of: FlagsSigningError.expiredProof), .expiredProof)
        XCTAssertEqual(FlagsSigningError.reason(of: FlagsSigningRuleFailure(.invalidCertificate, "leaf-san")), .invalidCertificate)
        XCTAssertNil(FlagsSigningError.reason(of: CocoaError(.fileNoSuchFile)))
        XCTAssertNil(FlagsSigningRuleFailure(error: CocoaError(.fileNoSuchFile)))
        XCTAssertEqual(FlagsSigningRuleFailure(error: FlagsSigningError.invalidProof), FlagsSigningRuleFailure(.invalidProof))
        XCTAssertEqual(
            FlagsSigningRuleFailure(error: FlagsSigningRuleFailure(.invalidCertificate, "leaf-san")),
            FlagsSigningRuleFailure(.invalidCertificate, "leaf-san")
        )
    }
}
