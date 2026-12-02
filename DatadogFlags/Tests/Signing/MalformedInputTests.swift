/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import XCTest
@testable import DatadogFlags

/// Malformed envelopes, signatures, certificates and DER.
final class MalformedInputTests: XCTestCase {
    private var c: Fixtures.Case { Fixtures.validCase() }

    private func verify(_ envelope: [UInt8], payload: Data? = nil) throws -> VerifyResult {
        try Fixtures.verifier(for: c).verify(payload: payload ?? c.payload, detachedSignature: Data(envelope))
    }

    private func field(_ number: UInt8, _ bytes: [UInt8]) -> [UInt8] {
        [number << 3 | 2] + DEREncode.length(bytes.count).asVarint(bytes.count) + bytes
    }

    // MARK: DetachedSignature protobuf

    func testEmptyEnvelope() throws {
        XCTAssertEqual(try verify([]).kind, .malformedEnvelope)
    }

    func testTruncatedEnvelopeAtEveryLength() throws {
        let bytes = [UInt8](c.detachedSignature)
        let v = try Fixtures.verifier(for: c)
        for length in 0..<bytes.count {
            let result = v.verify(payload: c.payload, detachedSignature: Data(bytes[0..<length]))
            XCTAssertFalse(result.isAccepted, "prefix of \(length) bytes")
        }
    }

    func testBadVarints() throws {
        // A truncated varint.
        XCTAssertEqual(try verify([0x0A, 0x80]).kind, .malformedEnvelope)
        XCTAssertEqual(try verify([0x80]).kind, .malformedEnvelope)
        // An 11-byte varint.
        XCTAssertEqual(try verify([0x0A] + Array(repeating: 0xFF, count: 10) + [0x01]).kind, .malformedEnvelope)
        // A 10-byte varint with overflow in the last byte.
        XCTAssertEqual(try verify([0x0A] + Array(repeating: 0xFF, count: 9) + [0x02]).kind, .malformedEnvelope)
        // A huge length.
        XCTAssertEqual(try verify([0x0A] + Array(repeating: 0xFF, count: 9) + [0x01]).kind, .malformedEnvelope)
        // A length one byte past the end.
        XCTAssertEqual(try verify([0x0A, 0x15] + Array(repeating: 0, count: 20)).kind, .malformedEnvelope)
    }

    func testVarintDecoder() throws {
        // The maximum 64-bit value as an unknown varint field is skipped.
        let max: [UInt8] = [0x18] + Array(repeating: 0xFF, count: 9) + [0x01]
        XCTAssertEqual(DetachedSignature(protobuf: max), DetachedSignature(certID: [], signature: []))
        // A non-minimal (padded) varint is valid protobuf.
        let padded: [UInt8] = [0x8A, 0x00, 0x02, 0xAA, 0xBB]
        XCTAssertEqual(DetachedSignature(protobuf: padded)?.certID, [0xAA, 0xBB])
    }

    func testOversizedCertID() throws {
        let sig = [UInt8](c.signature)
        XCTAssertEqual(try verify(field(1, Array(repeating: 0xAB, count: 65)) + field(2, sig)).kind, .malformedEnvelope)
        XCTAssertEqual(try verify(field(1, Array(repeating: 0xAB, count: 4096)) + field(2, sig)).kind, .malformedEnvelope)
        XCTAssertEqual(try verify(field(1, Array(repeating: 0xAB, count: 15)) + field(2, sig)).kind, .malformedEnvelope)
        // 16 and 64 bytes are valid lengths, but no certificate has these SKIs.
        XCTAssertEqual(try verify(field(1, Array(repeating: 0xAB, count: 16)) + field(2, sig)).kind, .missingLeafCert)
        XCTAssertEqual(try verify(field(1, Array(repeating: 0xAB, count: 64)) + field(2, sig)).kind, .missingLeafCert)
    }

    func testMissingFields() throws {
        let certID = [UInt8](c.certID), sig = [UInt8](c.signature)
        XCTAssertEqual(try verify(field(2, sig)).kind, .malformedEnvelope)
        // libdd-rc: an empty signature is `Envelope:MissingSignature`.
        XCTAssertEqual(try verify(field(1, certID)).kind, .malformedEnvelope)
        XCTAssertEqual(try verify(field(1, certID) + field(2, [])).kind, .malformedEnvelope)
    }

    func testOversizedSignature() throws {
        let certID = [UInt8](c.certID)
        // libdd-rc: a signature of more than 120 bytes is `Envelope:MalformedSignature`.
        XCTAssertEqual(try verify(field(1, certID) + field(2, Array(repeating: 0x30, count: 121))).kind, .malformedEnvelope)
        // A valid signature with trailing data is not DER.
        XCTAssertEqual(try verify(field(1, certID) + field(2, [UInt8](c.signature) + [0])).kind, .signature)
    }

    func testWrongWireTypesAndGroups() throws {
        let certID = [UInt8](c.certID), sig = [UInt8](c.signature)
        // cert_id as a varint.
        XCTAssertEqual(try verify([0x08, 0x01] + field(2, sig)).kind, .malformedEnvelope)
        // Field 0.
        XCTAssertEqual(try verify([0x02, 0x00] + field(1, certID) + field(2, sig)).kind, .malformedEnvelope)
        // prost skips a group: a start group (wire type 3) and its end group (wire type 4).
        XCTAssertEqual(try verify(field(1, certID) + field(2, sig) + [0x1B, 0x08, 0x01, 0x1C]), .accepted)
        // A group without its end, or with the end of another field.
        XCTAssertEqual(try verify(field(1, certID) + field(2, sig) + [0x1B]).kind, .malformedEnvelope)
        XCTAssertEqual(try verify(field(1, certID) + field(2, sig) + [0x1B, 0x24]).kind, .malformedEnvelope)
        // An end group without a start.
        XCTAssertEqual(try verify(field(1, certID) + field(2, sig) + [0x1C]).kind, .malformedEnvelope)
        // Groups nested deeper than the prost recursion limit (100).
        let deep = [UInt8](repeating: 0x1B, count: 101) + [UInt8](repeating: 0x1C, count: 101)
        XCTAssertEqual(try verify(field(1, certID) + field(2, sig) + deep).kind, .malformedEnvelope)
        let limit = [UInt8](repeating: 0x1B, count: 100) + [UInt8](repeating: 0x1C, count: 100)
        XCTAssertEqual(try verify(field(1, certID) + field(2, sig) + limit), .accepted)
        // Wire types 6 and 7 do not exist.
        XCTAssertEqual(try verify(field(1, certID) + field(2, sig) + [0x1E]).kind, .malformedEnvelope)
        XCTAssertEqual(try verify(field(1, certID) + field(2, sig) + [0x1F]).kind, .malformedEnvelope)
        // A truncated fixed64 and fixed32.
        XCTAssertEqual(try verify(field(1, certID) + field(2, sig) + [0x19, 1, 2, 3]).kind, .malformedEnvelope)
        XCTAssertEqual(try verify(field(1, certID) + field(2, sig) + [0x1D, 1, 2]).kind, .malformedEnvelope)
    }

    func testUnknownFieldsAreSkipped() throws {
        let certID = [UInt8](c.certID), sig = [UInt8](c.signature)
        let unknown: [UInt8] = [0x18, 0x96, 0x01] // field 3 varint
            + [0x21] + Array(repeating: 9, count: 8) // field 4 fixed64
            + [0x2A, 0x03, 1, 2, 3] // field 5 bytes
            + [0x35, 1, 2, 3, 4] // field 6 fixed32
        XCTAssertEqual(try verify(unknown + field(2, sig) + unknown + field(1, certID) + unknown), .accepted)
    }

    func testLastDuplicateFieldWins() throws {
        let certID = [UInt8](c.certID), sig = [UInt8](c.signature)
        let bad = Array(repeating: UInt8(0xAB), count: 20)
        XCTAssertEqual(try verify(field(1, bad) + field(2, [1, 2, 3]) + field(1, certID) + field(2, sig)), .accepted)
        XCTAssertEqual(try verify(field(1, certID) + field(2, sig) + field(1, bad)).kind, .missingLeafCert)
    }

    // MARK: payload signature DER

    func testSignatureEncodingRules() throws {
        let certID = [UInt8](c.certID)
        let sig = [UInt8](c.signature)
        var v = Reader(sig)
        var seq = v.sub(try v.read(DER.sequence))
        let rt = try seq.read(DER.integer), st = try seq.read(DER.integer)
        let r = Array(sig[rt.lo..<rt.hi]), s = Array(sig[st.lo..<st.hi])
        func ecdsa(_ r: [UInt8], _ s: [UInt8], seqTag: UInt8 = 0x30) -> [UInt8] {
            DEREncode.tlv(seqTag, DEREncode.tlv(0x02, r) + DEREncode.tlv(0x02, s))
        }
        // Sanity: re-encoding gives the original signature.
        XCTAssertEqual(ecdsa(r, s), sig)
        XCTAssertEqual(try verify(field(1, certID) + field(2, ecdsa(r, s))), .accepted)

        let cases: [(String, [UInt8])] = [
            ("non-minimal r", ecdsa([0x00] + r, s)),
            ("negative r", ecdsa([0x80] + r, s)),
            ("zero r", ecdsa([0x00], s)),
            ("empty s", ecdsa(r, [])),
            ("SET instead of SEQUENCE", ecdsa(r, s, seqTag: 0x31)),
            ("one INTEGER", DEREncode.tlv(0x30, DEREncode.tlv(0x02, r))),
            ("three INTEGERs", DEREncode.tlv(0x30, DEREncode.tlv(0x02, r) + DEREncode.tlv(0x02, s) + DEREncode.tlv(0x02, [1]))),
            ("long-form length", [0x30, 0x81, UInt8(sig.count - 2)] + sig.dropFirst(2)),
            ("raw r||s", (Array(repeating: 0, count: 32 - r.drop { $0 == 0 }.count) + r.drop { $0 == 0 })
                + (Array(repeating: 0, count: 32 - s.drop { $0 == 0 }.count) + s.drop { $0 == 0 })),
        ]
        for (name, bad) in cases {
            XCTAssertEqual(try verify(field(1, certID) + field(2, bad)).kind, .signature, name)
        }
    }

    // MARK: certificates

    func testTruncatedCertificateDERIsNotCached() throws {
        let v = try SignedPayloadVerifier(trustedRootsDER: Fixtures.trustedRoots, endpointHostname: "config.datadoghq.com")
        let der = [UInt8](c.certs[0])
        for length in 0..<der.count {
            XCTAssertEqual(v.addCertificates([Data(der[0..<length])]), 0, "prefix of \(length) bytes")
        }
        XCTAssertEqual(v.addCertificates([Data(der + [0])]), 0, "trailing byte")
        XCTAssertEqual(v.addCertificates([Data()]), 0, "empty")
        XCTAssertEqual(v.addCertificates([c.payload]), 0, "JSON")
        XCTAssertEqual(v.addCertificates([Data(der)]), 1)
    }

    func testPEMIsNotAccepted() throws {
        let v = try SignedPayloadVerifier(trustedRootsDER: Fixtures.trustedRoots, endpointHostname: "config.datadoghq.com")
        XCTAssertEqual(v.addCertificates([Fixtures.data("certs/leaf_valid.pem")]), 0)
    }

    func testInvalidConfiguration() {
        // libdd-rc accepts an empty root set. Every chain then fails (`ChainBuild`).
        XCTAssertNoThrow(try SignedPayloadVerifier(trustedRootsDER: [], endpointHostname: "config.datadoghq.com"))
        XCTAssertThrowsError(try SignedPayloadVerifier(trustedRootsDER: [Data([0x30, 0x00])], endpointHostname: "config.datadoghq.com"))
        XCTAssertThrowsError(try SignedPayloadVerifier(trustedRootsDER: [Data()], endpointHostname: "config.datadoghq.com"))
        for host in ["", ".", "config..datadoghq.com", "-a.com", "a-.com", "config.datadoghq.com..", "a b.com", "1.2.3", "1.2.3.4.5",
                     "*.datadoghq.com", "é.com", "::1::", "1.2.3.256", "01.2.3.4"] {
            XCTAssertThrowsError(try SignedPayloadVerifier(trustedRootsDER: Fixtures.trustedRoots, endpointHostname: host), host) {
                XCTAssertEqual($0 as? VerifierConfigurationError, .invalidEndpointHostname, host)
            }
        }
        // libdd-rc `EndpointHostname` accepts a trailing dot and IP addresses.
        for host in ["config.datadoghq.com.", "1.2.3.4", "::1", "2001:db8::8:800:200c:417a", "fe80::"] {
            XCTAssertNoThrow(try SignedPayloadVerifier(trustedRootsDER: Fixtures.trustedRoots, endpointHostname: host), host)
        }
    }

    func testEmptyPayloadWithTheSignatureOfAnotherPayload() throws {
        XCTAssertEqual(try Fixtures.verifier(for: c).verify(payload: Data(), detachedSignature: c.detachedSignature).kind, .signature)
    }

    // MARK: DER reader

    func testStrictReaderRules() {
        let bad: [(String, [UInt8])] = [
            ("empty", []),
            ("tag only", [0x30]),
            ("indefinite length", [0x30, 0x80, 0x00, 0x00]),
            ("long form for a short length", [0x04, 0x81, 0x01, 0xAA]),
            ("leading zero in length", [0x04, 0x82, 0x00, 0x80] + Array(repeating: 0, count: 0x80)),
            ("three length bytes", [0x04, 0x83, 0x01, 0x00, 0x00] + Array(repeating: 0, count: 0x10000)),
            ("truncated length bytes", [0x04, 0x82, 0x01]),
            ("length past the end", [0x04, 0x05, 0x01]),
            ("high tag number", [0x1F, 0x81, 0x01, 0x00]),
        ]
        for (name, bytes) in bad {
            var r = Reader(bytes)
            XCTAssertThrowsError(try r.any(), name)
        }
        var ok = Reader([0x04, 0x81, 0x80] + Array(repeating: 0, count: 0x80))
        XCTAssertEqual(try ok.any().count, 0x80)
    }

    /// The lenient reader of the load layer (x509-parser) accepts non-minimal long forms.
    func testLenientReaderRules() throws {
        for bytes: [UInt8] in [[0x04, 0x81, 0x01, 0xAA], [0x04, 0x82, 0x00, 0x01, 0xAA], [0x04, 0x84, 0, 0, 0, 1, 0xAA],
                               [0x04, 0x88, 0, 0, 0, 0, 0, 0, 0, 1, 0xAA]] {
            var r = Reader(bytes, lenient: true)
            XCTAssertEqual(try r.any().count, 1, "\(bytes)")
        }
        for bytes: [UInt8] in [[0x04, 0x80, 0xAA, 0x00, 0x00], [0x04, 0xFF], [0x04, 0x85, 1, 0, 0, 0, 0]] {
            var r = Reader(bytes, lenient: true)
            XCTAssertThrowsError(try r.any(), "\(bytes)")
        }
    }

    func testBooleanAndBitStringRules() throws {
        func boolean(_ bytes: [UInt8]) throws -> Bool {
            var r = Reader(bytes)
            return try r.boolean(r.any())
        }
        func bits(_ bytes: [UInt8]) throws -> Tlv? {
            var r = Reader(bytes)
            return r.bits(try r.any())
        }
        XCTAssertThrowsError(try boolean([0x01, 0x01, 0x01]))
        XCTAssertThrowsError(try boolean([0x01, 0x02, 0xFF, 0xFF]))
        XCTAssertEqual(try boolean([0x01, 0x01, 0xFF]), true)
        XCTAssertEqual(try boolean([0x01, 0x01, 0x00]), false)
        XCTAssertNil(try bits([0x03, 0x02, 0x01, 0x00]))
        XCTAssertNil(try bits([0x03, 0x00]))
        XCTAssertEqual(try bits([0x03, 0x02, 0x00, 0xAB])?.count, 1)
    }

    func testTimeParsing() throws {
        func tlv(_ tag: UInt8, _ s: String) -> ([UInt8], Tlv) {
            let b = DEREncode.tlv(tag, Array(s.utf8))
            return (b, Tlv(tag: tag, start: 0, lo: 2, hi: b.count))
        }
        func time(_ tag: UInt8, _ s: String) throws -> Int64 {
            let (b, t) = tlv(tag, s)
            return try Time.parse(b, t)
        }
        func load(_ tag: UInt8, _ s: String) throws {
            let (b, t) = tlv(tag, s)
            try Time.load(b, t)
        }
        XCTAssertEqual(try time(0x17, "250101000000Z"), 1_735_689_600)
        XCTAssertEqual(try time(0x18, "20340101000000Z"), 2_019_686_400)
        XCTAssertEqual(try time(0x17, "500101000000Z"), -631_152_000) // 1950
        XCTAssertEqual(try time(0x17, "491231235959Z"), 2_524_607_999) // 2049
        XCTAssertEqual(try time(0x18, "20280229120000Z"), 1_835_438_400)
        for bad in ["20270229000000Z", "20261301000000Z", "20261200000000Z", "20261201240000Z", "20261201006000Z",
                    "20261201000060Z", "20261201000000", "20261201000000+0000", "2026120100000Z", "2026120100000aZ"] {
            XCTAssertThrowsError(try time(0x18, bad), bad)
        }
        XCTAssertThrowsError(try time(0x04, "250101000000Z"))
        // The load layer also reads three loose forms, and the jiff range.
        XCTAssertNoThrow(try load(0x17, "2501010000Z"))
        XCTAssertNoThrow(try load(0x17, "250101000000+0100"))
        XCTAssertNoThrow(try load(0x18, "20250101000000.123Z"))
        XCTAssertNoThrow(try load(0x18, "99991230220000Z"))
        XCTAssertThrowsError(try load(0x18, "99991230220001Z"))
        XCTAssertThrowsError(try load(0x18, "20250101000000.Z."))
    }

    func testNameRules() throws {
        func match(_ p: String, _ r: String, _ role: Names.Role = .reference) -> Bool? {
            let pb = Array(p.utf8), rb = Array(r.utf8)
            return Names.matches(pb, Tlv.whole(pb), rb, Tlv.whole(rb), role)
        }
        XCTAssertEqual(match("config.datadoghq.com", "config.datadoghq.com"), true)
        XCTAssertEqual(match("CONFIG.datadoghq.com", "config.DATADOGHQ.com"), true)
        XCTAssertEqual(match("config.datadoghq.com", "config.datadoghq.com."), true)
        XCTAssertNil(match("config.datadoghq.com.", "config.datadoghq.com"))
        XCTAssertEqual(match("*.datadoghq.com", "config.datadoghq.com"), true)
        XCTAssertEqual(match("*.datadoghq.com", "a.config.datadoghq.com"), false)
        XCTAssertNil(match("*.com", "a.com"))

        XCTAssertEqual(match("config.datadoghq.com", "datadoghq.com", .permitted), true)
        XCTAssertEqual(match("datadoghq.com", "datadoghq.com", .permitted), true)
        XCTAssertEqual(match("config.datadoghq.com", "", .permitted), true)
        XCTAssertEqual(match("config.datadoghq.com", "ghq.com", .permitted), false)
        XCTAssertEqual(match("datadoghq.com", ".datadoghq.com", .permitted), false)
        XCTAssertEqual(match("a.datadoghq.com", ".datadoghq.com", .permitted), true)
        XCTAssertEqual(match("datadoghq.eu", "datadoghq.com", .permitted), false)
        XCTAssertEqual(match("*.datadoghq.com", "x.datadoghq.com", .excluded), true)
        XCTAssertEqual(match("*.datadoghq.com", "x.datadoghq.com", .permitted), false)
        XCTAssertNil(match("bad..name", "datadoghq.com", .permitted))
        XCTAssertNil(match("config.datadoghq.com", "*.datadoghq.com", .permitted))

        func ip(_ name: [UInt8], _ constraint: [UInt8]) -> Bool? {
            Names.ipMatchesConstraint(name, Tlv.whole(name), constraint, Tlv.whole(constraint))
        }
        XCTAssertEqual(ip([10, 1, 2, 3], [10, 0, 0, 0, 255, 0, 0, 0]), true)
        XCTAssertEqual(ip([11, 1, 2, 3], [10, 0, 0, 0, 255, 0, 0, 0]), false)
        XCTAssertEqual(ip([10, 1, 2, 3], Array(repeating: 0, count: 32)), false)
        XCTAssertNil(ip([10, 1, 2, 3], [10, 0, 0, 0, 255, 0, 255, 0]))
        XCTAssertNil(ip([10, 1, 2, 3], [10, 0, 0, 0, 0xF7, 0, 0, 0]))
        XCTAssertNil(ip([10, 1, 2], [10, 0, 0, 0, 255, 0, 0, 0]))

        XCTAssertEqual(Names.parseIP(Array("10.1.2.3".utf8)), [10, 1, 2, 3])
        XCTAssertEqual(Names.parseIP(Array("::1".utf8)), [UInt8](repeating: 0, count: 15) + [1])
        XCTAssertEqual(Names.parseIP(Array("1:2:3:4:5:6:7:8".utf8))?.count, 16)
        for bad in ["1.2.3", "1.2.3.4.", "01.2.3.4", "256.1.1.1", "1:2:3:4:5:6:7", "1::2::3", ":::", "12345::", "1:2:3:4:5:6:7:8:9"] {
            XCTAssertNil(Names.parseIP(Array(bad.utf8)), bad)
        }
    }
}

private extension Array where Element == UInt8 {
    /// Replaces a DER length with a protobuf varint of `n`.
    func asVarint(_ n: Int) -> [UInt8] {
        var out: [UInt8] = []
        var v = n
        repeat {
            var byte = UInt8(v & 0x7F)
            v >>= 7
            if v != 0 { byte |= 0x80 }
            out.append(byte)
        } while v != 0
        return out
    }
}
