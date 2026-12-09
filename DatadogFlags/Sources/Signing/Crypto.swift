/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import CryptoKit
import Foundation

/// ECDSA P-256 with SHA-256, with CryptoKit.
///
/// The verifier selects only this algorithm, for certificate signatures and
/// for the payload. The RC PKI uses only P-256. A certificate signature with
/// another algorithm is `unsupported`.
enum P256Verify {
    /// - Parameters:
    ///   - key: an uncompressed SEC1 point (the subjectPublicKey bits).
    ///   - signature: an ASN.1 DER `Ecdsa-Sig-Value`.
    /// - Returns: false for a bad key, a bad signature encoding or a bad signature.
    @_optimize(size)
    static func verify(_ kb: [UInt8], _ key: Tlv, _ mb: [UInt8], _ message: Tlv, _ sb: [UInt8], _ signature: Tlv) -> Bool {
        guard let publicKey = try? P256.Signing.PublicKey(x963Representation: data(kb, key)),
              let parsed = try? P256.Signing.ECDSASignature(derRepresentation: data(sb, signature))
        else { return false }
        return publicKey.isValidSignature(parsed, for: data(mb, message))
    }

    /// The bytes of a range. `Data(bytes:count:)` is not generic, so this
    /// adds no specialized code.
    @_optimize(size)
    static func data(_ b: [UInt8], _ t: Tlv) -> Data {
        b.withUnsafeBufferPointer { p in
            guard let base = p.baseAddress, t.count > 0 else { return Data() }
            return Data(bytes: base + t.lo, count: t.count)
        }
    }
}
