/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed by Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import XCTest
import DatadogInternal

@testable import DatadogFlags

final class ExtendedEvaluationDetailsTests: XCTestCase {
    func testEncodingUsesAbbreviatedKeysAndCompactJSON() throws {
        let encoded = try XCTUnwrap(ExtendedEvaluationDetailsCodec.encode(envelope([parent()])))
        let data = try XCTUnwrap(encoded.data(using: .utf8))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let parents = try XCTUnwrap(object["p"] as? [[String: Any]])

        XCTAssertFalse(encoded.contains(where: \.isWhitespace))
        XCTAssertEqual((object["v"] as? NSNumber)?.intValue, 1)
        XCTAssertEqual(parents.first?["k"] as? String, "parent")
        XCTAssertEqual(parents.first?["r"] as? String, "STATIC")
        XCTAssertNil(object["version"])
        XCTAssertNil(object["parentEvaluations"])
    }

    func testRehydratesParentsWithRootPolicyAndTimestamp() throws {
        let features = RoutedFeaturesWire(
            values: [RoutedFeatureWireEntry(key: "cohort", value: .string("a"))],
            publicHook: [0],
            exposureEvent: [0],
            evaluationEvent: [0]
        )
        let encoded = try XCTUnwrap(ExtendedEvaluationDetailsCodec.encode(envelope([
            parent(flagKey: "first", exposureCacheHit: false, features: features),
            parent(flagKey: "second", exposureCacheHit: true)
        ])))
        let policy = TelemetryPolicy(evaluations: .pseudonymous, exposures: .full)

        let result = ExtendedEvaluationDetailsCodec.rehydrate(
            input(encoded: encoded, evaluatedAtMs: 42, policy: policy),
            fallbackEvaluatedAtMs: 1
        )

        XCTAssertEqual(Set(result.parentEvaluations.map(\.flagKey)), ["first", "second"])
        XCTAssertTrue(result.parentEvaluations.allSatisfy { $0.evaluatedAtMs == 42 })
        XCTAssertTrue(result.parentEvaluations.allSatisfy { $0.telemetryPolicy == policy })
        XCTAssertEqual(result.parentEvaluations.first { $0.flagKey == "first" }?.exposureCacheHit, false)
        XCTAssertEqual(result.parentEvaluations.first { $0.flagKey == "second" }?.exposureCacheHit, true)
        XCTAssertEqual(
            result.parentEvaluations.first { $0.flagKey == "first" }?.features?.publicHook,
            ["cohort": .string("a")]
        )
    }

    func testRoundTripsParentValuesAndValueTypes() throws {
        let parents = [
            ParentEvaluationDetailsWire(
                flagKey: "boolean-value",
                reason: "STATIC",
                doLog: false,
                isPresentInAssignment: true,
                value: .bool(true)
            ),
            ParentEvaluationDetailsWire(
                flagKey: "boolean-type",
                reason: "STATIC",
                doLog: false,
                isPresentInAssignment: true,
                valueType: .boolean
            ),
            ParentEvaluationDetailsWire(
                flagKey: "boolean",
                reason: "STATIC",
                doLog: false,
                isPresentInAssignment: true,
                value: .bool(true),
                valueType: .boolean
            ),
            ParentEvaluationDetailsWire(
                flagKey: "integral-double",
                reason: "STATIC",
                doLog: false,
                isPresentInAssignment: true,
                value: .double(3),
                valueType: .double
            ),
            ParentEvaluationDetailsWire(
                flagKey: "object",
                reason: "STATIC",
                doLog: false,
                isPresentInAssignment: true,
                value: .dictionary(["nested": .array([.int(1), .string("two")])]),
                valueType: .object
            ),
        ]

        for parent in parents {
            let encoded = try XCTUnwrap(ExtendedEvaluationDetailsCodec.encode(envelope([parent])))
            XCTAssertEqual(
                ExtendedEvaluationDetailsCodec.decode(encoded)?.parentEvaluations,
                [parent],
                parent.flagKey
            )
        }
    }

    func testMalformedParentDropsOnlyThatParent() {
        let encoded = #"{"v":1,"p":[{"k":"first","r":"STATIC","l":true,"p":true},"#
            + #"{"k":4,"r":"STATIC","l":true,"p":true},"#
            + #"{"k":"third","r":"STATIC","l":true,"p":true}]}"#
        var warnings: [String] = []

        let result = ExtendedEvaluationDetailsCodec.rehydrate(
            input(encoded: encoded),
            fallbackEvaluatedAtMs: 1,
            warn: { warnings.append($0) }
        )

        XCTAssertEqual(Set(result.parentEvaluations.map(\.flagKey)), ["first", "third"])
        XCTAssertEqual(warnings.count, 1)
    }

    func testRequiredStringsMayBeEmpty() throws {
        let decoded = try XCTUnwrap(ExtendedEvaluationDetailsCodec.decode(
            #"{"v":1,"p":[{"k":"","r":"","l":false,"p":false}]}"#
        ))

        XCTAssertEqual(decoded.parentEvaluations.count, 1)
        XCTAssertEqual(decoded.parentEvaluations[0].flagKey, "")
        XCTAssertEqual(decoded.parentEvaluations[0].reason, "")
    }

    func testNullOptionalsAreAbsentAndMalformedTypedFieldsDropOnlyTheirParent() {
        let encoded = #"{"v":1,"p":["#
            + #"{"k":"first","v":null,"vr":null,"ec":null,"r":"STATIC","l":true,"p":true},"#
            + #"{"k":"wrong-optional","vr":4,"r":"STATIC","l":true,"p":true},"#
            + #"{"k":null,"r":"STATIC","l":true,"p":true},"#
            + #"{"k":"last","r":"STATIC","l":true,"p":true}]}"#

        let result = ExtendedEvaluationDetailsCodec.rehydrate(
            input(encoded: encoded),
            fallbackEvaluatedAtMs: 1
        )

        XCTAssertEqual(Set(result.parentEvaluations.map(\.flagKey)), ["first", "last"])
        let first = result.parentEvaluations.first { $0.flagKey == "first" }
        XCTAssertNil(first?.value)
        XCTAssertNil(first?.variant)
        XCTAssertNil(first?.errorCode)
    }

    func testUnknownErrorCodeMapsToGeneral() throws {
        let decoded = try XCTUnwrap(ExtendedEvaluationDetailsCodec.decode(
            #"{"v":1,"p":[{"k":"parent","r":"ERROR","ec":"FUTURE_CODE","l":false,"p":false}]}"#
        ))

        XCTAssertEqual(decoded.parentEvaluations.single?.errorCode, .general)
    }

    func testSerialIdPreservesInt64AndAcceptsOnlyExactNumericValues() throws {
        let largeSerialID: Int64 = 9_007_199_254_740_993
        let encoded = try XCTUnwrap(ExtendedEvaluationDetailsCodec.encode(envelope([
            parent(serialId: largeSerialID)
        ])))

        XCTAssertEqual(
            ExtendedEvaluationDetailsCodec.decode(encoded)?.parentEvaluations.single?.serialId,
            largeSerialID
        )
        XCTAssertEqual(
            ExtendedEvaluationDetailsCodec.decode(
                #"{"v":1,"p":[{"k":"parent","r":"STATIC","l":true,"p":true,"s":7.0}]}"#
            )?.parentEvaluations.single?.serialId,
            7
        )
        XCTAssertTrue(
            ExtendedEvaluationDetailsCodec.decode(
                #"{"v":1,"p":[{"k":"parent","r":"STATIC","l":true,"p":true,"s":7.5}]}"#
            )?.parentEvaluations.isEmpty == true
        )
    }

    func testUnknownAndMissingVersionPreserveRootAndDropParents() {
        for encoded in [#"{"p":[]}"#, #"{"v":2,"p":[]}"#] {
            let result = ExtendedEvaluationDetailsCodec.rehydrate(
                input(encoded: encoded),
                fallbackEvaluatedAtMs: 1
            )

            XCTAssertTrue(result.parentEvaluations.isEmpty)
            XCTAssertEqual(result.root.flagKey, "root")
        }
    }

    func testMalformedTopLevelPreservesRootAndDropsParents() {
        for encoded in ["not-json", "[]", #"{"v":1,"p":null}"#] {
            let result = ExtendedEvaluationDetailsCodec.rehydrate(
                input(encoded: encoded),
                fallbackEvaluatedAtMs: 1
            )

            XCTAssertTrue(result.parentEvaluations.isEmpty)
            XCTAssertEqual(result.root.flagKey, "root")
        }
    }

    func testInvalidFeatureReferencesAreSkippedLazilyWithoutDroppingParent() {
        let encoded = #"{"v":1,"p":[{"k":"parent","r":"STATIC","l":true,"p":true,"#
            + #""f":{"v":[{"k":"ok","v":true},{"k":4,"v":"bad"}],"h":[0,1,7,"x",0]}}]}"#
        var warnings: [String] = []

        let result = ExtendedEvaluationDetailsCodec.rehydrate(
            input(encoded: encoded),
            fallbackEvaluatedAtMs: 1,
            warn: { warnings.append($0) }
        )

        XCTAssertEqual(result.parentEvaluations.count, 1)
        XCTAssertEqual(result.parentEvaluations[0].features?.publicHook, ["ok": .bool(true)])
        XCTAssertEqual(warnings.count, 1)
    }

    func testMalformedUnreferencedFeatureEntryDoesNotInvalidateReferencedFeature() {
        let encoded = #"{"v":1,"p":[{"k":"parent","r":"STATIC","l":true,"p":true,"#
            + #""f":{"v":[null,{"k":"ok","v":true}],"x":[1]}}]}"#

        let result = ExtendedEvaluationDetailsCodec.rehydrate(
            input(encoded: encoded),
            fallbackEvaluatedAtMs: 1
        )

        XCTAssertEqual(result.parentEvaluations.count, 1)
        XCTAssertEqual(result.parentEvaluations[0].features?.exposureEvent, ["ok": .bool(true)])
    }

    func testOverflowingUnreferencedFeatureEntryDoesNotInvalidateReferencedFeature() {
        let encoded = #"{"v":1,"p":[{"k":"parent","r":"STATIC","l":true,"p":true,"#
            + #""f":{"v":[{"k":"bad","v":1e400},{"k":"ok","v":true}],"x":[1]}}]}"#

        let result = ExtendedEvaluationDetailsCodec.rehydrate(
            input(encoded: encoded),
            fallbackEvaluatedAtMs: 1
        )

        XCTAssertEqual(result.parentEvaluations.count, 1)
        XCTAssertEqual(result.parentEvaluations[0].features?.exposureEvent, ["ok": .bool(true)])
    }

    func testOverflowingRouteIndexDoesNotInvalidateOtherChannels() {
        let encoded = #"{"v":1,"p":[{"k":"parent","r":"STATIC","l":true,"p":true,"#
            + #""f":{"v":[{"k":"ok","v":true}],"h":[0,1e400],"x":[0]}}]}"#
        var warnings: [String] = []

        let result = ExtendedEvaluationDetailsCodec.rehydrate(
            input(encoded: encoded),
            fallbackEvaluatedAtMs: 1,
            warn: { warnings.append($0) }
        )

        XCTAssertEqual(result.parentEvaluations.count, 1)
        XCTAssertEqual(result.parentEvaluations[0].features?.publicHook, ["ok": .bool(true)])
        XCTAssertEqual(result.parentEvaluations[0].features?.exposureEvent, ["ok": .bool(true)])
        XCTAssertEqual(warnings.count, 1)
    }

    func testMalformedNonNullFeaturesPreserveParentWithoutFeatures() {
        let encoded = #"{"v":1,"p":["#
            + #"{"k":"bad","r":"STATIC","l":true,"p":true,"f":42},"#
            + #"{"k":"good","r":"STATIC","l":true,"p":true}]}"#

        var warnings: [String] = []
        let result = ExtendedEvaluationDetailsCodec.rehydrate(
            input(encoded: encoded),
            fallbackEvaluatedAtMs: 1,
            warn: { warnings.append($0) }
        )

        XCTAssertEqual(result.parentEvaluations.map(\.flagKey), ["bad", "good"])
        XCTAssertNil(result.parentEvaluations[0].features)
        XCTAssertEqual(result.root.flagKey, "root")
        XCTAssertEqual(warnings.count, 1)
    }

    func testParentAndUtf8ByteBounds() {
        XCTAssertNotNil(ExtendedEvaluationDetailsCodec.encode(envelope((0..<64).map { parent(flagKey: "p\($0)") })))
        XCTAssertNil(ExtendedEvaluationDetailsCodec.encode(envelope((0..<65).map { parent(flagKey: "p\($0)") })))

        let oversized = #"{"v":1,"p":[],"padding":""# + String(repeating: "é", count: 32_762) + #""}"#
        XCTAssertGreaterThan(oversized.utf8.count, 65_536)
        XCTAssertNil(ExtendedEvaluationDetailsCodec.decode(oversized))
    }

    private func envelope(_ parents: [ParentEvaluationDetailsWire]) -> ExtendedEvaluationDetailsWire {
        ExtendedEvaluationDetailsWire(parentEvaluations: parents)
    }

    private func parent(
        flagKey: String = "parent",
        exposureCacheHit: Bool? = nil,
        features: RoutedFeaturesWire? = nil,
        serialId: Int64? = nil
    ) -> ParentEvaluationDetailsWire {
        ParentEvaluationDetailsWire(
            flagKey: flagKey,
            reason: "STATIC",
            doLog: true,
            isPresentInAssignment: true,
            serialId: serialId,
            exposureCacheHit: exposureCacheHit,
            features: features
        )
    }

    private func input(
        encoded: String? = nil,
        evaluatedAtMs: Int64 = 1,
        policy: TelemetryPolicy = TelemetryPolicy()
    ) -> DatadogFlagEvaluationInput<AnyValue> {
        var metadata = DatadogFlagEvaluationMetadata.adding(
            policy: policy,
            evaluatedAtMs: evaluatedAtMs,
            legacyObserveFullEvaluationData: policy.evaluations == .full,
            to: [:]
        )
        if let encoded {
            metadata[extendedEvaluationDetailsMetadataKey] = .string(encoded)
        }
        return DatadogFlagEvaluationInput(
            flagKey: "root",
            value: .bool(true),
            valueType: .boolean,
            variant: "on",
            reason: "STATIC",
            errorCode: nil,
            errorMessage: nil,
            allocationKey: "allocation",
            targetingRuleKey: nil,
            serialId: 1,
            doLog: true,
            isPresentInAssignment: true,
            exposureCacheHit: false,
            flagMetadata: metadata
        )
    }
}

private extension Collection {
    var single: Element? { count == 1 ? first : nil }
}
