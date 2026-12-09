/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

/// `rc.x509.signature.v1.DetachedSignature { bytes cert_id = 1; bytes signature = 2; }`
///
/// The decoder follows prost, which libdd-rc uses:
/// - If a field occurs more than once, the last value wins.
/// - Unknown fields are skipped, also groups (wire types 3 and 4), to a depth of 100.
/// - A missing field is empty.
/// It rejects field number 0, keys above 2^32 - 1, bad varints, lengths past
/// the end, wire types 6 and 7, and a known field with a wrong wire type.
struct DetachedSignature: Equatable {
    /// prost `RECURSION_LIMIT`.
    static let recursionLimit = 100

    var certID: [UInt8] = []
    var signature: [UInt8] = []

    @_optimize(size)
    init(certID: [UInt8], signature: [UInt8]) {
        self.certID = certID
        self.signature = signature
    }

    /// Returns nil if prost cannot decode `bytes`.
    @_optimize(size)
    init?(protobuf bytes: [UInt8]) {
        var d = Decoder(b: bytes)
        var id = (0, 0), sig = (0, 0)
        while d.pos < bytes.count {
            guard let (field, wire) = d.key() else { return nil }
            if field == 1 || field == 2 {
                guard wire == 2, let v = d.lengthDelimited() else { return nil }
                if field == 1 { id = v } else { sig = v }
            } else if !d.skip(field, wire, 0) {
                return nil
            }
        }
        certID = Array(bytes[id.0..<id.1])
        signature = Array(bytes[sig.0..<sig.1])
    }

    private struct Decoder {
        let b: [UInt8]
        var pos = 0

        @_optimize(size)
        mutating func varint() -> UInt64? {
            var v: UInt64 = 0
            for i in 0..<10 {
                guard pos < b.count else { return nil }
                let x = b[pos]
                pos += 1
                // The 10th byte can hold only the top bit of a 64-bit value.
                if i == 9 && x > 1 { return nil }
                v |= UInt64(x & 0x7F) << UInt64(7 * i)
                if x & 0x80 == 0 { return v }
            }
            return nil
        }

        @_optimize(size)
        mutating func key() -> (UInt64, UInt64)? {
            guard let k = varint(), k <= UInt64(UInt32.max), k >> 3 != 0 else { return nil }
            return (k >> 3, k & 7)
        }

        /// The range of a length-delimited value.
        @_optimize(size)
        mutating func lengthDelimited() -> (Int, Int)? {
            guard let n = varint(), n <= UInt64(b.count - pos) else { return nil }
            let start = pos
            pos += Int(n)
            return (start, pos)
        }

        @_optimize(size)
        mutating func skip(_ field: UInt64, _ wire: UInt64, _ depth: Int) -> Bool {
            switch wire {
            case 0: return varint() != nil
            case 1: return advance(8)
            case 5: return advance(4)
            case 2: return lengthDelimited() != nil
            case 3:
                if depth >= DetachedSignature.recursionLimit { return false }
                while true {
                    guard let (f, w) = key() else { return false }
                    if w == 4 { return f == field }
                    if !skip(f, w, depth + 1) { return false }
                }
            default: return false
            }
        }

        @_optimize(size)
        mutating func advance(_ n: Int) -> Bool {
            guard b.count - pos >= n else { return false }
            pos += n
            return true
        }
    }
}
