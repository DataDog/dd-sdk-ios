/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
import TestUtilities

@_spi(Internal)
@testable import DatadogFlags

final class ExposureCacheEntryTests: XCTestCase {
    private let subject = FlagsEvaluationContext(targetingKey: "user-1", attributes: ["plan": .string("pro"), "age": .int(30)])
    private let assignment = FlagAssignment(
        allocationKey: "allocation",
        variationKey: "variant",
        variation: .boolean(true),
        reason: "TARGETING_MATCH",
        doLog: true,
        serialID: 7
    )

    private func entry(
        flagKey: String = "flag",
        subject: FlagsEvaluationContext? = nil,
        assignment: FlagAssignment? = nil,
        configurationID: String? = "configuration-1"
    ) -> ExposureCacheEntry {
        ExposureCacheEntry(
            flagKey: flagKey,
            subject: subject ?? self.subject,
            assignment: assignment ?? self.assignment,
            configurationID: configurationID
        )
    }

    func testTheSameExposureGivesTheSameEntry() {
        XCTAssertEqual(entry(), entry())
    }

    func testSavedEntriesKeepTheirDigests() {
        // Saved caches stay valid only while the digest format is the same. A change here makes every exposure new once.
        // An independent implementation of the format computed these values.
        let entry = entry()
        XCTAssertEqual(entry.key, ExposureDigest(high: 0x9F31_4182_2297_0C86, low: 0x7621_C2DC_94E9_A767))
        XCTAssertEqual(entry.value, ExposureDigest(high: 0xFAA5_08F3_64F4_004E, low: 0x97E0_7493_E030_A394))
    }

    func testTheKeyIsTheFlagAndTheSubject() {
        let reference = entry().key
        XCTAssertNotEqual(entry(flagKey: "other").key, reference)
        XCTAssertNotEqual(entry(subject: .init(targetingKey: "user-2", attributes: subject.attributes)).key, reference)
        XCTAssertNotEqual(entry(subject: .init(targetingKey: "user-1", attributes: ["plan": .string("free"), "age": .int(30)])).key, reference)
        XCTAssertNotEqual(entry(subject: .init(targetingKey: "user-1", attributes: ["plan": .string("pro")])).key, reference)
    }

    func testTheValueIsTheAssignmentAndTheConfiguration() {
        let reference = entry()
        var otherAllocation = assignment
        otherAllocation.allocationKey = "other"
        var otherVariant = assignment
        otherVariant.variationKey = "other"
        var otherSerialID = assignment
        otherSerialID.serialID = 8
        var noSerialID = assignment
        noSerialID.serialID = nil

        for changed in [
            entry(assignment: otherAllocation),
            entry(assignment: otherVariant),
            entry(assignment: otherSerialID),
            entry(assignment: noSerialID),
            entry(configurationID: "configuration-2"),
            entry(configurationID: nil)
        ] {
            XCTAssertEqual(changed.key, reference.key)
            XCTAssertNotEqual(changed.value, reference.value)
        }
    }

    func testReasonAndFeaturesAreNotPartOfTheEntry() {
        var changed = assignment
        changed.reason = "CACHED"
        changed.doLog = false
        changed.variation = .string("another value")
        changed.observeFullEvaluationData = true
        changed.features = [SplitFeature(key: "holdout.key", value: .string("h1"), destinations: ["EXPOSURE", "HOOK"])]

        XCTAssertEqual(entry(assignment: changed), entry())
    }

    func testAttributesCompareAsJSONValues() {
        func key(_ attributes: [String: AnyValue]) -> ExposureDigest {
            entry(subject: .init(targetingKey: "user-1", attributes: attributes)).key
        }

        XCTAssertEqual(key(["age": .int(30)]), key(["age": .double(30)]))
        XCTAssertEqual(key(["balance": .double(-0.0)]), key(["balance": .double(0)]))
        XCTAssertEqual(key(["ratio": .double(.nan)]), key(["ratio": .double(-.nan)]))
        XCTAssertNotEqual(key(["age": .int(30)]), key(["age": .string("30")]))
        XCTAssertNotEqual(key(["age": .int(30)]), key(["age": .double(30.5)]))
        XCTAssertNotEqual(key(["flag": .bool(true)]), key(["flag": .int(1)]))
        XCTAssertNotEqual(key(["value": .null]), key([:]))
        XCTAssertNotEqual(key(["big": .int(Int.max)]), key(["big": .int(Int.max - 1)]))
    }

    func testDictionaryOrderDoesNotChangeTheKey() {
        var first: [String: AnyValue] = [:]
        var second: [String: AnyValue] = [:]
        let pairs: [(String, AnyValue)] = (0..<20).map { ("attribute-\($0)", .int($0)) }
        pairs.forEach { first[$0.0] = $0.1 }
        pairs.reversed().forEach { second[$0.0] = $0.1 }
        let nestedFirst: AnyValue = .dictionary(["b": .array([.int(1), .string("x")]), "a": .dictionary(["z": .null, "y": .bool(false)])])
        let nestedSecond: AnyValue = .dictionary(["a": .dictionary(["y": .bool(false), "z": .null]), "b": .array([.int(1), .string("x")])])
        first["nested"] = nestedFirst
        second["nested"] = nestedSecond

        XCTAssertEqual(
            entry(subject: .init(targetingKey: "user-1", attributes: first)),
            entry(subject: .init(targetingKey: "user-1", attributes: second))
        )
    }

    func testFieldBoundariesAreUnambiguous() {
        XCTAssertNotEqual(
            entry(flagKey: "ab", subject: .init(targetingKey: "c")).key,
            entry(flagKey: "a", subject: .init(targetingKey: "bc")).key
        )
        XCTAssertNotEqual(
            entry(subject: .init(targetingKey: "user-1", attributes: ["list": .array([.array([.int(1)]), .int(2)])])).key,
            entry(subject: .init(targetingKey: "user-1", attributes: ["list": .array([.array([.int(1), .int(2)])])])).key
        )
        XCTAssertNotEqual(
            entry(subject: .init(targetingKey: "user-1", attributes: ["a": .string("b")])).key,
            entry(subject: .init(targetingKey: "user-1", attributes: ["a": .dictionary(["b": .null])])).key
        )
    }

    func testStringsCompareByTheirUTF8Bytes() {
        // Swift `==` merges canonically equivalent strings, but the browser SDK compares code units.
        let composed = "caf\u{E9}"
        let decomposed = "cafe\u{301}"
        XCTAssertEqual(composed, decomposed)
        XCTAssertNotEqual(entry(subject: .init(targetingKey: composed)).key, entry(subject: .init(targetingKey: decomposed)).key)
        XCTAssertNotEqual(entry(flagKey: composed).key, entry(flagKey: decomposed).key)
    }
}
