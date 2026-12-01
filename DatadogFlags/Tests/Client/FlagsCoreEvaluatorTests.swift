/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
@_spi(Internal)
@testable import DatadogFlags

final class FlagsCoreEvaluatorTests: XCTestCase {
    private let user = FlagsEvaluationContext(targetingKey: "user", attributes: ["plan": .string("pro")])
    private let savedUser: [String: Any] = ["targetingKey": "user", "plan": "pro"]

    func testNotReadyBeforeAnyConfiguration() {
        var events: [FlagsCoreEvaluator.Event] = []
        let evaluator = FlagsCoreEvaluator { events.append($0) }

        XCTAssertEqual(evaluator.details(key: "flag", defaultValue: false), .init(key: "flag", value: false, error: .providerNotReady))
        XCTAssertThrowsError(try evaluator.setContext(user)) { XCTAssertEqual($0 as? FlagEvaluationError, .providerNotReady) }
        XCTAssertEqual(evaluator.details(key: "flag", defaultValue: false), .init(key: "flag", value: false, error: .providerNotReady))
        XCTAssertEqual(events, [])
    }

    func testNotReadyBeforeAnyContext() throws {
        var events: [FlagsCoreEvaluator.Event] = []
        let evaluator = FlagsCoreEvaluator { events.append($0) }

        try evaluator.setConfiguration(wire())

        XCTAssertEqual(evaluator.details(key: "flag", defaultValue: false), .init(key: "flag", value: false, error: .providerNotReady))
        XCTAssertEqual(events, [])
    }

    func testFirstInstallWithContextEmitsReadyThenConfigurationChanged() throws {
        var events: [FlagsCoreEvaluator.Event] = []
        let evaluator = FlagsCoreEvaluator { events.append($0) }
        XCTAssertThrowsError(try evaluator.setContext(user))

        try evaluator.setConfiguration(wire(context: savedUser))
        XCTAssertEqual(events, [.ready, .configurationChanged])
        XCTAssertTrue(evaluator.details(key: "flag", defaultValue: false).value)

        try evaluator.setConfiguration(wire(flags: ["flag": flag(value: false)], context: savedUser))
        XCTAssertEqual(events, [.ready, .configurationChanged, .configurationChanged])
        XCTAssertFalse(evaluator.details(key: "flag", defaultValue: true).value)
    }

    func testInstallThatDoesNotMatchContextEmitsInvalidContext() throws {
        var events: [FlagsCoreEvaluator.Event] = []
        let evaluator = FlagsCoreEvaluator { events.append($0) }
        XCTAssertThrowsError(try evaluator.setContext(user))

        try evaluator.setConfiguration(wire(context: ["targetingKey": "other", "plan": "pro"]))
        XCTAssertEqual(events, [.error(.invalidContext)])
        XCTAssertEqual(evaluator.details(key: "flag", defaultValue: false), .init(key: "flag", value: false, error: .invalidContext))

        // The provider could not evaluate before this install, so a matching install is ready again.
        try evaluator.setConfiguration(wire(context: savedUser))
        XCTAssertEqual(events, [.error(.invalidContext), .ready, .configurationChanged])
    }

    func testContextMustMatchTargetingKeyAndEveryAttribute() throws {
        let evaluator = FlagsCoreEvaluator { _ in }
        try evaluator.setConfiguration(wire(context: savedUser))

        let mismatches = [
            FlagsEvaluationContext(targetingKey: "other", attributes: ["plan": .string("pro")]),
            FlagsEvaluationContext(targetingKey: "user", attributes: ["plan": .string("free")]),
            FlagsEvaluationContext(targetingKey: "user", attributes: ["plan": .string("pro"), "extra": .bool(true)]),
            FlagsEvaluationContext(targetingKey: "user"),
        ]
        for context in mismatches {
            XCTAssertThrowsError(try evaluator.setContext(context), "\(context)") {
                XCTAssertEqual($0 as? FlagEvaluationError, .invalidContext, "\(context)")
            }
            XCTAssertEqual(evaluator.details(key: "flag", defaultValue: false).error, .invalidContext, "\(context)")
        }

        XCTAssertNoThrow(try evaluator.setContext(user))
        XCTAssertNil(evaluator.details(key: "flag", defaultValue: false).error)
    }

    func testTargetingKeyReplacesAttributeWithSameName() throws {
        let evaluator = FlagsCoreEvaluator { _ in }
        try evaluator.setConfiguration(wire(context: ["targetingKey": "user"]))

        XCTAssertNoThrow(try evaluator.setContext(.init(targetingKey: "user", attributes: ["targetingKey": .string("other")])))
    }

    func testConfigurationWithoutContextMatchesAnyContext() throws {
        var events: [FlagsCoreEvaluator.Event] = []
        let evaluator = FlagsCoreEvaluator { events.append($0) }
        try evaluator.setConfiguration(wire())

        for context in [user, FlagsEvaluationContext(targetingKey: "other", attributes: ["age": .int(30)])] {
            XCTAssertNoThrow(try evaluator.setContext(context))
            XCTAssertTrue(evaluator.details(key: "flag", defaultValue: false).value)
        }
        XCTAssertEqual(events, [])
    }

    func testServedFlagReportsValueVariantReasonAndAllocationKey() throws {
        let evaluator = FlagsCoreEvaluator { _ in }
        let flags: [String: Any] = [
            "text": flag(type: "string", value: "on"),
            "number": flag(type: "number", value: 2),
            "object": flag(type: "object", value: ["nested": [1]]),
            "unallocated": flag(allocationKey: ""),
        ]
        try evaluator.setConfiguration(wire(flags: flags))
        try evaluator.setContext(user)

        XCTAssertEqual(
            evaluator.details(key: "text", defaultValue: "off"),
            .init(key: "text", value: "on", variant: "variant", reason: "TARGETING_MATCH", allocationKey: "allocation")
        )
        XCTAssertEqual(evaluator.details(key: "number", defaultValue: 0).value, 2)
        XCTAssertEqual(evaluator.details(key: "number", defaultValue: 0.5).value, 2.0)
        XCTAssertEqual(evaluator.details(key: "object", defaultValue: AnyValue.null).value, .dictionary(["nested": .array([.int(1)])]))
        XCTAssertNil(evaluator.details(key: "unallocated", defaultValue: false).allocationKey)
    }

    func testMalformedFlagIsParseErrorWhileSiblingsAreServed() throws {
        let evaluator = FlagsCoreEvaluator { _ in }
        try evaluator.setConfiguration(wire(flags: ["malformed": ["variationType": "boolean"], "flag": flag()]))
        try evaluator.setContext(user)

        XCTAssertEqual(evaluator.details(key: "malformed", defaultValue: false), .init(key: "malformed", value: false, error: .parseError))
        XCTAssertEqual(evaluator.details(key: "flag", defaultValue: false).value, true)
        XCTAssertNil(evaluator.details(key: "flag", defaultValue: false).error)
    }

    func testMissingFlagIsFlagNotFoundAndWrongTypeIsTypeMismatch() throws {
        let evaluator = FlagsCoreEvaluator { _ in }
        try evaluator.setConfiguration(wire(flags: ["flag": flag(), "fraction": flag(type: "number", value: 1.5)]))
        try evaluator.setContext(user)

        XCTAssertEqual(evaluator.details(key: "missing", defaultValue: false), .init(key: "missing", value: false, error: .flagNotFound))
        XCTAssertEqual(evaluator.details(key: "flag", defaultValue: "default"), .init(key: "flag", value: "default", error: .typeMismatch))
        XCTAssertEqual(evaluator.details(key: "fraction", defaultValue: 0), .init(key: "fraction", value: 0, error: .typeMismatch))
    }

    func testFlagWithAnErrorRecordReturnsTheServerError() throws {
        let evaluator = FlagsCoreEvaluator { _ in }
        let errors: [String: Any] = ["failed": ["reason": "ERROR", "errorCode": "GENERAL", "errorMessage": "Could not evaluate"]]
        try evaluator.setConfiguration(wire(attributes: ["flagEvaluationErrors": errors]))
        try evaluator.setContext(user)

        // As in the browser: the default value, with the record's reason and error code, instead of FLAG_NOT_FOUND.
        XCTAssertEqual(evaluator.details(key: "failed", defaultValue: false), .init(key: "failed", value: false, reason: "ERROR", error: .general))
        XCTAssertEqual(evaluator.details(key: "failed", defaultValue: "default"), .init(key: "failed", value: "default", reason: "ERROR", error: .general))
        XCTAssertTrue(evaluator.details(key: "flag", defaultValue: false).value)
        XCTAssertEqual(evaluator.details(key: "missing", defaultValue: false).error, .flagNotFound)
    }

    func testInvalidErrorRecordIsParseError() throws {
        // The browser's "rejects malformed direct evaluation errors" cases. An error code other than GENERAL is invalid.
        let records: [Any] = [
            ["reason": "ERROR"], ["reason": "STATIC", "errorCode": "GENERAL"], ["reason": "ERROR", "errorCode": ""],
            ["reason": "ERROR", "errorCode": "FLAG_NOT_FOUND"], ["reason": "ERROR", "errorCode": 12],
            ["reason": "ERROR", "errorCode": "GENERAL", "errorMessage": ""], ["reason": "ERROR", "errorCode": "GENERAL", "errorMessage": 12],
            NSNull(), false, 0, "",
        ]
        for record in records {
            let evaluator = FlagsCoreEvaluator { _ in }
            try evaluator.setConfiguration(wire(attributes: ["flagEvaluationErrors": ["failed": record]]))
            try evaluator.setContext(user)
            XCTAssertEqual(evaluator.details(key: "failed", defaultValue: false), .init(key: "failed", value: false, error: .parseError), "\(record)")
            XCTAssertTrue(evaluator.details(key: "flag", defaultValue: false).value, "\(record)")
        }
    }

    func testErrorRecordOfEncodedConfigurationUsesTheHashedKey() throws {
        let evaluator = FlagsCoreEvaluator { _ in }
        let attributes = encoding.merging(["flagEvaluationErrors": [digest: ["reason": "ERROR", "errorCode": "GENERAL"]]]) { _, new in new }
        try evaluator.setConfiguration(wire(version: 2, flags: [:], attributes: attributes))
        try evaluator.setContext(user)

        XCTAssertEqual(evaluator.details(key: "flag", defaultValue: false), .init(key: "flag", value: false, reason: "ERROR", error: .general))
    }

    func testInvalidWireThrowsAndKeepsPreviousConfiguration() throws {
        var events: [FlagsCoreEvaluator.Event] = []
        let evaluator = FlagsCoreEvaluator { events.append($0) }
        try evaluator.setConfiguration(wire(context: savedUser))
        try evaluator.setContext(user)
        let before = evaluator.details(key: "flag", defaultValue: false)
        events = []

        let invalid: [(String, PortableFlagsConfiguration.Failure)] = [
            ("not json", .invalidEnvelope),
            (#"{"version":3}"#, .invalidEnvelope),
            (#"{"version":1,"precomputed":{"response":"{}"}}"#, .invalidPrecomputed),
            (#"{"version":1,"rules":{"response":"rules"}}"#, .unsupportedRules),
        ]
        for (wire, failure) in invalid {
            XCTAssertThrowsError(try evaluator.setConfiguration(wire), wire) {
                XCTAssertEqual($0 as? PortableFlagsConfiguration.Failure, failure, wire)
            }
            XCTAssertEqual(evaluator.details(key: "flag", defaultValue: false), before, wire)
        }
        XCTAssertEqual(before.value, true)
        XCTAssertEqual(events, [])
    }

    func testConfigurationWithoutPrecomputedEntryIsParseError() throws {
        var events: [FlagsCoreEvaluator.Event] = []
        let evaluator = FlagsCoreEvaluator { events.append($0) }
        XCTAssertThrowsError(try evaluator.setContext(user))

        try evaluator.setConfiguration(#"{"version":1}"#)

        XCTAssertEqual(events, [.error(.parseError)])
        XCTAssertThrowsError(try evaluator.setContext(user)) { XCTAssertEqual($0 as? FlagEvaluationError, .parseError) }
        XCTAssertEqual(evaluator.details(key: "flag", defaultValue: false), .init(key: "flag", value: false, error: .parseError))
    }

    func testEncodedConfigurationResolvesPlainKeys() throws {
        let evaluator = FlagsCoreEvaluator { _ in }
        try evaluator.setConfiguration(wire(version: 2, flags: [digest: flag()], attributes: encoding))
        try evaluator.setContext(user)

        XCTAssertEqual(evaluator.details(key: "flag", defaultValue: false).value, true)
        XCTAssertEqual(evaluator.details(key: digest, defaultValue: false).error, .flagNotFound)

        try evaluator.setConfiguration(wire(version: 2, flags: [digest: ["variationType": "boolean"]], attributes: encoding))
        XCTAssertEqual(evaluator.details(key: "flag", defaultValue: false).error, .parseError)
    }

    func testEventHandlerCanCallBackIntoEvaluator() throws {
        var evaluator: FlagsCoreEvaluator?
        var values: [Bool] = []
        evaluator = FlagsCoreEvaluator { _ in
            values.append(evaluator?.details(key: "flag", defaultValue: false).value ?? false)
        }
        XCTAssertThrowsError(try evaluator?.setContext(user))

        try evaluator?.setConfiguration(wire())

        XCTAssertEqual(values, [true, true])
        evaluator = nil
    }

    func testConcurrentUseIsSafe() throws {
        let evaluator = FlagsCoreEvaluator { _ in }
        let configurations = [try wire(), try wire(context: savedUser), #"{"version":1}"#]
        DispatchQueue.concurrentPerform(iterations: 100) { index in
            try? evaluator.setConfiguration(configurations[index % configurations.count])
            try? evaluator.setContext(index.isMultiple(of: 2) ? user : .init(targetingKey: "other"))
            _ = evaluator.details(key: "flag", defaultValue: false)
        }

        try evaluator.setConfiguration(wire())
        try evaluator.setContext(user)
        XCTAssertEqual(evaluator.details(key: "flag", defaultValue: false).value, true)
    }

    // MARK: - Helpers

    private let digest = "9817872c144b018abd77e3915bd77e2c27f4f534dccff8ffaca27361e3a5e1ee"
    private var encoding: [String: Any] {
        ["obfuscated": true, "obfuscation": ["scheme": "flag-key-sha256-v1", "salt": "000102030405060708090a0b0c0d0e0f"]]
    }

    private func flag(type: String = "boolean", value: Any = true, allocationKey: String = "allocation") -> [String: Any] {
        [
            "allocationKey": allocationKey, "variationKey": "variant", "variationType": type,
            "variationValue": value, "reason": "TARGETING_MATCH", "doLog": true,
        ]
    }

    private func wire(
        version: Int = 1,
        flags: [String: Any]? = nil,
        context: [String: Any]? = nil,
        attributes: [String: Any] = [:]
    ) throws -> String {
        let attributes = ["createdAt": "2026-01-01T00:00:00Z", "flags": flags ?? ["flag": flag()]]
            .merging(attributes) { _, replacement in replacement }
        var precomputed: [String: Any] = ["response": try string(["data": ["attributes": attributes]])]
        precomputed["context"] = context
        return try string(["version": version, "precomputed": precomputed])
    }

    private func string(_ object: [String: Any]) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: object, options: .sortedKeys), as: UTF8.self)
    }
}
