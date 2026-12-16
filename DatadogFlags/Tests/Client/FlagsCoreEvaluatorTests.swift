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
                XCTAssertEqual($0 as? FlagEvaluationError, .invalidContext, "\(context)")
            }
            XCTAssertEqual(evaluator.details(key: "flag", defaultValue: false), .init(key: "flag", value: false, error: .invalidContext), "\(context)")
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
            evaluator.details(key: "text", defaultValue: "off"),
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

        XCTAssertEqual(evaluator.details(key: "near-one", defaultValue: 0), .init(key: "near-one", value: 0, error: .typeMismatch))
        XCTAssertEqual(evaluator.details(key: "near-one", defaultValue: 0.5).value, 1.0)
        XCTAssertEqual(evaluator.details(key: "overflow", defaultValue: 0.5), .init(key: "overflow", value: 0.5, error: .typeMismatch))
        XCTAssertEqual(evaluator.details(key: "flag", defaultValue: false).value, true)
    }

    func testSavedContextWithTwoSpellingsOfAnAttributeNameIsAParseError() throws {
        // Only a browser context can hold both spellings, and `[String: AnyValue]` would merge them into one attribute.
        let response = try XCTUnwrap(try json(wire())["precomputed"] as? [String: Any])["response"] as? String
        let encodedResponse = String(decoding: try JSONEncoder().encode(try XCTUnwrap(response)), as: UTF8.self)
        let context = #"{"targetingKey":"user","plan":"pro","caf\u00e9":"a","cafe\u0301":"b"}"#
        let evaluator = FlagsCoreEvaluator { _ in }
        evaluator.setConfiguration(#"{"version":1,"precomputed":{"response":"# + encodedResponse + #","context":"# + context + "}}")

        XCTAssertThrowsError(try evaluator.setContext(user)) { XCTAssertEqual($0 as? FlagEvaluationError, .parseError) }
        XCTAssertEqual(evaluator.details(key: "flag", defaultValue: false).error, .parseError)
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
            XCTAssertEqual(evaluator.details(key: "flag", defaultValue: false).error, error as? FlagEvaluationError)
            return error as? FlagEvaluationError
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

        XCTAssertThrowsError(try evaluator.setContext(context)) { XCTAssertEqual($0 as? FlagEvaluationError, .invalidContext) }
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
                    XCTAssertEqual($0 as? FlagEvaluationError, .invalidContext, "\(mode) \(value)")
                }
                XCTAssertEqual(
                    evaluator.details(key: "flag", defaultValue: false),
                    .init(key: "flag", value: false, error: .invalidContext),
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

        XCTAssertEqual(evaluator.details(key: "root", defaultValue: false), .init(key: "root", value: false, error: .parseError))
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

    func testDependenciesThatAgreeKeepTheServedValueAndTheTypeMismatch() throws {
        let evaluator = try evaluator(flags: ["root": flag(dependencies: [["flagKey": "parent", "isPresentInAssignment": true]]), "parent": flag()])

        XCTAssertEqual(evaluator.details(key: "root", defaultValue: false).value, true)
        XCTAssertNil(evaluator.details(key: "root", defaultValue: false).error)
        XCTAssertEqual(evaluator.details(key: "root", defaultValue: "default"), .init(key: "root", value: "default", error: .typeMismatch))
    }

    func testMalformedDependencyListIsParseErrorWhileSiblingsAreServed() throws {
        // The browser's "rejects malformed dependency traces" cases: an object, a null entry, and an entry with only a key.
        let malformed: [Any] = [[String: Any](), [NSNull()], [["flagKey": "parent"]]]
        for dependencies in malformed {
            let root = flag().merging(["dependencyEvaluations": dependencies]) { _, new in new }
            let evaluator = try evaluator(flags: ["root": root, "parent": flag()])

            XCTAssertEqual(evaluator.details(key: "root", defaultValue: false), .init(key: "root", value: false, error: .parseError), "\(dependencies)")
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
            evaluator.details(key: "root", defaultValue: false),
            .init(key: "root", value: true, variant: "variant", reason: "TARGETING_MATCH", allocationKey: "allocation")
        )
    }

    func testFailedDependencyWithAnInvalidTopLevelRecordIsParseError() throws {
        let record: [String: Any] = [
            "reason": "ERROR", "errorCode": "GENERAL",
            "dependencyEvaluations": [["flagKey": "parent", "reason": "ERROR", "errorCode": "GENERAL"]],
        ]
        let evaluator = try evaluator(errors: ["root": record, "parent": NSNull()])

        XCTAssertEqual(evaluator.details(key: "root", defaultValue: false), .init(key: "root", value: false, error: .parseError))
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

            XCTAssertEqual(events, [.error(.parseError)], wire)
            XCTAssertEqual(evaluator.details(key: "flag", defaultValue: false), .init(key: "flag", value: false, error: .parseError), wire)
            XCTAssertThrowsError(try evaluator.setContext(user), wire) { XCTAssertEqual($0 as? FlagEvaluationError, .parseError, wire) }

            // A valid string recovers. The core could not evaluate before it, so it is ready again.
            try evaluator.setConfiguration(self.wire(context: savedUser))
            XCTAssertEqual(events, [.error(.parseError), .ready, .configurationChanged], wire)
            XCTAssertTrue(evaluator.details(key: "flag", defaultValue: false).value, wire)
        }
    }

    func testInvalidWireBeforeAnyContextSendsNoEvent() {
        // The browser's "uses parse errors for malformed configured capabilities" case: the error comes with the context.
        var events: [FlagsCoreEvaluator.Event] = []
        let evaluator = FlagsCoreEvaluator { events.append($0) }

        evaluator.setConfiguration("not json")

        XCTAssertEqual(events, [])
        XCTAssertThrowsError(try evaluator.setContext(user)) { XCTAssertEqual($0 as? FlagEvaluationError, .parseError) }
        XCTAssertEqual(evaluator.details(key: "flag", defaultValue: false), .init(key: "flag", value: false, error: .parseError))
        XCTAssertEqual(events, [])
    }

    func testInvalidOptOutTimestampComesBeforeTheParseError() {
        // The browser checks `dd_experimentation_opt_out_at` before the configuration.
        let evaluator = FlagsCoreEvaluator(experimentationOptOutMode: .immediate) { _ in }
        evaluator.setConfiguration("not json")
        let context = FlagsEvaluationContext(targetingKey: "user", attributes: ["dd_experimentation_opt_out_at": .string("garbage")])

        XCTAssertThrowsError(try evaluator.setContext(context)) { XCTAssertEqual($0 as? FlagEvaluationError, .invalidContext) }
        XCTAssertEqual(evaluator.details(key: "flag", defaultValue: false).error, .invalidContext)
    }

    func testConfigurationWithoutPrecomputedEntryIsParseError() throws {
        var events: [FlagsCoreEvaluator.Event] = []
        let evaluator = FlagsCoreEvaluator { events.append($0) }
        XCTAssertThrowsError(try evaluator.setContext(user))

        evaluator.setConfiguration(#"{"version":1}"#)

        XCTAssertEqual(events, [.error(.parseError)])
        XCTAssertThrowsError(try evaluator.setContext(user)) { XCTAssertEqual($0 as? FlagEvaluationError, .parseError) }
        XCTAssertEqual(evaluator.details(key: "flag", defaultValue: false), .init(key: "flag", value: false, error: .parseError))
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

            XCTAssertEqual(events, [.error(error)], name)
            XCTAssertThrowsError(try evaluator.setContext(user), name) { XCTAssertEqual($0 as? FlagEvaluationError, error, name) }
            XCTAssertEqual(evaluator.details(key: "flag", defaultValue: false), .init(key: "flag", value: false, error: error), name)
        }
        // With an opt-out, the browser reports the context first.
        let optedOut = FlagsEvaluationContext(targetingKey: "user", attributes: ["dd_experimentation_opt_out_at": .string(optOutAt)])
        let evaluator = FlagsCoreEvaluator(experimentationOptOutMode: .immediate) { _ in }
        try evaluator.setConfiguration(wire(context: other, rules: ["response": 42]))
        XCTAssertThrowsError(try evaluator.setContext(optedOut)) { XCTAssertEqual($0 as? FlagEvaluationError, .invalidContext) }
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
