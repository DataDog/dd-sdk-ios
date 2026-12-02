/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

/// A certificate in two layers, as in libdd-rc.
///
/// 1. **Load** (libdd-rc `rc_crypto::Certificate::from_der`, x509-parser). A
///    certificate that does not load never enters the cache. It needs the
///    X.509 structure, an SKI and an AKI keyIdentifier of 16 to 64 bytes, a
///    serial of 1 to 20 bytes, and times that `jiff` can hold. The first SKI
///    and the first AKI win. Trailing bytes inside the SKI, AKI and keyUsage
///    values are ignored.
/// 2. **Check** (webpki 0.103 `Cert::from_der` and `verify_for_usage`). The
///    strict rules give an error only when the certificate is in a chain.
///    `deferred` keeps the first `Cert::from_der` error. The other values are
///    parsed when webpki parses them (see `Checks`).
///
/// All `Tlv` fields are ranges in `der`.
struct Certificate {
    let der: [UInt8]
    /// The TBSCertificate. Its full encoding is signed.
    var tbs = Tlv(tag: 0, start: 0, lo: 0, hi: 0)
    /// The outer signature AlgorithmIdentifier.
    var sigAlg = Tlv(tag: 0, start: 0, lo: 0, hi: 0)
    /// The signature bits.
    var sig = Tlv(tag: 0, start: 0, lo: 0, hi: 0)
    var issuer = Tlv(tag: 0, start: 0, lo: 0, hi: 0)
    var subject = Tlv(tag: 0, start: 0, lo: 0, hi: 0)
    var spki = Tlv(tag: 0, start: 0, lo: 0, hi: 0)
    /// The subjectPublicKey bits. libdd-rc uses only these for the payload.
    var key = Tlv(tag: 0, start: 0, lo: 0, hi: 0)
    var validity = Tlv(tag: 0, start: 0, lo: 0, hi: 0)
    var ski = Tlv(tag: 0, start: 0, lo: 0, hi: 0)
    var aki = Tlv(tag: 0, start: 0, lo: 0, hi: 0)
    var basicConstraints: Tlv?
    var eku: Tlv?
    var san: Tlv?
    var nameConstraints: Tlv?
    /// The first webpki `Cert::from_der` error.
    var deferred: RejectKind?

    /// Loads a certificate. A throw means that libdd-rc cannot load it.
    @_optimize(size)
    init(der: [UInt8]) throws(RejectKind) {
        self.der = der
        let top = Reader(der, lenient: true)
        var c = top.sub(try top.single(Tlv.whole(der), DER.sequence, lenient: true), lenient: true)
        if !Certificate.strictSkeleton(der) { deferred = .certMalformed }
        tbs = try c.read(DER.sequence)
        sigAlg = try c.read(DER.sequence)
        let sigBits = try c.read(DER.bitString)
        try c.finish()
        guard let sig = c.bits(sigBits) else { throw .certMalformed }
        self.sig = sig

        var t = c.sub(tbs, lenient: true)
        if let v = try t.opt(0xA0) {
            let n = try t.single(v, DER.integer, lenient: true)
            if !(n.count == 1 && der[n.lo] == 2) { setDeferred(.unsupported) }
        } else {
            setDeferred(.unsupported)
        }
        // rc_crypto `SerialNumber::new` needs 1 to 20 bytes (libdd-rc panics otherwise).
        let serial = try t.read(DER.integer)
        if serial.isEmpty || serial.count > 20 { throw .certMalformed }
        let innerAlg = try t.read(DER.sequence)
        if !same(der, innerAlg.raw, der, sigAlg.raw) { setDeferred(.certMalformed) }
        issuer = try t.read(DER.sequence)
        validity = try t.read(DER.sequence)
        var v = t.sub(validity, lenient: true)
        try Time.load(der, try v.any())
        try Time.load(der, try v.any())
        try v.finish()
        subject = try t.read(DER.sequence)
        spki = try t.read(DER.sequence)
        var s = t.sub(spki, lenient: true)
        // x509-parser reads the key AlgorithmIdentifier loosely: tag number 16
        // (the constructed bit is not checked), a universal element, then an
        // optional parameter that must parse. Trailing bytes are ignored.
        let alg = try s.any()
        if alg.tag & 0xDF != 0x10 { throw .certMalformed }
        var a = s.sub(alg, lenient: true)
        if try a.any().tag & 0xE0 != 0 { throw .certMalformed }
        if !a.atEnd { _ = try a.any() }
        guard let key = s.bits(try s.read(DER.bitString)) else { throw .certMalformed }
        self.key = key

        // x509-parser reads issuerUniqueID and subjectUniqueID. webpki rejects them.
        if try t.opt(0x81) != nil { setDeferred(.certMalformed) }
        if try t.opt(0x82) != nil { setDeferred(.certMalformed) }

        var haveSKI = false, haveAKI = false
        if let exts = try t.opt(0xA3) {
            var list = t.sub(try t.single(exts, DER.sequence, lenient: true), lenient: true)
            // The webpki extensions seen, to find duplicates.
            var seen: UInt64 = 0
            while !list.atEnd {
                var e = list.sub(try list.read(DER.sequence), lenient: true)
                let oid = try e.read(DER.oid)
                var critical = false
                if let b = try e.opt(DER.boolean) { critical = try e.boolean(b) }
                let value = try e.read(DER.octetString)
                try e.finish()

                var id: UInt8 = 0xFF
                if oid.count == 3 && der[oid.lo] == 0x55 && der[oid.lo + 1] == 0x1D && der[oid.lo + 2] < 64 {
                    id = der[oid.lo + 2]
                }
                let understood = Certificate.understood(der, oid)
                if understood && id != 0xFF {
                    if seen & (1 << UInt64(id)) != 0 { setDeferred(.certMalformed) }
                    seen |= 1 << UInt64(id)
                }
                switch id {
                case 14 where !haveSKI:
                    haveSKI = true
                    var r = e.sub(value, lenient: true)
                    ski = try r.read(DER.octetString)
                case 35 where !haveAKI:
                    haveAKI = true
                    var r = e.sub(value, lenient: true)
                    var seq = r.sub(try r.read(DER.sequence), lenient: true)
                    // A missing keyIdentifier leaves the AKI empty, and it does not load.
                    if let k = try seq.opt(0x80) { aki = k }
                case 19: basicConstraints = value
                case 37: eku = value
                case 17: san = value
                case 30: nameConstraints = value
                case 31:
                    if (try? e.single(value, DER.sequence)) == nil { setDeferred(.certMalformed) }
                default: break
                }
                if critical && !understood { setDeferred(.unsupported) }
            }
        }
        try t.finish()

        if ski.count < 16 || ski.count > 64 || aki.count < 16 || aki.count > 64 { throw .certMalformed }
    }

    @_optimize(size)
    private mutating func setDeferred(_ kind: RejectKind) {
        if deferred == nil { deferred = kind }
    }

    /// 1.3.6.1.4.1.11129.2.4.2, the SCT list. webpki understands it.
    static let sctList: [UInt8] = [0x2B, 0x06, 0x01, 0x04, 0x01, 0xD6, 0x79, 0x02, 0x04, 0x02]

    /// The extensions that webpki understands: keyUsage, SAN, basicConstraints,
    /// nameConstraints, CRL distribution points, EKU and the SCT list.
    @inline(never)
    @_optimize(size)
    static func understood(_ der: [UInt8], _ oid: Tlv) -> Bool {
        if oid.count == 3 && der[oid.lo] == 0x55 && der[oid.lo + 1] == 0x1D {
            switch der[oid.lo + 2] {
            case 15, 17, 19, 30, 31, 37: return true
            default: return false
            }
        }
        return same(der, oid, sctList, Tlv.whole(sctList))
    }

    /// The TLV headers that webpki `Cert::from_der` reads, with its strict DER
    /// rules. webpki does not look inside the names, the key and most extension
    /// values at this point.
    @_optimize(size)
    static func strictSkeleton(_ der: [UInt8]) -> Bool {
        (try? checkSkeleton(der)) != nil
    }

    @_optimize(size)
    private static func checkSkeleton(_ der: [UInt8]) throws(RejectKind) {
        let top = Reader(der)
        var c = top.sub(try top.single(Tlv.whole(der), DER.sequence))
        let tbs = try c.read(DER.sequence)
        _ = try c.read(DER.sequence)
        _ = try c.read(DER.bitString)
        try c.finish()
        var t = c.sub(tbs)
        if let v = try t.opt(0xA0) { _ = try t.single(v, DER.integer) }
        _ = try t.read(DER.integer)
        for _ in 0..<5 { _ = try t.read(DER.sequence) }
        if t.atEnd { return }
        let e = try t.read(0xA3)
        try t.finish()
        var list = t.sub(try t.single(e, DER.sequence))
        while !list.atEnd {
            var x = list.sub(try list.read(DER.sequence))
            let oid = try x.read(DER.oid)
            if let b = try x.opt(DER.boolean) { _ = try x.boolean(b) }
            let value = try x.read(DER.octetString)
            try x.finish()
            if same(der, oid, sctList, Tlv.whole(sctList)) {
                _ = try x.single(value, DER.octetString)
            } else if understood(der, oid) && der[oid.lo + 2] != 15 {
                _ = try x.single(value, DER.sequence)
            }
        }
    }
}

/// The values that webpki parses during chain verification.
enum Checks {
    /// webpki `check_validity`: (notBefore, notAfter). A time before 1970 is
    /// `BadDerTime`, and notBefore after notAfter is `InvalidCertValidity`.
    @inline(never)
    @_optimize(size)
    static func validity(_ c: Certificate) throws(RejectKind) -> (Int64, Int64) {
        var v = Reader(c.der, c.validity)
        let nb = try Time.parse(c.der, try v.any())
        let na = try Time.parse(c.der, try v.any())
        if nb < 0 || na < 0 || nb > na { throw .certMalformed }
        return (nb, na)
    }

    /// webpki `check_basic_constraints` input: (cA, pathLenConstraint or -1).
    @inline(never)
    @_optimize(size)
    static func basicConstraints(_ c: Certificate) throws(RejectKind) -> (Bool, Int) {
        guard let value = c.basicConstraints else { return (false, -1) }
        let top = Reader(c.der)
        var r = top.sub(try top.single(value, DER.sequence))
        var isCA = false
        if let b = try r.opt(DER.boolean) { isCA = try r.boolean(b) }
        var pathLen = -1
        if !r.atEnd {
            // webpki reads pathLenConstraint as a u8.
            let n = try r.read(DER.integer)
            let b = c.der
            if n.count == 1 && b[n.lo] < 0x80 {
                pathLen = Int(b[n.lo])
            } else if n.count == 2 && b[n.lo] == 0 && b[n.lo + 1] >= 0x80 {
                pathLen = Int(b[n.lo + 1])
            } else {
                throw .certMalformed
            }
        }
        try r.finish()
        return (isCA, pathLen)
    }

    /// The GeneralNames SEQUENCE of a SAN value, checked as webpki does.
    @inline(never)
    @_optimize(size)
    static func generalNames(_ der: [UInt8], _ value: Tlv) throws(RejectKind) -> Tlv {
        let top = Reader(der)
        let s = try top.single(value, DER.sequence)
        var r = top.sub(s)
        while !r.atEnd { try knownName(try r.any()) }
        return s
    }

    @_optimize(size)
    static func knownName(_ gn: Tlv) throws(RejectKind) {
        switch gn.tag {
        case 0xA0, 0x81, Names.dns, 0xA3, Names.directory, 0xA5, Names.uri, Names.ip, 0x88: return
        default: throw .certMalformed
        }
    }

    /// The permitted and excluded GeneralSubtrees of a NameConstraints value.
    @inline(never)
    @_optimize(size)
    static func nameConstraints(_ der: [UInt8], _ value: Tlv) throws(RejectKind) -> (Tlv?, Tlv?) {
        let top = Reader(der)
        var r = top.sub(try top.single(value, DER.sequence))
        let permitted = try r.opt(0xA0)
        let excluded = try r.opt(0xA1)
        try r.finish()
        try checkSubtrees(top, permitted)
        try checkSubtrees(top, excluded)
        return (permitted, excluded)
    }

    @_optimize(size)
    private static func checkSubtrees(_ top: Reader, _ subtrees: Tlv?) throws(RejectKind) {
        guard let subtrees else { return }
        var list = top.sub(subtrees)
        while !list.atEnd {
            // RFC 5280: minimum is 0 and maximum is absent, so DER has only the base.
            var sub = list.sub(try list.read(DER.sequence))
            try knownName(try sub.any())
            try sub.finish()
        }
    }

    /// The next GeneralName of a checked list, or the base of the next subtree.
    @inline(never)
    @_optimize(size)
    static func nextName(_ r: inout Reader, subtrees: Bool) -> Tlv? {
        guard let gn = try? r.any() else { return nil }
        if !subtrees { return gn }
        var inner = r.sub(gn)
        return try? inner.any()
    }
}

enum Time {
    /// The largest time that `jiff::Timestamp` holds: 9999-12-30T22:00:00Z.
    static let jiffMax: Int64 = 253_402_207_200

    /// The load rule for a time (x509-parser, then `jiff`). x509-parser also
    /// reads three forms that webpki rejects later: UTCTime without seconds,
    /// UTCTime with an offset, and GeneralizedTime with a fraction.
    @_optimize(size)
    static func load(_ b: [UInt8], _ t: Tlv) throws(RejectKind) {
        if let x = try? parse(b, t) {
            if x > jiffMax { throw .certMalformed }
            return
        }
        let lo = t.lo, n = t.count
        @_optimize(size)
        func digitsOnly(_ from: Int, _ to: Int) -> Bool {
            var i = from
            while i < to {
                if b[i] < 0x30 || b[i] > 0x39 { return false }
                i += 1
            }
            return true
        }
        // Rebuild the RFC 5280 form, then use the strict parser for the date checks.
        var keep = 0
        if t.tag == DER.utcTime && n == 11 && b[lo + 10] == 0x5A {
            keep = 10
        } else if t.tag == DER.utcTime && n == 17 && (b[lo + 12] == 0x2B || b[lo + 12] == 0x2D) && digitsOnly(lo + 13, lo + 17) {
            keep = 12
        } else if t.tag == DER.generalizedTime && n >= 17 && b[lo + 14] == 0x2E && b[lo + n - 1] == 0x5A
                    && digitsOnly(lo + 15, lo + n - 1) {
            keep = 14
        } else {
            throw .certMalformed
        }
        var rebuilt = [UInt8](repeating: 0x30, count: keep == 10 ? 13 : keep + 1)
        for i in 0..<keep { rebuilt[i] = b[lo + i] }
        rebuilt[rebuilt.count - 1] = 0x5A
        _ = try parse(rebuilt, Tlv(tag: t.tag, start: 0, lo: 0, hi: rebuilt.count))
    }

    /// Reads UTCTime (YYMMDDHHMMSSZ) or GeneralizedTime (YYYYMMDDHHMMSSZ) as Unix seconds.
    @inline(never)
    @_optimize(size)
    static func parse(_ b: [UInt8], _ t: Tlv) throws(RejectKind) -> Int64 {
        var i = t.lo
        @_optimize(size)
        func number(_ count: Int) throws(RejectKind) -> Int64 {
            var v: Int64 = 0
            for _ in 0..<count {
                let c = b[i]
                guard c >= 0x30 && c <= 0x39 else { throw .certMalformed }
                v = v * 10 + Int64(c - 0x30)
                i += 1
            }
            return v
        }
        var year: Int64
        if t.tag == DER.utcTime && t.count == 13 {
            year = try number(2)
            year += year >= 50 ? 1900 : 2000
        } else if t.tag == DER.generalizedTime && t.count == 15 {
            year = try number(4)
        } else {
            throw .certMalformed
        }
        let month = try number(2), day = try number(2)
        let hour = try number(2), minute = try number(2), second = try number(2)
        guard b[i] == 0x5A, month >= 1, month <= 12, day >= 1, day <= daysInMonth(year, month),
              hour <= 23, minute <= 59, second <= 59
        else { throw .certMalformed }
        return daysFromCivil(year, month, day) * 86_400 + hour * 3600 + minute * 60 + second
    }

    @_optimize(size)
    static func daysInMonth(_ y: Int64, _ m: Int64) -> Int64 {
        switch m {
        case 2: return (y % 4 == 0 && y % 100 != 0) || y % 400 == 0 ? 29 : 28
        case 4, 6, 9, 11: return 30
        default: return 31
        }
    }

    /// Days since 1970-01-01 (Howard Hinnant's algorithm), for years 0 to 9999.
    @_optimize(size)
    static func daysFromCivil(_ year: Int64, _ m: Int64, _ d: Int64) -> Int64 {
        let y = m <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let mp = (m + 9) % 12
        let doy = (153 * mp + 2) / 5 + d - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }
}
