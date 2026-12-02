/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

/// libdd-rc `TrustStore::verify` after the envelope checks: the leaf lookup,
/// the AKI-to-SKI chain, the webpki 0.103 chain rules in the webpki order, the
/// DC pin, then the payload signature.
///
/// As in webpki, the root is a trust anchor: its validity, basic constraints
/// and EKU are not checked. Its name constraints are applied.
enum ChainVerifier {
    /// libdd-rc `MAX_INTERMEDIATES`.
    static let maxIntermediates = 6
    /// webpki `Budget::name_constraint_comparisons`.
    static let nameConstraintBudget = 250_000

    static let codeSigning: [UInt8] = [0x2B, 0x06, 0x01, 0x05, 0x05, 0x07, 0x03, 0x03]
    /// The AlgorithmIdentifier contents of id-ecPublicKey with prime256v1, and of ecdsa-with-SHA256.
    static let ecP256: [UInt8] = [6, 7, 42, 134, 72, 206, 61, 2, 1, 6, 8, 42, 134, 72, 206, 61, 3, 1, 7]
    static let ecdsaSHA256: [UInt8] = [6, 8, 42, 134, 72, 206, 61, 4, 3, 2]

    /// Returns the certificate with SKI `id` (a range in `idBuf`). For a duplicate SKI, the last one wins.
    @inline(never)
    @_optimize(size)
    static func find(_ list: [Certificate], _ idBuf: [UInt8], _ id: Tlv) -> Certificate? {
        var i = list.count - 1
        while i >= 0 {
            if same(list[i].der, list[i].ski, idBuf, id) { return list[i] }
            i -= 1
        }
        return nil
    }

    @_optimize(size)
    static func verify(
        roots: [Certificate],
        certs: [Certificate],
        hostname: [UInt8],
        hostIP: [UInt8]?,
        now: Int64,
        payload: [UInt8],
        certID: [UInt8],
        signature: [UInt8]
    ) throws(RejectKind) {
        guard let leaf = find(certs, certID, Tlv.whole(certID)) else { throw .missingLeafCert }

        // The chain by AKI to SKI. The roots are checked first at each step.
        var path = [leaf]
        var root: Certificate
        while true {
            let last = path[path.count - 1]
            if let r = find(roots, last.der, last.aki) {
                root = r
                break
            }
            if path.count > maxIntermediates { throw .chainBuild }
            guard let next = find(certs, last.der, last.aki) else { throw .chainBuild }
            path.append(next)
        }

        // webpki `build_chain_inner`: the checks of each certificate, from the leaf up.
        for i in 0..<path.count {
            let c = path[i]
            if let kind = c.deferred { throw kind }
            let (nb, na) = try Checks.validity(c)
            // webpki: expired if now > notAfter, so notAfter itself is valid.
            if now < nb { throw .certFutureValidity }
            if now > na { throw .certExpired }
            let (isCA, pathLen) = try Checks.basicConstraints(c)
            if i == 0 && isCA { throw .signerIsCa }
            if i > 0 {
                if !isCA { throw .intermediateNotCa }
                if pathLen >= 0 && i - 1 > pathLen { throw .pathLen }
            }
            // EKU: codeSigning is required when the extension is present, on every
            // certificate in the path (webpki `KeyUsage::required_if_present`).
            if let value = c.eku {
                let top = Reader(c.der)
                var r = top.sub(try top.single(value, DER.sequence))
                if r.atEnd { throw .certMalformed }
                var found = false
                while !r.atEnd {
                    if r.equals(try r.read(DER.oid), codeSigning) { found = true }
                }
                if !found { throw .requiredEKU }
            }
            let issuer = i + 1 < path.count ? path[i + 1] : root
            if !same(c.der, c.issuer.raw, issuer.der, issuer.subject.raw) { throw .chainBuildingMismatch }
        }

        // Certificate signatures, from the root down to the leaf.
        var issuer = root
        var i = path.count - 1
        while i >= 0 {
            try checkSignature(issuer, path[i])
            issuer = path[i]
            i -= 1
        }

        // Name constraints. The constraints of each CA apply to every certificate below it.
        var budget = nameConstraintBudget
        for k in 0..<path.count {
            // The issuers from the root down: root, path[n-1], ..., path[1].
            let ca = k == 0 ? root : path[path.count - k]
            guard let nc = ca.nameConstraints else { continue }
            let (permitted, excluded) = try Checks.nameConstraints(ca.der, nc)
            for j in 0..<(path.count - k) {
                let c = path[j]
                if let value = c.san {
                    var names = Reader(c.der, try Checks.generalNames(c.der, value))
                    while let n = Checks.nextName(&names, subtrees: false) {
                        try Names.conforms(n.tag, c.der, n, ca.der, permitted, excluded, &budget)
                    }
                }
                // webpki also checks the subject as a directoryName.
                try Names.conforms(Names.directory, c.der, Tlv(tag: 0, start: 0, lo: 0, hi: 0), ca.der,
                                   permitted, excluded, &budget)
            }
        }

        // The DC pin: a SAN of the leaf matches the hostname
        // (webpki `verify_is_valid_for_subject_name`).
        var pinned = false
        if let value = leaf.san {
            var names = Reader(leaf.der, try Checks.generalNames(leaf.der, value))
            while let n = Checks.nextName(&names, subtrees: false) {
                if let hostIP {
                    if n.tag == Names.ip && names.equals(n, hostIP) { pinned = true }
                } else if n.tag == Names.dns && Names.matches(leaf.der, n, hostname, Tlv.whole(hostname), .reference) == true {
                    pinned = true
                }
            }
        }
        if !pinned { throw .leafNameMismatch }

        // The payload signature. libdd-rc uses only the leaf key bits.
        if !P256Verify.verify(leaf.der, leaf.key, payload, Tlv.whole(payload), signature, Tlv.whole(signature)) {
            throw .signature
        }
    }

    /// webpki `verify_signed_data`: selects the algorithm by the signature
    /// AlgorithmIdentifier, then by the issuer key AlgorithmIdentifier.
    @inline(never)
    @_optimize(size)
    static func checkSignature(_ issuer: Certificate, _ c: Certificate) throws(RejectKind) {
        let top = Reader(issuer.der)
        var s = top.sub(try top.single(issuer.spki.raw, DER.sequence))
        let keyAlg = try s.read(DER.sequence)
        guard let key = s.bits(try s.read(DER.bitString)) else { throw .certMalformed }
        try s.finish()
        guard same(c.der, c.sigAlg, ecdsaSHA256, Tlv.whole(ecdsaSHA256)), s.equals(keyAlg, ecP256) else {
            throw .unsupported
        }
        if !P256Verify.verify(issuer.der, key, c.der, c.tbs.raw, c.der, c.sig) { throw .certSignatureInvalid }
    }
}
