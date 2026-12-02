/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import XCTest
@testable import DatadogFlags

/// Rules that the 20 vectors do not cover, with chains built at test time.
/// Each test also records what `SecTrust` alone does with the same chain.
final class SyntheticChainTests: XCTestCase {
    private func assertResult(
        _ chain: TestChain,
        _ expected: RejectKind?,
        secTrustAccepts: Bool? = nil,
        hostname: String = "config.datadoghq.com",
        extra: [Data] = [],
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let result = chain.verify(try chain.verifier(hostname: hostname, extra: extra))
        XCTAssertEqual(result.kind, expected, "\(result)", file: file, line: line)
        if expected == nil { XCTAssertEqual(result, .accepted, file: file, line: line) }

        if let secTrustAccepts {
            let trust = chain.secTrust(extraIntermediates: extra.map { [UInt8]($0) })
            XCTAssertEqual(trust.trusted, secTrustAccepts, "SecTrust: \(trust.message)", file: file, line: line)
        }
    }

    func testSyntheticValidChainIsAccepted() throws {
        let chain = TestChain.standard()
        try assertResult(chain, nil, secTrustAccepts: true)
        XCTAssertEqual(chain.verify(try chain.verifier()), .accepted)
    }

    func testLeafDirectlyUnderRoot() throws {
        let root = TestPKI.build(.ca("Root"), issuer: nil)
        let leaf = TestPKI.build(.leaf("Leaf"), issuer: root)
        let chain = TestChain(root: root, intermediates: [], leaf: leaf)
        try assertResult(chain, nil, secTrustAccepts: true)
    }

    func testTwoIntermediatesAreAccepted() throws {
        let root = TestPKI.build(.ca("Root"), issuer: nil)
        let a = TestPKI.build(.ca("Intermediate A", pathLen: 1), issuer: root)
        let b = TestPKI.build(.ca("Intermediate B", pathLen: 0), issuer: a)
        let leaf = TestPKI.build(.leaf("Leaf"), issuer: b)
        try assertResult(TestChain(root: root, intermediates: [b, a], leaf: leaf), nil, secTrustAccepts: true)
    }

    // MARK: pathLenConstraint

    func testPathLenViolation() throws {
        let root = TestPKI.build(.ca("Root"), issuer: nil)
        let a = TestPKI.build(.ca("Intermediate A", pathLen: 0), issuer: root)
        let b = TestPKI.build(.ca("Intermediate B"), issuer: a)
        let leaf = TestPKI.build(.leaf("Leaf"), issuer: b)
        try assertResult(TestChain(root: root, intermediates: [b, a], leaf: leaf), .pathLen, secTrustAccepts: false)
    }

    /// webpki does not apply the root pathLenConstraint (a trust anchor has no
    /// basic constraints). The verifier does the same. SecTrust applies it.
    func testRootPathLenIsNotApplied() throws {
        let root = TestPKI.build(.ca("Root", pathLen: 0), issuer: nil)
        let a = TestPKI.build(.ca("Intermediate A"), issuer: root)
        let b = TestPKI.build(.ca("Intermediate B"), issuer: a)
        let leaf = TestPKI.build(.leaf("Leaf"), issuer: b)
        let chain = TestChain(root: root, intermediates: [b, a], leaf: leaf)
        try assertResult(chain, nil, secTrustAccepts: false)
    }

    // MARK: basic constraints

    func testIntermediateWithoutBasicConstraints() throws {
        var spec = CertSpec.ca("Intermediate")
        spec.isCA = nil
        try assertResult(.standard(intermediate: spec), .intermediateNotCa, secTrustAccepts: false)
    }

    func testLeafWithoutBasicConstraintsIsAccepted() throws {
        var spec = CertSpec.leaf("Leaf")
        spec.isCA = nil
        try assertResult(.standard(leaf: spec), nil, secTrustAccepts: true)
    }

    // MARK: EKU

    func testLeafWithCodeSigningAndOtherEKUsIsAccepted() throws {
        var spec = CertSpec.leaf("Leaf")
        spec.eku = [[0x2B, 0x06, 0x01, 0x05, 0x05, 0x07, 0x03, 0x01], OID.codeSigning]
        try assertResult(.standard(leaf: spec), nil)
    }

    func testEmptyEKUIsMalformed() throws {
        var spec = CertSpec.leaf("Leaf")
        spec.eku = []
        try assertResult(.standard(leaf: spec), .certMalformed)
    }

    /// webpki checks the EKU of every non-root certificate. SecTrust (basic policy) does not check EKU.
    func testIntermediateWithServerAuthEKUOnly() throws {
        var spec = CertSpec.ca("Intermediate", pathLen: 0)
        spec.eku = [[0x2B, 0x06, 0x01, 0x05, 0x05, 0x07, 0x03, 0x01]]
        try assertResult(.standard(intermediate: spec), .requiredEKU, secTrustAccepts: true)
    }

    // MARK: name constraints

    func testExcludedNameConstraint() throws {
        var spec = CertSpec.ca("Intermediate", pathLen: 0)
        spec.excludedDNS = ["config.datadoghq.com"]
        try assertResult(.standard(intermediate: spec), .chainNameConstraint, secTrustAccepts: false)
    }

    func testRootNameConstraintIsApplied() throws {
        var root = CertSpec.ca("Root")
        root.permittedDNS = ["datadoghq.eu"]
        try assertResult(.standard(root: root), .chainNameConstraint)
    }

    func testPermittedConstraintWithLeadingDotNeedsASubdomain() throws {
        var spec = CertSpec.ca("Intermediate", pathLen: 0)
        spec.permittedDNS = [".config.datadoghq.com"]
        try assertResult(.standard(intermediate: spec), .chainNameConstraint)
        spec.permittedDNS = [".datadoghq.com"]
        try assertResult(.standard(intermediate: spec), nil)
    }

    func testConstraintMatchesOnLabelBoundary() throws {
        var spec = CertSpec.ca("Intermediate", pathLen: 0)
        spec.permitted(["ghq.com"])
        try assertResult(.standard(intermediate: spec), .chainNameConstraint)
    }

    func testEveryLeafSANMustBeInsideTheConstraint() throws {
        let leaf = CertSpec.leaf("Leaf", dns: ["config.datadoghq.com", "evil.example.com"])
        try assertResult(.standard(leaf: leaf), .chainNameConstraint, secTrustAccepts: false)
    }

    // MARK: DC pin

    func testHostnameMatchIsCaseInsensitive() throws {
        try assertResult(.standard(leaf: .leaf("Leaf", dns: ["CONFIG.DatadogHQ.com"])), nil)
        try assertResult(.standard(), nil, hostname: "Config.DatadogHQ.COM")
    }

    func testLeafWithoutSAN() throws {
        var spec = CertSpec.leaf("config.datadoghq.com")
        spec.dnsNames = nil
        try assertResult(.standard(leaf: spec), .leafNameMismatch, secTrustAccepts: true)
    }

    /// webpki (and so libdd-rc) accepts a wildcard SAN for the DC pin. A wildcard
    /// label matches exactly one label.
    func testWildcardSANMatchesOneLabel() throws {
        try assertResult(.standard(leaf: .leaf("Leaf", dns: ["*.datadoghq.com"])), nil)
        // `*.com` is not a valid presented name. The name-constraint check comes
        // before the DC pin, so webpki reports it as malformed.
        try assertResult(.standard(leaf: .leaf("Leaf", dns: ["*.com"])), .certMalformed)
        try assertResult(.standard(leaf: .leaf("Leaf", dns: ["*.datadoghq.com"])), .leafNameMismatch,
                         hostname: "a.config.datadoghq.com")
    }

    /// libdd-rc accepts an IP-address hostname. webpki then needs an iPAddress SAN.
    func testIPAddressHostname() throws {
        var spec = CertSpec.leaf("Leaf")
        spec.dnsNames = nil
        spec.extraExtensions = [DEREncode.ext(OID.subjectAltName, DEREncode.sequence(DEREncode.tlv(0x87, [10, 1, 2, 3])))]
        try assertResult(.standard(intermediate: .ca("Intermediate", pathLen: 0), leaf: spec), nil, hostname: "10.1.2.3")
        try assertResult(.standard(intermediate: .ca("Intermediate", pathLen: 0), leaf: spec), .leafNameMismatch,
                         hostname: "10.1.2.4")
    }

    /// libdd-rc accepts a hostname with one trailing dot.
    func testHostnameWithTrailingDot() throws {
        try assertResult(.standard(), nil, hostname: "config.datadoghq.com.")
    }

    func testSubdomainOfTheHostnameDoesNotMatch() throws {
        try assertResult(.standard(leaf: .leaf("Leaf", dns: ["a.config.datadoghq.com"])), .leafNameMismatch)
        try assertResult(.standard(leaf: .leaf("Leaf", dns: ["datadoghq.com"])), .leafNameMismatch)
    }

    // MARK: validity

    func testExpiredIntermediate() throws {
        var spec = CertSpec.ca("Intermediate", pathLen: 0)
        spec.notAfter = 1_767_225_600 // 2026-01-01
        try assertResult(.standard(intermediate: spec), .certExpired, secTrustAccepts: false)
    }

    /// webpki does not check the validity of a trust anchor, and the verifier
    /// does the same. SecTrust rejects an expired anchor.
    func testExpiredRootIsAccepted() throws {
        var root = CertSpec.ca("Root")
        root.notAfter = 1_767_225_600 // 2026-01-01
        try assertResult(TestChain.standard(root: root), nil, secTrustAccepts: false)
    }

    /// A notBefore before 1970 is webpki `BadDerTime`.
    func testNotBeforeBefore1970IsMalformed() throws {
        var spec = CertSpec.leaf("Leaf")
        spec.notBefore = -1
        try assertResult(.standard(leaf: spec), .certMalformed)
    }

    func testValidityBoundariesAreInclusive() throws {
        let chain = TestChain.standard()
        let start = Date(timeIntervalSince1970: TimeInterval(CertSpec.validFrom))
        let end = Date(timeIntervalSince1970: TimeInterval(CertSpec.validTo))
        XCTAssertEqual(chain.verify(try chain.verifier(time: start)), .accepted)
        XCTAssertEqual(chain.verify(try chain.verifier(time: end)), .accepted)
        XCTAssertEqual(chain.verify(try chain.verifier(time: start - 1)).kind, .certFutureValidity)
        XCTAssertEqual(chain.verify(try chain.verifier(time: end + 1)).kind, .certExpired)
    }

    func testNotBeforeAfterNotAfterIsMalformed() throws {
        var spec = CertSpec.leaf("Leaf")
        spec.notBefore = CertSpec.validTo
        spec.notAfter = CertSpec.validFrom
        try assertResult(.standard(leaf: spec), .certMalformed)
    }

    // MARK: extensions

    func testUnknownCriticalExtensionIsUnsupported() throws {
        var spec = CertSpec.leaf("Leaf")
        spec.extraExtensions = [DEREncode.ext([0x2B, 0x06, 0x01, 0x04, 0x01, 0x82, 0x37, 0x01], critical: true, DEREncode.tlv(0x05, []))]
        try assertResult(.standard(leaf: spec), .unsupported, secTrustAccepts: false)
    }

    func testUnknownNonCriticalExtensionIsIgnored() throws {
        var spec = CertSpec.leaf("Leaf")
        spec.extraExtensions = [DEREncode.ext([0x2B, 0x06, 0x01, 0x04, 0x01, 0x82, 0x37, 0x01], DEREncode.tlv(0x05, []))]
        try assertResult(.standard(leaf: spec), nil, secTrustAccepts: true)
    }

    /// libdd-rc loads a certificate with a duplicate EKU extension, and webpki
    /// then rejects it in the chain.
    func testDuplicateExtensionIsMalformedInTheChain() throws {
        var spec = CertSpec.leaf("Leaf")
        spec.extraExtensions = [DEREncode.ext(OID.extendedKeyUsage, DEREncode.sequence(DEREncode.oid(OID.codeSigning)))]
        let chain = TestChain.standard(leaf: spec)
        XCTAssertEqual(try chain.verifier().addCertificates([Data(chain.leaf.der)]), 1)
        try assertResult(chain, .certMalformed)
    }

    /// libdd-rc keeps the first SKI and ignores a second SKI extension.
    func testDuplicateSKIExtensionIsIgnored() throws {
        var spec = CertSpec.leaf("Leaf")
        spec.extraExtensions = [DEREncode.ext(OID.subjectKeyIdentifier, DEREncode.octetString(TestPKI.randomSKI()))]
        try assertResult(.standard(leaf: spec), nil)
    }

    // MARK: algorithms

    /// The mobile-p256 policy: only ecdsa-with-SHA256 with a P-256 key. A P-256
    /// certificate signature with SHA-384 or SHA-512 is `ChainVerify:Unsupported`,
    /// although CryptoKit could verify it.
    func testP256WithSHA384OrSHA512IsUnsupported() throws {
        let sha256: [UInt8] = [0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x04, 0x03, 0x02]
        for last: UInt8 in [0x03, 0x04] {
            let chain = TestChain.standard()
            var leaf = chain.leaf.der
            var replaced = 0
            var i = 0
            while i + sha256.count <= leaf.count {
                if Array(leaf[i..<i + sha256.count]) == sha256 {
                    leaf[i + sha256.count - 1] = last
                    replaced += 1
                }
                i += 1
            }
            XCTAssertEqual(replaced, 2, "the TBS and the outer AlgorithmIdentifier")
            let changed = TestChain(root: chain.root, intermediates: chain.intermediates,
                                    leaf: TestCert(name: chain.leaf.name, key: chain.leaf.key, ski: chain.leaf.ski, der: leaf))
            try assertResult(changed, .unsupported)
        }
    }

    // MARK: AKI/SKI chain building

    /// Two intermediates share a subject name. The leaf AKI names A, but B signed
    /// the leaf. libdd-rc follows the AKI to A, so the leaf signature fails.
    /// SecTrust also rejects the chain ("not standards compliant"): it does not
    /// use B, because the leaf AKI does not match the SKI of B.
    func testAKIChainBuildingDiffersFromNameChainBuilding() throws {
        let root = TestPKI.build(.ca("Root"), issuer: nil)
        let a = TestPKI.build(.ca("Shared Intermediate", pathLen: 0), issuer: root)
        let b = TestPKI.build(.ca("Shared Intermediate", pathLen: 0), issuer: root)
        var leafSpec = CertSpec.leaf("Leaf")
        leafSpec.aki = .some(a.ski)
        let leaf = TestPKI.build(leafSpec, issuer: b)
        let chain = TestChain(root: root, intermediates: [a], leaf: leaf)
        try assertResult(chain, .certSignatureInvalid, secTrustAccepts: false, extra: [Data(b.der)])
    }

    func testAKIPointsToIntermediateWithOtherName() throws {
        let root = TestPKI.build(.ca("Root"), issuer: nil)
        let a = TestPKI.build(.ca("Intermediate A", pathLen: 0), issuer: root)
        let b = TestPKI.build(.ca("Intermediate B", pathLen: 0), issuer: root)
        var leafSpec = CertSpec.leaf("Leaf")
        leafSpec.aki = .some(b.ski)
        let leaf = TestPKI.build(leafSpec, issuer: a)
        try assertResult(TestChain(root: root, intermediates: [a, b], leaf: leaf), .chainBuildingMismatch)
    }

    func testLeafWithoutAKIIsNotCached() throws {
        var spec = CertSpec.leaf("Leaf")
        spec.aki = .some(nil)
        try assertResult(.standard(leaf: spec), .missingLeafCert)
    }

    func testShortSKIIsNotCached() throws {
        var spec = CertSpec.leaf("Leaf")
        spec.ski = Array(repeating: 7, count: 15)
        let chain = TestChain.standard(leaf: spec)
        let v = try chain.verifier()
        XCTAssertEqual(v.verify(payload: Data(chain.payload), detachedSignature: TestPKI.envelope(for: chain.leaf, payload: chain.payload)).kind,
                       .malformedEnvelope)
    }

    func testSevenIntermediatesIsTooLong() throws {
        let root = TestPKI.build(.ca("Root"), issuer: nil)
        var issuer = root
        var intermediates: [TestCert] = []
        for i in 0..<7 {
            issuer = TestPKI.build(.ca("Intermediate \(i)"), issuer: issuer)
            intermediates.append(issuer)
        }
        let leaf = TestPKI.build(.leaf("Leaf"), issuer: issuer)
        try assertResult(TestChain(root: root, intermediates: intermediates, leaf: leaf), .chainBuild)
        // Six intermediates is the limit and is accepted.
        let six = Array(intermediates.prefix(6))
        let leaf6 = TestPKI.build(.leaf("Leaf"), issuer: six.last!)
        try assertResult(TestChain(root: root, intermediates: six, leaf: leaf6), nil)
    }

    func testAKILoopStopsAtTheLimit() throws {
        let root = TestPKI.build(.ca("Root"), issuer: nil)
        var spec = CertSpec.ca("Loop")
        let ski = TestPKI.randomSKI()
        spec.ski = ski
        spec.aki = .some(ski)
        let loop = TestPKI.build(spec, issuer: root)
        let leaf = TestPKI.build(.leaf("Leaf"), issuer: loop)
        try assertResult(TestChain(root: root, intermediates: [loop], leaf: leaf), .chainBuild)
    }

    /// cert_id can name a CA in the cache. The "leaf" is then a CA.
    func testCertIDOfAnIntermediate() throws {
        let chain = TestChain.standard()
        let v = try chain.verifier()
        let intermediate = chain.intermediates[0]
        let result = v.verify(payload: Data(chain.payload), detachedSignature: TestPKI.envelope(for: intermediate, payload: chain.payload))
        XCTAssertEqual(result.kind, .signerIsCa)
    }

    func testRootIsNotALeafUnlessCached() throws {
        let chain = TestChain.standard()
        let v = try chain.verifier()
        let envelope = TestPKI.envelope(for: chain.root, payload: chain.payload)
        XCTAssertEqual(v.verify(payload: Data(chain.payload), detachedSignature: envelope).kind, .missingLeafCert)
        v.addCertificates([Data(chain.root.der)])
        XCTAssertEqual(v.verify(payload: Data(chain.payload), detachedSignature: envelope).kind, .signerIsCa)
    }

    // MARK: cache

    func testCacheEvictsTheOldestCertificate() throws {
        let chain = TestChain.standard()
        let v = try chain.verifier()
        XCTAssertEqual(chain.verify(v), .accepted)
        let filler = (0..<SignedPayloadVerifier.maxCachedCertificates).map { i in
            Data(TestPKI.build(.leaf("Filler \(i)"), issuer: chain.root).der)
        }
        v.addCertificates(filler)
        XCTAssertEqual(chain.verify(v).kind, .missingLeafCert)
    }

    func testConcurrentVerification() throws {
        let chain = TestChain.standard()
        let v = try chain.verifier()
        let envelope = TestPKI.envelope(for: chain.leaf, payload: chain.payload)
        let payload = Data(chain.payload)
        let failures = NSLock()
        var count = 0
        DispatchQueue.concurrentPerform(iterations: 64) { i in
            if i % 8 == 0 { v.addCertificates(chain.allUntrusted) }
            if v.verify(payload: payload, detachedSignature: envelope) != .accepted {
                failures.lock(); count += 1; failures.unlock()
            }
        }
        XCTAssertEqual(count, 0)
    }
}

private extension CertSpec {
    mutating func permitted(_ names: [String]) { permittedDNS = names }
}
