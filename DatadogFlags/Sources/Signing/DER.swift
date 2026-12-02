/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

// Size: every function of this package has `@_optimize(size)`, because an app
// compiles a SwiftPM package with its own optimization level (Xcode Release:
// `-O`). The attribute makes the package about 11 % smaller in that case.
// Small helpers have `@inline(never)`, so that the compiler does not copy them
// into each caller. See `ios-native/PARITY.md`, section "Size".

/// One DER element. The content is `buf[lo..<hi]` and the full encoding (tag,
/// length and content) is `buf[start..<hi]`, in the buffer of the reader that
/// read it.
///
/// A `Tlv` holds no reference to the buffer. Copies are plain integer copies,
/// so the compiler adds no retain and release code for them.
struct Tlv {
    var tag: UInt8
    var start: Int
    var lo: Int
    var hi: Int

    var isEmpty: Bool { lo == hi }
    var count: Int { hi - lo }

    /// The full encoding as a `Tlv` whose content is the whole element.
    var raw: Tlv { Tlv(tag: tag, start: start, lo: start, hi: hi) }

    @_optimize(size)
    static func whole(_ buf: [UInt8]) -> Tlv { Tlv(tag: 0, start: 0, lo: 0, hi: buf.count) }
}

/// True if `a[x]` and `b[y]` (the contents) are equal.
@inline(never)
@_optimize(size)
func same(_ a: [UInt8], _ x: Tlv, _ b: [UInt8], _ y: Tlv) -> Bool {
    if x.count != y.count { return false }
    var i = x.lo, j = y.lo
    while i < x.hi {
        if a[i] != b[j] { return false }
        i += 1
        j += 1
    }
    return true
}

/// A DER reader with single-byte tags and definite lengths.
///
/// - Strict (webpki): a length is short, or long form with 1 byte (128 to 255)
///   or 2 bytes (256 to 65535).
/// - Lenient (x509-parser, used when libdd-rc loads a certificate): any long
///   form of 1 to 126 bytes, also non-minimal, for a value below 2^32.
///
/// Every error is `certMalformed`.
struct Reader {
    let buf: [UInt8]
    private(set) var pos: Int
    let end: Int
    let lenient: Bool

    @_optimize(size)
    init(_ buf: [UInt8], _ t: Tlv, lenient: Bool = false) {
        self.buf = buf
        pos = t.lo
        end = t.hi
        self.lenient = lenient
    }

    @_optimize(size)
    init(_ buf: [UInt8], lenient: Bool = false) {
        self.init(buf, Tlv.whole(buf), lenient: lenient)
    }

    var atEnd: Bool { pos >= end }

    /// A reader for the content of `t`, in the same buffer.
    @_optimize(size)
    func sub(_ t: Tlv, lenient: Bool = false) -> Reader { Reader(buf, t, lenient: lenient) }

    @_optimize(size)
    func finish() throws(RejectKind) {
        if pos != end { throw .certMalformed }
    }

    @inline(never)
    @_optimize(size)
    mutating func any() throws(RejectKind) -> Tlv {
        let start = pos
        guard pos + 2 <= end else { throw .certMalformed }
        let tag = buf[pos]
        if tag & 0x1F == 0x1F { throw .certMalformed }
        let l0 = buf[pos + 1]
        pos += 2
        var length = 0
        if l0 < 0x80 {
            length = Int(l0)
        } else if !lenient {
            if l0 == 0x81 {
                guard pos < end, buf[pos] >= 0x80 else { throw .certMalformed }
                length = Int(buf[pos])
                pos += 1
            } else if l0 == 0x82 {
                guard end - pos >= 2 else { throw .certMalformed }
                length = Int(buf[pos]) << 8 | Int(buf[pos + 1])
                guard length >= 0x100 else { throw .certMalformed }
                pos += 2
            } else {
                throw .certMalformed
            }
        } else {
            let n = Int(l0 & 0x7F)
            guard l0 != 0x80, l0 != 0xFF, end - pos >= n else { throw .certMalformed }
            for _ in 0..<n {
                if length >> 24 != 0 { throw .certMalformed }
                length = length << 8 | Int(buf[pos])
                pos += 1
            }
        }
        guard length <= end - pos else { throw .certMalformed }
        let lo = pos
        pos += length
        return Tlv(tag: tag, start: start, lo: lo, hi: pos)
    }

    @inline(never)
    @_optimize(size)
    mutating func read(_ tag: UInt8) throws(RejectKind) -> Tlv {
        let t = try any()
        if t.tag != tag { throw .certMalformed }
        return t
    }

    @inline(never)
    @_optimize(size)
    mutating func opt(_ tag: UInt8) throws(RejectKind) -> Tlv? {
        guard pos < end, buf[pos] == tag else { return nil }
        return try any()
    }

    /// Reads exactly one element with `tag` from the content of `t`.
    @inline(never)
    @_optimize(size)
    func single(_ t: Tlv, _ tag: UInt8, lenient: Bool = false) throws(RejectKind) -> Tlv {
        var r = sub(t, lenient: lenient)
        let x = try r.read(tag)
        try r.finish()
        return x
    }

    /// True if the content of `t` is equal to `bytes`.
    @_optimize(size)
    func equals(_ t: Tlv, _ bytes: [UInt8]) -> Bool {
        same(buf, t, bytes, Tlv.whole(bytes))
    }

    /// A DER BOOLEAN: 0x00 or 0xFF.
    @_optimize(size)
    func boolean(_ t: Tlv) throws(RejectKind) -> Bool {
        guard t.count == 1 else { throw .certMalformed }
        switch buf[t.lo] {
        case 0x00: return false
        case 0xFF: return true
        default: throw .certMalformed
        }
    }

    /// The content of a BIT STRING with zero unused bits, or nil.
    @_optimize(size)
    func bits(_ t: Tlv) -> Tlv? {
        guard t.count >= 1, buf[t.lo] == 0 else { return nil }
        return Tlv(tag: t.tag, start: t.start, lo: t.lo + 1, hi: t.hi)
    }
}

enum DER {
    static let boolean: UInt8 = 0x01
    static let integer: UInt8 = 0x02
    static let bitString: UInt8 = 0x03
    static let octetString: UInt8 = 0x04
    static let oid: UInt8 = 0x06
    static let utcTime: UInt8 = 0x17
    static let generalizedTime: UInt8 = 0x18
    static let sequence: UInt8 = 0x30
}
