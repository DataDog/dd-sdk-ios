/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import FlagsProtobufConformance

let usage = """
Compares the DatadogFlags rules decoder with SwiftProtobuf 1.41.0.

Usage:
  flags-protobuf-conformance check [--full] [--vectors <decoding-vectors.json>] [--counterexamples <directory>]
      Decodes the corpus with both decoders, and compares the outcomes and the decoded values.
      --full             Every deterministic input of every seed, and 400,000 random inputs (about 580,000 inputs).
      --vectors          Also compares the shared decoding vectors of ffe-system-test-data.
      --counterexamples  Writes each input that the decoders do not decode in the same way to a .bin file.
  flags-protobuf-conformance check-vectors <decoding-vectors.json>
      Checks that SwiftProtobuf and DatadogFlags give the expected outcome of each shared decoding vector.
  flags-protobuf-conformance replay <hex or .bin file>...
      Decodes each input with both decoders and prints the difference, if any.
"""

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
}

func value(after option: String, in arguments: [String]) -> String? {
    guard let index = arguments.firstIndex(of: option) else { return nil }
    guard index + 1 < arguments.count else { fail("\(option) needs a value\n\n\(usage)") }
    return arguments[index + 1]
}

func loadVectors(_ path: String) -> DecodingVectors {
    do {
        return try DecodingVectors.load(from: URL(fileURLWithPath: path))
    } catch {
        fail("Cannot read the decoding vectors at \(path): \(error)")
    }
}

func check(_ arguments: [String]) -> Int32 {
    let size: Corpus.Size = arguments.contains("--full") ? .full : .standard
    var inputs = Corpus.inputs(size: size)
    if let path = value(after: "--vectors", in: arguments) { inputs = loadVectors(path).inputs + inputs }
    let start = Date()
    let report = Comparison.compare(inputs)
    print("\(report.summary), in \(Int(Date().timeIntervalSince(start))) s")
    for difference in report.differences.prefix(20) { print(difference.description) }
    if let directory = value(after: "--counterexamples", in: arguments), !report.differences.isEmpty {
        let url = URL(fileURLWithPath: directory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        for (index, difference) in report.differences.enumerated() {
            try? difference.input.bytes.write(to: url.appendingPathComponent("difference-\(index).bin"))
        }
        let list = report.differences.enumerated().map { "difference-\($0).bin: \($1.description)" }.joined(separator: "\n")
        try? Data((list + "\n").utf8).write(to: url.appendingPathComponent("differences.txt"))
        print("Wrote \(report.differences.count) counterexamples to \(directory)")
    }
    return report.differences.isEmpty ? 0 : 1
}

func checkVectors(_ arguments: [String]) -> Int32 {
    guard let path = arguments.first else { fail(usage) }
    let vectors = loadVectors(path)
    let mismatches = vectors.mismatches()
    let report = Comparison.compare(vectors.inputs)
    print("\(vectors.cases.count) vectors: \(mismatches.count) with another outcome than expected, \(report.differences.count) decoder differences")
    mismatches.forEach { print($0.description) }
    report.differences.forEach { print($0.description) }
    return mismatches.isEmpty && report.differences.isEmpty ? 0 : 1
}

func replay(_ arguments: [String]) -> Int32 {
    guard !arguments.isEmpty else { fail(usage) }
    var status: Int32 = 0
    for argument in arguments {
        let bytes: Data
        if FileManager.default.fileExists(atPath: argument) {
            guard let data = FileManager.default.contents(atPath: argument) else { fail("Cannot read \(argument)") }
            bytes = data
        } else {
            let hex = DecodingVectors.Case.bytes(hex: argument)
            guard let hex else { fail("\(argument) is not a file or hex bytes") }
            bytes = hex
        }
        let (outcome, difference) = Comparison.compare(Input(name: argument, bytes: bytes))
        if let difference {
            print(difference.description)
            status = 1
        } else {
            print("\(argument): both decoders \(outcome.rawValue) the input, with the same values")
        }
    }
    return status
}

var arguments = Array(CommandLine.arguments.dropFirst())
let command = arguments.isEmpty ? "" : arguments.removeFirst()
switch command {
case "check": exit(check(arguments))
case "check-vectors": exit(checkVectors(arguments))
case "replay": exit(replay(arguments))
default: fail(usage)
}
