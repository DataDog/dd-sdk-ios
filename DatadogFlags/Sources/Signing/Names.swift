/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

/// DNS names, IP addresses and name constraints. A port of rustls-webpki 0.103
/// `subject_name/dns_name.rs`, `ip_address.rs` and `mod.rs`, which libdd-rc uses.
/// A name is the range `t` in the buffer `b`.
enum Names {
    // GeneralName tags (context-specific, full tag byte).
    static let dns: UInt8 = 0x82
    static let uri: UInt8 = 0x86
    static let ip: UInt8 = 0x87
    static let directory: UInt8 = 0xA4

    enum Role { case reference, presented, permitted, excluded }

    /// webpki `is_valid_dns_id`.
    @inline(never)
    @_optimize(size)
    static func isValid(_ b: [UInt8], _ t: Tlv, _ role: Role, wildcards: Bool) -> Bool {
        let constraint = role == .permitted || role == .excluded
        if t.count > 253 { return false }
        if t.count == 0 { return constraint }
        var dots = 0, labelLength = 0
        var allNumeric = false, endsHyphen = false
        let wildcard = wildcards && b[t.lo] == 0x2A
        var first = !wildcard
        var i = t.lo
        if wildcard {
            if t.count < 3 || b[t.lo + 1] != 0x2E { return false }
            i += 2
            dots += 1
        }
        while i < t.hi {
            let c = b[i]
            if c == 0x2D {
                if labelLength == 0 { return false }
                allNumeric = false
                endsHyphen = true
                labelLength += 1
            } else if c >= 0x30 && c <= 0x39 {
                if labelLength == 0 { allNumeric = true }
                endsHyphen = false
                labelLength += 1
            } else if (c >= 0x61 && c <= 0x7A) || (c >= 0x41 && c <= 0x5A) || c == 0x5F {
                allNumeric = false
                endsHyphen = false
                labelLength += 1
            } else if c == 0x2E {
                dots += 1
                if labelLength == 0 && (!constraint || !first) { return false }
                if endsHyphen { return false }
                labelLength = 0
            } else {
                return false
            }
            if labelLength > 63 { return false }
            first = false
            i += 1
        }
        if (labelLength == 0 && role != .reference) || endsHyphen || allNumeric { return false }
        if wildcard && (labelLength == 0 ? dots : dots + 1) < 3 { return false }
        return true
    }

    @_optimize(size)
    private static func lower(_ c: UInt8) -> UInt8 { c >= 0x41 && c <= 0x5A ? c | 0x20 : c }

    /// webpki `presented_id_matches_reference_id`. nil means that a name is malformed.
    @inline(never)
    @_optimize(size)
    static func matches(_ pb: [UInt8], _ presented: Tlv, _ rb: [UInt8], _ reference: Tlv, _ role: Role) -> Bool? {
        guard isValid(pb, presented, .presented, wildcards: true), isValid(rb, reference, role, wildcards: false) else {
            return nil
        }
        let constraint = role == .permitted || role == .excluded
        var p = presented.lo, r = reference.lo
        let pEnd = presented.hi, rEnd = reference.hi
        if constraint && presented.count > reference.count {
            if reference.count == 0 { return true }
            if rb[r] == 0x2E {
                p = pEnd - reference.count
            } else {
                p = pEnd - reference.count - 1
                if pb[p] != 0x2E { return false }
                p += 1
            }
        }
        // A wildcard label matches exactly one reference label.
        if p < pEnd && pb[p] == 0x2A && role != .permitted {
            p += 1
            repeat {
                if r == rEnd { return false }
                r += 1
            } while r == rEnd || rb[r] != 0x2E
        }
        while true {
            guard p < pEnd, r < rEnd, lower(pb[p]) == lower(rb[r]) else { return false }
            let last = pb[p]
            p += 1
            r += 1
            if p == pEnd {
                // A presented ID must not be absolute.
                if last == 0x2E { return nil }
                break
            }
        }
        // A relative presented ID matches an absolute reference ID.
        if !constraint && rEnd - r == 1 && rb[r] == 0x2E { return true }
        return r == rEnd
    }

    /// Parses an IPv4 or IPv6 text address (libdd-rc `EndpointHostname` accepts
    /// both). Returns 4 or 16 bytes.
    @inline(never)
    @_optimize(size)
    static func parseIP(_ s: [UInt8]) -> [UInt8]? {
        var colon = false
        for c in s where c == 0x3A { colon = true }
        return colon ? parseIPv6(s) : parseIPv4(s)
    }

    @_optimize(size)
    private static func parseIPv4(_ s: [UInt8]) -> [UInt8]? {
        var out = [UInt8](repeating: 0, count: 4)
        var n = 0, start = 0, i = 0
        while i <= s.count {
            if i < s.count && s[i] != 0x2E {
                i += 1
                continue
            }
            // One part: s[start..<i].
            let length = i - start
            if n == 4 || length == 0 || length > 3 || (length > 1 && s[start] == 0x30) { return nil }
            var v = 0
            for j in start..<i {
                guard s[j] >= 0x30 && s[j] <= 0x39 else { return nil }
                v = v * 10 + Int(s[j] - 0x30)
            }
            if v > 255 { return nil }
            out[n] = UInt8(v)
            n += 1
            i += 1
            start = i
        }
        return n == 4 ? out : nil
    }

    @_optimize(size)
    private static func parseIPv6(_ s: [UInt8]) -> [UInt8]? {
        var gapAt = -1
        var i = 0
        while i + 1 < s.count {
            if s[i] == 0x3A && s[i + 1] == 0x3A {
                gapAt = i
                break
            }
            i += 1
        }
        var head = [UInt16](repeating: 0, count: 8), tail = [UInt16](repeating: 0, count: 8)
        guard let h = gapAt >= 0 ? groups(s, 0, gapAt, &head) : groups(s, 0, s.count, &head),
              let t = gapAt >= 0 ? groups(s, gapAt + 2, s.count, &tail) : 0
        else { return nil }
        if (gapAt >= 0 && h + t > 7) || (gapAt < 0 && h != 8) { return nil }
        for j in 0..<t { head[8 - t + j] = tail[j] }
        var out = [UInt8](repeating: 0, count: 16)
        for j in 0..<8 {
            out[2 * j] = UInt8(head[j] >> 8)
            out[2 * j + 1] = UInt8(head[j] & 0xFF)
        }
        return out
    }

    /// Reads the ':' groups of `s[lo..<hi]` into `out`. An empty range has 0 groups.
    @_optimize(size)
    private static func groups(_ s: [UInt8], _ lo: Int, _ hi: Int, _ out: inout [UInt16]) -> Int? {
        if lo >= hi { return 0 }
        var n = 0, v: UInt16 = 0, digits = 0
        var i = lo
        while i <= hi {
            if i == hi || s[i] == 0x3A {
                if n == 8 || digits == 0 { return nil }
                out[n] = v
                n += 1
                v = 0
                digits = 0
                i += 1
                continue
            }
            let c = s[i]
            var d: UInt8
            if c >= 0x30 && c <= 0x39 {
                d = c - 0x30
            } else if c >= 0x61 && c <= 0x66 {
                d = c - 0x61 + 10
            } else if c >= 0x41 && c <= 0x46 {
                d = c - 0x41 + 10
            } else {
                return nil
            }
            if digits == 4 { return nil }
            v = v << 4 | UInt16(d)
            digits += 1
            i += 1
        }
        return n
    }

    /// webpki `ip_address::presented_id_matches_constraint`. nil is a
    /// malformed name or constraint.
    @inline(never)
    @_optimize(size)
    static func ipMatchesConstraint(_ nb: [UInt8], _ name: Tlv, _ cb: [UInt8], _ constraint: Tlv) -> Bool? {
        let n = name.count
        guard n == 4 || n == 16, constraint.count == 8 || constraint.count == 32 else { return nil }
        if n * 2 != constraint.count { return false }
        let address = constraint.lo, mask = constraint.lo + n
        // The mask must be a prefix: ones, then zeros.
        var zeros = false
        for i in 0..<n {
            let m = cb[mask + i]
            if (zeros && m != 0) || (~m).leadingZeroBitCount + m.trailingZeroBitCount != 8 { return nil }
            if m != 0xFF { zeros = true }
        }
        for i in 0..<n where (nb[name.lo + i] ^ cb[address + i]) & cb[mask + i] != 0 {
            return false
        }
        return true
    }

    /// webpki `check_presented_id_conforms_to_constraints` for one name.
    @_optimize(size)
    static func conforms(_ tag: UInt8, _ nb: [UInt8], _ name: Tlv, _ cb: [UInt8], _ permitted: Tlv?, _ excluded: Tlv?,
                         _ budget: inout Int) throws(RejectKind) {
        try conforms(tag, nb, name, cb, permitted, true, &budget)
        try conforms(tag, nb, name, cb, excluded, false, &budget)
    }

    @_optimize(size)
    private static func conforms(_ tag: UInt8, _ nb: [UInt8], _ name: Tlv, _ cb: [UInt8], _ subtrees: Tlv?,
                                 _ isPermitted: Bool, _ budget: inout Int) throws(RejectKind) {
        guard let subtrees else { return }
        var r = Reader(cb, subtrees)
        var hasMatch = false, hasMismatch = false
        while let base = Checks.nextName(&r, subtrees: true) {
            if budget == 0 { throw .chainWalkLimits }
            budget -= 1
            if base.tag != tag { continue }
            var m: Bool? = !isPermitted
            if tag == dns {
                m = matches(nb, name, cb, base, isPermitted ? .permitted : .excluded)
            } else if tag == ip {
                m = ipMatchesConstraint(nb, name, cb, base)
            } else if tag != directory && tag != uri {
                // directoryName and URI constraints are not matched. Fail closed:
                // no permitted subtree matches, and every excluded one matches.
                // Other name types are a violation.
                throw .chainNameConstraint
            }
            guard let m else { throw .certMalformed }
            if isPermitted {
                if m { hasMatch = true } else { hasMismatch = true }
            } else if m {
                throw .chainNameConstraint
            }
        }
        if hasMismatch && !hasMatch { throw .chainNameConstraint }
    }
}
