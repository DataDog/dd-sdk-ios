/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import XCTest
@testable import DatadogFlags

/// Loads the shared libdd-rc detached-signature vectors (ffe-system-test-data `response-signing/rc-detached/`).
/// `make feature-flags-fixtures-pull` fetches them at the commit pinned in `ci/feature-flags-precomputed-fixtures.json`.
enum Fixtures {
    static let root: URL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // Signing
        .deletingLastPathComponent() // Tests
        .deletingLastPathComponent() // DatadogFlags
        .appendingPathComponent("Fixtures/rc-detached")

    struct Case {
        let name: String
        let certs: [Data]
        let certFiles: [String]
        let endpointHostname: String
        let payload: Data
        let certID: Data
        let signature: Data
        let detachedSignature: Data
        let expectedAccept: Bool
        let libddRcError: String?
    }

    static func data(_ path: String) -> Data {
        let url = root.appendingPathComponent(path)
        guard let data = try? Data(contentsOf: url) else {
            fatalError("cannot read fixture \(url.path). Run `make feature-flags-fixtures-pull`.")
        }
        return data
    }

    static let vectors: [String: Any] = {
        guard let object = try? JSONSerialization.jsonObject(with: data("vectors.json")) as? [String: Any] else {
            fatalError("cannot parse vectors.json")
        }
        return object
    }()

    static let verificationTime = Date(timeIntervalSince1970: (vectors["verification_time_unix"] as! NSNumber).doubleValue)

    static let trustedRoots: [Data] = (vectors["trusted_roots"] as! [String]).map(data)

    static let cases: [Case] = (vectors["cases"] as! [[String: Any]]).map { c in
        let envelope = c["envelope"] as! [String: Any]
        let files = c["certs"] as! [String]
        return Case(
            name: c["name"] as! String,
            certs: files.map(data),
            certFiles: files,
            endpointHostname: c["endpoint_hostname"] as! String,
            payload: data(c["payload_file"] as! String),
            certID: Data(hex: envelope["cert_id_hex"] as! String),
            signature: Data(base64Encoded: envelope["signature_b64"] as! String)!,
            detachedSignature: Data(base64Encoded: envelope["detached_signature_proto_b64"] as! String)!,
            expectedAccept: (c["expected"] as! String) == "accept",
            libddRcError: c["libdd_rc_error"] as? String
        )
    }

    static func validCase() -> Case { cases.first { $0.name == "valid" }! }

    static func verifier(
        for c: Case,
        time: Date = verificationTime,
        usePlatformTrust: Bool = true
    ) throws -> SignedPayloadVerifier {
        let v = try SignedPayloadVerifier(
            trustedRootsDER: trustedRoots,
            endpointHostname: c.endpointHostname,
            clock: { time },
            usePlatformTrust: usePlatformTrust
        )
        XCTAssertEqual(v.addCertificates(c.certs), c.certs.count, "\(c.name): every fixture certificate must parse")
        return v
    }
}

/// Maps a reject kind to the libdd-rc error name in `vectors.json`.
/// Returns nil for kinds that libdd-rc reports outside `TrustStore::verify`.
func libddRcErrorName(_ kind: RejectKind) -> String? {
    switch kind {
    case .malformedEnvelope, .platformTrust: return nil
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
    }
}

extension Data {
    init(hex: String) {
        var bytes: [UInt8] = []
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            bytes.append(UInt8(hex[index..<next], radix: 16)!)
            index = next
        }
        self.init(bytes)
    }
}

extension VerifyResult {
    var kind: RejectKind? {
        if case let .rejected(kind, _) = self { return kind }
        return nil
    }
}

/// A small deterministic PRNG (SplitMix64), so that fuzz failures can be replayed.
struct SplitMix64: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
