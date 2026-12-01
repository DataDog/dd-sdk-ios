/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import CryptoKit
import Foundation

/// The first 128 bits of a SHA-256 digest. The persistent exposure cache stores only digests, never subject data.
internal struct ExposureDigest: Hashable {
    let high: UInt64
    let low: UInt64
}

/// One exposure, keyed like an entry of the browser SDK's exposure cache.
///
/// The key is the flag and the subject: the flag key, the targeting key and the attributes. The value adds the allocation,
/// the variant, the serial ID and the configuration ID. A repeat exposure has the same key and the same value.
/// A change of attributes makes another key, and a change of assignment or configuration makes another value,
/// so each is a new exposure. Split features and the reason are not part of the entry, as in the browser SDK.
internal struct ExposureCacheEntry: Equatable {
    let key: ExposureDigest
    let value: ExposureDigest

    /// - Parameter subject: The context without the reserved assignment token.
    init(flagKey: String, subject: FlagsEvaluationContext, assignment: FlagAssignment, configurationID: String?) {
        var key = ExposureDigestBuilder(purpose: .entryKey)
        key.append(string: flagKey)
        key.append(string: subject.targetingKey)
        key.append(attributes: subject.attributes)
        let keyDigest = key.finalize()

        var value = ExposureDigestBuilder(purpose: .entryValue)
        value.append(digest: keyDigest)
        value.append(string: assignment.allocationKey)
        value.append(string: assignment.variationKey)
        value.append(optionalInteger: assignment.serialID)
        value.append(optionalString: configurationID)

        self.key = keyDigest
        self.value = value.finalize()
    }

    init(key: ExposureDigest, value: ExposureDigest) {
        self.key = key
        self.value = value
    }
}

/// Feeds an unambiguous encoding of its input to SHA-256, so equal inputs give equal digests in every process.
///
/// Every element starts with a type tag, and strings and collections start with their length.
/// Dictionary keys are sorted by their UTF-8 bytes. Numbers compare as JSON numbers, as in the browser SDK:
/// `.int(30)` equals `.double(30)`, and `-0.0` equals `0.0`.
internal struct ExposureDigestBuilder {
    enum Purpose: UInt8 {
        case entryKey = 1
        case entryValue = 2
        case scope = 3
    }

    private enum Tag: UInt8 {
        case absent = 0
        case string = 1
        case integer = 2
        case number = 3
        case null = 4
        case boolean = 5
        case array = 6
        case dictionary = 7
        case digest = 8
    }

    private var hasher = SHA256()

    init(purpose: Purpose) {
        append(byte: purpose.rawValue)
    }

    mutating func append(string: String) {
        append(tag: .string)
        var string = string
        string.withUTF8 { bytes in
            append(length: bytes.count)
            hasher.update(bufferPointer: UnsafeRawBufferPointer(bytes))
        }
    }

    mutating func append(optionalString: String?) {
        guard let optionalString else {
            append(tag: .absent)
            return
        }
        append(string: optionalString)
    }

    mutating func append(optionalInteger: Int?) {
        guard let optionalInteger else {
            append(tag: .absent)
            return
        }
        append(tag: .integer)
        append(uint64: UInt64(bitPattern: Int64(optionalInteger)))
    }

    mutating func append(digest: ExposureDigest) {
        append(tag: .digest)
        append(uint64: digest.high)
        append(uint64: digest.low)
    }

    mutating func append(attributes: [String: AnyValue]) {
        append(length: attributes.count)
        // Dictionary order changes between processes. Canonically equivalent keys cannot share a dictionary,
        // so the UTF-8 order is total.
        for (key, value) in attributes.sorted(by: { $0.key.utf8.lexicographicallyPrecedes($1.key.utf8) }) {
            append(string: key)
            append(value: value)
        }
    }

    mutating func append(value: AnyValue) {
        switch value {
        case .null:
            append(tag: .null)
        case .bool(let value):
            append(tag: .boolean)
            append(byte: value ? 1 : 0)
        case .int(let value):
            if let number = Double(exactly: value) {
                append(number: number)
            } else {
                append(tag: .integer)
                append(uint64: UInt64(bitPattern: Int64(value)))
            }
        case .double(let value):
            append(number: value)
        case .string(let value):
            append(string: value)
        case .array(let values):
            append(tag: .array)
            append(length: values.count)
            values.forEach { append(value: $0) }
        case .dictionary(let values):
            append(tag: .dictionary)
            append(attributes: values)
        }
    }

    func finalize() -> ExposureDigest {
        var high: UInt64 = 0
        var low: UInt64 = 0
        for (index, byte) in hasher.finalize().prefix(16).enumerated() {
            if index < 8 {
                high = high << 8 | UInt64(byte)
            } else {
                low = low << 8 | UInt64(byte)
            }
        }
        return ExposureDigest(high: high, low: low)
    }

    private mutating func append(number: Double) {
        append(tag: .number)
        // Every NaN is one value, and zero has one sign.
        let canonical = number.isNaN ? Double.nan : (number == 0 ? 0 : number)
        append(uint64: canonical.bitPattern)
    }

    private mutating func append(length: Int) {
        append(uint64: UInt64(length))
    }

    private mutating func append(tag: Tag) {
        append(byte: tag.rawValue)
    }

    private mutating func append(byte: UInt8) {
        withUnsafeBytes(of: byte) { hasher.update(bufferPointer: $0) }
    }

    private mutating func append(uint64 value: UInt64) {
        withUnsafeBytes(of: value.littleEndian) { hasher.update(bufferPointer: $0) }
    }
}
