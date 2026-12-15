/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation

/// A strict parser and serializer for the RFC 8941 Structured Fields that response signing reads:
/// dictionaries, inner lists, parameters, and the bare item types integer, decimal, string, token, byte sequence
/// and boolean. It rejects RFC 9651 dates and display strings.
///
/// Unlike RFC 8941, the parser keeps every dictionary member and every parameter in order, also when a key occurs
/// twice. The caller decides: the verifier rejects a duplicate where the profile asks for it.
internal enum FlagsStructuredFields {
    struct SyntaxError: Error {}

    enum BareItem: Equatable {
        case integer(Int64)
        /// The canonical RFC 8941 serialization, for example `1.5` or `-0.25`.
        case decimal(String)
        case string(String)
        case token(String)
        case bytes(Data)
        case boolean(Bool)
    }

    typealias Parameters = [(key: String, value: BareItem)]

    struct Item {
        let value: BareItem
        let parameters: Parameters
    }

    enum Member {
        case item(Item)
        case innerList([Item], parameters: Parameters)
    }

    typealias Dictionary = [(key: String, member: Member)]

    /// RFC 8941 section 4.2.2. The field value must be ASCII. Leading and trailing spaces are discarded.
    static func parseDictionary(_ value: String) throws -> Dictionary {
        var parser = Parser(value)
        return try parser.dictionary()
    }

    // MARK: - Serialization (RFC 8941 section 4.1)

    static func serialize(innerList items: [Item], parameters: Parameters) -> String {
        "(" + items.map(serialize(item:)).joined(separator: " ") + ")" + serialize(parameters: parameters)
    }

    static func serialize(item: Item) -> String {
        serialize(bareItem: item.value) + serialize(parameters: item.parameters)
    }

    static func serialize(parameters: Parameters) -> String {
        parameters
            .map { key, value in
                value == .boolean(true) ? ";" + key : ";" + key + "=" + serialize(bareItem: value)
            }
            .joined()
    }

    static func serialize(bareItem: BareItem) -> String {
        switch bareItem {
        case .integer(let value): return String(value)
        case .decimal(let value): return value
        case .string(let value):
            return "\"" + value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
        case .token(let value): return value
        case .bytes(let value): return ":" + value.base64EncodedString() + ":"
        case .boolean(let value): return value ? "?1" : "?0"
        }
    }

    // MARK: - Parsing (RFC 8941 section 4.2)

    private struct Parser {
        private let bytes: [UInt8]
        private var index: Int

        init(_ value: String) {
            bytes = Array(value.utf8)
            index = bytes.startIndex
        }

        private var current: UInt8? { index < bytes.endIndex ? bytes[index] : nil }

        private static func isDigit(_ byte: UInt8) -> Bool { (0x30...0x39).contains(byte) }
        private static func isLowercaseAlpha(_ byte: UInt8) -> Bool { (0x61...0x7A).contains(byte) }
        private static func isAlpha(_ byte: UInt8) -> Bool { isLowercaseAlpha(byte) || (0x41...0x5A).contains(byte) }
        /// RFC 9110 `tchar`.
        private static let tokenCharacters = Set("!#$%&'*+-.^_`|~".utf8)
        private static func isTokenCharacter(_ byte: UInt8) -> Bool {
            isAlpha(byte) || isDigit(byte) || tokenCharacters.contains(byte)
        }
        private static let base64Characters = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=".utf8)

        private mutating func skipSpaces() {
            while current == 0x20 { index += 1 }
        }

        /// Optional white space: SP or HTAB.
        private mutating func skipOptionalWhitespace() {
            while current == 0x20 || current == 0x09 { index += 1 }
        }

        mutating func dictionary() throws -> Dictionary {
            guard bytes.allSatisfy({ $0 < 0x80 }) else {
                throw SyntaxError()
            }
            skipSpaces()
            var members: Dictionary = []
            while current != nil {
                let key = try self.key()
                let member: Member
                if current == 0x3D { // "="
                    index += 1
                    member = try itemOrInnerList()
                } else {
                    member = .item(Item(value: .boolean(true), parameters: try parameters()))
                }
                members.append((key, member))
                skipOptionalWhitespace()
                guard current != nil else {
                    break
                }
                guard current == 0x2C else { // ","
                    throw SyntaxError()
                }
                index += 1
                skipOptionalWhitespace()
                guard current != nil else {
                    // A trailing comma.
                    throw SyntaxError()
                }
            }
            // A field value of only spaces is an empty dictionary.
            return members
        }

        private mutating func itemOrInnerList() throws -> Member {
            if current == 0x28 { // "("
                return try innerList()
            }
            return .item(try item())
        }

        private mutating func innerList() throws -> Member {
            index += 1
            var items: [Item] = []
            while true {
                skipSpaces()
                if current == 0x29 { // ")"
                    index += 1
                    return .innerList(items, parameters: try parameters())
                }
                items.append(try item())
                guard current == 0x20 || current == 0x29 else {
                    throw SyntaxError()
                }
            }
        }

        private mutating func item() throws -> Item {
            let value = try bareItem()
            return Item(value: value, parameters: try parameters())
        }

        private mutating func parameters() throws -> Parameters {
            var result: Parameters = []
            while current == 0x3B { // ";"
                index += 1
                skipSpaces()
                let key = try self.key()
                var value = BareItem.boolean(true)
                if current == 0x3D { // "="
                    index += 1
                    value = try bareItem()
                }
                result.append((key, value))
            }
            return result
        }

        private mutating func key() throws -> String {
            guard let first = current, Self.isLowercaseAlpha(first) || first == 0x2A else { // "*"
                throw SyntaxError()
            }
            let start = index
            while let byte = current,
                Self.isLowercaseAlpha(byte) || Self.isDigit(byte) || byte == 0x5F || byte == 0x2D || byte == 0x2E
                    || byte == 0x2A { // "_" "-" "." "*"
                index += 1
            }
            return String(decoding: bytes[start..<index], as: UTF8.self)
        }

        private mutating func bareItem() throws -> BareItem {
            guard let first = current else {
                throw SyntaxError()
            }
            if first == 0x2D || Self.isDigit(first) { // "-"
                return try number()
            }
            if first == 0x22 { // DQUOTE
                return try string()
            }
            if first == 0x3A { // ":"
                return try byteSequence()
            }
            if first == 0x3F { // "?"
                return try boolean()
            }
            if Self.isAlpha(first) || first == 0x2A {
                return token()
            }
            // RFC 9651 dates ("@") and display strings ("%") are not supported.
            throw SyntaxError()
        }

        /// An integer has at most 15 digits. A decimal has at most 12 integer digits and 1 to 3 fraction digits.
        private mutating func number() throws -> BareItem {
            let negative = current == 0x2D
            if negative {
                index += 1
            }
            let integerDigits = digits()
            guard !integerDigits.isEmpty else {
                throw SyntaxError()
            }
            guard current == 0x2E else { // "."
                guard integerDigits.count <= 15, let value = Int64(integerDigits) else {
                    throw SyntaxError()
                }
                return .integer(negative ? -value : value)
            }
            index += 1
            var fraction = digits()
            guard integerDigits.count <= 12, (1...3).contains(fraction.count), let integerValue = Int64(integerDigits) else {
                throw SyntaxError()
            }
            // The canonical form has no leading zeros, no trailing zeros, and at least one fraction digit.
            while fraction.count > 1, fraction.hasSuffix("0") { fraction.removeLast() }
            let isZero = integerValue == 0 && fraction == "0"
            return .decimal((negative && !isZero ? "-" : "") + String(integerValue) + "." + fraction)
        }

        private mutating func digits() -> String {
            let start = index
            while let byte = current, Self.isDigit(byte) { index += 1 }
            return String(decoding: bytes[start..<index], as: UTF8.self)
        }

        private mutating func string() throws -> BareItem {
            index += 1
            var output: [UInt8] = []
            while let byte = current {
                index += 1
                if byte == 0x5C { // "\"
                    guard let next = current, next == 0x22 || next == 0x5C else {
                        throw SyntaxError()
                    }
                    output.append(next)
                    index += 1
                } else if byte == 0x22 {
                    return .string(String(decoding: output, as: UTF8.self))
                } else if (0x20...0x7E).contains(byte) {
                    output.append(byte)
                } else {
                    throw SyntaxError()
                }
            }
            throw SyntaxError()
        }

        private mutating func token() -> BareItem {
            let start = index
            while let byte = current, Self.isTokenCharacter(byte) || byte == 0x3A || byte == 0x2F { // ":" "/"
                index += 1
            }
            return .token(String(decoding: bytes[start..<index], as: UTF8.self))
        }

        /// Strict: the content must be canonical padded standard base64.
        private mutating func byteSequence() throws -> BareItem {
            index += 1
            let start = index
            while let byte = current, byte != 0x3A {
                guard Self.base64Characters.contains(byte) else {
                    throw SyntaxError()
                }
                index += 1
            }
            guard current == 0x3A else {
                throw SyntaxError()
            }
            let text = String(decoding: bytes[start..<index], as: UTF8.self)
            index += 1
            guard let data = Data(base64Encoded: text), data.base64EncodedString() == text else {
                throw SyntaxError()
            }
            return .bytes(data)
        }

        private mutating func boolean() throws -> BareItem {
            index += 1
            switch current {
            case 0x31:
                index += 1
                return .boolean(true)
            case 0x30:
                index += 1
                return .boolean(false)
            default:
                throw SyntaxError()
            }
        }
    }
}
