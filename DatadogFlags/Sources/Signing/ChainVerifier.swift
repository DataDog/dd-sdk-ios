/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation

/// The explicit chain checks (contract rules 3, 4 and 5). The order follows
/// rustls-webpki 0.103 `verify_for_usage` and libdd-rc `verify_chain`:
/// 1. For each certificate from the leaf up: validity, basic constraints, EKU.
/// 2. Issuer and subject names chain.
/// 3. Certificate signatures, from the root down.
/// 4. Name constraints of the root and of each intermediate.
/// 5. The DC pin.
///
/// As in webpki, the root is a trust anchor: its validity, basic constraints
/// and EKU are not checked. Its name constraints are applied.
enum ChainVerifier {
    struct Failure {
        let kind: RejectKind
        let message: String
    }

    static func verify(
        leaf: X509Certificate,
        intermediates: [X509Certificate],
        root: X509Certificate,
        time: Int64,
        hostname: [UInt8]
    ) -> Failure? {
        // Bottom-up order: leaf, then the intermediates.
        let path = [leaf] + intermediates

        for (index, cert) in path.enumerated() {
            if let oid = cert.unsupportedCriticalExtension {
                return Failure(kind: .unsupported, message: "unsupported critical extension \(oid)")
            }

            // Validity window.
            guard cert.notBefore <= cert.notAfter else {
                return Failure(kind: .certMalformed, message: "notBefore is after notAfter")
            }
            if time < cert.notBefore {
                return Failure(kind: .certFutureValidity, message: "certificate \(index) is not valid until \(cert.notBefore)")
            }
            if time > cert.notAfter {
                return Failure(kind: .certExpired, message: "certificate \(index) expired at \(cert.notAfter)")
            }

            // Basic constraints. A missing extension means CA:FALSE.
            let isCA = cert.basicConstraints?.isCA ?? false
            if index == 0 {
                if isCA { return Failure(kind: .signerIsCa, message: "leaf has CA:TRUE") }
            } else {
                if !isCA { return Failure(kind: .intermediateNotCa, message: "intermediate \(index) does not have CA:TRUE") }
                // The number of CA certificates below this one (webpki `sub_ca_count`).
                let subCACount = index - 1
                if let limit = cert.basicConstraints?.pathLenConstraint, subCACount > limit {
                    return Failure(kind: .pathLen, message: "intermediate \(index) pathLenConstraint \(limit) is exceeded")
                }
            }

            // EKU is required only if present. webpki checks every non-root certificate.
            if let eku = cert.extendedKeyUsage {
                if eku.isEmpty { return Failure(kind: .certMalformed, message: "empty EKU extension") }
                if !eku.contains(OID.codeSigning) {
                    return Failure(kind: .requiredEKU, message: "certificate \(index) EKU does not include codeSigning")
                }
            }
        }

        // Name chaining. Each issuer field must be equal, byte for byte, to the subject of the next certificate.
        let issuers = intermediates + [root]
        for (cert, issuer) in zip(path, issuers) where cert.issuer != issuer.subject {
            return Failure(kind: .chainBuildingMismatch, message: "AKI/SKI chain does not match the issuer and subject names")
        }

        // Certificate signatures, from the root down.
        for (cert, issuer) in zip(path, issuers).reversed() {
            do {
                let hash = try ECDSA.hash(forAlgorithmIdentifier: cert.signatureAlgorithm)
                try ECDSA.verify(signature: cert.signature, message: cert.tbsCertificate, spki: issuer.subjectPublicKeyInfo, hash: hash)
            } catch ECDSA.Failure.unsupported(let reason) {
                return Failure(kind: .unsupported, message: reason)
            } catch {
                return Failure(kind: .certSignatureInvalid, message: "certificate signature does not verify under the issuer key")
            }
        }

        // Name constraints. Each CA's constraints apply to every certificate below it.
        for (caIndex, ca) in issuers.enumerated() {
            guard let constraints = ca.nameConstraints else { continue }
            for subordinate in path[0...caIndex] {
                do {
                    try Names.checkConstraints(constraints, on: subordinate)
                } catch Names.Failure.violation {
                    return Failure(kind: .chainNameConstraint, message: "a certificate violates an issuer name constraint")
                } catch {
                    return Failure(kind: .certMalformed, message: "\(error)")
                }
            }
        }

        // DC pin.
        guard Names.leafMatchesHostname(leaf.subjectAltNames, hostname: hostname) else {
            let expected = String(decoding: hostname, as: UTF8.self)
            return Failure(kind: .leafNameMismatch, message: "leaf has no DNS SAN equal to \(expected)")
        }
        return nil
    }
}
