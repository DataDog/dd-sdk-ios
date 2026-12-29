/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
@testable import DatadogFlags

/// One input of the comparison. The name says how the corpus made it, so a difference can be traced to its rule.
public struct Input {
    public let name: String
    public let bytes: Data

    public init(name: String, bytes: Data) {
        self.name = name
        self.bytes = bytes
    }
}

/// The result of one decoder for one input.
public enum Outcome: String, Codable {
    case accepted, rejected
}

/// An input that `DatadogFlags` and SwiftProtobuf do not decode in the same way.
public struct Difference {
    public enum Kind: String {
        /// One decoder accepts the input and the other rejects it.
        case outcome
        /// Both decoders accept the input, but they decode different values.
        case values
    }

    public let input: Input
    public let kind: Kind
    public let decoder: Outcome
    public let reference: Outcome
    /// For a value difference: the first line of the text format where the decoded values differ.
    public let detail: String?

    /// The input bytes in hex, to replay the difference with `flags-protobuf-conformance replay`.
    public var hex: String { input.bytes.map { String(format: "%02x", $0) }.joined() }

    public var description: String {
        var text = "\(kind.rawValue) difference in \"\(input.name)\": DatadogFlags \(decoder.rawValue), SwiftProtobuf \(reference.rawValue)"
        if let detail { text += "\n  \(detail)" }
        return text + "\n  input: \(hex)"
    }
}

/// The result of a comparison of the two decoders on many inputs.
public struct ComparisonReport {
    public var inputs = 0
    public var accepted = 0
    public var rejected = 0
    public var differences: [Difference] = []

    public var summary: String {
        "\(inputs) inputs (\(accepted) accepted, \(rejected) rejected by SwiftProtobuf): "
            + "\(differences.filter { $0.kind == .outcome }.count) outcome differences, "
            + "\(differences.filter { $0.kind == .values }.count) value differences"
    }
}

public enum Comparison {
    /// Decodes `input` with `DatadogFlags` and with SwiftProtobuf, and compares the outcomes and the decoded values.
    /// - Returns: the outcome of SwiftProtobuf, and the difference, if any.
    public static func compare(_ input: Input) -> (reference: Outcome, difference: Difference?) {
        let decoded = try? RulesConfigurationDecoder.decode(input.bytes)
        let expected = Reference.decode(input.bytes)
        switch (decoded, expected) {
        case (nil, nil):
            return (.rejected, nil)
        case (_?, nil):
            return (.rejected, Difference(input: input, kind: .outcome, decoder: .accepted, reference: .rejected, detail: nil))
        case (nil, _?):
            return (.accepted, Difference(input: input, kind: .outcome, decoder: .rejected, reference: .accepted, detail: nil))
        case let (decoded?, _?):
            return (.accepted, valueDifference(input: input, decoded: decoded))
        }
    }

    /// The outcome of SwiftProtobuf for `bytes`.
    public static func referenceOutcome(_ bytes: Data) -> Outcome {
        Reference.decode(bytes) == nil ? .rejected : .accepted
    }

    /// The outcome of `DatadogFlags` for `bytes`.
    public static func decoderOutcome(_ bytes: Data) -> Outcome {
        (try? RulesConfigurationDecoder.decode(bytes)) == nil ? .rejected : .accepted
    }

    /// Compares every input, and keeps every difference.
    public static func compare(_ inputs: [Input]) -> ComparisonReport {
        var report = ComparisonReport()
        for input in inputs {
            let (outcome, difference) = compare(input)
            report.inputs += 1
            if outcome == .accepted { report.accepted += 1 } else { report.rejected += 1 }
            if let difference { report.differences.append(difference) }
        }
        return report
    }

    /// Compares the values field by field: `DatadogFlags` keeps every field of the schema, so its values map to the
    /// reference types without loss. The comparison uses a canonical encoding of both, without unknown fields.
    private static func valueDifference(input: Input, decoded: RulesConfiguration) -> Difference? {
        let actual = decoded.reference
        let expected: ReferenceConfiguration
        do {
            expected = try Reference.decodeValues(input.bytes)
            if try Reference.canonicalEncoding(of: actual) == Reference.canonicalEncoding(of: expected) { return nil }
        } catch {
            return Difference(input: input, kind: .values, decoder: .accepted, reference: .accepted, detail: "cannot compare the values: \(error)")
        }
        return Difference(input: input, kind: .values, decoder: .accepted, reference: .accepted, detail: firstDifferentLine(actual, expected))
    }

    private static func firstDifferentLine(_ actual: ReferenceConfiguration, _ expected: ReferenceConfiguration) -> String {
        let actualLines = Reference.text(of: actual).split(separator: "\n", omittingEmptySubsequences: false)
        let expectedLines = Reference.text(of: expected).split(separator: "\n", omittingEmptySubsequences: false)
        for index in 0..<max(actualLines.count, expectedLines.count) {
            let actualLine = index < actualLines.count ? String(actualLines[index]) : "(end)"
            let expectedLine = index < expectedLines.count ? String(expectedLines[index]) : "(end)"
            if actualLine != expectedLine {
                return "text format line \(index + 1): DatadogFlags `\(actualLine)`, SwiftProtobuf `\(expectedLine)`"
            }
        }
        // The text format sorts map entries, so equal text means the difference is in the bits of a double.
        return "same text format, different encoding (for example, the bits of a NaN double)"
    }
}
