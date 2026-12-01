/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation

/// A failure to read DER. The reader never reads outside its bounds.
struct DERError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

/// One DER element (tag, length, value). Indexes point into `bytes`.
struct DERElement {
    let tag: UInt8
    /// The index of the first byte of the tag.
    let start: Int
    /// The index of the first value byte.
    let valueStart: Int
    /// The index after the last value byte.
    let end: Int
    let bytes: [UInt8]

    var value: ArraySlice<UInt8> { bytes[valueStart..<end] }
    /// The full tag-length-value encoding.
    var encoded: ArraySlice<UInt8> { bytes[start..<end] }
    var isEmpty: Bool { valueStart == end }

    /// A reader for the content of a constructed element.
    func reader() -> DERReader { DERReader(bytes: bytes, start: valueStart, end: end) }
}

/// A strict DER reader.
///
/// - Single-byte tags only (no high tag numbers).
/// - Definite, minimal lengths only (no indefinite form, no leading zeros).
/// - Every length is checked against the remaining bytes.
struct DERReader {
    static let maxLengthBytes = 4

    let bytes: [UInt8]
    private(set) var position: Int
    let end: Int

    init(bytes: [UInt8]) {
        self.init(bytes: bytes, start: 0, end: bytes.count)
    }

    init(bytes: [UInt8], start: Int, end: Int) {
        self.bytes = bytes
        self.position = start
        self.end = end
    }

    var atEnd: Bool { position >= end }

    func peekTag() -> UInt8? { atEnd ? nil : bytes[position] }

    mutating func read() throws -> DERElement {
        let start = position
        guard position < end else { throw DERError("unexpected end of data") }
        let tag = bytes[position]
        guard tag & 0x1F != 0x1F else { throw DERError("high tag number form is not supported") }
        position += 1

        guard position < end else { throw DERError("missing length") }
        let first = bytes[position]
        position += 1
        var length = 0
        if first < 0x80 {
            length = Int(first)
        } else {
            let count = Int(first & 0x7F)
            guard count != 0 else { throw DERError("indefinite length is not DER") }
            guard count <= DERReader.maxLengthBytes else { throw DERError("length is too large") }
            guard end - position >= count else { throw DERError("truncated length") }
            guard bytes[position] != 0 else { throw DERError("length has a leading zero") }
            for _ in 0..<count {
                length = (length << 8) | Int(bytes[position])
                position += 1
            }
            guard length >= 0x80 else { throw DERError("length is not minimal") }
        }
        guard length <= end - position else { throw DERError("length is past the end of data") }
        let valueStart = position
        position += length
        return DERElement(tag: tag, start: start, valueStart: valueStart, end: position, bytes: bytes)
    }

    mutating func read(tag: UInt8) throws -> DERElement {
        let element = try read()
        guard element.tag == tag else {
            throw DERError("expected tag \(tag), got \(element.tag)")
        }
        return element
    }

    /// Reads an element only if the next tag is `tag`.
    mutating func readOptional(tag: UInt8) throws -> DERElement? {
        guard peekTag() == tag else { return nil }
        return try read()
    }

    func expectEnd() throws {
        guard atEnd else { throw DERError("trailing data") }
    }
}

enum DERTag {
    static let boolean: UInt8 = 0x01
    static let integer: UInt8 = 0x02
    static let bitString: UInt8 = 0x03
    static let octetString: UInt8 = 0x04
    static let null: UInt8 = 0x05
    static let oid: UInt8 = 0x06
    static let utcTime: UInt8 = 0x17
    static let generalizedTime: UInt8 = 0x18
    static let sequence: UInt8 = 0x30
    static let set: UInt8 = 0x31

    static func contextConstructed(_ n: UInt8) -> UInt8 { 0xA0 | n }
    static func contextPrimitive(_ n: UInt8) -> UInt8 { 0x80 | n }
}

extension DERElement {
    /// A DER BOOLEAN must be 0x00 or 0xFF.
    func boolValue() throws -> Bool {
        guard tag == DERTag.boolean, end - valueStart == 1 else { throw DERError("bad BOOLEAN") }
        switch bytes[valueStart] {
        case 0x00: return false
        case 0xFF: return true
        default: throw DERError("BOOLEAN is not DER")
        }
    }

    /// The content bytes of a minimal, non-negative INTEGER (leading 0x00 removed).
    func unsignedIntegerBytes() throws -> ArraySlice<UInt8> {
        guard tag == DERTag.integer else { throw DERError("expected INTEGER") }
        let v = value
        guard let first = v.first else { throw DERError("empty INTEGER") }
        if v.count > 1 {
            let second = v[v.startIndex + 1]
            if first == 0x00 && second & 0x80 == 0 { throw DERError("INTEGER is not minimal") }
            if first == 0xFF && second & 0x80 != 0 { throw DERError("INTEGER is not minimal") }
        }
        guard first & 0x80 == 0 else { throw DERError("negative INTEGER") }
        return first == 0x00 && v.count > 1 ? v.dropFirst() : v
    }

    /// A small non-negative INTEGER (used for version and pathLenConstraint).
    func smallUnsignedInteger(max: Int) throws -> Int {
        let v = try unsignedIntegerBytes()
        guard v.count <= 2 else { throw DERError("INTEGER is too large") }
        let n = v.reduce(0) { ($0 << 8) | Int($1) }
        guard n <= max else { throw DERError("INTEGER is too large") }
        return n
    }

    /// The content of a BIT STRING with zero unused bits.
    func bitStringBytes() throws -> ArraySlice<UInt8> {
        guard tag == DERTag.bitString, let unused = value.first else { throw DERError("bad BIT STRING") }
        guard unused == 0 else { throw DERError("BIT STRING has unused bits") }
        return value.dropFirst()
    }
}
