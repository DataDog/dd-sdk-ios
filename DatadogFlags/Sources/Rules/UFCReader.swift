/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation

/// An error that occurs when data is not a valid rules-based configuration.
/// `wireTypeMismatch` means a field has an unexpected wire type: `UFCMessage` decoding skips such a field.
internal enum UFCDecodingError: Error, Equatable {
    case truncated, malformedVarint, invalidWireType, invalidFieldNumber, invalidUTF8, wireTypeMismatch
    /// An end-group tag without a matching start-group tag.
    case unmatchedEndGroup
    /// Messages and groups nested deeper than `UFCReader.maxDepth`.
    case tooDeep
}

/// The protobuf wire types. proto3 has no group fields, but a group can arrive as an unknown field, so it is skipped.
internal enum UFCWireType: UInt8 { case varint = 0, fixed64 = 1, lengthDelimited = 2, startGroup = 3, endGroup = 4, fixed32 = 5 }

/// One field header: the field number and its wire type.
internal struct UFCField {
    let number: Int
    let wireType: UFCWireType
}

/// A schema message. Each type only maps its field numbers; the shared extension runs the loop.
internal protocol UFCMessage {
    /// `true` for a map entry. SwiftProtobuf reads map entries with other header and nesting rules: see `merge(_:depthBudget:)`.
    static var isMapEntry: Bool { get }
    init()
    mutating func decode(_ field: UFCField, from reader: inout UFCReader) throws
}

extension UFCMessage {
    static var isMapEntry: Bool { false }

    /// Decodes a message from its bytes.
    init(_ bytes: UnsafeRawBufferPointer) throws {
        self.init()
        try merge(bytes, depthBudget: UFCReader.maxDepth)
    }

    /// Decodes the fields of `bytes` into this message. A field that is already set follows the proto3 merge rules:
    /// a later scalar value wins, a repeated field appends, and a singular message merges (see `UFCReader.message`).
    ///
    /// These rules follow SwiftProtobuf, so that both decoders accept and reject the same bytes:
    /// - A known field with an unexpected wire type is skipped like an unknown field.
    /// - A field header is at most 5 bytes in a message. In a map entry, it is any varint below `UInt32.max`.
    /// - A message is one nesting level. A map entry is not.
    mutating func merge(_ bytes: UnsafeRawBufferPointer, depthBudget: Int) throws {
        var reader = UFCReader(bytes, depthBudget: depthBudget)
        if !Self.isMapEntry {
            try reader.enterNestedLevel()
        }
        while let field = try reader.nextField(shortHeader: !Self.isMapEntry) {
            do {
                try decode(field, from: &reader)
            } catch UFCDecodingError.wireTypeMismatch {
                try reader.skip(field) // Other protobuf decoders also skip a known field with the wrong wire type.
            }
        }
    }
}

/// An open protobuf enum: unknown values are kept.
internal protocol UFCEnum: RawRepresentable, Equatable where RawValue == Int32 { init(rawValue: Int32) }

/// Reads the protobuf wire format from a byte buffer, which must stay valid while the reader is in use.
/// It only decodes; the SDK never encodes this format.
internal struct UFCReader {
    /// The deepest nesting of messages and groups that the decoder accepts, as in SwiftProtobuf. It also limits the recursion.
    static let maxDepth = 100

    private let bytes: UnsafeRawBufferPointer
    private var index = 0
    /// How many more levels of nested messages and groups the bytes can open.
    private var depthBudget: Int

    init(_ bytes: UnsafeRawBufferPointer, depthBudget: Int = UFCReader.maxDepth) {
        self.bytes = bytes
        self.depthBudget = depthBudget
    }

    /// Reads the next field header, or returns `nil` at the end of the buffer.
    /// - Parameter shortHeader: `true` in a message, where SwiftProtobuf reads at most 5 header bytes. See `header(short:)`.
    mutating func nextField(shortHeader: Bool = true) throws -> UFCField? {
        guard index < bytes.count else {
            return nil
        }
        let field = try header(short: shortHeader)
        guard field.wireType != .endGroup else { throw UFCDecodingError.unmatchedEndGroup }
        return field
    }

    /// Skips a field value by its wire type, so a newer schema does not break this decoder.
    /// Data that matches the schema needs no skip, so it is not inlined into each message decoder. This keeps the decoder small.
    @inline(never)
    mutating func skip(_ field: UFCField) throws {
        switch field.wireType {
        case .varint: _ = try varint()
        case .fixed64: _ = try take(8)
        case .lengthDelimited: _ = try take(varint())
        case .startGroup: try skipGroup(field.number)
        case .endGroup: throw UFCDecodingError.unmatchedEndGroup
        case .fixed32: _ = try take(4)
        }
    }

    /// Counts one more level of nesting, and throws if the bytes nest deeper than `maxDepth`.
    mutating func enterNestedLevel() throws {
        depthBudget -= 1
        guard depthBudget >= 0 else { throw UFCDecodingError.tooDeep }
    }

    // MARK: - Typed values: each one throws `wireTypeMismatch` before it reads anything.

    mutating func uint32(_ field: UFCField) throws -> UInt32 { UInt32(truncatingIfNeeded: try uint64(field)) }
    mutating func int32(_ field: UFCField) throws -> Int32 { Int32(truncatingIfNeeded: try uint64(field)) }
    mutating func int64(_ field: UFCField) throws -> Int64 { Int64(bitPattern: try uint64(field)) }
    mutating func bool(_ field: UFCField) throws -> Bool { try uint64(field) != 0 }
    mutating func data(_ field: UFCField) throws -> Data { Data(try lengthDelimited(field)) }
    mutating func enumeration<E: UFCEnum>(_ field: UFCField) throws -> E { E(rawValue: try int32(field)) }

    /// Reads a singular message. If the field is already set, proto3 merges the two values, so pass the current value
    /// as `existing`: the new fields are decoded into a copy of it. A message with arrays uses `mergeMessage(_:into:)`.
    mutating func message<M: UFCMessage>(_ field: UFCField, merging existing: M? = nil) throws -> M {
        var message = existing ?? M()
        try mergeMessage(field, into: &message)
        return message
    }

    /// Decodes a message field into `message`, in place. proto3 merges a message field that appears more than once.
    /// If `message` has no other owner, its arrays grow without a copy. Then a message that the bytes split over
    /// many occurrences decodes in linear time.
    mutating func mergeMessage<M: UFCMessage>(_ field: UFCField, into message: inout M) throws {
        let body = try lengthDelimited(field)
        try message.merge(body, depthBudget: depthBudget)
    }

    mutating func uint64(_ field: UFCField) throws -> UInt64 {
        try expect(field, .varint)
        return try varint()
    }

    mutating func double(_ field: UFCField) throws -> Double {
        try expect(field, .fixed64)
        return Double(bitPattern: UInt64(littleEndian: try take(8).loadUnaligned(as: UInt64.self)))
    }

    mutating func string(_ field: UFCField) throws -> String {
        let raw = try lengthDelimited(field)
        // The strict UTF-8 check of SwiftProtobuf, the same on every OS version.
        var parser = Unicode.UTF8.ForwardParser()
        var iterator = raw.makeIterator()
        while true {
            switch parser.parseScalar(from: &iterator) {
            case .valid: continue
            case .error: throw UFCDecodingError.invalidUTF8
            case .emptyInput: return String(decoding: raw, as: UTF8.self)
            }
        }
    }

    /// Appends a `repeated uint32` value. Protobuf allows the packed and the unpacked encoding.
    mutating func appendUInt32(_ field: UFCField, to values: inout [UInt32]) throws {
        if field.wireType == .lengthDelimited {
            var packed = UFCReader(try lengthDelimited(field))
            while packed.index < packed.bytes.count {
                values.append(UInt32(truncatingIfNeeded: try packed.varint()))
            }
        } else {
            values.append(try uint32(field))
        }
    }

    // MARK: - Wire format

    /// Reads a field header: a varint with the field number and the wire type.
    ///
    /// SwiftProtobuf reads the header of a message field in at most 5 bytes (`short`). It reads the header of a map entry
    /// field or a group field as a varint of up to 10 bytes. Both must be below `UInt32.max`, so the field number has at
    /// most 29 bits. It must not be 0, and the wire type must be known.
    private mutating func header(short: Bool) throws -> UFCField {
        let start = index
        let tag = try varint()
        guard tag < UInt32.max, !short || index - start <= 5 else { throw UFCDecodingError.malformedVarint }
        guard let wireType = UFCWireType(rawValue: UInt8(tag & 0x7)) else { throw UFCDecodingError.invalidWireType }
        guard tag >> 3 != 0 else { throw UFCDecodingError.invalidFieldNumber }
        return UFCField(number: Int(tag >> 3), wireType: wireType)
    }

    /// Skips the fields of an unknown group up to its end tag. Each group is one nesting level.
    private mutating func skipGroup(_ number: Int) throws {
        try enterNestedLevel()
        while true {
            guard index < bytes.count else { throw UFCDecodingError.truncated }
            let field = try header(short: false)
            if field.wireType == .endGroup {
                guard field.number == number else { throw UFCDecodingError.unmatchedEndGroup }
                depthBudget += 1
                return
            }
            try skip(field)
        }
    }

    private func expect(_ field: UFCField, _ wireType: UFCWireType) throws {
        guard field.wireType == wireType else { throw UFCDecodingError.wireTypeMismatch }
    }

    private mutating func lengthDelimited(_ field: UFCField) throws -> UnsafeRawBufferPointer {
        try expect(field, .lengthDelimited)
        let length = try varint()
        // Like SwiftProtobuf, reject a length of 2 GiB or more in a field that is decoded (an unknown field is only skipped).
        guard length < 0x7FFF_FFFF else { throw UFCDecodingError.truncated }
        return try take(length)
    }

    /// Reads a varint of up to 10 bytes. Bits above 64 are dropped.
    private mutating func varint() throws -> UInt64 {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        while shift < 70 {
            guard index < bytes.count else { throw UFCDecodingError.truncated }
            let byte = bytes[index]
            index += 1
            result |= UInt64(byte & 0x7F) << shift
            if byte < 0x80 {
                return result
            }
            shift += 7
        }
        throw UFCDecodingError.malformedVarint
    }

    /// Returns the next `count` bytes and moves past them.
    private mutating func take(_ count: UInt64) throws -> UnsafeRawBufferPointer {
        guard count <= UInt64(bytes.count - index) else { throw UFCDecodingError.truncated }
        let start = index
        index += Int(count)
        return UnsafeRawBufferPointer(rebasing: bytes[start..<index])
    }
}

extension UFCReader {
    /// Returns the message without its top-level fields that have the field number `number`. Every other field keeps its
    /// exact bytes, in order. The SDK cannot encode a configuration, so the configuration ID uses this to leave out
    /// `created_at` from the raw body.
    /// - Throws: A `UFCDecodingError` if the top-level fields cannot be read.
    static func removingFields(numbered number: Int, from message: Data) throws -> Data {
        try message.withUnsafeBytes { bytes in
            var reader = UFCReader(bytes)
            var result = Data(capacity: bytes.count)
            var start = 0
            while let field = try reader.nextField() {
                try reader.skip(field)
                if field.number != number {
                    result.append(contentsOf: bytes[start..<reader.index])
                }
                start = reader.index
            }
            return result
        }
    }
}
