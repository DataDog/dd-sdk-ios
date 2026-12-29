/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest

@testable import DatadogFlags

final class UFCReaderTests: XCTestCase {
    private let varintField = UFCField(number: 1, wireType: .varint)
    private let fixed64Field = UFCField(number: 1, wireType: .fixed64)
    private let bytesField = UFCField(number: 1, wireType: .lengthDelimited)
    /// The longest valid varint (10 bytes): `UInt64.max`, or -1 as a signed integer.
    private let maxVarint = [UInt8](repeating: 0xFF, count: 9) + [0x01]

    private func read<T>(_ bytes: [UInt8], _ body: (inout UFCReader) throws -> T) throws -> T {
        try bytes.withUnsafeBytes { buffer in
            var reader = UFCReader(buffer)
            return try body(&reader)
        }
    }

    /// Calls `body` for each field of `bytes`, in order.
    private func readFields(_ bytes: [UInt8], _ body: (inout UFCReader, UFCField) throws -> Void) throws {
        try read(bytes) { reader in
            while let field = try reader.nextField() {
                try body(&reader, field)
            }
        }
    }

    private func skipFirstField(_ reader: inout UFCReader) throws {
        let field = try XCTUnwrap(reader.nextField())
        try reader.skip(field)
    }

    private func assertThrows<T>(_ expected: UFCDecodingError, _ bytes: [UInt8], _ body: (inout UFCReader) throws -> T, line: UInt = #line) {
        XCTAssertThrowsError(try read(bytes, body), line: line) { XCTAssertEqual($0 as? UFCDecodingError, expected, line: line) }
    }

    func testReadsFieldHeadersAndSkipsUnknownFields() throws {
        // One field of each wire type. Field 1000 has a two-byte tag. Each skip must stop at the next field header.
        let bytes: [UInt8] = [0x08, 0x96, 0x01, 0x11, 1, 2, 3, 4, 5, 6, 7, 8, 0x1A, 0x02, 0xAA, 0xBB, 0xC5, 0x3E, 1, 2, 3, 4]
        var fields: [String] = []
        try readFields(bytes) { reader, field in
            fields.append("\(field.number):\(field.wireType)")
            try reader.skip(field)
        }
        XCTAssertEqual(fields, ["1:varint", "2:fixed64", "3:lengthDelimited", "1000:fixed32"])
    }

    func testRejectsInvalidFieldHeaders() {
        assertThrows(.invalidFieldNumber, [0x00, 0x01]) { try $0.nextField() }
        assertThrows(.invalidWireType, [0x0E]) { try $0.nextField() } // wire type 6
        assertThrows(.invalidWireType, [0x0F]) { try $0.nextField() } // wire type 7
        assertThrows(.unmatchedEndGroup, [0x0C]) { try $0.nextField() } // wire type 4, end group, outside a group
        assertThrows(.truncated, [0x80]) { try $0.nextField() }
    }

    func testLimitsFieldHeadersToFiveBytesInMessagesOnly() throws {
        // Field 1, length-delimited, as a padded varint. SwiftProtobuf reads at most 5 header bytes in a message,
        // but reads a map entry header (and a group header) as any varint below `UInt32.max`.
        let fiveBytes: [UInt8] = [0x8A, 0x80, 0x80, 0x80, 0x00]
        let sixBytes: [UInt8] = [0x8A, 0x80, 0x80, 0x80, 0x80, 0x00]
        XCTAssertEqual(try read(fiveBytes) { try $0.nextField()?.number }, 1)
        assertThrows(.malformedVarint, sixBytes) { try $0.nextField() }
        assertThrows(.malformedVarint, [0x8A, 0x80, 0x80, 0x80, 0x10]) { try $0.nextField() } // 5 bytes, but 2^32 or more
        XCTAssertEqual(try read(sixBytes) { try $0.nextField(shortHeader: false)?.number }, 1)
        XCTAssertEqual(try read([0xFD, 0xFF, 0xFF, 0xFF, 0x0F]) { try $0.nextField()?.number }, 0x1FFF_FFFF) // largest field number
    }

    func testSkipsUnknownGroups() throws {
        // Field 1000 is a group with a varint and a nested group (field 1001) inside. Field 2 follows it.
        let group: [UInt8] = [0xC3, 0x3E, 0x08, 0x01, 0xCB, 0x3E, 0xCC, 0x3E, 0xC4, 0x3E]
        var fields: [Int] = []
        try readFields(group + [0x10, 0x07]) { reader, field in
            fields.append(field.number)
            try reader.skip(field)
        }
        XCTAssertEqual(fields, [1_000, 2])
        assertThrows(.unmatchedEndGroup, [0xC3, 0x3E, 0xCC, 0x3E]) { try skipFirstField(&$0) } // ends group 1001
        assertThrows(.truncated, [0xC3, 0x3E, 0x08, 0x01]) { try skipFirstField(&$0) } // no end tag
    }

    func testRejectsNestingDeeperThanSwiftProtobuf() throws {
        // The top-level message is one level, so it can hold 99 nested groups. Each group is 2 + 2 header bytes.
        func nestedGroups(_ depth: Int) -> [UInt8] {
            [UInt8](repeating: 0xC3, count: depth).flatMap { [$0, 0x3E] } + [UInt8](repeating: 0xC4, count: depth).flatMap { [$0, 0x3E] }
        }
        XCTAssertNoThrow(try nestedGroups(99).withUnsafeBytes { try UFCTimestamp($0) })
        XCTAssertThrowsError(try nestedGroups(100).withUnsafeBytes { try UFCTimestamp($0) }) {
            XCTAssertEqual($0 as? UFCDecodingError, .tooDeep)
        }
    }

    func testReadsVarints() throws {
        XCTAssertEqual(try read([0x00]) { try $0.uint64(varintField) }, 0)
        XCTAssertEqual(try read([0x96, 0x01]) { try $0.uint64(varintField) }, 150)
        XCTAssertEqual(try read(maxVarint) { try $0.uint64(varintField) }, .max)
        XCTAssertEqual(try read(maxVarint) { try $0.int64(varintField) }, -1)
        XCTAssertEqual(try read(maxVarint) { try $0.int32(varintField) }, -1)
        assertThrows(.malformedVarint, [0xFF] + maxVarint) { try $0.uint64(varintField) } // 11 bytes
        assertThrows(.truncated, [0xFF]) { try $0.uint64(varintField) }
    }

    func testReadsDoublesAndStrings() throws {
        XCTAssertEqual(try read([0, 0, 0, 0, 0, 0, 0x04, 0x40]) { try $0.double(fixed64Field) }, 2.5) // little-endian IEEE 754
        assertThrows(.truncated, [0, 0, 0]) { try $0.double(fixed64Field) }
        XCTAssertEqual(try read([0x04, 0x66, 0xC3, 0xA9, 0x65]) { try $0.string(bytesField) }, "fée")
        XCTAssertEqual(try read([0x00]) { try $0.string(bytesField) }, "")
        assertThrows(.invalidUTF8, [0x02, 0xC3, 0x28]) { try $0.string(bytesField) }
        assertThrows(.truncated, [0x05, 0x01]) { try $0.data(bytesField) } // the length goes past the end
        assertThrows(.truncated, [0xFF, 0xFF, 0xFF, 0xFF, 0x07]) { try $0.data(bytesField) } // 2 GiB, which SwiftProtobuf rejects
    }

    func testValidatesUTF8LikeSwiftProtobuf() throws {
        let invalid: [[UInt8]] = [
            [0xC0, 0x80], // overlong encoding of U+0000
            [0xED, 0xA0, 0x80], // UTF-16 surrogate U+D800
            [0xF4, 0x90, 0x80, 0x80], // above U+10FFFF
            [0xE2, 0x82], // truncated sequence
            [0x80], // continuation byte alone
        ]
        for bytes in invalid {
            assertThrows(.invalidUTF8, [UInt8(bytes.count)] + bytes) { try $0.string(bytesField) }
        }
        // Valid UTF-8 is kept as is, including a byte order mark, NUL and a noncharacter.
        XCTAssertEqual(try read([0x04, 0xEF, 0xBB, 0xBF, 0x41]) { try $0.string(bytesField) }, "\u{FEFF}A")
        XCTAssertEqual(try read([0x03, 0x41, 0x00, 0x42]) { try $0.string(bytesField) }, "A\u{0}B")
        XCTAssertEqual(try read([0x03, 0xEF, 0xBF, 0xBE]) { try $0.string(bytesField) }, "\u{FFFE}")
    }

    func testReadsPackedAndUnpackedRepeatedUInt32() throws {
        // `0x08 0x03` is one unpacked varint. `0x0A 0x03` is a packed run of 3 bytes with the varints 7 and 150.
        var values: [UInt32] = []
        try readFields([0x08, 0x03, 0x0A, 0x03, 0x07, 0x96, 0x01, 0x0A, 0x00]) { try $0.appendUInt32($1, to: &values) }
        XCTAssertEqual(values, [3, 7, 150])
        // A packed run that ends inside a varint.
        assertThrows(.truncated, [0x0A, 0x01, 0x80]) { reader in
            let field = try XCTUnwrap(reader.nextField())
            try reader.appendUInt32(field, to: &values)
        }
    }

    func testSkipsKnownFieldsWithTheWrongWireType() throws {
        // A typed accessor throws before it reads anything.
        assertThrows(.wireTypeMismatch, [0x01]) { try $0.uint32(bytesField) }
        // A message skips it like an unknown field: `seconds` (field 1) comes as a fixed32 and keeps its default value.
        let bytes: [UInt8] = [0x0D, 1, 2, 3, 4, 0x18, 0x05, 0x10, 0x07] // field 1 as a fixed32, unknown field 3, nanos 7
        let timestamp = try bytes.withUnsafeBytes { try UFCTimestamp($0) }
        XCTAssertEqual(timestamp.seconds, 0)
        XCTAssertEqual(timestamp.nanos, 7)
    }
}
