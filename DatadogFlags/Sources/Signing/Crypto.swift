/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import Security

/// ECDSA verification with Security.framework.
///
/// The verifier supports only the algorithms that the RC PKI uses:
/// ECDSA on P-256 or P-384, with SHA-256 or SHA-384.
enum ECDSA {
    enum Curve {
        case p256, p384

        var bits: Int { self == .p256 ? 256 : 384 }
        /// The size of an uncompressed X9.63 point (0x04 || X || Y).
        var pointSize: Int { self == .p256 ? 65 : 97 }
        var scalarSize: Int { self == .p256 ? 32 : 48 }
    }

    enum Hash { case sha256, sha384 }

    enum Failure: Error {
        /// The key or the algorithm is not supported.
        case unsupported(String)
        /// The signature does not verify, or it is not a DER ECDSA value.
        case invalid(String)
    }

    // id-ecPublicKey (1.2.840.10045.2.1).
    private static let ecPublicKey: [UInt8] = [0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01]
    // prime256v1 (1.2.840.10045.3.1.7) and secp384r1 (1.3.132.0.34).
    private static let p256: [UInt8] = [0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x03, 0x01, 0x07]
    private static let p384: [UInt8] = [0x2B, 0x81, 0x04, 0x00, 0x22]

    // Full AlgorithmIdentifier encodings. ECDSA has no parameters (RFC 5758 section 3.2).
    private static let ecdsaWithSHA256: [UInt8] = [0x30, 0x0A, 0x06, 0x08, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x04, 0x03, 0x02]
    private static let ecdsaWithSHA384: [UInt8] = [0x30, 0x0A, 0x06, 0x08, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x04, 0x03, 0x03]

    static func hash(forAlgorithmIdentifier algorithm: [UInt8]) throws -> Hash {
        switch algorithm {
        case ecdsaWithSHA256: return .sha256
        case ecdsaWithSHA384: return .sha384
        default: throw Failure.unsupported("certificate signature algorithm is not supported")
        }
    }

    /// Parses an EC SubjectPublicKeyInfo and returns the curve and the X9.63 point.
    static func publicKey(fromSPKI spki: [UInt8]) throws -> (Curve, [UInt8]) {
        do {
            var outer = DERReader(bytes: spki)
            var info = try outer.read(tag: DERTag.sequence).reader()
            try outer.expectEnd()
            var algorithm = try info.read(tag: DERTag.sequence).reader()
            let key = try info.read(tag: DERTag.bitString)
            try info.expectEnd()

            guard Array(try algorithm.read(tag: DERTag.oid).value) == ecPublicKey else {
                throw Failure.unsupported("public key is not an EC key")
            }
            let curveOID = Array(try algorithm.read(tag: DERTag.oid).value)
            try algorithm.expectEnd()
            let curve: Curve
            switch curveOID {
            case p256: curve = .p256
            case p384: curve = .p384
            default: throw Failure.unsupported("EC curve is not supported")
            }
            let point = Array(try key.bitStringBytes())
            guard point.count == curve.pointSize, point.first == 0x04 else {
                throw Failure.unsupported("EC point is not an uncompressed point")
            }
            return (curve, point)
        } catch let error as DERError {
            throw Failure.unsupported("bad public key: \(error)")
        }
    }

    /// Checks that `signature` is a strict DER Ecdsa-Sig-Value (RFC 3279 section 2.2.3):
    /// one SEQUENCE of two minimal, positive INTEGERs, with no trailing data.
    static func checkSignatureEncoding(_ signature: [UInt8], curve: Curve) throws {
        do {
            var outer = DERReader(bytes: signature)
            var value = try outer.read(tag: DERTag.sequence).reader()
            try outer.expectEnd()
            for _ in 0..<2 {
                let n = try value.read(tag: DERTag.integer).unsignedIntegerBytes()
                guard n.contains(where: { $0 != 0 }) else { throw DERError("zero INTEGER") }
                guard n.count <= curve.scalarSize else { throw DERError("INTEGER is too large") }
            }
            try value.expectEnd()
        } catch let error as DERError {
            throw Failure.invalid("signature is not a DER ECDSA value: \(error)")
        }
    }

    static func verify(signature: [UInt8], message: [UInt8], spki: [UInt8], hash: Hash) throws {
        let (curve, point) = try publicKey(fromSPKI: spki)
        try checkSignatureEncoding(signature, curve: curve)

        let attributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeyClass: kSecAttrKeyClassPublic,
            kSecAttrKeySizeInBits: curve.bits,
        ]
        var error: Unmanaged<CFError>?
        guard let key = SecKeyCreateWithData(Data(point) as CFData, attributes as CFDictionary, &error) else {
            throw Failure.unsupported("cannot load EC public key")
        }
        let algorithm: SecKeyAlgorithm = hash == .sha256
            ? .ecdsaSignatureMessageX962SHA256
            : .ecdsaSignatureMessageX962SHA384
        guard SecKeyIsAlgorithmSupported(key, .verify, algorithm) else {
            throw Failure.unsupported("SecKey does not support the algorithm")
        }
        guard SecKeyVerifySignature(key, algorithm, Data(message) as CFData, Data(signature) as CFData, &error) else {
            throw Failure.invalid("signature does not verify")
        }
    }
}
