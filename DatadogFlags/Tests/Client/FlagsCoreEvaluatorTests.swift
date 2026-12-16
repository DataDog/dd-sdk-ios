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
    /// Two spellings of the same text. Swift `String` equality treats them as equal, but the browser compares them exactly.
    private let composed = "caf\u{00E9}"
    private let decomposed = "cafe\u{0301}"

    func testNotReadyBeforeAnyConfiguration() {
        var events: [FlagsCoreEvaluator.Event] = []
        let evaluator = FlagsCoreEvaluator { events.append($0) }

        XCTAssertEqual(evaluator.details(key: "flag", defaultValue: false), .init(key: "flag", value: false, reason: "ERROR", error: .providerNotReady))
        XCTAssertThrowsError(try evaluator.setContext(user)) { XCTAssertEqual(($0 as? FlagsCoreEvaluator.ConfigurationError)?.error, .providerNotReady) }
        XCTAssertEqual(evaluator.details(key: "flag", defaultValue: false), .init(key: "flag", value: false, reason: "ERROR", error: .providerNotReady))
        XCTAssertEqual(events, [])
    }

    func testNotReadyBeforeAnyContext() throws {
        var events: [FlagsCoreEvaluator.Event] = []
        let evaluator = FlagsCoreEvaluator { events.append($0) }

        try evaluator.setConfiguration(wire())

        XCTAssertEqual(evaluator.details(key: "flag", defaultValue: false), .init(key: "flag", value: false, reason: "ERROR", error: .providerNotReady))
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
        XCTAssertEqual(events, [.error(.init(.invalidContext, "Precomputed flags configuration does not match the current context"))])
        XCTAssertEqual(evaluator.details(key: "flag", defaultValue: false), .init(key: "flag", value: false, reason: "ERROR", error: .invalidContext))

        // The provider could not evaluate before this install, so a matching install is ready again.
        try evaluator.setConfiguration(wire(context: savedUser))
        XCTAssertEqual(events, [.error(.init(.invalidContext, "Precomputed flags configuration does not match the current context")), .ready, .configurationChanged])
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
                XCTAssertEqual(($0 as? FlagsCoreEvaluator.ConfigurationError)?.error, .invalidContext, "\(context)")
            }
            XCTAssertEqual(evaluator.details(key: "flag", defaultValue: false).error, .invalidContext, "\(context)")
        }

        XCTAssertNoThrow(try evaluator.setContext(user))
        XCTAssertNil(evaluator.details(key: "flag", defaultValue: false).error)
    }

    func testEventsOfConcurrentInstallsArriveInInstallOrder() throws {
        // Thread A installs an unusable configuration, and its `.error` handler is still running when thread B
        // installs a usable one. B's events must follow A's, or the provider ends with an error while it serves values.
        let inHandler = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let finished = EventRecorder()
        let evaluator = FlagsCoreEvaluator { event in
            if case .error = event {
                inHandler.signal()
                release.wait()
            }
            finished.append(Self.label(event))
        }
        _ = try? evaluator.setContext(user)
        let installedUnusable = expectation(description: "A installed")
        DispatchQueue.global().async {
            evaluator.setConfiguration("not a configuration")
            installedUnusable.fulfill()
        }
        inHandler.wait()

        try evaluator.setConfiguration(wire(context: savedUser))
        release.signal()
        wait(for: [installedUnusable], timeout: 5)

        XCTAssertEqual(finished.events, ["error", "ready", "configurationChanged"])
    }

    func testAHandlerCanInstallAConfigurationAndItsEventsFollow() throws {
        let received = EventRecorder()
        var evaluator: FlagsCoreEvaluator?
        var installedFromHandler = false
        evaluator = FlagsCoreEvaluator { event in
            received.append(Self.label(event))
            if case .error = event, !installedFromHandler {
                installedFromHandler = true
                // Delivered after this handler returns, on this thread, not nested inside it.
                try? evaluator?.setConfiguration(self.wire(context: self.savedUser))
                XCTAssertEqual(received.events.count, 1)
            }
        }
        _ = try? evaluator?.setContext(user)
        evaluator?.setConfiguration("not a configuration")

        XCTAssertEqual(received.events, ["error", "ready", "configurationChanged"])
    }

    func testAContextSavedWithoutATargetingKeyMatchesAnEmptyOne() throws {
        // The browser saves an anonymous context with no `targetingKey`. OpenFeature Swift has only an empty key, so,
        // as on Android, an empty key matches a saved context without one.
        let cases: [(saved: [String: Any], targetingKey: String, matches: Bool)] = [
            (["plan": "pro"], "", true),
            (["plan": "pro"], "u", false),
            (["targetingKey": "", "plan": "pro"], "", true),
            (["targetingKey": "u", "plan": "pro"], "", false),
        ]
        for (saved, targetingKey, matches) in cases {
            let evaluator = FlagsCoreEvaluator { _ in }
            try evaluator.setConfiguration(wire(context: saved))
            let context = FlagsEvaluationContext(targetingKey: targetingKey, attributes: ["plan": .string("pro")])
            if matches {
                XCTAssertNoThrow(try evaluator.setContext(context), "\(saved) with \"\(targetingKey)\"")
            } else {
                XCTAssertThrowsError(try evaluator.setContext(context), "\(saved) with \"\(targetingKey)\"")
            }
        }
    }

    func testTargetingKeyReplacesAttributeWithSameName() throws {
        let evaluator = FlagsCoreEvaluator { _ in }
        try evaluator.setConfiguration(wire(context: ["targetingKey": "user"]))

        XCTAssertNoThrow(try evaluator.setContext(.init(targetingKey: "user", attributes: ["targetingKey": .string("other")])))
    }

    func testAssignmentTokenIsLeftOutOfTheContextComparison() throws {
        // The browser's "evaluates portable assignments with the same token-bearing OpenFeature context" case.
        let evaluator = FlagsCoreEvaluator { _ in }
        try evaluator.setConfiguration(wire(context: savedUser))

        for token in ["header.payload.signature", "replacement.jwt.signature"] {
            let context = FlagsEvaluationContext(targetingKey: "user", attributes: ["plan": .string("pro"), "dd_assignment_token": .string(token)])
            XCTAssertNoThrow(try evaluator.setContext(context))
            XCTAssertTrue(evaluator.details(key: "flag", defaultValue: false).value)
        }

        // A saved context never contains the token: the codec removes it when it reads the string.
        try evaluator.setConfiguration(wire(context: savedUser.merging(["dd_assignment_token": "saved.jwt.signature"]) { _, new in new }))
        XCTAssertNoThrow(try evaluator.setContext(user))
    }

    func testContextNumbersCompareByValueAsInJavaScript() throws {
        let evaluator = FlagsCoreEvaluator { _ in }
        try evaluator.setConfiguration(wire(context: ["targetingKey": "user", "age": 30, "scores": [1.5, 2], "nested": ["level": 3]]))

        // The browser reads 30 and 30.0 as the same number, in any position.
        let matching = FlagsEvaluationContext(
            targetingKey: "user",
            attributes: ["age": .double(30), "scores": .array([.double(1.5), .double(2)]), "nested": .dictionary(["level": .double(3)])]
        )
        XCTAssertNoThrow(try evaluator.setContext(matching))
        XCTAssertTrue(evaluator.details(key: "flag", defaultValue: false).value)

        let mismatches: [AnyValue] = [.double(30.5), .string("30"), .double(.nan), .null]
        for age in mismatches {
            let context = FlagsEvaluationContext(targetingKey: "user", attributes: matching.attributes.merging(["age": age]) { _, new in new })
            XCTAssertThrowsError(try evaluator.setContext(context), "\(age)")
        }
    }

    func testContextStringsAndKeysCompareExactly() throws {
        let evaluator = FlagsCoreEvaluator { _ in }
        try evaluator.setConfiguration(wire(context: ["targetingKey": composed, "city": composed, composed: "key"]))
        let saved = FlagsEvaluationContext(targetingKey: composed, attributes: ["city": .string(composed), composed: .string("key")])
        XCTAssertNoThrow(try evaluator.setContext(saved))
        XCTAssertTrue(evaluator.details(key: "flag", defaultValue: false).value)

        // Each context spells the targeting key, a string value or an attribute name in the other way.
        let mismatches = [
            FlagsEvaluationContext(targetingKey: decomposed, attributes: saved.attributes),
            FlagsEvaluationContext(targetingKey: composed, attributes: ["city": .string(decomposed), composed: .string("key")]),
            FlagsEvaluationContext(targetingKey: composed, attributes: ["city": .string(composed), decomposed: .string("key")]),
        ]
        for context in mismatches {
            XCTAssertThrowsError(try evaluator.setContext(context), "\(context)") {
                XCTAssertEqual(($0 as? FlagsCoreEvaluator.ConfigurationError)?.error, .invalidContext, "\(context)")
            }
            XCTAssertEqual(
                evaluator.details(key: "flag", defaultValue: false),
                .init(key: "flag", value: false, reason: "ERROR", error: .invalidContext),
                "\(context)"
            )
        }
    }

    func testContextValueEquality() {
        let equal: [(AnyValue, AnyValue)] = [
            (.int(30), .double(30)), (.double(-0.0), .int(0)), (.double(-0.0), .double(0)), (.null, .null),
            (.string("2024-01-01T12:00:00.000Z"), .string("2024-01-01T12:00:00.000Z")),
            (.array([.int(1), .dictionary(["a": .int(2)])]), .array([.double(1), .dictionary(["a": .double(2)])])),
            (.string(composed), .string(composed)), (.dictionary([composed: .int(30)]), .dictionary([composed: .double(30)])),
        ]
        let different: [(AnyValue, AnyValue)] = [
            (.double(.nan), .double(.nan)), (.double(.nan), .int(0)), (.int(1), .bool(true)), (.int(30), .string("30")),
            (.int(9_007_199_254_740_993), .int(9_007_199_254_740_992)), (.int(Int.max), .double(9_223_372_036_854_775_808)),
            (.string("2024-01-01T12:00:00.000Z"), .string("2024-01-01T13:00:00.000Z")),
            (.array([.int(1), .int(2)]), .array([.int(2), .int(1)])), (.array([.int(1)]), .array([.int(1), .int(1)])),
            (.dictionary(["a": .null]), .dictionary([:])), (.dictionary(["a": .int(1)]), .dictionary(["b": .int(1)])), (.null, .bool(false)),
            (.string(composed), .string(decomposed)), (.array([.string(composed)]), .array([.string(decomposed)])),
            (.dictionary([composed: .int(30)]), .dictionary([decomposed: .int(30)])),
        ]
        for (lhs, rhs) in equal {
            XCTAssertTrue(FlagsCoreEvaluator.contextValuesEqual(lhs, rhs), "\(lhs) \(rhs)")
            XCTAssertTrue(FlagsCoreEvaluator.contextValuesEqual(rhs, lhs), "\(rhs) \(lhs)")
        }
        for (lhs, rhs) in different {
            XCTAssertFalse(FlagsCoreEvaluator.contextValuesEqual(lhs, rhs), "\(lhs) \(rhs)")
            XCTAssertFalse(FlagsCoreEvaluator.contextValuesEqual(rhs, lhs), "\(rhs) \(lhs)")
        }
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
            withoutConfigurationID(evaluator.details(key: "text", defaultValue: "off")),
            .init(key: "text", value: "on", variant: "variant", reason: "TARGETING_MATCH", allocationKey: "allocation")
        )
        XCTAssertEqual(evaluator.details(key: "number", defaultValue: 0).value, 2)
        XCTAssertEqual(evaluator.details(key: "number", defaultValue: 0.5).value, 2.0)
        XCTAssertEqual(evaluator.details(key: "object", defaultValue: AnyValue.null).value, .dictionary(["nested": .array([.int(1)])]))
        XCTAssertNil(evaluator.details(key: "unallocated", defaultValue: false).allocationKey)
    }

    func testSavedConfigurationIsNeverStale() throws {
        // As in the browser, a saved configuration serves the server's reason, however old it is.
        let evaluator = FlagsCoreEvaluator { _ in }
        try evaluator.setConfiguration(wire(fetchedAt: 0))
        try evaluator.setContext(user)

        XCTAssertEqual(evaluator.details(key: "flag", defaultValue: false).reason, "TARGETING_MATCH")
    }

    func testFlagKeysMatchByTheirExactBytes() throws {
        // As in the browser and `FlagsClient`, each spelling reads its own flag. A Swift dictionary cannot hold both, so the
        // JSON is written as text.
        let evaluator = FlagsCoreEvaluator { _ in }
        try evaluator.setConfiguration(wire(flagsJSON: #""caf\u00e9":"# + (try string(flag(type: "string", value: "composed")))
            + #","cafe\u0301":"# + (try string(flag(type: "string", value: "decomposed")))))
        try evaluator.setContext(user)

        XCTAssertEqual(evaluator.details(key: composed, defaultValue: "default").value, "composed")
        XCTAssertEqual(evaluator.details(key: decomposed, defaultValue: "default").value, "decomposed")
        XCTAssertEqual(evaluator.details(key: "cafe", defaultValue: "default").error, .flagNotFound)
    }

    func testAnErrorOfOneSpellingDoesNotChangeTheOtherSpelling() throws {
        let general: [String: Any] = ["reason": "ERROR", "errorCode": "GENERAL"]
        let served = try evaluator(flags: [composed: flag()], errors: [decomposed: general])
        XCTAssertEqual(served.details(key: composed, defaultValue: false).value, true)
        XCTAssertNil(served.details(key: composed, defaultValue: false).error)
        XCTAssertEqual(served.details(key: decomposed, defaultValue: false), .init(key: decomposed, value: false, reason: "ERROR", error: .general))

        let invalid = try evaluator(flags: [composed: flag()], errors: [decomposed: ["reason": "ERROR"]])
        XCTAssertEqual(invalid.details(key: composed, defaultValue: false).value, true)
        XCTAssertEqual(invalid.details(key: decomposed, defaultValue: false).error, .parseError)
    }

    func testDependencyMatchesItsTopLevelFlagByExactBytes() throws {
        for (dependencyKey, isServed) in [(composed, true), (decomposed, false)] {
            let parent = flag(dependencies: [["flagKey": dependencyKey, "isPresentInAssignment": true]])
            let evaluator = try evaluator(flags: ["parent": parent, composed: flag()])
            XCTAssertEqual(evaluator.details(key: "parent", defaultValue: false).error, isServed ? nil : .parseError, dependencyKey)
        }
    }

    func testNumericReadsKeepTheOriginalTextAsFlagsClientDoes() throws {
        // A plain `JSONDecoder` reads 1.00000000000000001 as 1 and 1e400 not at all. `FlagsClient` keeps the text: an Integer
        // read of a value that is not whole is a type mismatch, and so is a value that does not fit in a `Double`.
        func numeric(_ literal: String) -> String {
            #"{"allocationKey":"allocation","variationKey":"variant","variationType":"float","variationValue":"#
                + literal + #","reason":"TARGETING_MATCH","doLog":true}"#
        }
        let evaluator = FlagsCoreEvaluator { _ in }
        try evaluator.setConfiguration(wire(flagsJSON: #""near-one":"# + numeric("1.00000000000000001") + #","overflow":"# + numeric("1e400")
            + #","flag":"# + (try string(flag()))))
        try evaluator.setContext(user)

        XCTAssertEqual(evaluator.details(key: "near-one", defaultValue: 0), .init(key: "near-one", value: 0, reason: "ERROR", error: .typeMismatch))
        XCTAssertEqual(evaluator.details(key: "near-one", defaultValue: 0.5).value, 1.0)
        XCTAssertEqual(evaluator.details(key: "overflow", defaultValue: 0.5), .init(key: "overflow", value: 0.5, reason: "ERROR", error: .typeMismatch))
        XCTAssertEqual(evaluator.details(key: "flag", defaultValue: false).value, true)
    }

    func testSavedContextWithTwoSpellingsOfAnAttributeNameIsAParseError() throws {
        // Only a browser context can hold both spellings, and `[String: AnyValue]` would merge them into one attribute.
        let response = try XCTUnwrap(try json(wire())["precomputed"] as? [String: Any])["response"] as? String
        let encodedResponse = String(decoding: try JSONEncoder().encode(try XCTUnwrap(response)), as: UTF8.self)
        let context = #"{"targetingKey":"user","plan":"pro","caf\u00e9":"a","cafe\u0301":"b"}"#
        let evaluator = FlagsCoreEvaluator { _ in }
        evaluator.setConfiguration(#"{"version":1,"precomputed":{"response":"# + encodedResponse + #","context":"# + context + "}}")

        XCTAssertThrowsError(try evaluator.setContext(user)) { XCTAssertEqual(($0 as? FlagsCoreEvaluator.ConfigurationError)?.error, .parseError) }
        XCTAssertEqual(evaluator.details(key: "flag", defaultValue: false).error, .parseError)
    }

    func testMalformedFlagIsParseErrorWhileSiblingsAreServed() throws {
        let evaluator = FlagsCoreEvaluator { _ in }
        try evaluator.setConfiguration(wire(flags: ["malformed": ["variationType": "boolean"], "flag": flag()]))
        try evaluator.setContext(user)

        XCTAssertEqual(evaluator.details(key: "malformed", defaultValue: false), .init(key: "malformed", value: false, reason: "ERROR", error: .parseError))
        XCTAssertEqual(evaluator.details(key: "flag", defaultValue: false).value, true)
        XCTAssertNil(evaluator.details(key: "flag", defaultValue: false).error)
    }

    func testMissingFlagIsFlagNotFoundAndWrongTypeIsTypeMismatch() throws {
        let evaluator = FlagsCoreEvaluator { _ in }
        try evaluator.setConfiguration(wire(flags: ["flag": flag(), "fraction": flag(type: "number", value: 1.5)]))
        try evaluator.setContext(user)

        XCTAssertEqual(evaluator.details(key: "missing", defaultValue: false), .init(key: "missing", value: false, reason: "ERROR", error: .flagNotFound))
        XCTAssertEqual(evaluator.details(key: "flag", defaultValue: "default"), .init(key: "flag", value: "default", reason: "ERROR", error: .typeMismatch))
        XCTAssertEqual(evaluator.details(key: "fraction", defaultValue: 0), .init(key: "fraction", value: 0, reason: "ERROR", error: .typeMismatch))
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
            XCTAssertEqual(evaluator.details(key: "failed", defaultValue: false), .init(key: "failed", value: false, reason: "ERROR", error: .parseError), "\(record)")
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

    // MARK: - Experimentation opt-out (the browser's acknowledgesExperimentationOptOut rules)

    private let optOutAt = "2026-10-19T12:00:00.123456789Z"

    /// Installs an entry saved for `context` with the given `evaluation_options`, and returns the error for `context`.
    private func optOutError(
        mode: FlagsClient.ExperimentationOptOutMode,
        context: FlagsEvaluationContext,
        acknowledgement: Any?,
        saveContext: Bool = true
    ) throws -> FlagEvaluationError? {
        let evaluator = FlagsCoreEvaluator(experimentationOptOutMode: mode) { _ in }
        var saved: [String: Any] = context.attributes.compactMapValues { value in
            guard case .string(let string) = value else {
                return nil
            }
            return string
        }
        saved["targetingKey"] = context.targetingKey
        try evaluator.setConfiguration(wire(
            context: saveContext ? saved : nil,
            attributes: acknowledgement.map { ["evaluation_options": $0] } ?? [:]
        ))
        do {
            try evaluator.setContext(context)
            return evaluator.details(key: "flag", defaultValue: false).error
        } catch {
            let error = (error as? FlagsCoreEvaluator.ConfigurationError)?.error
            XCTAssertEqual(evaluator.details(key: "flag", defaultValue: false).error, error)
            return error
        }
    }

    func testDisabledOptOutRejectsAnEntryThatAcknowledgesAnOptOut() throws {
        // With the default mode, the context attribute is ignored, even when it is not a valid timestamp.
        let context = FlagsEvaluationContext(targetingKey: "user", attributes: ["dd_experimentation_opt_out_at": .string("not a timestamp")])
        let rejected: [Any] = [
            ["experimentation_opt_out": true],
            ["experimentation_opt_out_mode": "immediate"],
            ["experimentation_opt_out_mode": "future_experiments_only", "dd_experimentation_opt_out_at": optOutAt],
        ]
        for acknowledgement in rejected {
            XCTAssertEqual(try optOutError(mode: .disabled, context: context, acknowledgement: acknowledgement), .invalidContext, "\(acknowledgement)")
        }
        // The browser accepts other values, which the stricter check of FlagsClient would reject.
        let accepted: [Any?] = [
            nil, [:], ["experimentation_opt_out": false], ["experimentation_opt_out": "true"],
            ["experimentation_opt_out_mode": "unknown"], ["experimentation_opt_out_mode": 1],
            ["dd_experimentation_opt_out_at": optOutAt], "not an object",
        ]
        for acknowledgement in accepted {
            XCTAssertNil(try optOutError(mode: .disabled, context: context, acknowledgement: acknowledgement), "\(String(describing: acknowledgement))")
        }
    }

    func testImmediateOptOutNeedsAnAcknowledgedEntryForTheSubject() throws {
        let optedOut = FlagsEvaluationContext(targetingKey: "user", attributes: ["dd_experimentation_opt_out_at": .string(optOutAt)])
        let accepted: [Any] = [
            ["experimentation_opt_out": true],
            ["experimentation_opt_out": true, "experimentation_opt_out_mode": "immediate"],
            // The browser does not read the timestamp of an immediate acknowledgement.
            ["experimentation_opt_out": true, "dd_experimentation_opt_out_at": "2000-01-01T00:00:00Z"],
        ]
        for acknowledgement in accepted {
            XCTAssertNil(try optOutError(mode: .immediate, context: optedOut, acknowledgement: acknowledgement), "\(acknowledgement)")
        }
        // As in the browser's "rejects acknowledgement %j" cases, only the literal `true` acknowledges the opt-out.
        let rejected: [Any?] = [
            nil, ["experimentation_opt_out": false], ["experimentation_opt_out": "true"], ["experimentation_opt_out": 1],
            ["experimentation_opt_out": NSNull()], ["experimentation_opt_out_mode": "immediate"],
            ["experimentation_opt_out": true, "experimentation_opt_out_mode": "future_experiments_only"],
            ["experimentation_opt_out": true, "experimentation_opt_out_mode": NSNull()],
        ]
        for acknowledgement in rejected {
            XCTAssertEqual(try optOutError(mode: .immediate, context: optedOut, acknowledgement: acknowledgement), .invalidContext, "\(String(describing: acknowledgement))")
        }
        // An entry saved without a context is not computed for this subject.
        XCTAssertEqual(try optOutError(mode: .immediate, context: optedOut, acknowledgement: ["experimentation_opt_out": true], saveContext: false), .invalidContext)
        // Without the attribute, the subject is not opted out, so the entry must not acknowledge an opt-out.
        XCTAssertNil(try optOutError(mode: .immediate, context: user, acknowledgement: nil, saveContext: false))
        XCTAssertEqual(try optOutError(mode: .immediate, context: user, acknowledgement: ["experimentation_opt_out": true]), .invalidContext)
    }

    func testFutureOptOutNeedsTheSameCutoff() throws {
        let optedOut = FlagsEvaluationContext(targetingKey: "user", attributes: ["dd_experimentation_opt_out_at": .string(optOutAt)])
        let future = "future_experiments_only"
        // The browser's "accepts equivalent acknowledgement %s" cases: the same instant in another offset or case,
        // with digits past nanoseconds that are dropped without rounding.
        let equivalent = [
            optOutAt, "2026-10-19T08:00:00.123456789-04:00", "2026-10-19T14:00:00.123456789+02:00", "2026-10-19t12:00:00.123456789z",
            "2026-10-19T12:00:00.1234567890Z", "2026-10-19T12:00:00.1234567899Z", "2026-10-19t08:00:00.123456789999-04:00",
        ]
        for cutoff in equivalent {
            let acknowledgement = ["experimentation_opt_out_mode": future, "dd_experimentation_opt_out_at": cutoff]
            XCTAssertNil(try optOutError(mode: .futureExperimentsOnly, context: optedOut, acknowledgement: acknowledgement), cutoff)
        }
        // With the browser's "rejects wrong cutoff %s or mode %s" cases, which include an empty cutoff.
        let rejected: [Any?] = [
            nil, ["experimentation_opt_out_mode": future],
            ["experimentation_opt_out_mode": future, "dd_experimentation_opt_out_at": "2026-10-19T12:00:00.123456788Z"],
            ["experimentation_opt_out_mode": future, "dd_experimentation_opt_out_at": "2026-10-19T12:00:00.12345679Z"],
            ["experimentation_opt_out_mode": future, "dd_experimentation_opt_out_at": ""],
            ["experimentation_opt_out_mode": "immediate", "dd_experimentation_opt_out_at": optOutAt],
            ["experimentation_opt_out": true, "dd_experimentation_opt_out_at": optOutAt],
        ]
        for acknowledgement in rejected {
            XCTAssertEqual(try optOutError(mode: .futureExperimentsOnly, context: optedOut, acknowledgement: acknowledgement), .invalidContext, "\(String(describing: acknowledgement))")
        }
    }

    func testFutureAcknowledgementMatchesTheCutoffToTheNanosecond() throws {
        // The browser's "acknowledgement %s matches" cases of experimentation-opt-out-future.test.ts.
        let cutoff = "2026-10-01T12:00:00.123456789Z"
        let optedOut = FlagsEvaluationContext(targetingKey: "subject", attributes: ["dd_experimentation_opt_out_at": .string(cutoff)])
        let cases: [(String, Bool)] = [
            ("2026-10-01T08:00:00.123456789-04:00", true), ("2026-10-01t12:00:00.123456789z", true),
            ("2026-10-01T12:00:00.1234567890Z", true), ("2026-10-01T12:00:00.1234567899Z", true),
            ("2026-10-01T12:00:00.123456788Z", false), ("2026-10-01T12:00:00.123456790Z", false),
        ]
        for (timestamp, matches) in cases {
            let acknowledgement = ["experimentation_opt_out_mode": "future_experiments_only", "dd_experimentation_opt_out_at": timestamp]
            let error = try optOutError(mode: .futureExperimentsOnly, context: optedOut, acknowledgement: acknowledgement)
            XCTAssertEqual(error, matches ? nil : .invalidContext, timestamp)
        }
    }

    func testOptOutScenariosOfTheBrowserConsentTests() throws {
        // The browser's precomputed-consent.spec.ts scenarios, with a full acknowledgement for each mode.
        let cutoff = "2026-10-21T00:00:00Z"
        let optedOut = FlagsEvaluationContext(targetingKey: "user", attributes: ["dd_experimentation_opt_out_at": .string(cutoff)])
        for (mode, wireMode) in [(FlagsClient.ExperimentationOptOutMode.immediate, "immediate"), (.futureExperimentsOnly, "future_experiments_only")] {
            let acknowledgement: [String: Any] = [
                "experimentation_opt_out": true, "experimentation_opt_out_mode": wireMode, "dd_experimentation_opt_out_at": cutoff,
            ]
            XCTAssertNil(try optOutError(mode: mode, context: optedOut, acknowledgement: acknowledgement), wireMode)
        }

        let future = FlagsClient.ExperimentationOptOutMode.futureExperimentsOnly
        let acknowledgement: [String: Any] = [
            "experimentation_opt_out": true, "experimentation_opt_out_mode": "future_experiments_only", "dd_experimentation_opt_out_at": cutoff,
        ]
        let invalidTimestamp = FlagsEvaluationContext(targetingKey: "user", attributes: ["dd_experimentation_opt_out_at": .string("invalid")])
        XCTAssertEqual(try optOutError(mode: future, context: invalidTimestamp, acknowledgement: acknowledgement), .invalidContext)
        XCTAssertEqual(try optOutError(mode: future, context: optedOut, acknowledgement: nil), .invalidContext)
        let wrongCutoff = acknowledgement.merging(["dd_experimentation_opt_out_at": "2026-10-20T00:00:00Z"]) { _, new in new }
        XCTAssertEqual(try optOutError(mode: future, context: optedOut, acknowledgement: wrongCutoff), .invalidContext)
        XCTAssertEqual(try optOutError(mode: future, context: optedOut, acknowledgement: acknowledgement, saveContext: false), .invalidContext)
        XCTAssertEqual(try optOutError(mode: .disabled, context: optedOut, acknowledgement: acknowledgement), .invalidContext)
    }

    func testInvalidOptOutTimestampIsInvalidContextBeforeAnyConfiguration() throws {
        let evaluator = FlagsCoreEvaluator(experimentationOptOutMode: .immediate) { _ in }
        let context = FlagsEvaluationContext(targetingKey: "user", attributes: ["dd_experimentation_opt_out_at": .string("2026-02-29T00:00:00Z")])

        XCTAssertThrowsError(try evaluator.setContext(context)) { XCTAssertEqual(($0 as? FlagsCoreEvaluator.ConfigurationError)?.error, .invalidContext) }
        XCTAssertEqual(evaluator.details(key: "flag", defaultValue: false).error, .invalidContext)
    }

    func testInvalidOptOutInputIsInvalidContextEvenWithAUsableConfiguration() throws {
        // The browser's "rejects invalid opt-out input %j before fetching or evaluation" cases. The entry has no context,
        // so it would serve any valid context.
        let invalid: [AnyValue] = [
            .null, .bool(true), .bool(false), .int(42), .dictionary([:]), .array([]),
            .string(""), .string("garbage"), .string("2026-01-01 00:00:00Z"),
        ]
        for mode in [FlagsClient.ExperimentationOptOutMode.immediate, .futureExperimentsOnly] {
            for value in invalid {
                let evaluator = FlagsCoreEvaluator(experimentationOptOutMode: mode) { _ in }
                try evaluator.setConfiguration(wire())
                let context = FlagsEvaluationContext(
                    targetingKey: "subject",
                    attributes: ["country": .string("US"), "dd_experimentation_opt_out_at": value]
                )

                XCTAssertThrowsError(try evaluator.setContext(context), "\(mode) \(value)") {
                    XCTAssertEqual(($0 as? FlagsCoreEvaluator.ConfigurationError)?.error, .invalidContext, "\(mode) \(value)")
                }
                XCTAssertEqual(
                    evaluator.details(key: "flag", defaultValue: false),
                    .init(key: "flag", value: false, reason: "ERROR", error: .invalidContext),
                    "\(mode) \(value)"
                )
            }
        }
    }

    func testFilteredEntryIsRejectedWithoutAnEffectiveExclusion() throws {
        // The browser's "rejects it without effective exclusion" matrix: an entry filtered by either opt-out mode, and saved
        // for the subject, cannot serve a subject that the current mode does not exclude.
        let cutoff = "2026-10-19T12:00:00Z"
        let optedOut = FlagsEvaluationContext(
            targetingKey: "subject",
            attributes: ["country": .string("US"), "dd_experimentation_opt_out_at": .string(cutoff)]
        )
        let eligible = FlagsEvaluationContext(targetingKey: "subject", attributes: ["country": .string("US")])
        let subjects: [(FlagsClient.ExperimentationOptOutMode, FlagsEvaluationContext)] = [
            (.disabled, optedOut), (.immediate, eligible), (.futureExperimentsOnly, eligible),
        ]
        for wireMode in ["immediate", "future_experiments_only"] {
            let acknowledgement: [String: Any] = [
                "experimentation_opt_out": true, "experimentation_opt_out_mode": wireMode, "dd_experimentation_opt_out_at": cutoff,
            ]
            for (mode, subject) in subjects {
                XCTAssertEqual(try optOutError(mode: mode, context: subject, acknowledgement: acknowledgement), .invalidContext, "\(wireMode) \(mode)")
            }
        }
    }

    // MARK: - Dependency evaluations (the browser's precomputed-dependencies cases)

    func testErrorRecordKeepsTheServerErrorWhenItsDependenciesAgree() throws {
        // A failed dependency is allowed under an error record, also next to its own top-level assignment.
        let record: [String: Any] = [
            "reason": "ERROR", "errorCode": "GENERAL",
            "dependencyEvaluations": [
                ["flagKey": "parent", "isPresentInAssignment": true],
                ["flagKey": "missing-parent", "reason": "ERROR", "errorCode": "FLAG_NOT_FOUND"],
                ["flagKey": "flag", "reason": "ERROR", "errorCode": "GENERAL", "errorMessage": "Path-specific failure"],
            ],
        ]
        let evaluator = try evaluator(flags: ["parent": flag(), "flag": flag()], errors: ["root": record])

        XCTAssertEqual(evaluator.details(key: "root", defaultValue: false), .init(key: "root", value: false, reason: "ERROR", error: .general))
        XCTAssertEqual(evaluator.details(key: "missing-parent", defaultValue: false).error, .flagNotFound)
    }

    func testServedFlagWithAFailedDependencyIsParseError() throws {
        let root = flag(dependencies: [["flagKey": "parent", "reason": "ERROR", "errorCode": "FLAG_NOT_FOUND"]])
        let evaluator = try evaluator(flags: ["root": root, "parent": flag()])

        XCTAssertEqual(evaluator.details(key: "root", defaultValue: false), .init(key: "root", value: false, reason: "ERROR", error: .parseError))
        // With the wrong type too: the dependency check comes first, as in the browser.
        XCTAssertEqual(evaluator.details(key: "root", defaultValue: "default").error, .parseError)
    }

    func testSuccessfulDependencyNeedsAValidTopLevelAssignment() throws {
        let invalidParents: [String: Any] = [
            "absent": NSNull(), // no top-level assignment at all
            "quarantined": flag(value: "not-a-boolean"),
            "error-assignment": flag().merging(["reason": "ERROR"]) { _, new in new },
        ]
        for (name, parent) in invalidParents {
            for isPresentInAssignment in [true, false] {
                var flags: [String: Any] = ["root": flag(dependencies: [["flagKey": "parent", "isPresentInAssignment": isPresentInAssignment]])]
                flags["parent"] = parent is NSNull ? nil : parent
                let evaluator = try evaluator(flags: flags)
                XCTAssertEqual(evaluator.details(key: "root", defaultValue: false).error, .parseError, name)
            }
        }
        // A dependency that the server could not evaluate is not a top-level assignment either.
        let evaluator = try evaluator(
            flags: ["root": flag(dependencies: [["flagKey": "parent", "isPresentInAssignment": true]])],
            errors: ["parent": ["reason": "ERROR", "errorCode": "GENERAL"]]
        )
        XCTAssertEqual(evaluator.details(key: "root", defaultValue: false).error, .parseError)
    }

    func testDependencyBindingFailuresHaveTheBrowserMessages() throws {
        // The messages of the browser's `bindPrecomputedDependencyEvaluations`, for each case.
        func message(_ evaluator: FlagsCoreEvaluator, _ key: String = "root") -> String? {
            evaluator.evaluate(key: key, defaultValue: false, context: user).errorMessage
        }
        let failed = flag(dependencies: [["flagKey": "parent", "reason": "ERROR", "errorCode": "FLAG_NOT_FOUND"]])
        let evaluated = flag(dependencies: [["flagKey": "parent", "isPresentInAssignment": true]])
        let record: [String: Any] = [
            "reason": "ERROR", "errorCode": "GENERAL",
            "dependencyEvaluations": [["flagKey": "parent", "reason": "ERROR", "errorCode": "GENERAL"]],
        ]

        XCTAssertEqual(message(try evaluator(flags: ["root": failed, "parent": flag()])), "Successful root assignment contains a failed dependency evaluation")
        XCTAssertEqual(message(try evaluator(flags: ["root": evaluated])), "Successful dependency evaluation is missing its top-level assignment")
        XCTAssertEqual(
            message(try evaluator(flags: ["root": evaluated, "parent": flag(value: "not-a-boolean")])),
            PortableFlagsConfiguration.invalidFlagMessage,
            "A top-level flag that the codec rejected gives its own message"
        )
        XCTAssertEqual(message(try evaluator(errors: ["root": record, "parent": NSNull()])), PortableFlagsConfiguration.invalidEvaluationErrorMessage)
        XCTAssertEqual(
            message(try evaluator(flags: ["root": failed], errors: ["parent": NSNull()])),
            PortableFlagsConfiguration.invalidEvaluationErrorMessage,
            "An invalid top-level error record comes first"
        )
    }

    func testDependenciesThatAgreeKeepTheServedValueAndTheTypeMismatch() throws {
        let evaluator = try evaluator(flags: ["root": flag(dependencies: [["flagKey": "parent", "isPresentInAssignment": true]]), "parent": flag()])

        XCTAssertEqual(evaluator.details(key: "root", defaultValue: false).value, true)
        XCTAssertNil(evaluator.details(key: "root", defaultValue: false).error)
        XCTAssertEqual(evaluator.details(key: "root", defaultValue: "default"), .init(key: "root", value: "default", reason: "ERROR", error: .typeMismatch))
    }

    func testMalformedDependencyListIsParseErrorWhileSiblingsAreServed() throws {
        // The browser's "rejects malformed dependency traces" cases: an object, a null entry, and an entry with only a key.
        let malformed: [Any] = [[String: Any](), [NSNull()], [["flagKey": "parent"]]]
        for dependencies in malformed {
            let root = flag().merging(["dependencyEvaluations": dependencies]) { _, new in new }
            let evaluator = try evaluator(flags: ["root": root, "parent": flag()])

            XCTAssertEqual(evaluator.details(key: "root", defaultValue: false), .init(key: "root", value: false, reason: "ERROR", error: .parseError), "\(dependencies)")
            XCTAssertTrue(evaluator.details(key: "parent", defaultValue: false).value, "\(dependencies)")
        }
    }

    func testNullErrorFieldsOfASuccessfulDependencyCountAsAbsent() throws {
        // The browser's "treats nullable error fields on a successful dependency as absent" case.
        let dependency: [String: Any] = [
            "flagKey": "parent", "isPresentInAssignment": true, "reason": NSNull(), "errorCode": NSNull(), "errorMessage": NSNull(),
        ]
        let evaluator = try evaluator(flags: ["root": flag(dependencies: [dependency]), "parent": flag()])

        XCTAssertEqual(
            withoutConfigurationID(evaluator.details(key: "root", defaultValue: false)),
            .init(key: "root", value: true, variant: "variant", reason: "TARGETING_MATCH", allocationKey: "allocation")
        )
    }

    func testFailedDependencyWithAnInvalidTopLevelRecordIsParseError() throws {
        let record: [String: Any] = [
            "reason": "ERROR", "errorCode": "GENERAL",
            "dependencyEvaluations": [["flagKey": "parent", "reason": "ERROR", "errorCode": "GENERAL"]],
        ]
        let evaluator = try evaluator(errors: ["root": record, "parent": NSNull()])

        XCTAssertEqual(evaluator.details(key: "root", defaultValue: false), .init(key: "root", value: false, reason: "ERROR", error: .parseError))
        // An invalid top-level assignment is not an invalid error record, so the root keeps the server error.
        let withInvalidAssignment = try self.evaluator(flags: ["parent": flag(value: "not-a-boolean")], errors: ["root": record])
        XCTAssertEqual(withInvalidAssignment.details(key: "root", defaultValue: false), .init(key: "root", value: false, reason: "ERROR", error: .general))
    }

    func testEncodedConfigurationChecksOnlyFailedDependencies() throws {
        // Dependency keys are encrypted with the key of their root flag, and the core does not decrypt them.
        let encrypted = String(repeating: "A", count: 38)
        let declared = ["scheme": "flag-key-sha256-v1", "salt": salt, "dependencyKeyEncryption": ["scheme": "dependency-key-hkdf-sha256-aes-256-gcm-v1"]] as [String: Any]
        let attributes: [String: Any] = ["obfuscated": true, "obfuscation": declared]
        let evaluator = FlagsCoreEvaluator { _ in }
        try evaluator.setConfiguration(wire(version: 2, flags: [digest: flag(dependencies: [["flagKey": encrypted, "isPresentInAssignment": true]])], attributes: attributes))
        try evaluator.setContext(user)
        XCTAssertEqual(evaluator.details(key: "flag", defaultValue: false).value, true)
        // Without the key of the prerequisite, the result has no prerequisite to track.
        XCTAssertEqual(evaluator.evaluate(key: "flag", defaultValue: false).dependencies, [])

        try evaluator.setConfiguration(wire(version: 2, flags: [digest: flag(dependencies: [["flagKey": encrypted, "reason": "ERROR", "errorCode": "GENERAL"]])], attributes: attributes))
        XCTAssertEqual(evaluator.details(key: "flag", defaultValue: false).error, .parseError)
    }

    func testInvalidWireReplacesTheConfigurationAndReportsAParseError() throws {
        // As in the browser: `configurationFromString` never throws, and `setConfiguration` installs the configuration that
        // carries the error in place of the previous one, and emits Error. Every flag then reads as a parse error.
        let invalid: [(String, PortableFlagsConfiguration.Failure)] = [
            ("not json", .invalidEnvelope),
            (#"{"version":3}"#, .invalidEnvelope),
            (#"{"version":1,"precomputed":{"response":"{}"}}"#, .invalidPrecomputed),
            (#"{"version":1,"rules":{"response":"rules"}}"#, .undecodableRules),
        ]
        for (wire, failure) in invalid {
            let parsed = PortableFlagsConfiguration.fromString(wire)
            XCTAssertEqual(parsed.configurationError ?? parsed.rulesError ?? parsed.precomputedError, failure, wire)
            var events: [FlagsCoreEvaluator.Event] = []
            let evaluator = FlagsCoreEvaluator { events.append($0) }
            try evaluator.setConfiguration(self.wire(context: savedUser))
            try evaluator.setContext(user)
            XCTAssertTrue(evaluator.details(key: "flag", defaultValue: false).value, wire)
            events = []

            evaluator.setConfiguration(wire)

            XCTAssertEqual(events, [.error(.init(.parseError, failure.message))], wire)
            XCTAssertEqual(evaluator.details(key: "flag", defaultValue: false), .init(key: "flag", value: false, reason: "ERROR", error: .parseError), wire)
            XCTAssertThrowsError(try evaluator.setContext(user), wire) { XCTAssertEqual(($0 as? FlagsCoreEvaluator.ConfigurationError)?.error, .parseError, wire) }

            // A valid string recovers. The core could not evaluate before it, so it is ready again.
            try evaluator.setConfiguration(self.wire(context: savedUser))
            XCTAssertEqual(events, [.error(.init(.parseError, failure.message)), .ready, .configurationChanged], wire)
            XCTAssertTrue(evaluator.details(key: "flag", defaultValue: false).value, wire)
        }
    }

    func testInvalidWireBeforeAnyContextSendsNoEvent() {
        // The browser's "uses parse errors for malformed configured capabilities" case: the error comes with the context.
        var events: [FlagsCoreEvaluator.Event] = []
        let evaluator = FlagsCoreEvaluator { events.append($0) }

        evaluator.setConfiguration("not json")

        XCTAssertEqual(events, [])
        XCTAssertThrowsError(try evaluator.setContext(user)) { XCTAssertEqual(($0 as? FlagsCoreEvaluator.ConfigurationError)?.error, .parseError) }
        XCTAssertEqual(evaluator.details(key: "flag", defaultValue: false), .init(key: "flag", value: false, reason: "ERROR", error: .parseError))
        XCTAssertEqual(events, [])
    }

    func testInvalidOptOutTimestampComesBeforeTheParseError() {
        // The browser checks `dd_experimentation_opt_out_at` before the configuration.
        let evaluator = FlagsCoreEvaluator(experimentationOptOutMode: .immediate) { _ in }
        evaluator.setConfiguration("not json")
        let context = FlagsEvaluationContext(targetingKey: "user", attributes: ["dd_experimentation_opt_out_at": .string("garbage")])

        XCTAssertThrowsError(try evaluator.setContext(context)) { XCTAssertEqual(($0 as? FlagsCoreEvaluator.ConfigurationError)?.error, .invalidContext) }
        XCTAssertEqual(evaluator.details(key: "flag", defaultValue: false).error, .invalidContext)
    }

    func testConfigurationWithoutPrecomputedEntryIsParseError() throws {
        var events: [FlagsCoreEvaluator.Event] = []
        let evaluator = FlagsCoreEvaluator { events.append($0) }
        XCTAssertThrowsError(try evaluator.setContext(user))

        evaluator.setConfiguration(#"{"version":1}"#)

        XCTAssertEqual(events, [.error(.init(.parseError, "Flags configuration contains no usable capability"))])
        XCTAssertThrowsError(try evaluator.setContext(user)) { XCTAssertEqual(($0 as? FlagsCoreEvaluator.ConfigurationError)?.error, .parseError) }
        XCTAssertEqual(evaluator.details(key: "flag", defaultValue: false), .init(key: "flag", value: false, reason: "ERROR", error: .parseError))
    }

    func testInvalidRulesEntryIsParseErrorWhenThePrecomputedEntryDoesNotMatch() throws {
        // As in the browser's `selectFlagsConfiguration`: without an opt-out, the rules error comes before the context.
        let other: [String: Any] = ["targetingKey": "other", "plan": "pro"]
        let cases: [(rules: Any?, error: FlagEvaluationError)] = [
            (["response": 42], .parseError), (["response": "rules"], .parseError), (nil, .invalidContext),
        ]
        for (rules, error) in cases {
            let name = String(describing: rules)
            var events: [FlagsCoreEvaluator.Event] = []
            let evaluator = FlagsCoreEvaluator { events.append($0) }
            XCTAssertThrowsError(try evaluator.setContext(user))

            try evaluator.setConfiguration(wire(context: other, rules: rules))

            let errors = events.map { event -> FlagEvaluationError? in
                guard case .error(let configurationError) = event else {
                    return nil
                }
                return configurationError.error
            }
            XCTAssertEqual(errors, [error], name)
            XCTAssertThrowsError(try evaluator.setContext(user), name) {
                XCTAssertEqual(($0 as? FlagsCoreEvaluator.ConfigurationError)?.error, error, name)
            }
            XCTAssertEqual(evaluator.details(key: "flag", defaultValue: false), .init(key: "flag", value: false, reason: "ERROR", error: error), name)
        }
        // With an opt-out, the browser reports the context first.
        let optedOut = FlagsEvaluationContext(targetingKey: "user", attributes: ["dd_experimentation_opt_out_at": .string(optOutAt)])
        let evaluator = FlagsCoreEvaluator(experimentationOptOutMode: .immediate) { _ in }
        try evaluator.setConfiguration(wire(context: other, rules: ["response": 42]))
        XCTAssertThrowsError(try evaluator.setContext(optedOut)) {
            XCTAssertEqual(($0 as? FlagsCoreEvaluator.ConfigurationError)?.error, .invalidContext)
        }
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
        let configurations = [try wire(), try wire(context: savedUser), #"{"version":1}"#, "not json"]
        DispatchQueue.concurrentPerform(iterations: 100) { index in
            evaluator.setConfiguration(configurations[index % configurations.count])
            try? evaluator.setContext(index.isMultiple(of: 2) ? user : .init(targetingKey: "other"))
            _ = evaluator.details(key: "flag", defaultValue: false)
        }

        try evaluator.setConfiguration(wire())
        try evaluator.setContext(user)
        XCTAssertEqual(evaluator.details(key: "flag", defaultValue: false).value, true)
    }

    // MARK: - Rules (the browser's DatadogCoreProvider cases)

    func testEvaluatesRulesWithTheCurrentContext() throws {
        let evaluator = FlagsCoreEvaluator { _ in }
        evaluator.setConfiguration(try rulesWire())
        try evaluator.setContext(.init(targetingKey: "user-1", attributes: ["country": .string("CA")]))

        let fallback = evaluator.evaluate(key: "test-flag", defaultValue: false)
        XCTAssertEqual(fallback.details, .init(key: "test-flag", value: true, variant: "on", reason: "SPLIT", allocationKey: "fallback"))
        XCTAssertEqual(fallback.assignment?.doLog, false)
        XCTAssertNil(fallback.errorCode)

        try evaluator.setContext(usSubject)

        let targeted = evaluator.evaluate(key: "test-flag", defaultValue: false)
        XCTAssertEqual(
            withoutConfigurationID(targeted.details),
            .init(key: "test-flag", value: true, variant: "on", reason: "TARGETING_MATCH", allocationKey: "allocation")
        )
        XCTAssertEqual(targeted.assignment?.doLog, true)
        XCTAssertEqual(targeted.assignment?.serialID, 7)
        XCTAssertEqual(targeted.assignment?.variation, .boolean(true))
    }

    func testRulesLeaveTheAssignmentTokenOutOfTargeting() throws {
        // The browser's case: a rule on `dd_assignment_token` never matches, because the token is a credential.
        let body = try XCTUnwrap(Data(base64Encoded: rulesResponse))
        let range = try XCTUnwrap(body.range(of: Data(Protobuf.field(5, "country"))))
        var renamed = body
        renamed.replaceSubrange(range, with: Protobuf.field(5, "dd_assignment_token"))
        let evaluator = FlagsCoreEvaluator { _ in }
        evaluator.setConfiguration(try rulesWire(renamed.base64EncodedString()))
        try evaluator.setContext(.init(targetingKey: "user-1", attributes: ["dd_assignment_token": .string("US")]))

        XCTAssertEqual(evaluator.details(key: "test-flag", defaultValue: false).allocationKey, "fallback")
    }

    func testRulesServeWhenThePrecomputedEntryIsInvalid() throws {
        let evaluator = FlagsCoreEvaluator { _ in }
        evaluator.setConfiguration(try rulesWire(precomputed: ["response": "{"]))

        XCTAssertNoThrow(try evaluator.setContext(usSubject))
        XCTAssertEqual(evaluator.details(key: "test-flag", defaultValue: false).reason, "TARGETING_MATCH")
    }

    func testMatchingPrecomputedEntryServesWhenTheRulesEntryIsInvalid() throws {
        let evaluator = FlagsCoreEvaluator { _ in }
        evaluator.setConfiguration(try rulesWire("not base64", precomputed: precomputedEntry(context: savedUser)))

        XCTAssertNoThrow(try evaluator.setContext(user))
        XCTAssertEqual(evaluator.details(key: "flag", defaultValue: false).value, true)
    }

    func testRulesParseErrorComesBeforeTheContextMismatch() throws {
        // The browser's "uses a rules parse error when mismatched precomputed data cannot fall back to rules" case.
        let evaluator = FlagsCoreEvaluator { _ in }
        evaluator.setConfiguration(try rulesWire("not base64", precomputed: precomputedEntry(context: savedUser)))

        XCTAssertThrowsError(try evaluator.setContext(.init(targetingKey: "other-user"))) { XCTAssertEqual(($0 as? FlagsCoreEvaluator.ConfigurationError)?.error, .parseError) }
        let evaluation = evaluator.evaluate(key: "flag", defaultValue: false)
        XCTAssertEqual(evaluation.details, .init(key: "flag", value: false, reason: "ERROR", error: .parseError))
        XCTAssertEqual(evaluation.errorCode, "PARSE_ERROR")
        XCTAssertNil(evaluation.assignment)
    }

    func testRulesServeTheContextsThatThePrecomputedEntryDoesNotMatch() throws {
        let evaluator = FlagsCoreEvaluator { _ in }
        evaluator.setConfiguration(try rulesWire(precomputed: precomputedEntry(context: savedUser)))

        try evaluator.setContext(.init(targetingKey: "other-user", attributes: ["country": .string("US")]))
        XCTAssertEqual(evaluator.details(key: "test-flag", defaultValue: false).reason, "TARGETING_MATCH")
        XCTAssertEqual(evaluator.details(key: "flag", defaultValue: false).error, .flagNotFound)

        try evaluator.setContext(user)
        XCTAssertEqual(evaluator.details(key: "flag", defaultValue: false).value, true)
        XCTAssertEqual(evaluator.details(key: "test-flag", defaultValue: false).error, .flagNotFound)
    }

    func testRulesEmitTheBrowsersEvents() throws {
        var events: [FlagsCoreEvaluator.Event] = []
        let evaluator = FlagsCoreEvaluator { events.append($0) }
        XCTAssertThrowsError(try evaluator.setContext(.init(targetingKey: ""))) { XCTAssertEqual(($0 as? FlagsCoreEvaluator.ConfigurationError)?.error, .providerNotReady) }

        // "emits Ready when setConfiguration recovers from an invalid configuration"
        evaluator.setConfiguration(try rulesWire())
        XCTAssertEqual(events, [.ready, .configurationChanged])
        // "emits ConfigurationChanged for replacement configuration"
        evaluator.setConfiguration(try rulesWire(entry: ["etag": "new-rules-etag"]))
        XCTAssertEqual(events, [.ready, .configurationChanged, .configurationChanged])
        // "emits Error when setConfiguration receives an invalid configuration"
        evaluator.setConfiguration(#"{"version":1}"#)
        XCTAssertEqual(events.last, .error(.init(.parseError, "Flags configuration contains no usable capability")))
        XCTAssertEqual(evaluator.details(key: "missing-flag", defaultValue: true).error, .parseError)
    }

    func testUnreadableRulesEntryIsAParseErrorThatComesWithTheContext() throws {
        // The browser's "uses parse errors for malformed configured capabilities" case.
        var events: [FlagsCoreEvaluator.Event] = []
        let evaluator = FlagsCoreEvaluator { events.append($0) }
        evaluator.setConfiguration(try rulesWire("not base64"))

        XCTAssertEqual(events, [])
        XCTAssertThrowsError(try evaluator.setContext(.init(targetingKey: ""))) { XCTAssertEqual(($0 as? FlagsCoreEvaluator.ConfigurationError)?.error, .parseError) }
        XCTAssertEqual(evaluator.details(key: "missing-flag", defaultValue: true), .init(key: "missing-flag", value: true, reason: "ERROR", error: .parseError))
    }

    func testOptedOutSubjectUsesTheRulesBeforeTheOptOutError() throws {
        // Steps 3 to 6 of the browser's selection. A precomputed entry without a context cannot serve an opted-out subject.
        // The rules serve the subject if they can be read. If not, the opt-out error comes before the parse error.
        let optedOut = FlagsEvaluationContext(targetingKey: "user", attributes: ["country": .string("US"), "dd_experimentation_opt_out_at": .string(optOutAt)])
        let withoutContext = try precomputedEntry(context: nil)

        let withRules = FlagsCoreEvaluator(experimentationOptOutMode: .immediate) { _ in }
        withRules.setConfiguration(try rulesWire(precomputed: withoutContext))
        XCTAssertNoThrow(try withRules.setContext(optedOut))
        XCTAssertEqual(withRules.details(key: "test-flag", defaultValue: false).allocationKey, "fallback")

        let withUnreadableRules = FlagsCoreEvaluator(experimentationOptOutMode: .immediate) { _ in }
        withUnreadableRules.setConfiguration(try rulesWire("not base64", precomputed: withoutContext))
        XCTAssertThrowsError(try withUnreadableRules.setContext(optedOut)) { XCTAssertEqual(($0 as? FlagsCoreEvaluator.ConfigurationError)?.error, .invalidContext) }
    }

    func testRulesGetTheSubjectsOptOutPolicy() throws {
        // The opt-out skips the allocation that logs exposures, so a US subject gets the fallback allocation.
        // The fixture's allocation has no activation, so a future-experiments-only opt-out skips it too.
        let optedOut = FlagsEvaluationContext(targetingKey: "user", attributes: ["country": .string("US"), "dd_experimentation_opt_out_at": .string(optOutAt)])
        let expected: [(FlagsClient.ExperimentationOptOutMode, String)] = [(.disabled, "allocation"), (.immediate, "fallback"), (.futureExperimentsOnly, "fallback")]
        for (mode, allocationKey) in expected {
            let evaluator = FlagsCoreEvaluator(experimentationOptOutMode: mode) { _ in }
            evaluator.setConfiguration(try rulesWire())
            try evaluator.setContext(optedOut)
            XCTAssertEqual(evaluator.details(key: "test-flag", defaultValue: false).allocationKey, allocationKey, "\(mode)")
        }

        let evaluator = FlagsCoreEvaluator(experimentationOptOutMode: .immediate) { _ in }
        evaluator.setConfiguration(try rulesWire())
        let invalid = FlagsEvaluationContext(targetingKey: "user", attributes: ["dd_experimentation_opt_out_at": .string("garbage")])
        XCTAssertThrowsError(try evaluator.setContext(invalid)) { XCTAssertEqual(($0 as? FlagsCoreEvaluator.ConfigurationError)?.error, .invalidContext) }
        XCTAssertEqual(evaluator.evaluate(key: "test-flag", defaultValue: false).errorCode, "INVALID_CONTEXT")
    }

    func testRulesReturnTheEvaluatorsErrorCodes() throws {
        let evaluator = FlagsCoreEvaluator { _ in }
        evaluator.setConfiguration(try rulesWire())
        try evaluator.setContext(usSubject)

        let missing = evaluator.evaluate(key: "missing-flag", defaultValue: false)
        XCTAssertEqual(missing.details, .init(key: "missing-flag", value: false, reason: "ERROR", error: .flagNotFound))
        XCTAssertEqual(missing.errorCode, "FLAG_NOT_FOUND")
        let wrongType = evaluator.evaluate(key: "test-flag", defaultValue: "default")
        XCTAssertEqual(wrongType.details, .init(key: "test-flag", value: "default", reason: "ERROR", error: .typeMismatch))
        XCTAssertEqual(wrongType.errorCode, "TYPE_MISMATCH")

        // Both allocations shard on the targeting key. `FlagEvaluationError` has no case for this code.
        try evaluator.setContext(.empty)
        let noKey = evaluator.evaluate(key: "test-flag", defaultValue: false)
        XCTAssertEqual(noKey.details, .init(key: "test-flag", value: false, reason: "ERROR", error: .invalidContext))
        XCTAssertEqual(noKey.errorCode, "TARGETING_KEY_MISSING")
    }

    func testErrorResultsHaveTheErrorReasonAndTheBrowserMessage() throws {
        // The browser's results: an error result has the `ERROR` reason and the error message. A missing flag and a type
        // mismatch of the precomputed entry have no message, as in the browser.
        let evaluator = FlagsCoreEvaluator(experimentationOptOutMode: .immediate) { _ in }
        func message(_ key: String = "flag", context: FlagsEvaluationContext? = nil) -> String? {
            let evaluation = evaluator.evaluate(key: key, defaultValue: false, context: context ?? user)
            XCTAssertEqual(evaluation.details.reason, "ERROR", key)
            return evaluation.errorMessage
        }
        let invalidOptOut = FlagsEvaluationContext(targetingKey: "user", attributes: ["dd_experimentation_opt_out_at": .string("garbage")])

        XCTAssertEqual(message(), "No flags configuration has been set")
        XCTAssertEqual(message(context: invalidOptOut), FlagsCoreEvaluator.invalidExperimentationOptOutMessage)
        evaluator.setConfiguration("not json")
        XCTAssertEqual(message(), "Invalid flags configuration wire format")
        evaluator.setConfiguration(#"{"version":1}"#)
        XCTAssertEqual(message(), "Flags configuration contains no usable capability")
        try evaluator.setConfiguration(wire(context: ["targetingKey": "other"]))
        XCTAssertEqual(message(), "Precomputed flags configuration does not match the current context")
        let optedOut = FlagsEvaluationContext(targetingKey: "user", attributes: ["dd_experimentation_opt_out_at": .string(optOutAt)])
        XCTAssertEqual(message(context: optedOut), "Precomputed configuration must match the opted-out subject and acknowledge experimentation opt-out")

        let errors: [String: Any] = ["failed": ["reason": "ERROR", "errorCode": "GENERAL", "errorMessage": "Could not evaluate"]]
        try evaluator.setConfiguration(wire(flags: ["flag": flag(), "malformed": ["variationType": "boolean"]], attributes: ["flagEvaluationErrors": errors]))
        XCTAssertEqual(message("malformed"), PortableFlagsConfiguration.invalidFlagMessage)
        XCTAssertEqual(message("failed"), "Could not evaluate")
        XCTAssertNil(message("missing"))
        XCTAssertNil(evaluator.evaluate(key: "flag", defaultValue: "default", context: user).errorMessage)
        XCTAssertNil(evaluator.evaluate(key: "flag", defaultValue: false, context: user).errorMessage)

        evaluator.setConfiguration(try rulesWire())
        XCTAssertEqual(message("missing-flag", context: usSubject), "Flag not found")
        XCTAssertEqual(evaluator.evaluate(key: "test-flag", defaultValue: "default", context: usSubject).errorMessage, "Flag variation type is boolean")
    }

    func testEvaluatesTheGivenContextAndKeepsTheConfiguration() throws {
        // The browser's `resolve` evaluates the context that OpenFeature passes, not the context of `initialize`.
        let evaluator = FlagsCoreEvaluator { _ in }
        let configuration = PortableFlagsConfiguration.fromString(try wire(context: savedUser))
        evaluator.setConfiguration(configuration)
        XCTAssertThrowsError(try evaluator.setContext(.init(targetingKey: "other")))

        XCTAssertTrue(evaluator.evaluate(key: "flag", defaultValue: false, context: user).details.value)
        XCTAssertEqual(evaluator.evaluate(key: "flag", defaultValue: false).details.error, .invalidContext)
        XCTAssertEqual(try evaluator.configuration?.identityString(), try configuration.identityString())
    }

    func testRulesReturnTheDefaultReasonAndTheSplitFeatures() throws {
        let evaluator = FlagsCoreEvaluator { _ in }
        evaluator.setConfiguration(try rulesWire(featureRules.base64EncodedString()))
        try evaluator.setContext(user)

        let served = evaluator.evaluate(key: "feature-flag", defaultValue: false)
        XCTAssertEqual(served.details.value, true)
        XCTAssertEqual(served.details.reason, "STATIC")
        XCTAssertEqual(served.details.flagMetadata["__dd_feature.color"], .string("blue"))
        XCTAssertEqual(served.assignment?.features, [SplitFeature(key: "color", value: .string("blue"), destinations: ["HOOK", "EXPOSURE"])])

        let unserved = evaluator.evaluate(key: "unallocated-flag", defaultValue: false)
        XCTAssertEqual(unserved.details, .init(key: "unallocated-flag", value: false, reason: "DEFAULT"))
        XCTAssertNil(unserved.assignment)
        XCTAssertNil(unserved.errorCode)
    }

    // MARK: - Data policy (the browser's evaluation metadata)

    func testEveryResultOfTheSelectedEntryHasTheConfigurationsDataPolicy() throws {
        // As in the browser, the consent of the configuration comes with each result, with or without an assignment.
        for consent in [true, false] {
            let errors: [String: Any] = ["failed": ["reason": "ERROR", "errorCode": "GENERAL"]]
            let flags: [String: Any] = ["flag": flag(), "malformed": ["variationType": "boolean"]]
            let precomputed = FlagsCoreEvaluator { _ in }
            try precomputed.setConfiguration(wire(flags: flags, attributes: ["flagEvaluationErrors": errors, "observeFullEvaluationData": consent]))
            try precomputed.setContext(user)
            XCTAssertEqual(
                [
                    precomputed.evaluate(key: "flag", defaultValue: false).observeFullEvaluationData,
                    precomputed.evaluate(key: "missing", defaultValue: false).observeFullEvaluationData,
                    precomputed.evaluate(key: "flag", defaultValue: "default").observeFullEvaluationData,
                    precomputed.evaluate(key: "failed", defaultValue: false).observeFullEvaluationData,
                    precomputed.evaluate(key: "malformed", defaultValue: false).observeFullEvaluationData,
                ],
                Array(repeating: consent, count: 5),
                "precomputed, consent \(consent)"
            )

            let rules = FlagsCoreEvaluator { _ in }
            rules.setConfiguration(try rulesWire(Self.withConsent(consent, Data(base64Encoded: rulesResponse))))
            try rules.setContext(usSubject)
            var results = [
                rules.evaluate(key: "test-flag", defaultValue: false).observeFullEvaluationData,
                rules.evaluate(key: "missing-flag", defaultValue: false).observeFullEvaluationData,
                rules.evaluate(key: "test-flag", defaultValue: "default").observeFullEvaluationData,
            ]
            try rules.setContext(.empty)
            XCTAssertEqual(rules.evaluate(key: "test-flag", defaultValue: false).errorCode, "TARGETING_KEY_MISSING")
            results.append(rules.evaluate(key: "test-flag", defaultValue: false).observeFullEvaluationData)
            rules.setConfiguration(try rulesWire(Self.withConsent(consent, featureRules)))
            XCTAssertEqual(rules.evaluate(key: "unallocated-flag", defaultValue: false).details.reason, "DEFAULT")
            results.append(rules.evaluate(key: "unallocated-flag", defaultValue: false).observeFullEvaluationData)
            XCTAssertEqual(results, Array(repeating: consent, count: 5), "rules, consent \(consent)")
        }
    }

    func testResultWithoutAServingEntryHasTheProtectedDataPolicy() throws {
        // As in the browser: when no entry serves the context, no configuration gives the consent.
        let evaluator = FlagsCoreEvaluator { _ in }
        XCTAssertFalse(evaluator.evaluate(key: "flag", defaultValue: false).observeFullEvaluationData)

        try evaluator.setConfiguration(wire(context: ["targetingKey": "other"], attributes: ["observeFullEvaluationData": true]))
        XCTAssertThrowsError(try evaluator.setContext(user))
        let mismatch = evaluator.evaluate(key: "flag", defaultValue: false)
        XCTAssertEqual(mismatch.errorCode, "INVALID_CONTEXT")
        XCTAssertFalse(mismatch.observeFullEvaluationData)
    }

    // MARK: - Prerequisites (what the provider tracks)

    func testPrecomputedResultHasItsPrerequisitesInTheServersOrder() throws {
        // The browser's `bindPrecomputedDependencyEvaluations`: each prerequisite with its top-level assignment.
        // Only a prerequisite on the served path can log an exposure.
        let root = flag(dependencies: [
            ["flagKey": "off-path", "isPresentInAssignment": false],
            ["flagKey": "on-path", "isPresentInAssignment": true],
        ])
        let evaluator = try evaluator(flags: [
            "root": root, "off-path": flag(allocationKey: "off-path-allocation"), "on-path": flag(allocationKey: "on-path-allocation"),
        ])

        let served = evaluator.evaluate(key: "root", defaultValue: false)
        XCTAssertTrue(served.details.value)
        XCTAssertEqual(served.dependencies.map(\.key), ["off-path", "on-path"])
        XCTAssertEqual(served.dependencies.map(\.assignment?.allocationKey), ["off-path-allocation", "on-path-allocation"])
        XCTAssertEqual(served.dependencies.map(\.errorCode), [nil, nil])
        XCTAssertEqual(served.dependencies.map(\.isPresentInAssignment), [false, true])

        // A type mismatch serves no value, so no prerequisite is on the served path.
        let mismatch = evaluator.evaluate(key: "root", defaultValue: "default")
        XCTAssertEqual(mismatch.errorCode, "TYPE_MISMATCH")
        XCTAssertEqual(mismatch.dependencies.map(\.key), ["off-path", "on-path"])
        XCTAssertEqual(mismatch.dependencies.map(\.isPresentInAssignment), [false, false])
    }

    func testPrecomputedErrorRecordHasItsPrerequisitesOffThePath() throws {
        let record: [String: Any] = [
            "reason": "ERROR", "errorCode": "GENERAL",
            "dependencyEvaluations": [
                ["flagKey": "on-path", "isPresentInAssignment": true],
                ["flagKey": "missing", "reason": "ERROR", "errorCode": "FLAG_NOT_FOUND"],
            ],
        ]
        let evaluator = try evaluator(flags: ["on-path": flag()], errors: ["root": record])

        let failed = evaluator.evaluate(key: "root", defaultValue: false)
        XCTAssertEqual(failed.errorCode, "GENERAL")
        XCTAssertEqual(failed.dependencies.map(\.key), ["on-path", "missing"])
        XCTAssertEqual(failed.dependencies.map(\.assignment?.allocationKey), ["allocation", nil])
        XCTAssertEqual(failed.dependencies.map(\.errorCode), [nil, "FLAG_NOT_FOUND"])
        // The record serves no value, so no prerequisite is on the served path.
        XCTAssertEqual(failed.dependencies.map(\.isPresentInAssignment), [false, false])
    }

    func testRulesResultHasTheEvaluatorsPrerequisites() throws {
        let evaluator = FlagsCoreEvaluator { _ in }
        evaluator.setConfiguration(try rulesWire(dependentRules.base64EncodedString()))
        try evaluator.setContext(user)

        let served = evaluator.evaluate(key: "root", defaultValue: false)
        XCTAssertEqual(served.details.allocationKey, "on-path-rule")
        XCTAssertEqual(served.dependencies.map(\.key), ["off-path", "on-path"])
        XCTAssertEqual(served.dependencies.map(\.assignment?.allocationKey), ["off-path-allocation", "on-path-allocation"])
        XCTAssertEqual(served.dependencies.map(\.assignment?.doLog), [true, true])
        XCTAssertEqual(served.dependencies.map(\.isPresentInAssignment), [false, true])

        let failed = evaluator.evaluate(key: "failing-root", defaultValue: false)
        XCTAssertEqual(failed.errorCode, "GENERAL")
        XCTAssertEqual(failed.dependencies, [.init(key: "missing", assignment: nil, errorCode: "FLAG_NOT_FOUND", isPresentInAssignment: false)])
    }

    func testPrerequisitesShareTheConfigurationOfTheResult() throws {
        // As in the browser, prerequisite exposures belong to the configuration of the result, also when the flag itself
        // does not log exposures. So the result has the configuration ID outside of its metadata too.
        let root = flag(dependencies: [["flagKey": "on-path", "isPresentInAssignment": true]]).merging(["doLog": false]) { _, new in new }
        let evaluator = try evaluator(flags: ["root": root, "on-path": flag(), "flag": flag()])

        let served = evaluator.evaluate(key: "root", defaultValue: false)
        XCTAssertNil(served.details.flagMetadata[FlagsCoreEvaluator.configurationIDKey])
        XCTAssertNotNil(served.configurationID)
        XCTAssertEqual(served.configurationID, configurationID(evaluator, flag: "flag"))
        XCTAssertEqual(evaluator.evaluate(key: "missing", defaultValue: false).configurationID, served.configurationID)
        XCTAssertEqual(served.dependencies.map(\.isPresentInAssignment), [true])

        // No entry serves the context, so the result read no configuration.
        XCTAssertNil(FlagsCoreEvaluator { _ in }.evaluate(key: "root", defaultValue: false).configurationID)
    }

    // MARK: - Configuration ID (the browser's core provider tracking cases)

    func testConfigurationIDIsTheMD5DigestOfTheIdentity() {
        XCTAssertEqual(FlagsCoreEvaluator.configurationID(identity: "abc"), "900150983cd24fb0d6963f7d28e17f72")
        XCTAssertNil(FlagsCoreEvaluator.configurationID(identity: nil))
    }

    func testConfigurationIDIgnoresRetrievalMetadata() throws {
        // "keeps precomputed and rules exposures deduplicated when only retrieval metadata changes"
        let precomputed = FlagsCoreEvaluator { _ in }
        precomputed.setConfiguration(try string(["version": 1, "precomputed": precomputedEntry(context: savedUser, fetchedAt: 1, etag: "first")]))
        try precomputed.setContext(user)
        let precomputedID = try XCTUnwrap(configurationID(precomputed, flag: "flag"))
        precomputed.setConfiguration(try string(["version": 1, "precomputed": precomputedEntry(context: savedUser, fetchedAt: 2, etag: "second")]))
        XCTAssertEqual(configurationID(precomputed, flag: "flag"), precomputedID)

        let rules = FlagsCoreEvaluator { _ in }
        rules.setConfiguration(try rulesWire(entry: ["fetchedAt": 1, "etag": "first"]))
        try rules.setContext(usSubject)
        let rulesID = try XCTUnwrap(configurationID(rules))
        rules.setConfiguration(try rulesWire(entry: ["fetchedAt": 2, "etag": "second"]))
        XCTAssertEqual(configurationID(rules), rulesID)
        XCTAssertNotEqual(rulesID, precomputedID)
    }

    func testConfigurationIDIgnoresTheRulesCreatedAtButNotOtherChanges() throws {
        // "deduplicates rebuilt rules while still detecting content changes"
        let body = try XCTUnwrap(Data(base64Encoded: rulesResponse))
        let createdAt = Protobuf.field(1, Protobuf.field(1, varint: 0) + Protobuf.field(2, varint: 0))
        XCTAssertEqual(Array(body.prefix(createdAt.count)), createdAt)
        let rebuilt = Protobuf.field(1, Protobuf.field(1, varint: 0) + Protobuf.field(2, varint: 1)) + body.dropFirst(createdAt.count)
        let evaluator = FlagsCoreEvaluator { _ in }
        evaluator.setConfiguration(try rulesWire())
        try evaluator.setContext(usSubject)
        let first = evaluator.details(key: "test-flag", defaultValue: false)
        let firstID = try XCTUnwrap(configurationID(evaluator))

        evaluator.setConfiguration(try rulesWire(Data(rebuilt).base64EncodedString()))
        XCTAssertEqual(evaluator.details(key: "test-flag", defaultValue: false), first)

        evaluator.setConfiguration(try rulesWire((body + Self.flagEntry("another-flag")).base64EncodedString()))
        XCTAssertEqual(evaluator.details(key: "test-flag", defaultValue: false).variant, first.variant)
        XCTAssertNotEqual(configurationID(evaluator), firstID)
    }

    func testConfigurationIDChangesWithThePrecomputedResponse() throws {
        // "emits another exposure when the precomputed configuration timestamp changes", and "keeps exposure
        // deduplication when the core provider configuration identity is unchanged"
        let evaluator = FlagsCoreEvaluator { _ in }
        evaluator.setConfiguration(try wire(context: savedUser))
        try evaluator.setContext(user)
        let firstID = try XCTUnwrap(configurationID(evaluator, flag: "flag"))

        evaluator.setConfiguration(try wire(context: savedUser))
        XCTAssertEqual(configurationID(evaluator, flag: "flag"), firstID)
        evaluator.setConfiguration(try wire(context: savedUser, attributes: ["createdAt": "2026-07-07T00:00:00.000Z"]))
        XCTAssertNotEqual(configurationID(evaluator, flag: "flag"), firstID)
    }

    func testMixedConfigurationIDChangesWithItsRules() throws {
        // "keeps rules identities for contexts outside a mixed precomputed snapshot"
        let body = try XCTUnwrap(Data(base64Encoded: rulesResponse))
        let evaluator = FlagsCoreEvaluator { _ in }
        evaluator.setConfiguration(try rulesWire(precomputed: precomputedEntry(context: savedUser)))
        try evaluator.setContext(.init(targetingKey: "rules-user", attributes: ["country": .string("US")]))
        let first = evaluator.details(key: "test-flag", defaultValue: false)
        let firstID = try XCTUnwrap(configurationID(evaluator))

        evaluator.setConfiguration(try rulesWire((body + Self.flagEntry("another-flag")).base64EncodedString(), precomputed: precomputedEntry(context: savedUser)))

        XCTAssertEqual(evaluator.details(key: "test-flag", defaultValue: false).variant, first.variant)
        XCTAssertNotEqual(configurationID(evaluator), firstID)
    }

    func testConfigurationIDIsOnlyOnServedValuesThatLogExposures() throws {
        // The browser's `withCoreConfigurationId`: a served value with `doLog`, a variant and an allocation key.
        let evaluator = FlagsCoreEvaluator { _ in }
        evaluator.setConfiguration(try rulesWire())
        try evaluator.setContext(usSubject)
        XCTAssertNotNil(configurationID(evaluator))
        XCTAssertEqual(evaluator.details(key: "missing-flag", defaultValue: false).flagMetadata, [:])

        try evaluator.setContext(.init(targetingKey: "user-1", attributes: ["country": .string("CA")]))
        XCTAssertEqual(evaluator.details(key: "test-flag", defaultValue: false).flagMetadata, [:])
    }

    func testConfigurationIDDoesNotDependOnTheOrderOfKeys() throws {
        // The identity has sorted keys, so the same configuration has the same ID in every process.
        let response = try string(["data": ["attributes": ["createdAt": "2026-01-01T00:00:00Z", "flags": ["flag": flag()]]]])
        let quoted = String(String(decoding: try JSONSerialization.data(withJSONObject: [response]), as: UTF8.self).dropFirst().dropLast())
        let first = #"{"version":1,"precomputed":{"context":{"plan":"pro","targetingKey":"user"},"response":"# + quoted + "}}"
        let second = #"{"precomputed":{"response":"# + quoted + #","context":{"targetingKey":"user","plan":"pro"}},"version":1}"#
        var ids: [String?] = []
        for wire in [first, second] {
            let evaluator = FlagsCoreEvaluator { _ in }
            evaluator.setConfiguration(wire)
            try evaluator.setContext(user)
            ids.append(configurationID(evaluator, flag: "flag"))
        }
        XCTAssertNotNil(ids[0])
        XCTAssertEqual(ids[0], ids[1])
    }

    // MARK: - Helpers

    private let digest = "9817872c144b018abd77e3915bd77e2c27f4f534dccff8ffaca27361e3a5e1ee"
    private let salt = "000102030405060708090a0b0c0d0e0f"
    private var encoding: [String: Any] {
        ["obfuscated": true, "obfuscation": ["scheme": "flag-key-sha256-v1", "salt": salt]]
    }

    private func flag(type: String = "boolean", value: Any = true, allocationKey: String = "allocation") -> [String: Any] {
        [
            "allocationKey": allocationKey, "variationKey": "variant", "variationType": type,
            "variationValue": value, "reason": "TARGETING_MATCH", "doLog": true,
        ]
    }

    private func flag(dependencies: [[String: Any]]) -> [String: Any] {
        flag().merging(["dependencyEvaluations": dependencies]) { _, new in new }
    }

    /// An evaluator with the given flags and error records, and the context of `user`.
    private func evaluator(flags: [String: Any] = [:], errors: [String: Any] = [:]) throws -> FlagsCoreEvaluator {
        let evaluator = FlagsCoreEvaluator { _ in }
        try evaluator.setConfiguration(wire(flags: flags, attributes: ["flagEvaluationErrors": errors]))
        try evaluator.setContext(user)
        return evaluator
    }

    private static func label(_ event: FlagsCoreEvaluator.Event) -> String {
        switch event {
        case .ready: return "ready"
        case .configurationChanged: return "configurationChanged"
        case .error: return "error"
        }
    }

    private func wire(
        version: Int = 1,
        flags: [String: Any]? = nil,
        context: [String: Any]? = nil,
        attributes: [String: Any] = [:],
        fetchedAt: Double? = nil,
        rules: Any? = nil
    ) throws -> String {
        let attributes = ["createdAt": "2026-01-01T00:00:00Z", "flags": flags ?? ["flag": flag()]]
            .merging(attributes) { _, replacement in replacement }
        var precomputed: [String: Any] = ["response": try string(["data": ["attributes": attributes]])]
        precomputed["context"] = context
        precomputed["fetchedAt"] = fetchedAt
        var envelope: [String: Any] = ["version": version, "precomputed": precomputed]
        envelope["rules"] = rules
        return try string(envelope)
    }

    /// A configuration whose `flags` object is the given JSON members, for keys that a Swift dictionary cannot hold.
    private func wire(flagsJSON members: String) throws -> String {
        let response = #"{"data":{"attributes":{"createdAt":"2026-01-01T00:00:00Z","flags":{"# + members + "}}}}"
        return try string(["version": 1, "precomputed": ["response": response]])
    }

    private func json(_ string: String) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(string.utf8)) as? [String: Any])
    }

    private func string(_ object: [String: Any]) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: object, options: .sortedKeys), as: UTF8.self)
    }

    /// The details without the configuration ID, for tests of the other fields.
    private func withoutConfigurationID<T>(_ details: FlagDetails<T>) -> FlagDetails<T> {
        var details = details
        details.flagMetadata.removeValue(forKey: FlagsCoreEvaluator.configurationIDKey)
        return details
    }

    /// The configuration ID of a served Boolean flag, or `nil` when the result has none.
    private func configurationID(_ evaluator: FlagsCoreEvaluator, flag: String = "test-flag") -> String? {
        guard case .string(let id)? = evaluator.details(key: flag, defaultValue: false).flagMetadata[FlagsCoreEvaluator.configurationIDKey] else {
            return nil
        }
        return id
    }

    /// The browser's rules fixture (`rules-v1-wire.json`). `test-flag` serves `on` (true) from the allocation `allocation`,
    /// which logs exposures, to a subject in `US`, and from `fallback`, which does not, to any other subject.
    /// Both allocations shard on the targeting key.
    private let rulesResponse = "CgQIABAAEgRwcm9kGm0KCXRlc3QtZmxhZxJgCAAQBBoECAAoASIsCgphbGxvY2F0aW9uEAAaDBIKCgRzYWx0EAEYZCIMCgQIABBkEAAYByABKAEiJgoIZmFsbGJhY2saDBIKCgRzYWx0EAEYZCIMCgQIABBkEAAYByACIgYSBAoCCAMiAgoAKgJvbioDb2ZmKgJVUyoHY291bnRyeTIEXlVTJDoJCgExCgEyCgEzSgYqBAgAEAJQAA=="
    private let usSubject = FlagsEvaluationContext(targetingKey: "user-1", attributes: ["country": .string("US")])

    /// `feature-flag` serves `on` (true) with the reason STATIC from an allocation that logs exposures, with the feature
    /// `color` for the hook and exposures. `unallocated-flag` has no allocation.
    private var featureRules: Data {
        let feature = Protobuf.field(1, "color") + Protobuf.field(2, "blue") + Protobuf.field(5, "HOOK") + Protobuf.field(5, "EXPOSURE")
        let split = Protobuf.field(4, varint: 3) + Protobuf.field(5, feature)
        let allocation = Protobuf.field(1, "static") + Protobuf.field(4, split) + Protobuf.field(5, varint: 1)
        return Data(Self.flagEntry("feature-flag", allocations: Protobuf.field(4, allocation)) + Self.flagEntry("unallocated-flag") + Protobuf.field(5, "on"))
    }

    /// Boolean flags that serve `on` (true) from allocations that log exposures:
    /// - `root`: its first allocation, `off-path-rule`, needs `off-path` to serve `absent-variant`, which it does not.
    ///   Its second allocation, `on-path-rule`, needs `on-path` to serve `on`, and serves.
    /// - `on-path` and `off-path`: they serve every subject, from `on-path-allocation` and `off-path-allocation`.
    /// - `failing-root`: it needs `missing`, a flag that the configuration does not have.
    private var dependentRules: Data {
        func allocation(_ key: String, reason: UInt64, condition: UInt64? = nil) -> [UInt8] {
            let targeting = condition.map { Protobuf.field(2, varint: $0) } ?? []
            let split = Protobuf.field(4, Protobuf.field(4, varint: reason))
            return Protobuf.field(4, Protobuf.field(1, key) + targeting + split + Protobuf.field(5, varint: 1))
        }
        // A condition on the variant of a prerequisite. The flag key and the variant key are string indexes.
        func condition(flag: UInt64, variant: UInt64) -> [UInt8] {
            Protobuf.field(9, Protobuf.field(11, Protobuf.field(1, varint: flag) + Protobuf.field(2, varint: variant)))
        }
        let targetingMatch: UInt64 = 1
        let staticReason: UInt64 = 3
        let root = allocation("off-path-rule", reason: targetingMatch, condition: 0) + allocation("on-path-rule", reason: targetingMatch, condition: 1)
        let flags = Self.flagEntry("on-path", allocations: allocation("on-path-allocation", reason: staticReason))
            + Self.flagEntry("off-path", allocations: allocation("off-path-allocation", reason: staticReason))
            + Self.flagEntry("root", allocations: root)
            + Self.flagEntry("failing-root", allocations: allocation("missing-rule", reason: targetingMatch, condition: 2))
        let strings = ["on", "on-path", "off-path", "absent-variant", "missing"].flatMap { Protobuf.field(5, $0) }
        // Conditions 0, 1 and 2: `off-path` serves `absent-variant`, `on-path` serves `on`, `missing` serves `on`.
        return Data(flags + strings + condition(flag: 2, variant: 3) + condition(flag: 1, variant: 0) + condition(flag: 4, variant: 0))
    }

    /// A rules response, in base64, with the configuration's `observe_full_evaluation_data` set to `consent`.
    /// A protobuf decoder keeps the last value of a field, so the appended field wins.
    private static func withConsent(_ consent: Bool, _ body: Data?) -> String {
        ((body ?? Data()) + Protobuf.field(10, varint: consent ? 1 : 0)).base64EncodedString()
    }

    /// A `flags` entry: a Boolean flag whose only variation is `true`, with the key `strings[0]`.
    private static func flagEntry(_ key: String, allocations: [UInt8] = []) -> [UInt8] {
        let flag = Protobuf.field(2, varint: 4) + Protobuf.field(3, Protobuf.field(5, varint: 1)) + allocations
        return Protobuf.field(3, Protobuf.field(1, key) + Protobuf.field(2, flag))
    }

    /// A string with a rules entry, and a precomputed entry when `precomputed` is not `nil`.
    private func rulesWire(_ response: String? = nil, precomputed: [String: Any]? = nil, entry: [String: Any] = [:]) throws -> String {
        let rules = (["response": response ?? rulesResponse] as [String: Any]).merging(entry) { _, new in new }
        var envelope: [String: Any] = ["version": 1, "rules": rules]
        envelope["precomputed"] = precomputed
        return try string(envelope)
    }

    private func precomputedEntry(context: [String: Any]?, fetchedAt: Double? = nil, etag: String? = nil) throws -> [String: Any] {
        let attributes: [String: Any] = ["createdAt": "2026-01-01T00:00:00Z", "flags": ["flag": flag()]]
        var entry: [String: Any] = ["response": try string(["data": ["attributes": attributes]])]
        entry["context"] = context
        entry["fetchedAt"] = fetchedAt
        entry["etag"] = etag
        return entry
    }
}

/// Writes protobuf fields, for small rules configurations. The SDK has no protobuf encoder.
private enum Protobuf {
    static func varint(_ value: UInt64) -> [UInt8] {
        var value = value
        var bytes: [UInt8] = []
        while value >= 0x80 {
            bytes.append(UInt8(value & 0x7F) | 0x80)
            value >>= 7
        }
        return bytes + [UInt8(value)]
    }

    static func field(_ number: UInt64, varint value: UInt64) -> [UInt8] {
        varint(number << 3) + varint(value)
    }

    static func field(_ number: UInt64, _ bytes: [UInt8]) -> [UInt8] {
        varint(number << 3 | 2) + varint(UInt64(bytes.count)) + bytes
    }

    static func field(_ number: UInt64, _ string: String) -> [UInt8] {
        field(number, Array(string.utf8))
    }
}

/// The event labels that a handler received, safe to append from any thread.
private final class EventRecorder {
    private let lock = NSLock()
    private var recorded: [String] = []

    var events: [String] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func append(_ event: String) {
        lock.lock()
        defer { lock.unlock() }
        recorded.append(event)
    }
}
