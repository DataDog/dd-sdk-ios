/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation

/// DNS name rules and name constraints. They follow rustls-webpki 0.103
/// (`subject_name/mod.rs` and `subject_name/dns_name.rs`), which libdd-rc uses.
enum Names {
    enum Failure: Error {
        /// NameConstraintViolation.
        case violation
        /// A malformed DNS name or name constraint.
        case malformed(String)
    }

    enum Role { case presented, reference, constraint }

    /// webpki `is_valid_dns_id`, simplified: ASCII letters, digits, '-' and '_',
    /// labels of 1 to 63 bytes, at most 253 bytes, and no all-numeric last label.
    /// A presented name can start with the "*." wildcard label. A constraint can
    /// start with "." or be empty. Trailing dots are not accepted.
    static func isValidDNSName(_ name: [UInt8], role: Role) -> Bool {
        var labels = name
        if role == .constraint {
            if labels.isEmpty { return true }
            if labels.first == UInt8(ascii: ".") { labels.removeFirst() }
        }
        if role == .presented, labels.count >= 2, labels[0] == UInt8(ascii: "*"), labels[1] == UInt8(ascii: ".") {
            labels.removeFirst(2)
            // webpki needs at least two labels after the wildcard label.
            guard labels.contains(UInt8(ascii: ".")) else { return false }
        }
        guard !labels.isEmpty, name.count <= 253 else { return false }
        let parts = labels.split(separator: UInt8(ascii: "."), omittingEmptySubsequences: false)
        for part in parts {
            guard (1...63).contains(part.count) else { return false }
            guard part.first != UInt8(ascii: "-"), part.last != UInt8(ascii: "-") else { return false }
            for c in part {
                let ok = (c >= 0x61 && c <= 0x7A) || (c >= 0x41 && c <= 0x5A) || (c >= 0x30 && c <= 0x39)
                    || c == UInt8(ascii: "-") || c == UInt8(ascii: "_")
                guard ok else { return false }
            }
        }
        if let last = parts.last, last.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }) { return false }
        return true
    }

    static func lowercased(_ name: [UInt8]) -> [UInt8] {
        name.map { ($0 >= 0x41 && $0 <= 0x5A) ? $0 | 0x20 : $0 }
    }

    /// The DC pin: true if a valid DNS SAN is equal to `hostname` (ASCII case-insensitive).
    ///
    /// Malformed SAN entries are skipped, as in webpki. Wildcard SAN entries are
    /// also skipped. webpki would match them. This verifier is stricter on purpose.
    static func leafMatchesHostname(_ names: [GeneralName]?, hostname: [UInt8]) -> Bool {
        let reference = lowercased(hostname)
        for case let .dnsName(presented) in names ?? [] {
            guard isValidDNSName(presented, role: .presented), presented.first != UInt8(ascii: "*") else { continue }
            if lowercased(presented) == reference { return true }
        }
        return false
    }

    /// webpki `presented_id_matches_reference_id` in the name constraint role.
    /// In an excluded subtree, a wildcard label matches any one label (as in webpki).
    static func dnsNameMatchesConstraint(_ presented: [UInt8], _ base: [UInt8], excluded: Bool) throws -> Bool {
        guard isValidDNSName(presented, role: .presented) else { throw Failure.malformed("bad DNS name in SAN") }
        guard isValidDNSName(base, role: .constraint) else { throw Failure.malformed("bad DNS name constraint") }
        var p = ArraySlice(lowercased(presented)), r = ArraySlice(lowercased(base))
        if r.isEmpty { return true }
        if p.count > r.count {
            if r.first != UInt8(ascii: ".") {
                guard p[p.endIndex - r.count - 1] == UInt8(ascii: ".") else { return false }
            }
            p = p.suffix(r.count)
        }
        if excluded && p.first == UInt8(ascii: "*") {
            p = p.dropFirst()
            repeat {
                guard !r.isEmpty else { return false }
                r = r.dropFirst()
            } while r.first != UInt8(ascii: ".") && !r.isEmpty
            guard !r.isEmpty else { return false }
        }
        return p.elementsEqual(r)
    }

    /// webpki `ip_address::presented_id_matches_constraint`.
    static func ipAddressMatchesConstraint(_ presented: [UInt8], _ base: [UInt8]) throws -> Bool {
        guard presented.count == 4 || presented.count == 16 else { throw Failure.malformed("bad IP address in SAN") }
        guard base.count == 8 || base.count == 32 else { throw Failure.malformed("bad IP address constraint") }
        guard base.count == presented.count * 2 else { return false }
        let address = base[0..<presented.count], mask = base[presented.count...]
        // The mask must be a run of one bits, then a run of zero bits.
        var seenZero = false
        for byte in mask {
            for bit in (0..<8).reversed() {
                let one = byte >> UInt8(bit) & 1 == 1
                if one && seenZero { throw Failure.malformed("bad IP address mask") }
                if !one { seenZero = true }
            }
        }
        for (i, (a, m)) in zip(address, mask).enumerated() where presented[i] & m != a & m {
            return false
        }
        return true
    }

    /// webpki `check_presented_id_conforms_to_constraints` for one name.
    private static func check(_ name: GeneralName, _ constraints: NameConstraints) throws {
        for (subtrees, isPermitted) in [(constraints.permitted, true), (constraints.excluded, false)] {
            guard let subtrees else { continue }
            var anyMatch = false, anyMismatch = false
            for base in subtrees {
                let matches: Bool
                switch (name, base) {
                case let (.dnsName(n), .dnsName(b)): matches = try dnsNameMatchesConstraint(n, b, excluded: !isPermitted)
                case let (.ipAddress(n), .ipAddress(b)): matches = try ipAddressMatchesConstraint(n, b)
                // webpki does not support directoryName or URI constraints. A permitted
                // subtree never matches, and an excluded subtree always matches.
                case (.directoryName, .directoryName), (.uniformResourceIdentifier, .uniformResourceIdentifier):
                    matches = !isPermitted
                case let (.unsupported(a), .unsupported(b)) where a == b:
                    throw Failure.violation
                default:
                    continue
                }
                if isPermitted {
                    if matches { anyMatch = true } else { anyMismatch = true }
                } else if matches {
                    throw Failure.violation
                }
            }
            if isPermitted && anyMismatch && !anyMatch { throw Failure.violation }
        }
    }

    /// Applies the name constraints of one CA to one subordinate certificate:
    /// every SAN entry, and the subject as a directoryName.
    static func checkConstraints(_ constraints: NameConstraints, on cert: X509Certificate) throws {
        for name in cert.subjectAltNames ?? [] { try check(name, constraints) }
        try check(.directoryName, constraints)
    }
}
