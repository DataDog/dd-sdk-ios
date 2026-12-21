/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation

/// The subject of a rules-based evaluation: an optional targeting key and typed attributes.
internal struct RulesEvaluationContext: Equatable {
    /// `nil` when the subject has no targeting key. An empty string is a targeting key.
    var targetingKey: String?
    var attributes: [String: AnyValue]

    init(targetingKey: String?, attributes: [String: AnyValue] = [:]) {
        self.targetingKey = targetingKey
        self.attributes = attributes
    }

    init(_ context: FlagsEvaluationContext) {
        self.init(targetingKey: context.hasTargetingKey ? context.targetingKey : nil, attributes: context.attributes)
    }
}

/// A string that compares by Unicode scalars, as JavaScript, Rust and the Datadog backend compare strings.
/// Swift's `String` equality applies canonical equivalence, so `"é"` and `"e\u{301}"` would be equal.
internal struct RulesExactString: Hashable {
    let value: String

    init(_ value: String) {
        self.value = value
    }

    static func == (lhs: RulesExactString, rhs: RulesExactString) -> Bool {
        lhs.value.utf8.elementsEqual(rhs.value.utf8)
    }

    func hash(into hasher: inout Hasher) {
        for byte in value.utf8 {
            hasher.combine(byte)
        }
    }
}

internal extension Dictionary where Key == String {
    /// Looks up a key by Unicode scalars, without canonical equivalence.
    func exactValue(forKey key: String) -> Value? {
        guard let index = index(forKey: key), self[index].key.utf8.elementsEqual(key.utf8) else {
            return nil
        }
        return self[index].value
    }
}

/// Converts attribute values for conditions and sharding, as the server's evaluator does.
internal enum RulesCoercion {
    /// The string form of an attribute for membership, regular expression, hash and shard checks.
    /// Numbers use the server's format: `30.0` is `"30"`, and `1e21` is `"1000000000000000000000"`.
    /// An integer converts to a `Double` first, as the server reads every number as a `Double`.
    static func string(from value: AnyValue) -> String? {
        switch value {
        case .string(let value):
            return value
        case .bool(let value):
            return value ? "true" : "false"
        case .int(let value):
            return string(from: Double(value))
        case .double(let value):
            return string(from: value)
        case .dictionary, .array, .null:
            return nil
        }
    }

    /// The number form of an attribute for numeric conditions. A string converts as the server's evaluator reads it,
    /// with Rust's `f64` parsing: a decimal number, or `inf`, `infinity` or `nan` in any case, with an optional sign.
    /// A decimal number out of range becomes an infinity or zero, so `"1e400"` is infinity. `"0x10"`, `" 5"` and
    /// `"1_000"` do not convert. A NaN never matches a numeric condition.
    static func number(from value: AnyValue) -> Double? {
        switch value {
        case .int(let value):
            return Double(value)
        case .double(let value):
            return value
        case .string(let value):
            return number(from: value)
        case .bool, .dictionary, .array, .null:
            return nil
        }
    }

    /// Parses a numeric string as Rust's `f64` `parse` does.
    static func number(from text: String) -> Double? {
        if isDecimalNumber(text) {
            // `Double(_:)` rounds out-of-range values to an infinity or zero, as Rust does.
            return Double(text)
        }
        var bytes = text.utf8[...]
        var sign = 1.0
        if let first = bytes.first, first == UInt8(ascii: "+") || first == UInt8(ascii: "-") {
            sign = first == UInt8(ascii: "-") ? -1 : 1
            bytes = bytes.dropFirst()
        }
        // ASCII letters only, compared without case.
        let lowercased = bytes.map { (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains($0) ? $0 + 32 : $0 }
        if lowercased.elementsEqual("inf".utf8) || lowercased.elementsEqual("infinity".utf8) {
            return sign * .infinity
        }
        if lowercased.elementsEqual("nan".utf8) {
            return .nan
        }
        return nil
    }

    /// Formats a `Double` like Rust's `f64` `Display`: the shortest digits that round-trip, without an exponent.
    /// For example `30.0` is `"30"`, `1e-7` is `"0.0000001"`, `-0.0` is `"-0"` and infinity is `"inf"`.
    static func string(from value: Double) -> String {
        if value.isNaN {
            return "NaN"
        }
        if value.isInfinite {
            return value < 0 ? "-inf" : "inf"
        }
        // `description` has the same shortest round-trip digits, sometimes with an exponent: `1e-07`, `30.0`.
        var text = Substring(value.description)
        let isNegative = text.hasPrefix("-")
        if isNegative {
            text = text.dropFirst()
        }
        var exponent = 0
        if let marker = text.firstIndex(where: { $0 == "e" || $0 == "E" }) {
            exponent = Int(text[text.index(after: marker)...]) ?? 0
            text = text[..<marker]
        }
        let parts = text.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        let integerDigits = parts[0]
        var digits = Array(integerDigits.utf8) + (parts.count > 1 ? Array(parts[1].utf8) : [])
        // The decimal point comes after `point` digits.
        var point = integerDigits.utf8.count + exponent
        let zero = UInt8(ascii: "0")
        while digits.first == zero {
            digits.removeFirst()
            point -= 1
        }
        while digits.last == zero {
            digits.removeLast()
        }

        var result = isNegative ? "-" : ""
        if digits.isEmpty {
            return result + "0"
        }
        if point <= 0 {
            result += "0." + String(repeating: "0", count: -point) + String(decoding: digits, as: UTF8.self)
        } else if point >= digits.count {
            result += String(decoding: digits, as: UTF8.self) + String(repeating: "0", count: point - digits.count)
        } else {
            result += String(decoding: digits[..<point], as: UTF8.self) + "." + String(decoding: digits[point...], as: UTF8.self)
        }
        return result
    }

    /// Whether `text` is a decimal number: an optional sign, digits with an optional decimal point, and an
    /// optional exponent. This is Rust's `f64` syntax without `inf` and `NaN`, and the browser's syntax.
    static func isDecimalNumber(_ text: String) -> Bool {
        var bytes = text.utf8[...]
        func isDigit(_ byte: UInt8) -> Bool {
            (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
        }
        func dropDigits() -> Int {
            let count = bytes.prefix(while: isDigit).count
            bytes = bytes.dropFirst(count)
            return count
        }
        if bytes.first == UInt8(ascii: "+") || bytes.first == UInt8(ascii: "-") {
            bytes = bytes.dropFirst()
        }
        var digitCount = dropDigits()
        if bytes.first == UInt8(ascii: ".") {
            bytes = bytes.dropFirst()
            digitCount += dropDigits()
        }
        guard digitCount > 0 else {
            return false
        }
        if bytes.first == UInt8(ascii: "e") || bytes.first == UInt8(ascii: "E") {
            bytes = bytes.dropFirst()
            if bytes.first == UInt8(ascii: "+") || bytes.first == UInt8(ascii: "-") {
                bytes = bytes.dropFirst()
            }
            guard dropDigits() > 0 else {
                return false
            }
        }
        return bytes.isEmpty
    }
}
