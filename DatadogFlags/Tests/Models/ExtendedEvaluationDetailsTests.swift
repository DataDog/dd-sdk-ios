/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import XCTest
import DatadogInternal

@_spi(Internal)
@testable import DatadogFlags

final class ExtendedEvaluationDetailsTests: XCTestCase {
    func testGoldenRoundTripIsCanonical() throws {
        #if SWIFT_PACKAGE
        let fixture = try XCTUnwrap(Bundle.module.url(forResource: "extended-evaluation-details-v1-golden", withExtension: "json", subdirectory: "Fixtures"))
        #else
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../Fixtures/extended-evaluation-details-v1-golden.json").standardizedFileURL
        #endif
        let golden = try String(contentsOf: fixture, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)

        let decoded = try XCTUnwrap(ExtendedEvaluationDetailsCodec.decode(golden))

        XCTAssertEqual(ExtendedEvaluationDetailsCodec.encode(decoded), golden)
    }

    func testCanonicalizesValuesAndFeatureRoutes() throws {
        let wire = envelope([
            parent(
                value: .dictionary(["z": .int(1), "a": .int(2)]),
                features: RoutedFeaturesWire(
                    values: [FeatureEntry("z", .string("v")), FeatureEntry("a", .bool(true))],
                    publicHook: [0],
                    exposureEvent: [1],
                    evaluationEvent: nil
                )
            )
        ])

        let encoded = try XCTUnwrap(ExtendedEvaluationDetailsCodec.encode(wire))

        XCTAssertTrue(encoded.contains(#""value":{"a":2,"z":1}"#))
        XCTAssertTrue(encoded.contains(#""values":[["a",true],["z","v"]],"publicHook":[1],"exposureEvent":[0]"#))
    }

    func testRehydratePreservesOrderRoutesAndRoot() throws {
        let encoded = try XCTUnwrap(ExtendedEvaluationDetailsCodec.encode(envelope([
            parent(
                flagKey: "first",
                serialId: 7.5,
                sanitizedErrorMessage: "parent message",
                targetingRuleKey: "parent rule",
                exposureCacheHit: true,
                features: RoutedFeaturesWire(
                    values: [FeatureEntry("x", .bool(true))],
                    publicHook: [0],
                    exposureEvent: [0],
                    evaluationEvent: [0]
                )
            ),
            parent(flagKey: "second", exposureCacheHit: false),
            parent(flagKey: "third")
        ])))
        let rootDetails = details(
            flagKey: "root",
            variant: "",
            errorMessage: "root message",
            targetingRuleKey: "root rule",
            serialId: 8.5,
            evaluatedAtMs: 42,
            observeFullEvaluationData: true,
            features: RoutedFeatures(
                publicHook: ["root": .string("hook")],
                exposureEvent: ["root": .string("exposure")],
                evaluationEvent: ["root": .string("evaluation")]
            )
        )
        let root = RootEvaluationDetails(details: rootDetails, flagMetadata: [extendedEvaluationDetailsMetadataKey: .string(encoded)])

        let result = ExtendedEvaluationDetailsCodec.rehydrate(root)

        XCTAssertEqual(result.root, rootDetails)
        XCTAssertEqual(result.parentEvaluations.map(\.flagKey), ["first", "second", "third"])
        XCTAssertEqual(result.parentEvaluations.map(\.evaluatedAtMs), [42, 42, 42])
        XCTAssertEqual(result.parentEvaluations.map(\.observeFullEvaluationData), [true, true, true])
        XCTAssertEqual(result.parentEvaluations.map(\.exposureCacheHit), [true, false, nil])
        XCTAssertEqual(result.parentEvaluations.first?.errorMessage, "parent message")
        XCTAssertEqual(result.parentEvaluations.first?.targetingRuleKey, "parent rule")
        XCTAssertEqual(result.parentEvaluations.first?.serialId, 7.5)
        XCTAssertEqual(result.parentEvaluations.first?.features?.publicHook, ["x": .bool(true)])
        XCTAssertEqual(result.parentEvaluations.first?.features?.exposureEvent, ["x": .bool(true)])
        XCTAssertEqual(result.parentEvaluations.first?.features?.evaluationEvent, ["x": .bool(true)])
        XCTAssertEqual(result.root.errorMessage, "root message")
        XCTAssertEqual(result.root.targetingRuleKey, "root rule")
        XCTAssertEqual(result.root.serialId, 8.5)
        XCTAssertEqual(result.root.features?.publicHook, ["root": .string("hook")])
        XCTAssertTrue(result.root.isPresentInAssignment)
    }

    func testFlattenedNestedDiamondTracePreservesUniqueEvaluationOrderAsLeafRecords() throws {
        // UFC resolves the graph and sends one flat reached-parent trace. A nested diamond
        // therefore has one record for the shared dependency and no recursively nested envelope.
        let encoded = try XCTUnwrap(ExtendedEvaluationDetailsCodec.encode(envelope([
            parent(flagKey: "left"),
            parent(flagKey: "shared"),
            parent(flagKey: "right"),
        ])))

        let decoded = try XCTUnwrap(ExtendedEvaluationDetailsCodec.decode(encoded))

        XCTAssertEqual(decoded.parentEvaluations.map(\.flagKey), ["left", "shared", "right"])
        XCTAssertEqual(encoded.components(separatedBy: "parentEvaluations").count - 1, 1)
    }

    func testAbsentMalformedAndUnknownVersionPreserveRoot() {
        let rootDetails = details(flagKey: "root")
        for metadata: [String: AnyValue] in [
            [:],
            [extendedEvaluationDetailsMetadataKey: .string("{bad")],
            [extendedEvaluationDetailsMetadataKey: .string(#"{"version":2,"parentEvaluations":[]}"#)]
        ] {
            let result = ExtendedEvaluationDetailsCodec.rehydrate(RootEvaluationDetails(details: rootDetails, flagMetadata: metadata))
            XCTAssertEqual(result.root, rootDetails)
            XCTAssertTrue(result.parentEvaluations.isEmpty)
        }
    }

    func testRejectsUnknownErrorMalformedTypesAndRoutes() throws {
        let valid = try XCTUnwrap(ExtendedEvaluationDetailsCodec.encode(envelope([parent()])))
        let invalid = [
            valid.replacingOccurrences(of: #""reason":"STATIC""#, with: #""reason":"STATIC","errorCode":"NOPE""#),
            valid.replacingOccurrences(of: #""reason":"STATIC""#, with: #""reason":"STATIC","variant":null"#),
            valid.replacingOccurrences(of: #""doLog":true"#, with: #""doLog":"true""#),
            valid.replacingOccurrences(of: #""isPresentInAssignment":true"#, with: #""isPresentInAssignment":true,"features":{"values":[["x",true]],"publicHook":[1]}"#)
        ]

        XCTAssertTrue(invalid.allSatisfy { ExtendedEvaluationDetailsCodec.decode($0) == nil })
    }

    func testParentBoundary() {
        let parents = (0...64).map { parent(flagKey: "p\($0)") }

        XCTAssertNotNil(ExtendedEvaluationDetailsCodec.encode(envelope(Array(parents.prefix(64)))))
        XCTAssertNil(ExtendedEvaluationDetailsCodec.encode(envelope(parents)))
    }

    func testEnvelopeOmitsRootTimestampAndPrivacy() throws {
        let encoded = try XCTUnwrap(ExtendedEvaluationDetailsCodec.encode(envelope([parent()])))

        XCTAssertFalse(encoded.contains("evaluatedAtMs"))
        XCTAssertFalse(encoded.contains("observeFullEvaluationData"))
    }

    func testFractionalSerialRoundTrip() throws {
        let encoded = try XCTUnwrap(ExtendedEvaluationDetailsCodec.encode(envelope([parent(serialId: 7.5)])))
        let decoded = try XCTUnwrap(ExtendedEvaluationDetailsCodec.decode(encoded))

        XCTAssertEqual(decoded.parentEvaluations.single?.serialId, 7.5)
    }

    func testRootPresenceRequiresVariantButAcceptsEmptyVariant() {
        let missing = FlagEvaluationObservation(
            flagKey: "root",
            value: .bool(true),
            variant: nil,
            reason: "TARGETING_MATCH",
            errorCode: nil,
            allocationKey: "allocation",
            evaluatedAtMs: 1,
            observeFullEvaluationData: false,
            evaluationTelemetryOptedOut: false,
            valueType: "boolean",
            doLog: true,
            serialID: 8.5,
            exposureCacheHit: nil,
            features: RoutedFeatures(
                publicHook: ["hook": .bool(true)],
                exposureEvent: ["exposure": .bool(true)],
                evaluationEvent: ["evaluation": .bool(true)]
            ),
            extendedEvaluationDetails: nil,
            errorMessage: "root message",
            targetingRuleKey: "root rule"
        ).rehydrated()
        let empty = FlagEvaluationObservation(
            flagKey: "root",
            value: .bool(true),
            variant: "",
            reason: "TARGETING_MATCH",
            errorCode: nil,
            allocationKey: "allocation",
            evaluatedAtMs: 1,
            observeFullEvaluationData: false,
            evaluationTelemetryOptedOut: false,
            valueType: "boolean",
            doLog: true,
            serialID: nil,
            exposureCacheHit: nil,
            features: nil,
            extendedEvaluationDetails: nil
        ).rehydrated()

        XCTAssertFalse(missing.root.isPresentInAssignment)
        XCTAssertEqual(missing.root.errorMessage, "root message")
        XCTAssertEqual(missing.root.targetingRuleKey, "root rule")
        XCTAssertEqual(missing.root.serialId, 8.5)
        XCTAssertEqual(missing.root.features?.publicHook, ["hook": .bool(true)])
        XCTAssertEqual(missing.root.features?.exposureEvent, ["exposure": .bool(true)])
        XCTAssertEqual(missing.root.features?.evaluationEvent, ["evaluation": .bool(true)])
        XCTAssertTrue(empty.root.isPresentInAssignment)
    }

    func testUtf8ByteBoundary() {
        let header = #"{"version":1,"parentEvaluations":[]"#
        let exact = header + String(repeating: " ", count: 65_536 - header.utf8.count - 1) + "}"

        XCTAssertEqual(exact.utf8.count, 65_536)
        XCTAssertNotNil(ExtendedEvaluationDetailsCodec.decode(exact))
        XCTAssertNil(ExtendedEvaluationDetailsCodec.decode(exact + "é"))
    }

    func testStringFeatureAndDepthBounds() {
        var deep: AnyValue = .bool(true)
        for _ in 0..<17 { deep = .array([deep]) }
        let nodesAtLimit = AnyValue.array(Array(repeating: .bool(true), count: 2_047))
        let nodesOverLimit = AnyValue.array(Array(repeating: .bool(true), count: 2_048))

        XCTAssertNil(ExtendedEvaluationDetailsCodec.encode(envelope([parent(flagKey: String(repeating: "x", count: 2_049))])))
        XCTAssertNil(ExtendedEvaluationDetailsCodec.encode(envelope([parent(value: deep)])))
        XCTAssertNotNil(ExtendedEvaluationDetailsCodec.encode(envelope([parent(value: nodesAtLimit)])))
        XCTAssertNil(ExtendedEvaluationDetailsCodec.encode(envelope([parent(value: nodesOverLimit)])))
        XCTAssertNotNil(ExtendedEvaluationDetailsCodec.encode(envelope([
            parent(features: RoutedFeaturesWire(
                values: [FeatureEntry("feature", .string(String(repeating: "x", count: 2_048)))],
                publicHook: nil,
                exposureEvent: nil,
                evaluationEvent: nil
            ))
        ])))
        XCTAssertNil(ExtendedEvaluationDetailsCodec.encode(envelope([
            parent(features: RoutedFeaturesWire(
                values: [FeatureEntry("feature", .string(String(repeating: "x", count: 2_049)))],
                publicHook: nil,
                exposureEvent: nil,
                evaluationEvent: nil
            ))
        ])))
        XCTAssertNil(ExtendedEvaluationDetailsCodec.encode(envelope([
            parent(features: RoutedFeaturesWire(
                values: (0...128).map { FeatureEntry("k\($0)", .bool(true)) },
                publicHook: nil,
                exposureEvent: nil,
                evaluationEvent: nil
            ))
        ])))
    }

    private func envelope(_ parents: [ParentEvaluationDetailsWire]) -> ExtendedEvaluationDetailsWire {
        ExtendedEvaluationDetailsWire(parentEvaluations: parents)
    }

    private func parent(
        flagKey: String = "parent",
        value: AnyValue? = nil,
        serialId: Double? = nil,
        sanitizedErrorMessage: String? = nil,
        targetingRuleKey: String? = nil,
        exposureCacheHit: Bool? = nil,
        features: RoutedFeaturesWire? = nil
    ) -> ParentEvaluationDetailsWire {
        ParentEvaluationDetailsWire(
            flagKey: flagKey,
            value: value,
            valueType: nil,
            variant: nil,
            reason: "STATIC",
            errorCode: nil,
            sanitizedErrorMessage: sanitizedErrorMessage,
            allocationKey: nil,
            targetingRuleKey: targetingRuleKey,
            serialId: serialId,
            doLog: true,
            isPresentInAssignment: true,
            exposureCacheHit: exposureCacheHit,
            features: features
        )
    }

    private func details(
        flagKey: String,
        variant: String? = nil,
        errorMessage: String? = nil,
        targetingRuleKey: String? = nil,
        serialId: Double? = nil,
        evaluatedAtMs: Int64 = 2,
        observeFullEvaluationData: Bool = false,
        features: RoutedFeatures? = nil
    ) -> DatadogEvaluationDetails {
        DatadogEvaluationDetails(
            flagKey: flagKey,
            value: nil,
            valueType: nil,
            variant: variant,
            reason: "STATIC",
            errorCode: nil,
            errorMessage: errorMessage,
            evaluatedAtMs: evaluatedAtMs,
            observeFullEvaluationData: observeFullEvaluationData,
            allocationKey: nil,
            targetingRuleKey: targetingRuleKey,
            serialId: serialId,
            doLog: false,
            isPresentInAssignment: true,
            exposureCacheHit: nil,
            features: features
        )
    }
}

private extension Collection {
    var single: Element? { count == 1 ? first : nil }
}
