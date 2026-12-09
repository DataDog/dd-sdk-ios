/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import Security
@testable import DatadogFlags

/// Object identifiers, as DER content bytes.
enum OID {
    static let subjectKeyIdentifier: [UInt8] = [0x55, 0x1D, 0x0E]
    static let keyUsage: [UInt8] = [0x55, 0x1D, 0x0F]
    static let subjectAltName: [UInt8] = [0x55, 0x1D, 0x11]
    static let basicConstraints: [UInt8] = [0x55, 0x1D, 0x13]
    static let nameConstraints: [UInt8] = [0x55, 0x1D, 0x1E]
    static let authorityKeyIdentifier: [UInt8] = [0x55, 0x1D, 0x23]
    static let extendedKeyUsage: [UInt8] = [0x55, 0x1D, 0x25]
    /// id-kp-codeSigning, 1.3.6.1.5.5.7.3.3.
    static let codeSigning: [UInt8] = [0x2B, 0x06, 0x01, 0x05, 0x05, 0x07, 0x03, 0x03]
}

/// A small DER encoder and certificate builder for synthetic test chains.
/// The keys are ephemeral P-256 keys made with `SecKeyCreateRandomKey`.
enum DEREncode {
    static func length(_ n: Int) -> [UInt8] {
        if n < 0x80 { return [UInt8(n)] }
        var bytes: [UInt8] = []
        var v = n
        while v > 0 { bytes.insert(UInt8(v & 0xFF), at: 0); v >>= 8 }
        return [0x80 | UInt8(bytes.count)] + bytes
    }

    static func tlv(_ tag: UInt8, _ content: [UInt8]) -> [UInt8] { [tag] + length(content.count) + content }
    static func sequence(_ parts: [UInt8]...) -> [UInt8] { tlv(0x30, parts.flatMap { $0 }) }
    static func sequence(_ parts: [[UInt8]]) -> [UInt8] { tlv(0x30, parts.flatMap { $0 }) }
    static func oid(_ content: [UInt8]) -> [UInt8] { tlv(0x06, content) }
    static func octetString(_ content: [UInt8]) -> [UInt8] { tlv(0x04, content) }
    static func bitString(_ content: [UInt8]) -> [UInt8] { tlv(0x03, [0] + content) }
    static func boolean(_ v: Bool) -> [UInt8] { tlv(0x01, [v ? 0xFF : 0x00]) }

    static func integer(_ v: Int) -> [UInt8] {
        var bytes: [UInt8] = []
        var n = v
        repeat { bytes.insert(UInt8(n & 0xFF), at: 0); n >>= 8 } while n > 0
        if bytes[0] & 0x80 != 0 { bytes.insert(0, at: 0) }
        return tlv(0x02, bytes)
    }

    static func generalizedTime(_ unix: Int64) -> [UInt8] {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyyMMddHHmmss'Z'"
        return tlv(0x18, Array(f.string(from: Date(timeIntervalSince1970: TimeInterval(unix))).utf8))
    }

    static func name(_ commonName: String) -> [UInt8] {
        let atv = sequence(oid([0x55, 0x04, 0x03]), tlv(0x0C, Array(commonName.utf8)))
        return sequence(tlv(0x31, atv))
    }

    static func ext(_ oid: [UInt8], critical: Bool = false, _ value: [UInt8]) -> [UInt8] {
        sequence(DEREncode.oid(oid), critical ? boolean(true) : [], octetString(value))
    }
}

struct TestKey {
    let privateKey: SecKey
    let spki: [UInt8]

    init() {
        let attributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeySizeInBits: 256,
            kSecAttrIsPermanent: false,
        ]
        var error: Unmanaged<CFError>?
        privateKey = SecKeyCreateRandomKey(attributes as CFDictionary, &error)!
        let point = SecKeyCopyExternalRepresentation(SecKeyCopyPublicKey(privateKey)!, &error)! as Data
        spki = DEREncode.sequence(
            DEREncode.sequence(
                DEREncode.oid([0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01]),
                DEREncode.oid([0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x03, 0x01, 0x07])
            ),
            DEREncode.bitString([UInt8](point))
        )
    }

    func sign(_ message: [UInt8]) -> [UInt8] {
        var error: Unmanaged<CFError>?
        let signature = SecKeyCreateSignature(privateKey, .ecdsaSignatureMessageX962SHA256, Data(message) as CFData, &error)!
        return [UInt8](signature as Data)
    }
}

/// A certificate and its key. `der` is set by `build`.
struct TestCert {
    let name: String
    let key: TestKey
    let ski: [UInt8]
    let der: [UInt8]
}

struct CertSpec {
    static let validFrom: Int64 = 1_735_689_600 // 2025-01-01
    static let validTo: Int64 = 2_019_686_400 // 2034-01-01

    var commonName: String
    var issuerName: String? // nil = use the issuer's name
    var notBefore = validFrom
    var notAfter = validTo
    /// nil = no basicConstraints extension.
    var isCA: Bool? = false
    var pathLen: Int?
    var ski: [UInt8]?
    var aki: [UInt8]?? = .none // .none = issuer SKI; .some(nil) = no AKI
    var eku: [[UInt8]]?
    var dnsNames: [String]? = nil
    var permittedDNS: [String]?
    var excludedDNS: [String]?
    var extraExtensions: [[UInt8]] = []
    var key: TestKey?

    static func ca(_ name: String, pathLen: Int? = nil) -> CertSpec {
        var s = CertSpec(commonName: name)
        s.isCA = true
        s.pathLen = pathLen
        return s
    }

    static func leaf(_ name: String, dns: [String] = ["config.datadoghq.com"]) -> CertSpec {
        var s = CertSpec(commonName: name)
        s.eku = [OID.codeSigning]
        s.dnsNames = dns
        return s
    }
}

enum TestPKI {
    static let ecdsaWithSHA256 = DEREncode.sequence(DEREncode.oid([0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x04, 0x03, 0x02]))

    static func randomSKI() -> [UInt8] { (0..<20).map { _ in UInt8.random(in: 0...255) } }

    /// Builds a certificate. With `issuer: nil` it is self-signed.
    static func build(_ spec: CertSpec, issuer: TestCert?, signer: TestKey? = nil) -> TestCert {
        let key = spec.key ?? TestKey()
        let ski = spec.ski ?? randomSKI()
        let issuerName = spec.issuerName ?? issuer?.name ?? spec.commonName
        let aki: [UInt8]?
        switch spec.aki {
        case .none: aki = issuer?.ski ?? ski
        case .some(let v): aki = v
        }

        var exts: [[UInt8]] = []
        exts.append(DEREncode.ext(OID.subjectKeyIdentifier, DEREncode.octetString(ski)))
        if let aki { exts.append(DEREncode.ext(OID.authorityKeyIdentifier, DEREncode.sequence(DEREncode.tlv(0x80, aki)))) }
        if let isCA = spec.isCA {
            var bc: [[UInt8]] = []
            if isCA { bc.append(DEREncode.boolean(true)) }
            if let p = spec.pathLen { bc.append(DEREncode.integer(p)) }
            exts.append(DEREncode.ext(OID.basicConstraints, critical: true, DEREncode.sequence(bc)))
        }
        exts.append(DEREncode.ext(OID.keyUsage, critical: true,
                                  DEREncode.tlv(0x03, spec.isCA == true ? [0x01, 0x06] : [0x07, 0x80])))
        if let eku = spec.eku { exts.append(DEREncode.ext(OID.extendedKeyUsage, DEREncode.sequence(eku.map(DEREncode.oid)))) }
        if let dns = spec.dnsNames {
            exts.append(DEREncode.ext(OID.subjectAltName, DEREncode.sequence(dns.map { DEREncode.tlv(0x82, Array($0.utf8)) })))
        }
        if spec.permittedDNS != nil || spec.excludedDNS != nil {
            func subtrees(_ tag: UInt8, _ names: [String]?) -> [UInt8] {
                guard let names else { return [] }
                return DEREncode.tlv(tag, names.flatMap { DEREncode.sequence(DEREncode.tlv(0x82, Array($0.utf8))) })
            }
            exts.append(DEREncode.ext(OID.nameConstraints, critical: true,
                                      DEREncode.sequence(subtrees(0xA0, spec.permittedDNS), subtrees(0xA1, spec.excludedDNS))))
        }
        exts += spec.extraExtensions

        let tbs = DEREncode.sequence(
            DEREncode.tlv(0xA0, DEREncode.integer(2)),
            DEREncode.integer(Int.random(in: 1...Int(Int32.max))),
            ecdsaWithSHA256,
            DEREncode.name(issuerName),
            DEREncode.sequence(DEREncode.generalizedTime(spec.notBefore), DEREncode.generalizedTime(spec.notAfter)),
            DEREncode.name(spec.commonName),
            key.spki,
            DEREncode.tlv(0xA3, DEREncode.sequence(exts))
        )
        let signingKey = signer ?? issuer?.key ?? key
        let der = DEREncode.sequence(tbs, ecdsaWithSHA256, DEREncode.bitString(signingKey.sign(tbs)))
        return TestCert(name: spec.commonName, key: key, ski: ski, der: der)
    }

    /// Signs `payload` with `leaf` and returns a serialized `DetachedSignature`.
    static func envelope(for leaf: TestCert, payload: [UInt8]) -> Data {
        let signature = leaf.key.sign(payload)
        return Data(DEREncode.tlv(0x0A, leaf.ski) + DEREncode.tlv(0x12, signature))
    }
}

/// A synthetic chain: root -> intermediates -> leaf.
struct TestChain {
    let root: TestCert
    let intermediates: [TestCert]
    let leaf: TestCert
    let payload: [UInt8] = Array("{\"flags\":{}}".utf8)

    var allUntrusted: [Data] { (intermediates + [leaf]).map { Data($0.der) } }

    /// root -> one intermediate (name constraint datadoghq.com) -> leaf.
    static func standard(
        root rootSpec: CertSpec = .ca("Synthetic Root"),
        intermediate intermediateSpec: CertSpec? = nil,
        leaf leafSpec: CertSpec = .leaf("Synthetic Leaf")
    ) -> TestChain {
        let root = TestPKI.build(rootSpec, issuer: nil)
        var ispec = intermediateSpec ?? .ca("Synthetic Intermediate", pathLen: 0)
        if intermediateSpec == nil { ispec.permittedDNS = ["datadoghq.com"] }
        let intermediate = TestPKI.build(ispec, issuer: root)
        let leaf = TestPKI.build(leafSpec, issuer: intermediate)
        return TestChain(root: root, intermediates: [intermediate], leaf: leaf)
    }

    func verifier(
        hostname: String = "config.datadoghq.com",
        time: Date = Fixtures.verificationTime,
        extra: [Data] = []
    ) throws -> SignedPayloadVerifier {
        let v = try SignedPayloadVerifier(
            trustedRootsDER: [Data(root.der)],
            endpointHostname: hostname,
            clock: { time }
        )
        v.addCertificates(allUntrusted + extra)
        return v
    }

    func verify(_ v: SignedPayloadVerifier) -> VerifyResult {
        v.verify(payload: Data(payload), detachedSignature: TestPKI.envelope(for: leaf, payload: payload))
    }

    /// SecTrust alone on this chain.
    func secTrust(extraIntermediates: [[UInt8]] = [], time: Date = Fixtures.verificationTime) -> PlatformTrust.Result {
        PlatformTrust.evaluate(leaf: leaf.der, intermediates: intermediates.map(\.der) + extraIntermediates,
                               anchors: [root.der], date: time)
    }
}
