/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation

/// `rc.x509.signature.v1.DetachedSignature { bytes cert_id = 1; bytes signature = 2; }`
///
/// The decoder follows the proto3 rules that prost (libdd-rc) uses:
/// - Unknown fields with wire types 0, 1, 2 and 5 are skipped.
/// - If a field occurs more than once, the last value wins.
/// - A missing field is empty.
/// It rejects groups (wire types 3 and 4), field number 0, bad varints,
/// lengths past the end of the input, and a known field with a wrong wire type.
struct DetachedSignature: Equatable {
    var certID: [UInt8] = []
    var signature: [UInt8] = []

    struct DecodeError: Error, CustomStringConvertible {
        let description: String
    }

    init(certID: [UInt8], signature: [UInt8]) {
        self.certID = certID
        self.signature = signature
    }

    init(protobuf bytes: [UInt8]) throws {
        var index = 0

        func varint() throws -> UInt64 {
            var result: UInt64 = 0
            for shift in stride(from: 0, to: 70, by: 7) {
                guard index < bytes.count else { throw DecodeError(description: "truncated varint") }
                let byte = bytes[index]
                index += 1
                // The tenth byte can only hold the top bit of a 64-bit value.
                if shift == 63 && byte > 1 { throw DecodeError(description: "varint overflow") }
                result |= UInt64(byte & 0x7F) << UInt64(shift)
                if byte & 0x80 == 0 { return result }
            }
            throw DecodeError(description: "varint is too long")
        }

        func skip(_ count: UInt64) throws {
            guard count <= UInt64(bytes.count - index) else {
                throw DecodeError(description: "field is past the end of the input")
            }
            index += Int(count)
        }

        func lengthDelimited() throws -> [UInt8] {
            let length = try varint()
            let start = index
            try skip(length)
            return Array(bytes[start..<index])
        }

        while index < bytes.count {
            let key = try varint()
            let fieldNumber = key >> 3
            let wireType = key & 0x7
            guard fieldNumber != 0 else { throw DecodeError(description: "field number 0") }
            guard fieldNumber <= 0x1FFF_FFFF else { throw DecodeError(description: "field number is too large") }

            switch (fieldNumber, wireType) {
            case (1, 2): certID = try lengthDelimited()
            case (2, 2): signature = try lengthDelimited()
            case (1, _), (2, _): throw DecodeError(description: "wrong wire type for field \(fieldNumber)")
            case (_, 0): _ = try varint()
            case (_, 1): try skip(8)
            case (_, 2): _ = try lengthDelimited()
            case (_, 5): try skip(4)
            default: throw DecodeError(description: "unsupported wire type \(wireType)")
            }
        }
    }
}
