/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation

/// The inputs of the comparison: the seeds, the seeds corrupted in many ways, and merges of seeds.
/// The corpus is the same on every run: the random corruption uses a generator with a fixed seed.
public enum Corpus {
    /// How many inputs the corpus has.
    public struct Size {
        /// The most inputs of each deterministic kind for each seed. A larger seed gets a sample.
        let limit: Int?
        let randomInputs: Int

        /// For CI: about 40,000 inputs.
        public static let standard = Size(limit: 600, randomInputs: 20_000)
        /// Every deterministic input of every seed, and 400,000 random ones: about 580,000 inputs.
        public static let full = Size(limit: nil, randomInputs: 400_000)
    }

    public static let randomSeed: UInt64 = 3498

    public static func inputs(size: Size) -> [Input] {
        var inputs: [Input] = []
        for seed in Seeds.all {
            let bytes = Array(seed.bytes)
            // Each input of a large seed takes longer to decode, so the standard corpus takes fewer of them.
            let limit = size.limit.map { bytes.count > 4_096 ? $0 / 3 : $0 }
            inputs.append(Input(name: seed.name, bytes: seed.bytes))
            inputs += truncations(seed.name, bytes, limit: limit)
            if let tree = WireMessage(bytes) {
                inputs += wireTypeSubstitutions(seed.name, tree, limit: limit)
                inputs += headerVariants(seed.name, tree, limit: limit)
                inputs += insertions(seed.name, tree, limit: limit)
                inputs += duplicates(seed.name, tree, limit: limit)
                inputs += nestingLimits(seed.name, tree, limit: limit)
            }
        }
        for first in Seeds.all {
            for second in Seeds.all {
                inputs.append(Input(name: "\(first.name) + \(second.name)", bytes: first.bytes + second.bytes))
            }
        }
        var random = SeededGenerator(seed: randomSeed)
        for index in 0..<size.randomInputs {
            inputs.append(randomCorruption(index: index, random: &random))
        }
        return inputs
    }

    // MARK: - Deterministic corruption

    /// Every prefix of the seed, or a sample of `limit` prefixes.
    static func truncations(_ name: String, _ bytes: [UInt8], limit: Int?) -> [Input] {
        sample(0..<bytes.count, limit: limit).map { length in
            Input(name: "\(name) truncated to \(length) bytes", bytes: Data(bytes[0..<length]))
        }
    }

    /// Each field header with every other wire type, at every depth.
    static func wireTypeSubstitutions(_ name: String, _ tree: WireMessage, limit: Int?) -> [Input] {
        let paths = sample(tree.fieldPaths.filter { tree.field(at: $0).header.count == 1 }, limit: limit)
        return paths.flatMap { path -> [Input] in
            let header = tree.field(at: path).header[0]
            return (UInt8(0)..<8).filter { $0 != header & 7 }.map { wireType in
                var copy = tree
                copy.update(at: path) { $0.header = [header & ~7 | wireType] }
                return Input(name: "\(name) field \(path.description) with wire type \(wireType)", bytes: Data(copy.bytes))
            }
        }
    }

    /// Longer and changed field headers and lengths: the limits of the varint rules.
    static func headerVariants(_ name: String, _ tree: WireMessage, limit: Int?) -> [Input] {
        let paths = sample(tree.fieldPaths.filter { $0.indexes.count <= 3 }, limit: limit)
        return paths.flatMap { path -> [Input] in
            let field = tree.field(at: path)
            let header = Varint.decode(field.header)
            var variants: [(String, (inout WireField) -> Void)] = [
                ("5-byte header", { $0.header = Varint.padded(header, size: 5) }),
                ("6-byte header", { $0.header = Varint.padded(header, size: 6) }),
                ("10-byte header", { $0.header = Varint.padded(header, size: 10) }),
                ("header above 32 bits", { $0.header = Varint.encode(header | 1 << 32) }),
            ]
            if case .lengthDelimited = field.payload {
                let length = UInt64(field.payloadBytes.count)
                variants += [
                    ("6-byte length", { $0.length = Varint.padded(length, size: 6) }),
                    ("10-byte length", { $0.length = Varint.padded(length, size: 10) }),
                    ("length above 32 bits", { $0.length = Varint.encode(length | 1 << 32) }),
                    ("length + 1", { $0.length = Varint.encode(length + 1) }),
                ]
                if length > 0 { variants.append(("length - 1", { $0.length = Varint.encode(length - 1) })) }
            }
            return variants.map { variant, change in
                var copy = tree
                copy.update(at: path, change)
                return Input(name: "\(name) field \(path.description) with \(variant)", bytes: Data(copy.bytes))
            }
        }
    }

    /// Fields that the schema does not have, and invalid headers, at the start and the end of each message.
    static func insertions(_ name: String, _ tree: WireMessage, limit: Int?) -> [Input] {
        let messages = sample([FieldPath.root] + tree.fieldPaths.filter { tree.field(at: $0).message != nil }, limit: limit)
        return messages.flatMap { path -> [Input] in
            let count = path == .root ? tree.fields.count : tree.field(at: path).message!.fields.count
            return [0, count].flatMap { position in
                insertedFields.map { inserted, bytes in
                    var copy = tree
                    copy.insert(WireField(raw: bytes), at: position, in: path)
                    return Input(name: "\(name) \(inserted) at \(position) in \(path.description)", bytes: Data(copy.bytes))
                }
            }
        }
    }

    /// Each message field twice in a row: proto3 merges the second occurrence into the first.
    static func duplicates(_ name: String, _ tree: WireMessage, limit: Int?) -> [Input] {
        let paths = sample(tree.fieldPaths.filter { tree.field(at: $0).message != nil }, limit: limit)
        return paths.map { path in
            var copy = tree
            copy.duplicate(at: path)
            return Input(name: "\(name) field \(path.description) twice", bytes: Data(copy.bytes))
        }
    }

    /// Unknown groups nested around the depth limit (100 messages and groups), inserted at the start of each message.
    /// The schema nests few messages, so only groups reach the limit.
    static func nestingLimits(_ name: String, _ tree: WireMessage, limit: Int?) -> [Input] {
        let messages = sample([FieldPath.root] + tree.fieldPaths.filter { tree.field(at: $0).message != nil }, limit: limit)
        return messages.flatMap { path -> [Input] in
            // The configuration is at depth 1, so a message at depth `d` can hold `100 - d` nested groups. A map entry
            // does not count, so the range also covers one more level.
            let depth = 1 + path.indexes.count
            return ((100 - depth - 2)...(100 - depth + 2)).map { groups in
                let start = Varint.encode(1000 << 3 | 3), end = Varint.encode(1000 << 3 | 4)
                let nested = (0..<groups).flatMap { _ in start } + (0..<groups).flatMap { _ in end }
                var copy = tree
                copy.insert(WireField(raw: nested), at: 0, in: path)
                return Input(name: "\(name) \(groups) nested groups in \(path.description)", bytes: Data(copy.bytes))
            }
        }
    }

    /// Field 1000 is unknown to every message of the schema.
    private static let insertedFields: [(String, [UInt8])] = [
        ("unknown varint", Varint.encode(1000 << 3 | 0) + [0x2A]),
        ("unknown fixed64", Varint.encode(1000 << 3 | 1) + [UInt8](repeating: 0x01, count: 8)),
        ("unknown string", Varint.encode(1000 << 3 | 2) + [0x01, 0x41]),
        ("unknown fixed32", Varint.encode(1000 << 3 | 5) + [UInt8](repeating: 0x01, count: 4)),
        ("unknown group", Varint.encode(1000 << 3 | 3) + [0x08, 0x01] + Varint.encode(1000 << 3 | 4)),
        ("end-group tag", Varint.encode(1000 << 3 | 4)),
        ("wire type 6", Varint.encode(1000 << 3 | 6) + [0x01]),
        ("wire type 7", Varint.encode(1000 << 3 | 7) + [0x01]),
        ("field number 0", [0x00, 0x01]),
    ]

    // MARK: - Random corruption

    /// A seed or a merge of two seeds, with one to three random changes.
    static func randomCorruption(index: Int, random: inout SeededGenerator) -> Input {
        let seeds = Seeds.all
        var bytes = Array(seeds[Int(random.next() % UInt64(seeds.count))].bytes)
        if random.next() % 8 == 0 { bytes += seeds[Int(random.next() % UInt64(seeds.count))].bytes }
        var changes: [String] = []
        for _ in 0..<(1 + Int(random.next() % 3)) {
            changes.append(randomChange(&bytes, random: &random))
        }
        return Input(name: "random input \(index): \(changes.joined(separator: ", "))", bytes: Data(bytes))
    }

    private static func randomChange(_ bytes: inout [UInt8], random: inout SeededGenerator) -> String {
        func position(_ count: Int) -> Int { count == 0 ? 0 : Int(random.next() % UInt64(count)) }
        func randomBytes(_ count: Int) -> [UInt8] { (0..<count).map { _ in UInt8(truncatingIfNeeded: random.next()) } }
        switch random.next() % 6 {
        case 0:
            let count = 1 + Int(random.next() % 4)
            for _ in 0..<count where !bytes.isEmpty { bytes[position(bytes.count)] = UInt8(truncatingIfNeeded: random.next()) }
            bytes.removeLast(position(min(bytes.count, 64) + 1))
            return "\(count) random bytes and truncation"
        case 1:
            let length = position(bytes.count + 1)
            bytes.removeLast(bytes.count - length)
            return "truncated to \(length)"
        case 2:
            let inserted = randomBytes(1 + Int(random.next() % 16))
            bytes.insert(contentsOf: inserted, at: position(bytes.count + 1))
            return "\(inserted.count) bytes inserted"
        case 3:
            guard !bytes.isEmpty else { return "nothing deleted" }
            let start = position(bytes.count)
            let end = min(bytes.count, start + 1 + Int(random.next() % 32))
            bytes.removeSubrange(start..<end)
            return "\(end - start) bytes deleted"
        case 4:
            guard !bytes.isEmpty else { return "nothing copied" }
            let start = position(bytes.count)
            let end = min(bytes.count, start + 1 + Int(random.next() % 64))
            let slice = Array(bytes[start..<end])
            bytes.insert(contentsOf: slice, at: position(bytes.count + 1))
            return "\(slice.count)-byte slice copied"
        default:
            guard !bytes.isEmpty else { return "no bit flipped" }
            bytes[position(bytes.count)] ^= 1 << UInt8(random.next() % 8)
            return "bit flipped"
        }
    }

    // MARK: - Helpers

    /// All elements, or `limit` elements spread evenly over the collection.
    private static func sample<C: RandomAccessCollection>(_ elements: C, limit: Int?) -> [C.Element] where C.Index == Int {
        guard let limit, elements.count > limit else { return Array(elements) }
        return (0..<limit).map { elements[elements.startIndex + $0 * elements.count / limit] }
    }
}

// MARK: - Wire format tree

/// The path of a field in a `WireMessage`: the index of the field in each enclosing message.
struct FieldPath: Equatable, CustomStringConvertible {
    var indexes: [Int]
    /// The field numbers, to name the inputs.
    var numbers: [UInt64]

    static let root = FieldPath(indexes: [], numbers: [])

    var description: String { indexes.isEmpty ? "the configuration" : numbers.map(String.init).joined(separator: ".") + "#\(indexes.last!)" }

    func appending(_ index: Int, number: UInt64) -> FieldPath { FieldPath(indexes: indexes + [index], numbers: numbers + [number]) }

    static func == (lhs: FieldPath, rhs: FieldPath) -> Bool { lhs.indexes == rhs.indexes }
}

/// A field of a valid message, with its raw header, so that the corpus can change one part and encode the rest again.
struct WireField {
    enum Payload {
        /// Bytes written after the header as they are: a varint, a fixed-size value, or a raw inserted field.
        case raw([UInt8])
        /// A length-delimited value that does not parse as a message, such as a string.
        case lengthDelimited([UInt8])
        /// A length-delimited value that parses as a message.
        case message(WireMessage)
    }

    var header: [UInt8]
    var payload: Payload
    /// Replaces the encoded length of a length-delimited value.
    var length: [UInt8]?

    init(header: [UInt8], payload: Payload) {
        self.header = header
        self.payload = payload
    }

    /// Bytes inserted as they are, without a header of their own.
    init(raw bytes: [UInt8]) {
        self.init(header: [], payload: .raw(bytes))
    }

    var number: UInt64 { Varint.decode(header) >> 3 }

    var message: WireMessage? {
        if case .message(let message) = payload { return message }
        return nil
    }

    var payloadBytes: [UInt8] {
        switch payload {
        case .raw(let bytes), .lengthDelimited(let bytes): return bytes
        case .message(let message): return message.bytes
        }
    }

    var bytes: [UInt8] {
        switch payload {
        case .raw(let bytes):
            return header + bytes
        case .lengthDelimited, .message:
            let payload = payloadBytes
            return header + (length ?? Varint.encode(UInt64(payload.count))) + payload
        }
    }
}

/// A valid message, parsed into fields. A length-delimited value that parses as a message is kept as a message,
/// even if the schema says it is a string: the corpus only needs places to corrupt.
struct WireMessage {
    var fields: [WireField]

    /// Parses `bytes`, or returns `nil` if they are not a valid message without groups.
    init?(_ bytes: [UInt8], depth: Int = 0) {
        var fields: [WireField] = []
        var offset = 0
        while offset < bytes.count {
            guard let (header, headerEnd) = Varint.read(bytes, at: offset), header >> 3 != 0, headerEnd - offset <= 5 else { return nil }
            let headerBytes = Array(bytes[offset..<headerEnd])
            offset = headerEnd
            switch header & 7 {
            case 0:
                guard let (_, end) = Varint.read(bytes, at: offset) else { return nil }
                fields.append(WireField(header: headerBytes, payload: .raw(Array(bytes[offset..<end]))))
                offset = end
            case 1, 5:
                let size = header & 7 == 1 ? 8 : 4
                guard offset + size <= bytes.count else { return nil }
                fields.append(WireField(header: headerBytes, payload: .raw(Array(bytes[offset..<offset + size]))))
                offset += size
            case 2:
                guard let (length, start) = Varint.read(bytes, at: offset), length <= UInt64(bytes.count - start) else { return nil }
                let payload = Array(bytes[start..<start + Int(length)])
                offset = start + Int(length)
                if depth < 12, !payload.isEmpty, let message = WireMessage(payload, depth: depth + 1) {
                    fields.append(WireField(header: headerBytes, payload: .message(message)))
                } else {
                    fields.append(WireField(header: headerBytes, payload: .lengthDelimited(payload)))
                }
            default:
                return nil
            }
        }
        self.fields = fields
    }

    var bytes: [UInt8] { fields.flatMap { $0.bytes } }

    /// The paths of all fields, at every depth, in the order of the bytes.
    var fieldPaths: [FieldPath] {
        var paths: [FieldPath] = []
        func visit(_ message: WireMessage, _ path: FieldPath) {
            for (index, field) in message.fields.enumerated() {
                let fieldPath = path.appending(index, number: field.number)
                paths.append(fieldPath)
                if let nested = field.message { visit(nested, fieldPath) }
            }
        }
        visit(self, .root)
        return paths
    }

    func field(at path: FieldPath) -> WireField {
        var message = self
        for index in path.indexes.dropLast() { message = message.fields[index].message! }
        return message.fields[path.indexes.last!]
    }

    mutating func update(at path: FieldPath, _ change: (inout WireField) -> Void) {
        update(indexes: path.indexes[...], change)
    }

    private mutating func update(indexes: ArraySlice<Int>, _ change: (inout WireField) -> Void) {
        let index = indexes.first!
        if indexes.count == 1 {
            change(&fields[index])
        } else {
            guard var nested = fields[index].message else { return }
            nested.update(indexes: indexes.dropFirst(), change)
            fields[index].payload = .message(nested)
        }
    }

    /// Inserts `field` at `position` in the message at `path`.
    mutating func insert(_ field: WireField, at position: Int, in path: FieldPath) {
        if path == .root {
            fields.insert(field, at: position)
        } else {
            update(at: path) { parent in
                guard var message = parent.message else { return }
                message.fields.insert(field, at: position)
                parent.payload = .message(message)
            }
        }
    }

    /// Writes the field at `path` a second time, right after itself.
    mutating func duplicate(at path: FieldPath) {
        let copy = field(at: path)
        var parent = FieldPath(indexes: Array(path.indexes.dropLast()), numbers: Array(path.numbers.dropLast()))
        if parent.indexes.isEmpty { parent = .root }
        insert(copy, at: path.indexes.last! + 1, in: parent)
    }
}

enum Varint {
    static func encode(_ value: UInt64) -> [UInt8] {
        var value = value
        var bytes: [UInt8] = []
        while value >= 0x80 {
            bytes.append(UInt8(value & 0x7F) | 0x80)
            value >>= 7
        }
        return bytes + [UInt8(value)]
    }

    /// `value` encoded in exactly `size` bytes, with zero continuation bytes if needed.
    static func padded(_ value: UInt64, size: Int) -> [UInt8] {
        var bytes = encode(value)
        guard bytes.count < size else { return bytes }
        bytes[bytes.count - 1] |= 0x80
        bytes += [UInt8](repeating: 0x80, count: size - bytes.count - 1) + [0x00]
        return bytes
    }

    static func decode(_ bytes: [UInt8]) -> UInt64 {
        read(bytes, at: 0)?.value ?? 0
    }

    /// Reads a varint of at most 10 bytes.
    static func read(_ bytes: [UInt8], at offset: Int) -> (value: UInt64, end: Int)? {
        var value: UInt64 = 0
        var index = offset
        while index < bytes.count, index - offset < 10 {
            let byte = bytes[index]
            value |= UInt64(byte & 0x7F) << (7 * UInt64(index - offset))
            index += 1
            if byte < 0x80 { return (value, index) }
        }
        return nil
    }
}
