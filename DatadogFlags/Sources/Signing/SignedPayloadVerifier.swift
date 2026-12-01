/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation

/// Why the verifier rejected a payload. The cases follow the libdd-rc
/// `VerificationError` and `ChainVerifyError` variants.
internal enum RejectKind: String, Equatable, Sendable, CaseIterable {
    /// The `DetachedSignature` bytes are not a valid protobuf message, or
    /// `cert_id` is not 16 to 64 bytes. libdd-rc rejects these before `TrustStore::verify`.
    case malformedEnvelope
    /// No cached certificate has a Subject Key Identifier equal to `cert_id`.
    case missingLeafCert
    /// The AKI to SKI walk does not reach a trusted root, or it is longer than 6 intermediates.
    case chainBuild
    /// The payload signature is not valid for the leaf key.
    case signature

    // ChainVerify variants.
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

    /// `SecTrust` rejected a chain that the explicit checks accepted.
    /// libdd-rc has no equivalent. No vector gets this result.
    case platformTrust
}

internal enum VerifyResult: Equatable, Sendable {
    case accepted
    case rejected(kind: RejectKind, message: String)

    var isAccepted: Bool { self == .accepted }
}

internal enum VerifierConfigurationError: Error, Equatable {
    case invalidRootCertificate(index: Int, reason: String)
    case invalidEndpointHostname
    case noTrustedRoots
}

/// Verifies signed FFE payloads with the libdd-rc `TrustStore::verify` contract.
///
/// The verifier is thread safe.
internal final class SignedPayloadVerifier: @unchecked Sendable {
    /// libdd-rc `MAX_INTERMEDIATES`.
    static let maxIntermediates = 6
    /// libdd-rc `Signature` `MAX_LEN`.
    static let maxSignatureLength = 120
    /// The cache keeps at most this number of untrusted certificates. When it is
    /// full, it removes the oldest certificate.
    static let maxCachedCertificates = 256

    private let roots: [X509Certificate]
    private let endpointHostname: [UInt8]
    private let clock: @Sendable () -> Date
    private let usePlatformTrust: Bool

    private let lock = NSLock()
    private var cache: [[UInt8]: X509Certificate] = [:]
    private var cacheOrder: [[UInt8]] = []

    /// - Parameters:
    ///   - trustedRootsDER: The DER roots. Each root must parse and have an SKI.
    ///   - endpointHostname: The DC pin, for example `config.datadoghq.com`.
    ///   - clock: The verification time. Tests use a fixed time.
    convenience init(
        trustedRootsDER: [Data],
        endpointHostname: String,
        clock: @escaping @Sendable () -> Date = { Date() }
    ) throws {
        try self.init(trustedRootsDER: trustedRootsDER, endpointHostname: endpointHostname, clock: clock, usePlatformTrust: true)
    }

    /// `usePlatformTrust: false` turns off the `SecTrust` gate. Only tests use it.
    init(
        trustedRootsDER: [Data],
        endpointHostname: String,
        clock: @escaping @Sendable () -> Date,
        usePlatformTrust: Bool
    ) throws {
        guard !trustedRootsDER.isEmpty else { throw VerifierConfigurationError.noTrustedRoots }
        var parsed: [X509Certificate] = []
        for (index, der) in trustedRootsDER.enumerated() {
            do {
                parsed.append(try X509Certificate(der: [UInt8](der)))
            } catch {
                throw VerifierConfigurationError.invalidRootCertificate(index: index, reason: "\(error)")
            }
        }
        let host = Array(endpointHostname.utf8)
        guard Names.isValidDNSName(host, role: .reference) else {
            throw VerifierConfigurationError.invalidEndpointHostname
        }
        roots = parsed
        self.endpointHostname = host
        self.clock = clock
        self.usePlatformTrust = usePlatformTrust
    }

    /// Adds untrusted certificates (DER) to the cache. Certificates that do not
    /// parse are skipped, as libdd-rc does.
    ///
    /// - Returns: The number of certificates that were added.
    @discardableResult
    func addCertificates(_ certificatesDER: [Data]) -> Int {
        let parsed = certificatesDER.compactMap { try? X509Certificate(der: [UInt8]($0)) }
        lock.lock()
        defer { lock.unlock() }
        for cert in parsed {
            let key = cert.subjectKeyIdentifier
            if cache.updateValue(cert, forKey: key) == nil {
                cacheOrder.append(key)
            }
            if cacheOrder.count > SignedPayloadVerifier.maxCachedCertificates {
                cache.removeValue(forKey: cacheOrder.removeFirst())
            }
        }
        return parsed.count
    }

    /// Verifies `payload` with a serialized `rc.x509.signature.v1.DetachedSignature`.
    func verify(payload: Data, detachedSignature: Data) -> VerifyResult {
        let envelope: DetachedSignature
        do {
            envelope = try DetachedSignature(protobuf: [UInt8](detachedSignature))
        } catch {
            return .rejected(kind: .malformedEnvelope, message: "cannot decode DetachedSignature: \(error)")
        }
        return verify(payload: [UInt8](payload), certID: envelope.certID, signature: envelope.signature)
    }

    /// Verifies `payload` with a `cert_id` and a DER ECDSA signature.
    func verify(payload: Data, certID: Data, signature: Data) -> VerifyResult {
        verify(payload: [UInt8](payload), certID: [UInt8](certID), signature: [UInt8](signature))
    }

    func verify(payload: [UInt8], certID: [UInt8], signature: [UInt8]) -> VerifyResult {
        guard X509Certificate.keyIdentifierLengths.contains(certID.count) else {
            return .rejected(kind: .malformedEnvelope, message: "cert_id has \(certID.count) bytes, expected 16 to 64")
        }
        guard signature.count <= SignedPayloadVerifier.maxSignatureLength else {
            return .rejected(kind: .signature, message: "signature is longer than \(SignedPayloadVerifier.maxSignatureLength) bytes")
        }

        // Rule 1: the leaf comes from the untrusted cache, by SKI.
        lock.lock()
        let snapshot = cache
        lock.unlock()
        guard let leaf = snapshot[certID] else {
            return .rejected(kind: .missingLeafCert, message: "no certificate has SKI \(hex(certID))")
        }

        // Rule 2: AKI to SKI walk, as libdd-rc `build_unverified_chain_for`.
        var intermediates: [X509Certificate] = []
        var nextID = leaf.authorityKeyIdentifier
        var root: X509Certificate?
        while true {
            if let match = roots.first(where: { $0.subjectKeyIdentifier == nextID }) {
                root = match
                break
            }
            guard intermediates.count < SignedPayloadVerifier.maxIntermediates else {
                return .rejected(kind: .chainBuild, message: "chain has more than \(SignedPayloadVerifier.maxIntermediates) intermediates")
            }
            guard let issuer = snapshot[nextID] else {
                return .rejected(kind: .chainBuild, message: "no certificate has SKI \(hex(nextID))")
            }
            intermediates.append(issuer)
            nextID = issuer.authorityKeyIdentifier
        }
        guard let root else { return .rejected(kind: .chainBuild, message: "no root") }

        // Rules 3, 4 and 5.
        let now = Int64(clock().timeIntervalSince1970.rounded(.down))
        if let failure = ChainVerifier.verify(leaf: leaf, intermediates: intermediates, root: root, time: now, hostname: endpointHostname) {
            return .rejected(kind: failure.kind, message: failure.message)
        }

        if usePlatformTrust {
            let result = PlatformTrust.evaluate(
                leaf: leaf.der,
                intermediates: intermediates.map(\.der),
                anchors: [root.der],
                date: clock()
            )
            guard result.trusted else { return .rejected(kind: .platformTrust, message: result.message) }
        }

        // Rule 6: ECDSA P-256 with SHA-256 over the payload, with the leaf key.
        do {
            let (curve, _) = try ECDSA.publicKey(fromSPKI: leaf.subjectPublicKeyInfo)
            guard curve == .p256 else {
                return .rejected(kind: .signature, message: "leaf key is not P-256")
            }
            try ECDSA.verify(signature: signature, message: payload, spki: leaf.subjectPublicKeyInfo, hash: .sha256)
        } catch {
            return .rejected(kind: .signature, message: "payload signature: \(error)")
        }
        return .accepted
    }

    private func hex(_ bytes: [UInt8]) -> String {
        let digits = Array("0123456789abcdef".utf8)
        return String(decoding: bytes.flatMap { [digits[Int($0 >> 4)], digits[Int($0 & 0xF)]] }, as: UTF8.self)
    }
}
