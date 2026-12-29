/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation

/// The shared decoding vectors of `ffe-system-test-data` (`ufc-protobuf-decoding/decoding-vectors.json`).
/// Each SDK decoder must give the expected outcome for each input.
public struct DecodingVectors: Decodable {
    public struct Case: Decodable {
        public struct Expected: Decodable {
            public let outcome: Outcome
        }

        public let name: String
        /// The input bytes, in lowercase hex.
        public let input: String
        public let expected: Expected

        public var bytes: Data? { Self.bytes(hex: input) }

        /// The bytes of a hex string, or `nil` if it is not hex.
        public static func bytes(hex: String) -> Data? {
            guard hex.count.isMultiple(of: 2) else { return nil }
            var bytes = Data(capacity: hex.count / 2)
            var index = hex.startIndex
            while index < hex.endIndex {
                let next = hex.index(index, offsetBy: 2)
                guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
                bytes.append(byte)
                index = next
            }
            return bytes
        }
    }

    public let cases: [Case]

    public static func load(from url: URL) throws -> DecodingVectors {
        try JSONDecoder().decode(DecodingVectors.self, from: Data(contentsOf: url))
    }

    /// A vector whose expected outcome is not the outcome of SwiftProtobuf or of `DatadogFlags`.
    public struct Mismatch: CustomStringConvertible {
        public let name: String
        public let expected: Outcome
        public let reference: Outcome?
        public let decoder: Outcome?

        public var description: String {
            guard let reference, let decoder else { return "\"\(name)\": the input is not valid hex" }
            return "\"\(name)\": expected \(expected.rawValue), SwiftProtobuf \(reference.rawValue), DatadogFlags \(decoder.rawValue)"
        }
    }

    /// Checks each vector against SwiftProtobuf and `DatadogFlags`.
    public func mismatches() -> [Mismatch] {
        cases.compactMap { vector in
            guard let bytes = vector.bytes else {
                return Mismatch(name: vector.name, expected: vector.expected.outcome, reference: nil, decoder: nil)
            }
            let reference = Comparison.referenceOutcome(bytes)
            let decoder = Comparison.decoderOutcome(bytes)
            guard reference != vector.expected.outcome || decoder != vector.expected.outcome else { return nil }
            return Mismatch(name: vector.name, expected: vector.expected.outcome, reference: reference, decoder: decoder)
        }
    }

    /// The vectors as corpus inputs, so the comparison also checks their decoded values.
    public var inputs: [Input] {
        cases.compactMap { vector in vector.bytes.map { Input(name: "vector \"\(vector.name)\"", bytes: $0) } }
    }
}
