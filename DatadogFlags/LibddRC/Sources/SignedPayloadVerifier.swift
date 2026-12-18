/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

// PROTOTYPE: libdd-rc (Rust) signed payload verification for DatadogFlags.
// See DatadogFlags/LibddRC/README.md.

#if canImport(DDRCVerifyFFI)
import DDRCVerifyFFI
import Foundation

/// Why a payload was rejected. Each case maps to one `libdd_rc_error` value
/// in `fixtures/vectors.json` (see `libddRCError`).
public enum RejectKind: Equatable, Sendable {
    /// No cached certificate has a Subject Key Identifier equal to `cert_id`.
    case missingLeafCert
    /// The chain from the leaf to a trusted root has a missing link.
    case chainBuild
    /// The signature does not verify, or it is not valid ASN.1 DER.
    case signature
    /// The chain is not valid. `reason` is the libdd-rc `ChainVerifyError`
    /// variant, for example `CertExpired`.
    case chainVerify(reason: String)
    /// The `DetachedSignature` protobuf does not decode. Added by this wrapper.
    case invalidEnvelope
    /// `cert_id` does not have the length of a key identifier. Added by this
    /// wrapper.
    case invalidCertID
    /// A kind that this wrapper does not know. Keeps the raw libdd-rc name.
    case other(String)

    init(libddRCError raw: String) {
        switch raw {
        case "MissingLeafCert": self = .missingLeafCert
        case "ChainBuild": self = .chainBuild
        case "Signature": self = .signature
        case "InvalidEnvelope": self = .invalidEnvelope
        case "InvalidCertId": self = .invalidCertID
        case _ where raw.hasPrefix("ChainVerify:"):
            self = .chainVerify(reason: String(raw.dropFirst("ChainVerify:".count)))
        default: self = .other(raw)
        }
    }

    /// The libdd-rc error name, in the `vectors.json` format.
    public var libddRCError: String {
        switch self {
        case .missingLeafCert: return "MissingLeafCert"
        case .chainBuild: return "ChainBuild"
        case .signature: return "Signature"
        case .chainVerify(let reason): return "ChainVerify:\(reason)"
        case .invalidEnvelope: return "InvalidEnvelope"
        case .invalidCertID: return "InvalidCertId"
        case .other(let raw): return raw
        }
    }
}

/// The result of `SignedPayloadVerifier.verify`.
public enum VerifyResult: Equatable, Sendable {
    case accepted
    case rejected(kind: RejectKind, message: String)

    public var isAccepted: Bool { self == .accepted }
}

/// A configuration error. A verify call never throws: it returns `.rejected`.
public enum VerifierError: Error, Equatable, Sendable {
    case invalidConfiguration(String)
    case invalidCertificate(String)
}

/// Verifies payloads signed by the Remote Config X.509 PKI with libdd-rc
/// (`rc_x509_trust::TrustStore::verify`).
///
/// The instance is thread safe. Untrusted certificates stay in an in-memory
/// cache for the life of the instance.
public final class SignedPayloadVerifier: @unchecked Sendable {
    private let handle: OpaquePointer

    /// - Parameters:
    ///   - trustedRootsDER: 1 to 4 trusted root certificates, DER.
    ///   - endpointHostname: the DC pin, for example `config.datadoghq.com`.
    ///     The leaf must have a DNS SAN equal to this value.
    public init(trustedRootsDER: [Data], endpointHostname: String) throws {
        var err = [CChar](repeating: 0, count: 256)
        let host = Array(endpointHostname.utf8)
        let h: OpaquePointer? = withPointerList(trustedRootsDER) { ptrs, lens in
            host.withUnsafeBufferPointer { hb in
                ddrc_verifier_new(ptrs, lens, trustedRootsDER.count, hb.baseAddress, hb.count, &err, err.count)
            }
        }
        guard let h else { throw VerifierError.invalidConfiguration(String(cString: err)) }
        handle = h
    }

    deinit { ddrc_verifier_free(handle) }

    /// Adds untrusted certificates (leaves and intermediates, DER) to the
    /// cache. The call is atomic: if one certificate does not parse, it adds
    /// none and throws.
    public func addCertificates(_ certificatesDER: [Data]) throws {
        var err = [CChar](repeating: 0, count: 256)
        let rc = withPointerList(certificatesDER) { ptrs, lens in
            ddrc_verifier_add_certificates(handle, ptrs, lens, certificatesDER.count, &err, err.count)
        }
        if rc != DDRC_ACCEPTED { throw VerifierError.invalidCertificate(String(cString: err)) }
    }

    /// Verifies `payload` with a serialized
    /// `rc.x509.signature.v1.DetachedSignature` envelope.
    public func verify(payload: Data, detachedSignature: Data) -> VerifyResult {
        var kind = [CChar](repeating: 0, count: 128)
        var msg = [CChar](repeating: 0, count: 512)
        let rc = payload.withUnsafeBytes { p in
            detachedSignature.withUnsafeBytes { e in
                ddrc_verifier_verify(
                    handle,
                    p.bindMemory(to: UInt8.self).baseAddress, p.count,
                    e.bindMemory(to: UInt8.self).baseAddress, e.count,
                    &kind, kind.count, &msg, msg.count)
            }
        }
        switch rc {
        case DDRC_ACCEPTED: return .accepted
        case DDRC_REJECTED:
            return .rejected(kind: RejectKind(libddRCError: String(cString: kind)), message: String(cString: msg))
        default:
            return .rejected(kind: .other("FFI:\(rc)"), message: "libdd-rc FFI returned status \(rc)")
        }
    }

    /// Verifies `payload` with the two envelope fields as separate values.
    /// `certID` is the leaf Subject Key Identifier. `signature` is ASN.1 DER.
    public func verify(payload: Data, certID: Data, signature: Data) -> VerifyResult {
        verify(payload: payload, detachedSignature: Self.encodeEnvelope(certID: certID, signature: signature))
    }

    /// Encodes `DetachedSignature { bytes cert_id = 1; bytes signature = 2; }`.
    static func encodeEnvelope(certID: Data, signature: Data) -> Data {
        var out = Data()
        for (tag, value) in [(UInt8(0x0a), certID), (UInt8(0x12), signature)] {
            out.append(tag)
            var n = UInt64(value.count)
            repeat {
                let low = UInt8(n & 0x7f)
                n >>= 7
                out.append(n == 0 ? low : low | 0x80)
            } while n != 0
            out.append(value)
        }
        return out
    }
}

/// Calls `body` with C arrays of pointers and lengths for `items`. All items
/// are copied into one buffer, so the pointers stay valid during `body`.
private func withPointerList<R>(
    _ items: [Data],
    _ body: (UnsafePointer<UnsafePointer<UInt8>?>, UnsafePointer<Int>) -> R
) -> R {
    var flat = [UInt8]()
    flat.reserveCapacity(items.reduce(0) { $0 + $1.count })
    var offsets = [Int]()
    for item in items {
        offsets.append(flat.count)
        flat.append(contentsOf: item)
    }
    let lens = items.map(\.count)
    return flat.withUnsafeBufferPointer { buf in
        // A non-NULL base, also for empty input.
        let base = buf.baseAddress ?? UnsafePointer(bitPattern: 1)!
        let ptrs: [UnsafePointer<UInt8>?] = offsets.map { base + $0 }
        return ptrs.withUnsafeBufferPointer { p in
            lens.withUnsafeBufferPointer { l in body(p.baseAddress!, l.baseAddress!) }
        }
    }
}
#endif
