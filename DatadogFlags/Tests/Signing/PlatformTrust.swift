/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import Security

/// A chain check with `SecTrust` alone. Only the probe tests use it, to record
/// what `SecTrust` checks (see `ios-native/README.md`, section "SecTrust gaps").
/// The verifier does not use `SecTrust`.
enum PlatformTrust {
    struct Result {
        let trusted: Bool
        let message: String
    }

    /// Evaluates `leaf` + `intermediates` against `anchors` only, at `date`,
    /// with `SecPolicyCreateBasicX509`. Network fetches are off.
    static func evaluate(leaf: [UInt8], intermediates: [[UInt8]], anchors: [[UInt8]], date: Date) -> Result {
        func certificate(_ der: [UInt8]) -> SecCertificate? {
            SecCertificateCreateWithData(nil, Data(der) as CFData)
        }
        guard let leafCert = certificate(leaf) else {
            return Result(trusted: false, message: "SecCertificateCreateWithData failed for the leaf")
        }
        var chain = [leafCert]
        for der in intermediates {
            guard let cert = certificate(der) else {
                return Result(trusted: false, message: "SecCertificateCreateWithData failed for an intermediate")
            }
            chain.append(cert)
        }
        let anchorCerts = anchors.compactMap(certificate)
        guard anchorCerts.count == anchors.count else {
            return Result(trusted: false, message: "SecCertificateCreateWithData failed for a root")
        }

        var trust: SecTrust?
        let status = SecTrustCreateWithCertificates(chain as CFArray, SecPolicyCreateBasicX509(), &trust)
        guard status == errSecSuccess, let trust else {
            return Result(trusted: false, message: "SecTrustCreateWithCertificates failed (\(status))")
        }
        guard SecTrustSetAnchorCertificates(trust, anchorCerts as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
              SecTrustSetNetworkFetchAllowed(trust, false) == errSecSuccess,
              SecTrustSetVerifyDate(trust, date as CFDate) == errSecSuccess
        else {
            return Result(trusted: false, message: "cannot configure SecTrust")
        }
        var error: CFError?
        if SecTrustEvaluateWithError(trust, &error) {
            return Result(trusted: true, message: "SecTrust accepted the chain")
        }
        let reason = error.map { CFErrorCopyDescription($0) as String? ?? "unknown" } ?? "unknown"
        return Result(trusted: false, message: "SecTrust rejected the chain: \(reason)")
    }
}
