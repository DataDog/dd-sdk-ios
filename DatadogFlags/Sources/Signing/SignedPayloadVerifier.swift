/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation

/// Why the verifier rejected a payload. The cases are the libdd-rc
/// `VerificationError` and `ChainVerifyError` kinds (see `libddRcError`).
internal enum RejectKind: Error, Equatable, Sendable {
    /// The envelope does not decode, the signature is empty or longer than 120
    /// bytes, or `cert_id` is not 16 to 64 bytes (libdd-rc `Envelope:*`).
    case malformedEnvelope
    case missingLeafCert
    case chainBuild
    case signature
    // ChainVerify kinds.
    case certMalformed
    case certSignatureInvalid
    case signerIsCa
    case intermediateNotCa
    case certExpired
    case certFutureValidity
    case leafNameMismatch
    case chainNameConstraint
    case pathLen
    case requiredEKU
    case chainBuildingMismatch
    case unsupported
    case chainWalkLimits

    /// The libdd-rc error kind, in the format of `libdd_rc_error` in the vectors.
    var libddRcError: String {
        switch self {
        case .malformedEnvelope: return "Envelope"
        case .missingLeafCert: return "MissingLeafCert"
        case .chainBuild: return "ChainBuild"
        case .signature: return "Signature"
        case .certMalformed: return "ChainVerify:CertMalformed"
        case .certSignatureInvalid: return "ChainVerify:CertSignatureInvalid"
        case .signerIsCa: return "ChainVerify:SignerIsCa"
        case .intermediateNotCa: return "ChainVerify:IntermediateNotCa"
        case .certExpired: return "ChainVerify:CertExpired"
        case .certFutureValidity: return "ChainVerify:CertFutureValidity"
        case .leafNameMismatch: return "ChainVerify:LeafNameMismatch"
        case .chainNameConstraint: return "ChainVerify:ChainNameConstraint"
        case .pathLen: return "ChainVerify:PathLen"
        case .requiredEKU: return "ChainVerify:RequiredEKU"
        case .chainBuildingMismatch: return "ChainVerify:ChainBuildingMismatch"
        case .unsupported: return "ChainVerify:Unsupported"
        case .chainWalkLimits: return "ChainVerify:ChainWalkLimits"
        }
    }
}

internal enum VerifyResult: Equatable, Sendable {
    case accepted
    case rejected(kind: RejectKind, message: String)

    var isAccepted: Bool { self == .accepted }
}

/// The errors of the libdd-rc `TrustStore` and `EndpointHostname` constructors.
internal enum VerifierConfigurationError: Error, Equatable {
    /// libdd-rc cannot load this root (`Setup:RootRejected`).
    case invalidRootCertificate(index: Int)
    /// The hostname is not a DNS name or an IP address (`Setup:Hostname`).
    case invalidEndpointHostname

    var libddRcError: String {
        switch self {
        case .invalidRootCertificate: return "Setup:RootRejected"
        case .invalidEndpointHostname: return "Setup:Hostname"
        }
    }
}

/// Verifies signed FFE payloads with the libdd-rc `TrustStore::verify` contract.
///
/// The verifier is thread safe.
internal final class SignedPayloadVerifier: @unchecked Sendable {
    /// libdd-rc `Signature` maximum length.
    static let maxSignatureLength = 120
    /// The cache keeps at most this number of untrusted certificates. When it is
    /// full, it removes the oldest certificate.
    static let maxCachedCertificates = 256

    private let roots: [Certificate]
    private let hostname: [UInt8]
    private let hostIP: [UInt8]?
    private let clock: @Sendable () -> Date

    private let lock = NSLock()
    private var cache: [Certificate] = []

    /// - Parameters:
    ///   - trustedRootsDER: The DER roots. Each root must load as in libdd-rc.
    ///   - endpointHostname: The DC pin, for example `config.datadoghq.com`.
    ///   - clock: The verification time. Tests use a fixed time.
    @_optimize(size)
    init(
        trustedRootsDER: [Data],
        endpointHostname: String,
        clock: @escaping @Sendable () -> Date = { Date() }
    ) throws {
        var parsed: [Certificate] = []
        for (index, der) in trustedRootsDER.enumerated() {
            guard let root = try? Certificate(der: [UInt8](der)) else {
                throw VerifierConfigurationError.invalidRootCertificate(index: index)
            }
            parsed.append(root)
        }
        let host = Array(endpointHostname.utf8)
        hostIP = Names.parseIP(host)
        if hostIP == nil && !Names.isValid(host, Tlv.whole(host), .reference, wildcards: false) {
            throw VerifierConfigurationError.invalidEndpointHostname
        }
        roots = parsed
        hostname = host
        self.clock = clock
    }

    /// Adds untrusted certificates (DER) to the cache. A certificate that libdd-rc
    /// cannot load is skipped. For a duplicate SKI, the last certificate wins.
    ///
    /// - Returns: The number of certificates that were added.
    @discardableResult
    @_optimize(size)
    func addCertificates(_ certificatesDER: [Data]) -> Int {
        var loaded: [Certificate] = []
        for der in certificatesDER {
            if let cert = try? Certificate(der: [UInt8](der)) { loaded.append(cert) }
        }
        lock.lock()
        defer { lock.unlock() }
        cache.append(contentsOf: loaded)
        if cache.count > SignedPayloadVerifier.maxCachedCertificates {
            cache.removeFirst(cache.count - SignedPayloadVerifier.maxCachedCertificates)
        }
        return loaded.count
    }

    /// Verifies `payload` with a serialized `rc.x509.signature.v1.DetachedSignature`.
    @_optimize(size)
    func verify(payload: Data, detachedSignature: Data) -> VerifyResult {
        guard let envelope = DetachedSignature(protobuf: [UInt8](detachedSignature)) else {
            return .rejected(kind: .malformedEnvelope, message: "DetachedSignature does not decode")
        }
        return verify(payload: [UInt8](payload), certID: envelope.certID, signature: envelope.signature)
    }

    /// Verifies `payload` with a `cert_id` and a DER ECDSA signature.
    @_optimize(size)
    func verify(payload: Data, certID: Data, signature: Data) -> VerifyResult {
        verify(payload: [UInt8](payload), certID: [UInt8](certID), signature: [UInt8](signature))
    }

    @_optimize(size)
    func verify(payload: [UInt8], certID: [UInt8], signature: [UInt8]) -> VerifyResult {
        // libdd-rc `Active::handle_dispatch` order.
        if signature.isEmpty || signature.count > SignedPayloadVerifier.maxSignatureLength {
            return .rejected(kind: .malformedEnvelope, message: "signature is empty or longer than 120 bytes")
        }
        if certID.count < 16 || certID.count > 64 {
            return .rejected(kind: .malformedEnvelope, message: "cert_id is not 16 to 64 bytes")
        }
        lock.lock()
        let certs = cache
        lock.unlock()
        let seconds = clock().timeIntervalSince1970.rounded(.down)
        let now = seconds >= 9.2e18 ? Int64.max : seconds <= -9.2e18 ? Int64.min : Int64(seconds)
        do {
            try ChainVerifier.verify(
                roots: roots,
                certs: certs,
                hostname: hostname,
                hostIP: hostIP,
                now: now,
                payload: payload,
                certID: certID,
                signature: signature
            )
            return .accepted
        } catch {
            return .rejected(kind: error, message: error.libddRcError)
        }
    }
}
