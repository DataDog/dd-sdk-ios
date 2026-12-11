/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
@testable import FlagsProtobufConformance

final class FlagsProtobufConformanceTests: XCTestCase {
    /// The shared vectors that `DatadogFlagsTests` also checks, fetched by `make feature-flags-fixtures-pull`.
    private let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent() // the package
        .deletingLastPathComponent().deletingLastPathComponent() // the repository
        .appendingPathComponent("DatadogFlags/Fixtures/ufc-protobuf-decoding")

    func testSwiftProtobufAndTheDecoderGiveTheExpectedOutcomeOfEachVector() throws {
        let vectors = try DecodingVectors.load(from: fixtures.appendingPathComponent("decoding-vectors.json"))
        XCTAssertFalse(vectors.cases.isEmpty)
        XCTAssertEqual(vectors.mismatches().map(\.description), [])
        XCTAssertEqual(Comparison.compare(vectors.inputs).differences.map(\.description), [])
    }

    func testTheSeedsAreValidAndTheCorpusEncodesThemAgainWithTheSameBytes() {
        for seed in Seeds.all {
            XCTAssertEqual(Comparison.referenceOutcome(seed.bytes), .accepted, seed.name)
            XCTAssertEqual(WireMessage(Array(seed.bytes))?.bytes, Array(seed.bytes), seed.name)
        }
    }

    func testTheCorpusHasBothOutcomes() {
        let report = Comparison.compare(Corpus.inputs(size: Corpus.Size(limit: 20, randomInputs: 200)))
        XCTAssertGreaterThan(report.accepted, 100)
        XCTAssertGreaterThan(report.rejected, 100)
        XCTAssertEqual(report.differences.map(\.description), [])
    }

    func testPadsAVarintWithZeroContinuationBytes() {
        XCTAssertEqual(Varint.padded(0x1A, size: 5), [0x9A, 0x80, 0x80, 0x80, 0x00])
        XCTAssertEqual(Varint.padded(300, size: 2), Varint.encode(300))
        XCTAssertEqual(Varint.decode(Varint.padded(300, size: 10)), 300)
    }
}
