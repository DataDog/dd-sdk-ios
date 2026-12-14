/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
@_spi(Internal)
@testable import DatadogFlags

final class PortableFlagsConfigurationTests: XCTestCase {
    func testRoundTripPreservesValuesContextAndMetadata() throws {
        let object: AnyValue = .dictionary(["nested": .array([.null, .bool(true)])])
        let values: [(String, AnyValue, FlagAssignment.Variation)] = [
            ("boolean", .bool(false), .boolean(false)), ("string", .string(""), .string("")),
            ("integer", .int(0), .integer(0)), ("float", .double(0.5), .double(0.5)),
            ("object", object, .object(object)),
        ]
        let context: [String: Any] = ["targetingKey": "subject", "plan": "pro", "nested": ["items": [1, 2]]]
        for (type, value, expected) in values {
            let jsonValue = try JSONSerialization.jsonObject(with: JSONEncoder().encode(value), options: .fragmentsAllowed)
            let input = try wire(
                flags: ["flag": flag(type: type, value: jsonValue)],
                entry: ["context": context, "fetchedAt": 1_700_000_000_123.5, "etag": "revision"],
                attributes: ["observeFullEvaluationData": true, "evaluation_options": ["experimentation_opt_out": true]]
            )
            let parsed = PortableFlagsConfiguration.fromString(input)
            let precomputed = try XCTUnwrap(parsed.precomputed)
            let encoded = try parsed.toString()
            let output = PortableFlagsConfiguration.fromString(encoded)
            let inputEntry = try XCTUnwrap(json(input)["precomputed"] as? [String: Any])
            let outputEnvelope = try json(encoded)
            let outputEntry = try XCTUnwrap(outputEnvelope["precomputed"] as? [String: Any])

            XCTAssertTrue(parsed.errors.isEmpty)
            XCTAssertEqual(Set(outputEnvelope.keys), ["version", "precomputed"])
            XCTAssertEqual(outputEnvelope["version"] as? Int, 1)
            XCTAssertEqual(Set(outputEntry.keys), ["response", "context", "fetchedAt", "etag"])
            XCTAssertEqual(outputEntry["response"] as? String, inputEntry["response"] as? String)
            XCTAssertEqual(precomputed.context?["targetingKey"], .string("subject"))
            XCTAssertEqual(precomputed.fetchedAt, 1_700_000_000_123.5)
            XCTAssertEqual(precomputed.etag, "revision")
            XCTAssertEqual(precomputed.assignments.flags["flag"]?.serialID, 42)
            XCTAssertEqual(precomputed.assignments.flags["flag"]?.variation, expected)
            XCTAssertEqual(precomputed.assignments.flags["flag"]?.reason, "TARGETING_MATCH")
            XCTAssertEqual(precomputed.assignments.flags["flag"]?.doLog, true)
            XCTAssertEqual(precomputed.assignments.experimentationOptOut, true)
            XCTAssertTrue(precomputed.assignments.observeFullEvaluationData)
            XCTAssertEqual(precomputed.assignments.flags["flag"]?.observeFullEvaluationData, true)
            XCTAssertEqual(output.precomputed?.assignments, precomputed.assignments)
            XCTAssertEqual(output.precomputed?.context, precomputed.context)
            XCTAssertEqual(output.precomputed?.response, precomputed.response)
            XCTAssertEqual(output.precomputed?.fetchedAt, precomputed.fetchedAt)
            XCTAssertEqual(output.precomputed?.etag, precomputed.etag)
            let response = try XCTUnwrap(json(precomputed.response)["data"] as? [String: Any])
            let attributes = try XCTUnwrap(response["attributes"] as? [String: Any])
            XCTAssertEqual(attributes["observeFullEvaluationData"] as? Bool, true)
        }
    }

    func testAcceptsBrowserVariationAliases() throws {
        let values: [(String, Any)] = [
            ("BOOLEAN", true), ("STRING", "text"), ("NUMBER", 1.5), ("NUMERIC", 2),
            ("INTEGER", 1.5), ("JSON", ["a": 1]), ("OBJECT", NSNull()),
        ]
        for (type, value) in values {
            let parsed = PortableFlagsConfiguration.fromString(try wire(flags: ["flag": flag(type: type, value: value)]))
            XCTAssertNotNil(parsed.precomputed?.assignments.flags["flag"], type)
            XCTAssertTrue(try XCTUnwrap(parsed.precomputed).assignments.failedFlags.isEmpty, type)
        }
    }

    func testBrowserVariationAliasesKeepTheirValueType() throws {
        let cases: [(String, Any, FlagAssignment.Variation)] = [
            ("BOOLEAN", true, .boolean(true)), ("STRING", "text", .string("text")), ("NUMBER", 1.5, .double(1.5)),
            ("NUMERIC", 2, .integer(2)), ("INTEGER", 3, .integer(3)),
            ("JSON", ["a": 1], .object(.dictionary(["a": .int(1)]))), ("OBJECT", NSNull(), .object(.null)),
        ]
        for (type, value, expected) in cases {
            let parsed = PortableFlagsConfiguration.fromString(try wire(flags: ["flag": flag(type: type, value: value)]))
            XCTAssertEqual(parsed.precomputed?.assignments.flags["flag"]?.variation, expected, type)
        }
    }

    func testNativeNumericTypesMatchNetworkParser() throws {
        for (type, value) in [
            ("integer", "0"), ("integer", "2"), ("integer", "-2"),
            ("float", "2"), ("float", "2.0"), ("float", "2.5"),
            ("number", "2"), ("number", "2.5"),
        ] {
            let response = """
            {"data":{"attributes":{"createdAt":0,"flags":{"flag":{
              "allocationKey":"allocation","variationKey":"variant","variationType":"\(type)",
              "variationValue":\(value),"reason":"TARGETING_MATCH","doLog":true
            }}}}}
            """
            let expected = try XCTUnwrap(try network(response).flags["flag"])
            let parsed = PortableFlagsConfiguration.fromString(try wire(entry: ["response": response]))
            let restored = PortableFlagsConfiguration.fromString(try parsed.toString())

            for configuration in [parsed, restored] {
                let assignment = try XCTUnwrap(configuration.precomputed?.assignments.flags["flag"])
                XCTAssertEqual(assignment, expected, "\(type)=\(value)")
                XCTAssertEqual(assignment.variation(as: Int.self), expected.variation(as: Int.self), "\(type)=\(value)")
                XCTAssertEqual(assignment.variation(as: Double.self), expected.variation(as: Double.self), "\(type)=\(value)")
            }
        }
    }

    func testLargeNativeNumbersMatchNetworkParser() throws {
        // Re-encoding a decoded number can change its type: 9007199254740993.0001 decodes as a whole `Double`,
        // which `JSONEncoder` writes as an integer.
        for (type, value) in [("number", "9007199254740993.0001"), ("float", "-9007199254740993.0001"), ("object", #"{"n":9007199254740993.0001}"#)] {
            let response = """
            {"data":{"attributes":{"createdAt":0,"flags":{"flag":{
              "allocationKey":"allocation","variationKey":"variant","variationType":"\(type)",
              "variationValue":\(value),"reason":"TARGETING_MATCH","doLog":true
            }}}}}
            """
            let expected = try XCTUnwrap(try network(response).flags["flag"])
            let parsed = PortableFlagsConfiguration.fromString(try wire(entry: ["response": response]))
            for configuration in [parsed, PortableFlagsConfiguration.fromString(try parsed.toString())] {
                let assignment = try XCTUnwrap(configuration.precomputed?.assignments.flags["flag"], "\(type)=\(value)")
                XCTAssertEqual(assignment, expected, "\(type)=\(value)")
                XCTAssertEqual(assignment.variation(as: Int.self), expected.variation(as: Int.self), "\(type)=\(value)")
            }
        }
    }

    func testFractionalNativeIntegerMatchesNetworkParser() throws {
        // A numeric type does not limit reads (FFL-3586), so the network parser accepts a fractional `integer`.
        let flags: [String: Any] = ["good": flag(), "fractional": flag(type: "integer", value: 2.5)]
        let response = try string(["data": ["attributes": ["createdAt": "2026-01-01T00:00:00Z", "flags": flags]]])
        let network = try network(response)
        let parsed = PortableFlagsConfiguration.fromString(try wire(flags: flags))
        let precomputed = try XCTUnwrap(parsed.precomputed)
        XCTAssertTrue(parsed.errors.isEmpty)
        XCTAssertEqual(Set(precomputed.assignments.flags.keys), ["good", "fractional"])
        XCTAssertEqual(precomputed.assignments.flags["fractional"], network.flags["fractional"])
        XCTAssertTrue(precomputed.assignments.failedFlags.isEmpty)
    }

    func testWritesNaNAndInfinityInTheContextAsNull() throws {
        // A context built in code can hold numbers that JSON cannot represent. `JSON.stringify` writes them as `null`.
        let context: [String: AnyValue] = [
            "nan": .double(.nan), "list": .array([.double(.infinity), .int(1)]),
            "nested": .dictionary(["negative": .double(-.infinity)]), "finite": .double(1.5),
        ]
        let response = try string(["data": ["attributes": ["createdAt": 0, "flags": ["flag": flag()]]]])
        let precomputed = try PortableFlagsConfiguration.Precomputed(response: response, context: context, fetchedAt: 1, etag: nil)
        let encoded = try PortableFlagsConfiguration(precomputed: precomputed).toString()
        let entry = try XCTUnwrap(json(encoded)["precomputed"] as? [String: Any])
        let written = try XCTUnwrap(entry["context"] as? [String: Any])
        XCTAssertTrue(written["nan"] is NSNull)
        XCTAssertEqual(written["finite"] as? Double, 1.5)
        XCTAssertEqual(PortableFlagsConfiguration.fromString(encoded).precomputed?.context, [
            "nan": .null, "list": .array([.null, .int(1)]), "nested": .dictionary(["negative": .null]), "finite": .double(1.5),
        ])
    }

    func testSavedContextNeverContainsTheAssignmentToken() throws {
        let context: [String: AnyValue] = ["targetingKey": .string("subject"), "dd_assignment_token": .string("header.payload.signature")]
        let response = try string(["data": ["attributes": ["createdAt": 0, "flags": ["flag": flag()]]]])
        let built = try PortableFlagsConfiguration.Precomputed(response: response, context: context, fetchedAt: nil, etag: nil)
        let read = try XCTUnwrap(PortableFlagsConfiguration.fromString(try wire(entry: ["context": ["targetingKey": "subject", "dd_assignment_token": "jwt"]])).precomputed)
        for precomputed in [built, read] {
            XCTAssertEqual(precomputed.context, ["targetingKey": .string("subject")])
            let encoded = try PortableFlagsConfiguration(precomputed: precomputed).toString()
            XCTAssertFalse(encoded.contains("dd_assignment_token"))
        }
    }

    func testPortableContextHasTheTargetingKeyAndNoAssignmentToken() {
        let context = FlagsEvaluationContext(
            targetingKey: "subject",
            attributes: ["targetingKey": .string("attribute"), "plan": .string("pro"), "dd_assignment_token": .string("jwt")]
        )
        XCTAssertEqual(context.portableContext, ["targetingKey": .string("subject"), "plan": .string("pro")])
    }

    func testBuildingAnEntryChecksItLikeReadingOne() throws {
        let response = try string(["data": ["attributes": ["createdAt": 0, "flags": ["flag": flag()]]]])
        let invalidMetadata = try string(["data": ["attributes": ["createdAt": 0, "flags": ["flag": flag()], "obfuscated": "true"]]])
        let plaintextKey = try string(["data": ["attributes": encoding.merging(["createdAt": 0, "flags": ["flag": flag()]]) { _, replacement in replacement }]])
        let invalid: [(String, [String: AnyValue]?, Double?)] = [
            (response, ["targetingKey": .int(1)], nil), (response, nil, .nan), (response, nil, .infinity), ("not JSON", nil, nil),
            (invalidMetadata, nil, nil), (plaintextKey, nil, nil),
        ]
        for (body, context, fetchedAt) in invalid {
            // Only `Failure` is thrown, also when the response does not decode.
            XCTAssertThrowsError(try PortableFlagsConfiguration.Precomputed(response: body, context: context, fetchedAt: fetchedAt, etag: nil)) {
                XCTAssertEqual($0 as? PortableFlagsConfiguration.Failure, .invalidPrecomputed, body)
            }
        }
        let built = try PortableFlagsConfiguration.Precomputed(response: response, context: nil, fetchedAt: 2, etag: "e")
        let read = try XCTUnwrap(PortableFlagsConfiguration.fromString(try wire(entry: ["response": response, "fetchedAt": 2, "etag": "e"])).precomputed)
        XCTAssertEqual(built.assignments, read.assignments)
        XCTAssertEqual(built.fetchedAt, read.fetchedAt)
        XCTAssertEqual(built.etag, read.etag)
    }

    func testAbsentAndEmptyContextRemainDistinct() throws {
        let absent = PortableFlagsConfiguration.fromString(try wire())
        let empty = PortableFlagsConfiguration.fromString(try wire(entry: ["context": [:]]))
        XCTAssertNil(absent.precomputed?.context)
        XCTAssertEqual(empty.precomputed?.context, [:])
        XCTAssertNil(PortableFlagsConfiguration.fromString(try absent.toString()).precomputed?.context)
        XCTAssertEqual(PortableFlagsConfiguration.fromString(try empty.toString()).precomputed?.context, [:])
    }

    func testMalformedFlagDoesNotDiscardSiblingsOrDisappearOnRoundTrip() throws {
        let invalidFlags: [Any] = [NSNull(), [:], flag(type: "new-type", value: true), flag(type: "boolean", value: "true")]
        for invalidFlag in invalidFlags {
            let parsed = PortableFlagsConfiguration.fromString(try wire(flags: ["good": flag(), "bad": invalidFlag]))
            let assignments = try XCTUnwrap(parsed.precomputed).assignments
            XCTAssertEqual(Array(assignments.flags.keys), ["good"])
            XCTAssertEqual(assignments.failedFlags, ["bad": "Invalid precomputed flag configuration"])
            // An invalid assignment is not an invalid error record.
            XCTAssertEqual(parsed.precomputed?.invalidEvaluationErrorKeys, [])
            XCTAssertEqual(PortableFlagsConfiguration.fromString(try parsed.toString()).precomputed?.assignments, assignments)
        }
    }

    func testRejectsInvalidEnvelopeWithoutThrowing() {
        for input in ["not JSON", "null", "[]", "{}", "{\"version\":999}", "{\"version\":\"1\"}"] {
            let parsed = PortableFlagsConfiguration.fromString(input)
            XCTAssertEqual(parsed.configurationError, .invalidEnvelope, input)
            XCTAssertNil(parsed.precomputed)
        }
    }

    func testRejectsEnvelopeVersionsOtherThanOneAndTwo() {
        for version in ["0", "-1", "3", "1.5", "null", "true"] {
            XCTAssertEqual(PortableFlagsConfiguration.fromString("{\"version\":\(version)}").configurationError, .invalidEnvelope, version)
        }
    }

    func testAcceptsBothEnvelopeVersionsAndEmptyConfigurations() {
        for version in [1, 2] {
            let parsed = PortableFlagsConfiguration.fromString("{\"version\":\(version)}")
            XCTAssertTrue(parsed.errors.isEmpty)
            XCTAssertNil(parsed.precomputed)
        }
    }

    func testInvalidPrecomputedEntryIsDistinctFromInvalidEnvelope() throws {
        let entries: [[String: Any]] = [
            ["context": NSNull()], ["context": []], ["context": ["targetingKey": 1]],
            ["fetchedAt": "123"], ["fetchedAt": NSNull()], ["etag": 1], ["etag": NSNull()],
            ["response": "not JSON"], ["response": [:]],
        ]
        for entry in entries {
            let parsed = PortableFlagsConfiguration.fromString(try wire(entry: entry))
            XCTAssertEqual(parsed.precomputedError, .invalidPrecomputed)
            XCTAssertNil(parsed.precomputed)
            XCTAssertEqual(try json(parsed.toString())["version"] as? Int, 1)
        }
        XCTAssertEqual(PortableFlagsConfiguration.fromString("{\"version\":1,\"precomputed\":null}").precomputedError, .invalidPrecomputed)
    }

    func testRejectsMalformedResponseStructure() throws {
        for response in ["null", "[]", "{}", "{\"data\":{\"attributes\":{\"flags\":{}}}}"] {
            XCTAssertEqual(PortableFlagsConfiguration.fromString(try wire(entry: ["response": response])).precomputedError, .invalidPrecomputed)
        }
        for createdAt in [NSNull(), true, [:]] as [Any] {
            XCTAssertEqual(PortableFlagsConfiguration.fromString(try wire(attributes: ["createdAt": createdAt])).precomputedError, .invalidPrecomputed)
        }
    }

    func testRejectsDeepNestingWithoutOverflowingTheStack() throws {
        func nested(_ depth: Int) -> String { String(repeating: "[", count: depth) + String(repeating: "]", count: depth) }
        func response(_ depth: Int) -> String {
            #"{"data":{"attributes":{"createdAt":0,"flags":{"flag":{"allocationKey":"a","variationKey":"v","variationType":"object","variationValue":"#
                + nested(depth) + #","reason":"STATIC","doLog":false}}}}}"#
        }
        let cases: [(String, Bool)] = [
            (try wire(entry: ["response": response(90)]), true),
            (try wire(entry: ["response": response(150)]), false),
            (try wire(entry: ["response": response(300)]), false),
            (try wire(entry: ["response": response(600)]), false),
            (#"{"version":1,"precomputed":{"response":"{}","context":{"a":"# + nested(150) + "}}}", false),
        ]
        for (index, (input, valid)) in cases.enumerated() {
            // A 512 KB stack, as for a secondary thread or a dispatch queue.
            let done = expectation(description: "case \(index)")
            var result: PortableFlagsConfiguration?
            let thread = Thread {
                result = PortableFlagsConfiguration.fromString(input)
                done.fulfill()
            }
            thread.stackSize = 512 * 1_024
            thread.start()
            wait(for: [done], timeout: 30)
            XCTAssertEqual(result?.precomputed?.assignments.flags["flag"] != nil, valid, "case \(index)")
            XCTAssertEqual(result?.errors.isEmpty, valid, "case \(index)")
        }
    }

    func testRejectsAContextThatWouldNotReload() throws {
        // The envelope, the entry and the context add 3 levels to the 100 that the reader accepts.
        func nested(_ depth: Int) -> AnyValue { (0..<depth).reduce(AnyValue.array([])) { inner, _ in .array([inner]) } }
        let response = try string(["data": ["attributes": ["createdAt": "2026-01-01T00:00:00Z", "flags": ["flag": flag()]]]])
        for (depth, valid) in [(96, true), (97, true), (98, false), (500, false)] {
            // `nested(n)` holds n + 1 arrays.
            let context: [String: AnyValue] = ["targetingKey": .string("user"), "list": nested(depth - 1)]
            for value in [context, ["targetingKey": .string("user"), "object": .dictionary(["list": nested(depth - 2)])]] {
                guard valid else {
                    XCTAssertThrowsError(try PortableFlagsConfiguration.Precomputed(response: response, context: value, fetchedAt: nil, etag: nil), "\(depth)")
                    continue
                }
                let entry = try PortableFlagsConfiguration.Precomputed(response: response, context: value, fetchedAt: nil, etag: nil)
                let restored = PortableFlagsConfiguration.fromString(try PortableFlagsConfiguration(precomputed: entry).toString())
                XCTAssertTrue(restored.errors.isEmpty, "\(depth)")
                XCTAssertEqual(restored.precomputed?.context, value, "\(depth)")
            }
        }
    }

    func testUnrepresentableNumberFailsOnlyItsFlag() throws {
        // A number that does not fit in a `Double` fails only the flag or error record that holds it, so its siblings stay
        // usable, as in the browser. The response keeps the number's text.
        for (type, value, servesFlag) in [
            ("number", "1e400", true), ("float", "-1e400", true), ("NUMERIC", "1e400", true), ("object", #"{"n":1e400}"#, false),
        ] {
            let response = """
            {"data":{"attributes":{"createdAt":0,"flags":{
              "good":\(try string(flag())),
              "bad":{"allocationKey":"allocation","variationKey":"variant","variationType":"\(type)",
                     "variationValue":\(value),"reason":"TARGETING_MATCH","doLog":true}
            },"flagEvaluationErrors":{
              "failed":{"reason":"ERROR","errorCode":"GENERAL"},
              "bad-record":{"reason":"ERROR","errorCode":"GENERAL","extra":1e400}
            }}}}
            """
            let parsed = PortableFlagsConfiguration.fromString(try wire(entry: ["response": response]))
            let precomputed = try XCTUnwrap(parsed.precomputed, type)
            XCTAssertTrue(parsed.errors.isEmpty, type)
            // A numeric flag keeps its assignment, and a typed read of it is a type mismatch, as in the network parser.
            XCTAssertEqual(Set(precomputed.assignments.flags.keys), servesFlag ? ["good", "bad"] : ["good"], type)
            if servesFlag {
                let assignment = try XCTUnwrap(precomputed.assignments.flags["bad"], type)
                XCTAssertNil(assignment.variation(as: Double.self), type)
                XCTAssertNil(assignment.variation(as: Int.self), type)
            }
            var failed = ["bad-record": "Invalid precomputed flag evaluation error"]
            if !servesFlag { failed["bad"] = "Invalid precomputed flag configuration" }
            XCTAssertEqual(precomputed.assignments.failedFlags, failed, type)
            XCTAssertEqual(keys(precomputed.evaluationErrors.keys), ["failed"], type)
            XCTAssertEqual(keys(precomputed.invalidEvaluationErrorKeys), ["bad-record"], type)
            let encoded = try parsed.toString()
            XCTAssertEqual(try XCTUnwrap(json(encoded)["precomputed"] as? [String: Any])["response"] as? String, response, type)
            XCTAssertEqual(PortableFlagsConfiguration.fromString(encoded).precomputed?.assignments, precomputed.assignments, type)
        }
    }

    func testNumericTokensMatchNetworkParser() throws {
        // `JSONDecoder` alone reads 1.00000000000000001 as 1, 1e-400 as 0, and 9007199254740993.5 as an integer. The network
        // parser keeps each number's text, so an Integer read of a value that is not whole is a type mismatch.
        for type in ["integer", "float", "number", "NUMERIC"] {
            for value in ["1.00000000000000001", "1e-400", "9007199254740993.5", "4503599627370497.5", "1.20000000000000001", "-0"] {
                let response = """
                {"data":{"attributes":{"createdAt":0,"flags":{"flag":{
                  "allocationKey":"allocation","variationKey":"variant","variationType":"\(type)",
                  "variationValue":\(value),"reason":"TARGETING_MATCH","doLog":true
                }}}}}
                """
                // The network parser does not know browser aliases, so compare an alias with its native type.
                let expected = try XCTUnwrap(try network(response.replacingOccurrences(of: "NUMERIC", with: "number")).flags["flag"])
                let parsed = PortableFlagsConfiguration.fromString(try wire(entry: ["response": response]))
                for configuration in [parsed, PortableFlagsConfiguration.fromString(try parsed.toString())] {
                    let assignment = try XCTUnwrap(configuration.precomputed?.assignments.flags["flag"], "\(type)=\(value)")
                    XCTAssertEqual(assignment, expected, "\(type)=\(value)")
                    XCTAssertEqual(assignment.variation(as: Int.self), expected.variation(as: Int.self), "\(type)=\(value)")
                    XCTAssertEqual(assignment.variation(as: Double.self), expected.variation(as: Double.self), "\(type)=\(value)")
                }
            }
        }
    }

    // MARK: - Rules entry

    func testReadsARulesEntryWithItsMetadata() throws {
        let parsed = PortableFlagsConfiguration.fromString(try rulesWire(["response": rulesResponse, "fetchedAt": 1_731_939_819_456, "etag": "rules-etag"]))
        let rules = try XCTUnwrap(parsed.rules)
        XCTAssertTrue(parsed.errors.isEmpty)
        XCTAssertNil(parsed.precomputed)
        XCTAssertEqual(rules.response, rulesResponse)
        XCTAssertEqual(rules.fetchedAt, 1_731_939_819_456)
        XCTAssertEqual(rules.etag, "rules-etag")
        XCTAssertEqual(rules.configuration.environmentName, "prod")
        XCTAssertEqual(Array(rules.configuration.flags.keys), ["browser-flag"])
    }

    func testReadsPrecomputedAndRulesEntriesFromTheSameString() throws {
        let precomputed = try json(wire(entry: ["etag": "precomputed-etag"]))["precomputed"]
        let parsed = PortableFlagsConfiguration.fromString(try rulesWire(["response": rulesResponse, "etag": "rules-etag"], precomputed: precomputed))
        XCTAssertTrue(parsed.errors.isEmpty)
        XCTAssertEqual(parsed.precomputed?.etag, "precomputed-etag")
        XCTAssertNotNil(parsed.precomputed?.assignments.flags["flag"])
        XCTAssertEqual(parsed.rules?.etag, "rules-etag")
        XCTAssertNotNil(parsed.rules?.configuration.flags["browser-flag"])
    }

    func testRoundTripsRulesOnlyAndCombinedConfigurations() throws {
        for includesPrecomputed in [false, true] {
            let precomputed = includesPrecomputed ? try json(wire())["precomputed"] : nil
            let entry: [String: Any] = ["response": rulesResponse, "fetchedAt": 1_731_939_819_456, "etag": "rules-etag"]
            let parsed = PortableFlagsConfiguration.fromString(try rulesWire(entry, precomputed: precomputed))
            let encoded = try parsed.toString()
            let output = PortableFlagsConfiguration.fromString(encoded)

            XCTAssertTrue(output.errors.isEmpty)
            XCTAssertEqual(Set(try json(encoded).keys), includesPrecomputed ? ["version", "precomputed", "rules"] : ["version", "rules"])
            XCTAssertEqual(try json(encoded)["rules"] as? [String: AnyHashable], entry as? [String: AnyHashable])
            XCTAssertEqual(output.rules?.response, rulesResponse)
            XCTAssertEqual(output.rules?.fetchedAt, 1_731_939_819_456)
            XCTAssertEqual(output.rules?.etag, "rules-etag")
            XCTAssertNotNil(output.rules?.configuration.flags["browser-flag"])
            XCTAssertEqual(output.precomputed?.assignments, parsed.precomputed?.assignments)
            XCTAssertEqual(output.precomputed?.response, parsed.precomputed?.response)
            XCTAssertEqual(output.precomputed != nil, includesPrecomputed)
        }
    }

    func testRulesDoNotChangeTheVersion() throws {
        // As in the browser: a configuration with plaintext keys or only rules is version 1, and encoded keys make it 2.
        let rulesOnly = PortableFlagsConfiguration.fromString(try rulesWire(["response": rulesResponse]))
        XCTAssertEqual(try json(rulesOnly.toString())["version"] as? Int, 1)
        let plaintext = PortableFlagsConfiguration.fromString(try rulesWire(["response": rulesResponse], precomputed: json(wire())["precomputed"]))
        XCTAssertEqual(try json(plaintext.toString())["version"] as? Int, 1)

        let encodedEntry = try json(wire(flags: [digest: flag()], attributes: encoding))["precomputed"]
        let encoded = PortableFlagsConfiguration.fromString(try rulesWire(["response": rulesResponse], precomputed: encodedEntry))
        XCTAssertTrue(encoded.errors.isEmpty)
        let output = PortableFlagsConfiguration.fromString(try encoded.toString())
        XCTAssertEqual(try json(encoded.toString())["version"] as? Int, 2)
        XCTAssertEqual(output.precomputed?.assignments, encoded.precomputed?.assignments)
        XCTAssertEqual(output.rules?.response, rulesResponse)
    }

    func testWritesTheRulesResponseBackUnchanged() throws {
        // iOS keeps the response string and does not encode the configuration again. So unknown protobuf fields stay,
        // as in the browser, which keeps them when it encodes the decoded configuration.
        let body = try XCTUnwrap(Data(base64Encoded: rulesResponse)) + Data([0xA0, 0x06, 0x07]) // Field 100: the varint 7.
        // A URL-safe string without padding is written back as it is, too.
        for response in [body.base64EncodedString(), Self.urlSafeUnpadded(body)] {
            let parsed = PortableFlagsConfiguration.fromString(try rulesWire(["response": response]))
            XCTAssertNotNil(parsed.rules?.configuration.flags["browser-flag"], response)
            XCTAssertEqual((try json(parsed.toString())["rules"] as? [String: Any])?["response"] as? String, response)
            XCTAssertEqual(PortableFlagsConfiguration.fromString(try parsed.toString()).rules?.body, body)
        }
    }

    func testDecodesBase64AsTheBrowserDoes() throws {
        let decode = PortableFlagsConfiguration.Rules.base64Decode
        // The standard and URL-safe alphabets, also mixed.
        for string in ["+/+/", "-_-_", "-/+_"] {
            XCTAssertEqual(decode(string), Data([0xFB, 0xFF, 0xBF]), string)
        }
        // Padding is optional, `=` ends a group anywhere, and white space is skipped.
        XCTAssertEqual(decode("AA=="), Data([0x00]))
        XCTAssertEqual(decode("AA"), Data([0x00]))
        XCTAssertEqual(decode("AAE"), Data([0x00, 0x01]))
        XCTAssertEqual(decode("QQ==QQ=="), Data([0x41, 0x41]))
        XCTAssertEqual(decode(" A\tA\r\n= ="), Data([0x00]))
        XCTAssertEqual(decode(""), Data())
        // Any other character, and a last group with one character only, are rejected.
        for string in ["A", "AAAAA", "AA=A", "AA*A", "AA.A", "AA\u{0}A", "AÀ", "AA%3D"] {
            XCTAssertNil(decode(string), string)
        }
        // Foundation's encoding decodes to the same bytes, with or without line breaks.
        for count in 0..<8 {
            let bytes = Data((0..<count).map { _ in UInt8.random(in: .min ... .max) })
            XCTAssertEqual(decode(bytes.base64EncodedString()), bytes)
            XCTAssertEqual(decode(bytes.base64EncodedString(options: .lineLength64Characters)), bytes)
        }
        let long = Data((0..<200).map { UInt8($0) })
        XCTAssertEqual(decode(long.base64EncodedString(options: [.lineLength76Characters, .endLineWithLineFeed])), long)
        // The browser's library skips only four white space characters: line feed, carriage return, tab and space.
        // It rejects these others.
        for string in ["AA\u{0B}A", "AA\u{0C}A", "AA\u{A0}A"] {
            XCTAssertNil(decode(string), string.debugDescription)
        }
        // One difference: the browser's library sizes its output from the last two characters, so it can drop the last
        // byte when a single `=` is followed by one white space character. This decoder keeps every byte.
        XCTAssertEqual(decode("QUJDRUY=\n"), Data("ABCEF".utf8))
        XCTAssertEqual(decode("QUJDRUY= "), Data("ABCEF".utf8))
    }

    func testAnEmptyRulesResponseIsAConfigurationWithoutFlags() throws {
        // As in the browser's protobuf decoder, no bytes decode to a configuration with default values.
        let parsed = PortableFlagsConfiguration.fromString(try rulesWire(["response": ""]))
        XCTAssertTrue(parsed.errors.isEmpty)
        XCTAssertEqual(parsed.rules?.configuration.flags.isEmpty, true)
    }

    func testKeepsThePrecomputedEntryWhenTheRulesEntryIsInvalid() throws {
        let precomputed = try json(wire(entry: ["etag": "precomputed-etag"]))["precomputed"]
        let entries: [Any] = [
            NSNull(), [], "response", [:], ["response": 42], ["response": NSNull()],
            ["response": 42, "fetchedAt": "now"], ["response": rulesResponse, "fetchedAt": "now"],
            ["response": rulesResponse, "fetchedAt": NSNull()], ["response": rulesResponse, "etag": 42],
            ["response": rulesResponse, "etag": NSNull()],
        ]
        for entry in entries {
            let parsed = PortableFlagsConfiguration.fromString(try rulesWire(entry, precomputed: precomputed))
            XCTAssertEqual(parsed.rulesError, .invalidRules, "\(entry)")
            XCTAssertEqual(parsed.rulesError?.message, "Invalid rules configuration wire entry")
            XCTAssertNil(parsed.rules)
            XCTAssertNil(parsed.precomputedError)
            XCTAssertNil(parsed.configurationError)
            XCTAssertEqual(parsed.precomputed?.etag, "precomputed-etag")
            XCTAssertNil(try json(parsed.toString())["rules"])
        }
    }

    func testKeepsThePrecomputedEntryWhenTheRulesResponseDoesNotDecode() throws {
        let precomputed = try json(wire(entry: ["etag": "precomputed-etag"]))["precomputed"]
        // Not base64, one character in the last group, a field with fewer bytes than its length, and field number 0.
        for response in ["not base64", "AAAAA", "CgQ=", "AAAA"] {
            let parsed = PortableFlagsConfiguration.fromString(try rulesWire(["response": response, "etag": "rules-etag"], precomputed: precomputed))
            XCTAssertEqual(parsed.rulesError, .undecodableRules, response)
            XCTAssertEqual(parsed.rulesError?.message, "Rules configuration response could not be decoded")
            XCTAssertNil(parsed.rules)
            XCTAssertNil(parsed.precomputedError)
            XCTAssertEqual(parsed.precomputed?.etag, "precomputed-etag")
        }
    }

    func testKeepsTheRulesEntryWhenThePrecomputedEntryIsInvalid() throws {
        // The browser's cases: precomputed JSON that does not parse, and invalid wire entries.
        let entries: [Any] = [
            ["response": "{"], NSNull(), [], ["response": 42], ["response": "{}", "context": []],
            ["response": "{}", "context": ["targetingKey": 42]], ["response": "{}", "fetchedAt": "now"], ["response": "{}", "etag": 42],
        ]
        for entry in entries {
            let parsed = PortableFlagsConfiguration.fromString(try rulesWire(["response": rulesResponse], precomputed: entry))
            XCTAssertEqual(parsed.precomputedError, .invalidPrecomputed, "\(entry)")
            XCTAssertEqual(parsed.precomputedError?.message, "Invalid precomputed configuration wire entry")
            XCTAssertNil(parsed.precomputed)
            XCTAssertNil(parsed.rulesError)
            XCTAssertNil(parsed.configurationError)
            XCTAssertNotNil(parsed.rules?.configuration.flags["browser-flag"])
        }
    }

    func testAnInvalidStringHasOnlyTheConfigurationError() {
        for input in ["not json", "null", #"{"version":3}"#, #"{"version":3,"rules":{"response":""}}"#] {
            let parsed = PortableFlagsConfiguration.fromString(input)
            XCTAssertEqual(parsed.configurationError, .invalidEnvelope, input)
            XCTAssertEqual(parsed.configurationError?.message, "Invalid flags configuration wire format")
            XCTAssertNil(parsed.rules)
            XCTAssertNil(parsed.rulesError)
            XCTAssertNil(parsed.precomputedError)
        }
    }

    func testBuildsARulesEntryFromTheBinaryResponse() throws {
        let body = try XCTUnwrap(Data(base64Encoded: rulesResponse))
        let parsed = try PortableFlagsConfiguration.fromRulesBinary(body, fetchedAt: 1_731_939_819_456, etag: "rules-etag")
        let rules = try XCTUnwrap(parsed.rules)
        XCTAssertTrue(parsed.errors.isEmpty)
        XCTAssertNil(parsed.precomputed)
        XCTAssertEqual(rules.response, rulesResponse)
        XCTAssertEqual(rules.body, body)
        XCTAssertNotNil(rules.configuration.flags["browser-flag"])

        let output = PortableFlagsConfiguration.fromString(try parsed.toString())
        XCTAssertEqual(output.rules?.response, rulesResponse)
        XCTAssertEqual(output.rules?.fetchedAt, 1_731_939_819_456)
        XCTAssertEqual(output.rules?.etag, "rules-etag")

        let withoutMetadata = try PortableFlagsConfiguration.fromRulesBinary(body)
        XCTAssertNil(withoutMetadata.rules?.fetchedAt)
        XCTAssertNil(withoutMetadata.rules?.etag)
        // Unlike `fromString`, the binary entry point throws, as the browser's `configurationFromRulesBinary` does.
        XCTAssertThrowsError(try PortableFlagsConfiguration.fromRulesBinary(Data([0x0A, 0x04]))) { error in
            XCTAssertEqual(error as? PortableFlagsConfiguration.Failure, .undecodableRules)
        }
        for fetchedAt in [Double.infinity, -.infinity, .nan] {
            XCTAssertThrowsError(try PortableFlagsConfiguration.fromRulesBinary(body, fetchedAt: fetchedAt)) { error in
                XCTAssertEqual(error as? PortableFlagsConfiguration.Failure, .invalidRules)
            }
        }
    }

    func testPreparesTheRulesOnceForEveryEvaluation() throws {
        let parsed = PortableFlagsConfiguration.fromString(try rulesWire(["response": rulesResponse]))
        let rules = try XCTUnwrap(parsed.rules)
        let copy = parsed
        XCTAssertTrue(copy.rules?.evaluator === rules.evaluator)

        for targetingKey in ["user-1", "user-2"] {
            let evaluation = rules.evaluator.evaluate(
                flagKey: "browser-flag",
                defaultValue: false,
                context: RulesEvaluationContext(targetingKey: targetingKey),
                now: Date()
            )
            XCTAssertEqual(evaluation.value, true)
            XCTAssertEqual(evaluation.variant, "on")
            XCTAssertEqual(evaluation.reason, .static)
            XCTAssertEqual(evaluation.assignment?.allocationKey, "allocation")
        }
    }

    func testRulesOnlyConfigurationKeepsTheErrorOfItsRulesEntry() throws {
        let cases: [(Any, PortableFlagsConfiguration.Failure)] = [(["response": "rules"], .undecodableRules), (NSNull(), .invalidRules)]
        for (rules, failure) in cases {
            let parsed = PortableFlagsConfiguration.fromString(try string(["version": 1, "rules": rules]))
            XCTAssertEqual(parsed.errors, [failure], "\(rules)")
            XCTAssertNil(parsed.precomputed)
            XCTAssertNil(parsed.rules)
        }
    }

    func testEncodedKeysRoundTripAsVersionTwo() throws {
        let parsed = PortableFlagsConfiguration.fromString(try wire(flags: [digest: flag()], attributes: encoding))
        let precomputed = try XCTUnwrap(parsed.precomputed)
        XCTAssertEqual(precomputed.assignments.obfuscation?.lookupKey(for: "flag"), digest)
        XCTAssertEqual(try json(parsed.toString())["version"] as? Int, 2)
        XCTAssertEqual(PortableFlagsConfiguration.fromString(try parsed.toString()).precomputed?.assignments, precomputed.assignments)
    }

    func testRejectsInvalidEncodingMetadataWithValidDigestKeys() throws {
        let invalidMetadata: [[String: Any]] = [
            ["obfuscated": true], ["obfuscated": "true"], ["obfuscation": [:]],
            ["obfuscated": true, "obfuscation": ["scheme": "unknown", "salt": salt]],
            ["obfuscated": true, "obfuscation": ["scheme": "flag-key-sha256-v1", "salt": "bad"]],
        ]
        for metadata in invalidMetadata {
            let parsed = PortableFlagsConfiguration.fromString(try wire(flags: [digest: flag()], attributes: metadata))
            XCTAssertEqual(parsed.precomputedError, .invalidPrecomputed)
        }
    }

    func testRejectsPlaintextKeyOfMalformedFlagInEncodedResponse() throws {
        XCTAssertEqual(PortableFlagsConfiguration.fromString(try wire(flags: ["plaintext": [:]], attributes: encoding)).precomputedError, .invalidPrecomputed)
    }

    func testKeepsValidEvaluationErrorsWithTheirErrorCodeAndSiblingsStayValid() throws {
        let errors: [String: Any] = [
            "failed": evaluationError,
            "explained": [
                "reason": "ERROR", "errorCode": "GENERAL", "errorMessage": "Dependency failed",
                "dependencyEvaluations": [dependency("flag")],
            ],
        ]
        let parsed = PortableFlagsConfiguration.fromString(try wire(attributes: ["flagEvaluationErrors": errors]))
        let precomputed = try XCTUnwrap(parsed.precomputed)
        XCTAssertTrue(parsed.errors.isEmpty)
        XCTAssertEqual(Array(precomputed.assignments.flags.keys), ["flag"])
        XCTAssertTrue(precomputed.assignments.failedFlags.isEmpty)
        // The browser keeps the whole record, so that a read returns the server's error code instead of FLAG_NOT_FOUND.
        XCTAssertEqual(byKey(precomputed.evaluationErrors), [
            "failed": .init(errorCode: "GENERAL", errorMessage: nil),
            "explained": .init(errorCode: "GENERAL", errorMessage: "Dependency failed"),
        ])
        XCTAssertEqual(byKey(precomputed.dependencyEvaluations), ["explained": [.evaluated(flagKey: "flag", isPresentInAssignment: true)]])
        let output = try XCTUnwrap(PortableFlagsConfiguration.fromString(try parsed.toString()).precomputed)
        XCTAssertEqual(output.assignments, precomputed.assignments)
        XCTAssertEqual(output.evaluationErrors, precomputed.evaluationErrors)
        XCTAssertEqual(output.dependencyEvaluations, precomputed.dependencyEvaluations)
    }

    func testRejectsFlagEvaluationErrorsThatAreNotAnObject() throws {
        for errors in [NSNull(), [], "error"] as [Any] {
            let parsed = PortableFlagsConfiguration.fromString(try wire(attributes: ["flagEvaluationErrors": errors]))
            XCTAssertEqual(parsed.precomputedError, .invalidPrecomputed, "\(errors)")
        }
    }

    func testRejectsFlagWithBothAssignmentAndEvaluationError() throws {
        let parsed = PortableFlagsConfiguration.fromString(try wire(attributes: ["flagEvaluationErrors": ["flag": evaluationError]]))
        XCTAssertEqual(parsed.precomputedError, .invalidPrecomputed)
    }

    func testKeepsBothSpellingsOfAFlagKeyLikeTheNetworkParser() throws {
        // Swift `String` equality treats these two spellings as equal, but they are different flag keys.
        // A Swift dictionary cannot hold both, so the JSON is written as text.
        let composed = "caf\u{00E9}", decomposed = "cafe\u{0301}"
        let response = #"{"data":{"attributes":{"createdAt":"2026-01-01T00:00:00Z","flags":{"caf\u00e9":"#
            + (try string(flag(type: "string", value: "composed"))) + #","cafe\u0301":"#
            + (try string(flag(type: "string", value: "decomposed"))) + "}}}}"
        let parsed = PortableFlagsConfiguration.fromString(try wire(entry: ["response": response]))
        for configuration in [parsed, PortableFlagsConfiguration.fromString(try parsed.toString())] {
            let assignments = try XCTUnwrap(configuration.precomputed?.assignments)
            XCTAssertEqual(assignments.assignment(forExactKey: composed)?.variation(as: String.self), "composed")
            XCTAssertEqual(assignments.assignment(forExactKey: decomposed)?.variation(as: String.self), "decomposed")
            XCTAssertEqual(assignments, try network(response))
        }
    }

    func testAnErrorRecordDoesNotHideTheAssignmentOfAnotherSpelling() throws {
        let composed = "caf\u{00E9}", decomposed = "cafe\u{0301}"
        for errorDependencies in [[dependency("flag")], []] {
            let error = evaluationError.merging(["dependencyEvaluations": errorDependencies]) { _, replacement in replacement }
            let flags: [String: Any] = ["flag": flag(), composed: flag(dependencies: [dependency("flag"), dependency("other")])]
            let parsed = PortableFlagsConfiguration.fromString(try wire(flags: flags, attributes: ["flagEvaluationErrors": [decomposed: error]]))
            let precomputed = try XCTUnwrap(parsed.precomputed)
            XCTAssertNotNil(precomputed.assignments.assignment(forExactKey: composed))
            XCTAssertNil(precomputed.assignments.assignment(forExactKey: decomposed))
            XCTAssertNil(precomputed.evaluationError(for: composed))
            XCTAssertEqual(precomputed.evaluationError(for: decomposed), .init(errorCode: "GENERAL", errorMessage: nil))
            XCTAssertEqual(precomputed.dependencyEvaluations(of: composed).count, 2)
            XCTAssertEqual(precomputed.dependencyEvaluations(of: decomposed).count, errorDependencies.count)
        }
    }

    func testEachSpellingOfAFailedKeyKeepsItsOwnFailure() throws {
        // An invalid flag under one spelling and an invalid error record under the other keep their own messages.
        let composed = "caf\u{00E9}", decomposed = "cafe\u{0301}"
        let errors = [decomposed: ["reason": "ERROR"]]
        let parsed = PortableFlagsConfiguration.fromString(try wire(flags: [composed: ["variationType": "boolean"]], attributes: ["flagEvaluationErrors": errors]))
        let precomputed = try XCTUnwrap(parsed.precomputed)
        XCTAssertEqual(precomputed.assignments.failureDescription(forExactKey: composed), PortableFlagsConfiguration.invalidFlagMessage)
        XCTAssertEqual(precomputed.assignments.failureDescription(forExactKey: decomposed), PortableFlagsConfiguration.invalidEvaluationErrorMessage)
        XCTAssertNil(precomputed.assignments.failureDescription(forExactKey: "cafe"))
        XCTAssertFalse(precomputed.hasInvalidEvaluationError(composed))
        XCTAssertTrue(precomputed.hasInvalidEvaluationError(decomposed))
    }

    func testRejectsAContextWithTwoSpellingsOfAnAttributeName() throws {
        // A browser context can hold both spellings, which `[String: AnyValue]` merges into one attribute. A Swift
        // dictionary cannot hold both, so the JSON is written as text.
        let single = try json(wire(entry: ["context": ["targetingKey": "user", "caf\u{00E9}": "a"]]))
        let precomputed = try XCTUnwrap(single["precomputed"] as? [String: Any])
        let response = String(decoding: try JSONEncoder().encode(try XCTUnwrap(precomputed["response"] as? String)), as: UTF8.self)
        func envelope(context: String) -> String {
            #"{"version":1,"precomputed":{"response":"# + response + #","context":{"targetingKey":"user","# + context + "}}}"
        }
        for context in [
            #""caf\u00e9":"a","cafe\u0301":"b""#,
            #""profile":{"caf\u00e9":"a","cafe\u0301":"b"}"#,
            #""list":[1,{"caf\u00e9":"a","cafe\u0301":"b"}]"#,
        ] {
            let both = PortableFlagsConfiguration.fromString(envelope(context: context))
            XCTAssertEqual(both.precomputedError, .invalidPrecomputed, context)
            XCTAssertNil(both.precomputed, context)
        }
        // One spelling in each object, and a repeated key with the same bytes, are kept.
        for context in [#""caf\u00e9":"a""#, #""caf\u00e9":"a","profile":{"cafe\u0301":"b"}"#, #""caf\u00e9":"a","caf\u00e9":"b""#] {
            XCTAssertNil(PortableFlagsConfiguration.fromString(envelope(context: context)).precomputedError, context)
        }
    }

    func testKeepsDistinctUnicodeKeysAcrossAssignmentsAndEvaluationErrors() throws {
        // Swift `String` equality treats these two spellings as equal, but they are different flag keys.
        let composed = "caf\u{00E9}", decomposed = "cafe\u{0301}"
        let attributes = ["flagEvaluationErrors": [decomposed: evaluationError]]
        let parsed = PortableFlagsConfiguration.fromString(try wire(flags: [composed: flag()], attributes: attributes))
        let precomputed = try XCTUnwrap(parsed.precomputed)
        XCTAssertNil(parsed.precomputedError)
        XCTAssertEqual(precomputed.assignments.flags.count, 1)
        XCTAssertEqual(precomputed.evaluationErrors.count, 1)
        XCTAssertTrue(precomputed.assignments.failedFlags.isEmpty)
    }

    func testRejectsEvaluationErrorKeyThatIsNotADigestInEncodedResponse() throws {
        func parse(errorKey: String) throws -> PortableFlagsConfiguration {
            let attributes = encoding.merging(["flagEvaluationErrors": [errorKey: evaluationError]]) { _, replacement in replacement }
            return PortableFlagsConfiguration.fromString(try wire(flags: [digest: flag()], attributes: attributes))
        }
        XCTAssertNil(try parse(errorKey: String(repeating: "0", count: 64)).precomputedError)
        XCTAssertEqual(try parse(errorKey: "plaintext").precomputedError, .invalidPrecomputed)
        XCTAssertEqual(try parse(errorKey: digest.uppercased()).precomputedError, .invalidPrecomputed)
    }

    func testInvalidEvaluationErrorDoesNotDiscardSiblings() throws {
        let invalidErrors: [Any] = [
            NSNull(), [:], ["reason": "ERROR"], ["reason": "TARGETING_MATCH", "errorCode": "GENERAL"],
            ["reason": "ERROR", "errorCode": "TYPE_MISMATCH"],
            ["reason": "ERROR", "errorCode": "GENERAL", "errorMessage": ""],
            ["reason": "ERROR", "errorCode": "GENERAL", "errorMessage": NSNull()],
            ["reason": "ERROR", "errorCode": "GENERAL", "dependencyEvaluations": [:]],
        ]
        for invalidError in invalidErrors {
            let parsed = PortableFlagsConfiguration.fromString(try wire(attributes: ["flagEvaluationErrors": ["bad": invalidError]]))
            let precomputed = try XCTUnwrap(parsed.precomputed)
            XCTAssertEqual(Array(precomputed.assignments.flags.keys), ["flag"], "\(invalidError)")
            XCTAssertEqual(precomputed.assignments.failedFlags, ["bad": "Invalid precomputed flag evaluation error"], "\(invalidError)")
            XCTAssertEqual(keys(precomputed.invalidEvaluationErrorKeys), ["bad"], "\(invalidError)")
            XCTAssertEqual(keys(try XCTUnwrap(PortableFlagsConfiguration.fromString(try parsed.toString()).precomputed).invalidEvaluationErrorKeys), ["bad"])
        }
    }

    func testErrorReasonInAssignmentDoesNotDiscardSiblings() throws {
        var errorFlag = flag()
        errorFlag["reason"] = "ERROR"
        let assignments = try XCTUnwrap(PortableFlagsConfiguration.fromString(try wire(flags: ["good": flag(), "bad": errorFlag])).precomputed).assignments
        XCTAssertEqual(Array(assignments.flags.keys), ["good"])
        XCTAssertEqual(assignments.failedFlags, ["bad": "Invalid precomputed flag configuration"])
    }

    func testInvalidDependencyEvaluationsDoNotDiscardSiblings() throws {
        let valid: [Any] = [
            dependency("a"), ["flagKey": "b", "isPresentInAssignment": false, "reason": NSNull()],
            ["flagKey": "c", "reason": "ERROR", "errorCode": "TYPE_MISMATCH", "errorMessage": "Wrong type"],
        ]
        let parsed = PortableFlagsConfiguration.fromString(try wire(flags: ["flag": flag(dependencies: valid)]))
        XCTAssertNotNil(parsed.precomputed?.assignments.flags["flag"])
        XCTAssertTrue(try XCTUnwrap(parsed.precomputed).assignments.failedFlags.isEmpty)
        XCTAssertEqual(parsed.precomputed?.dependencyEvaluations(of: "flag"), [
            .evaluated(flagKey: "a", isPresentInAssignment: true), .evaluated(flagKey: "b", isPresentInAssignment: false),
            .failed(flagKey: "c", errorCode: "TYPE_MISMATCH", errorMessage: "Wrong type"),
        ])

        let invalid: [Any] = [
            NSNull(), [:], [NSNull()], [["isPresentInAssignment": true]], [dependency("")], [dependency("a"), dependency("a")],
            [["flagKey": "a"]], [["flagKey": "a", "isPresentInAssignment": "true"]],
            [["flagKey": "a", "isPresentInAssignment": true, "reason": "TARGETING_MATCH"]],
            [["flagKey": "a", "isPresentInAssignment": true, "errorCode": "GENERAL"]],
            [["flagKey": "a", "reason": "ERROR"]], [["flagKey": "a", "reason": "ERROR", "errorCode": "GENERAL", "errorMessage": ""]],
            [["flagKey": "a", "reason": "ERROR", "errorCode": "GENERAL", "isPresentInAssignment": false]],
        ]
        for dependencies in invalid {
            let parsed = PortableFlagsConfiguration.fromString(try wire(flags: ["good": flag(), "bad": flag(dependencies: dependencies)]))
            let assignments = try XCTUnwrap(parsed.precomputed).assignments
            XCTAssertEqual(Array(assignments.flags.keys), ["good"], "\(dependencies)")
            XCTAssertEqual(assignments.failedFlags, ["bad": "Invalid precomputed flag configuration"], "\(dependencies)")
        }
    }

    func testKeepsDistinctUnicodeDependencyKeys() throws {
        // Swift `String` equality treats these two spellings as equal, but they are different flag keys.
        let dependencies = [dependency("caf\u{00E9}"), dependency("cafe\u{0301}")]
        let parsed = PortableFlagsConfiguration.fromString(try wire(flags: ["flag": flag(dependencies: dependencies)]))
        let precomputed = try XCTUnwrap(parsed.precomputed)
        XCTAssertNil(parsed.precomputedError)
        XCTAssertNotNil(precomputed.assignments.flags["flag"])
        XCTAssertTrue(precomputed.assignments.failedFlags.isEmpty)
        XCTAssertEqual(precomputed.dependencyEvaluations(of: "flag").count, 2)
    }

    func testEncodedResponseRequiresEncryptedDependencyKeys() throws {
        let key = String(repeating: "A", count: 37) + "_" // 38 base64url characters
        let undeclared: [String: Any] = ["scheme": "flag-key-sha256-v1", "salt": salt]
        let declared = undeclared.merging(["dependencyKeyEncryption": ["scheme": "dependency-key-hkdf-sha256-aes-256-gcm-v1"]]) { _, replacement in replacement }
        let unknown = undeclared.merging(["dependencyKeyEncryption": ["scheme": "unknown"]]) { _, replacement in replacement }
        let cases: [([String: Any], [Any], Bool)] = [
            (undeclared, [], true), (declared, [dependency(key)], true),
            (undeclared, [dependency(key)], false), (unknown, [dependency(key)], false),
            (declared, [dependency(String(key.dropFirst()))], false), // 37 characters
            (declared, [dependency(key + "AAA")], false), // 41 characters cannot be unpadded base64url
            (declared, [dependency(String(key.dropLast()) + "+")], false),
        ]
        for (obfuscation, dependencies, valid) in cases {
            let attributes: [String: Any] = ["obfuscated": true, "obfuscation": obfuscation]
            let parsed = PortableFlagsConfiguration.fromString(try wire(flags: [digest: flag(dependencies: dependencies)], attributes: attributes))
            let assignments = try XCTUnwrap(parsed.precomputed).assignments
            XCTAssertEqual(assignments.flags[digest] != nil, valid, "\(obfuscation) \(dependencies)")
            XCTAssertEqual(assignments.failedFlags.isEmpty, valid, "\(obfuscation) \(dependencies)")
        }
    }

    func testEncodedResponseRequiresEncryptedDependencyKeysInEvaluationErrors() throws {
        let key = String(repeating: "A", count: 38), failed = String(repeating: "0", count: 64)
        let undeclared: [String: Any] = ["scheme": "flag-key-sha256-v1", "salt": salt]
        let declared = undeclared.merging(["dependencyKeyEncryption": ["scheme": "dependency-key-hkdf-sha256-aes-256-gcm-v1"]]) { _, replacement in replacement }
        for (obfuscation, dependencyKey, valid) in [(declared, key, true), (undeclared, key, false), (declared, "parent", false)] as [([String: Any], String, Bool)] {
            let error = evaluationError.merging(["dependencyEvaluations": [dependency(dependencyKey)]]) { _, replacement in replacement }
            let attributes: [String: Any] = ["obfuscated": true, "obfuscation": obfuscation, "flagEvaluationErrors": [failed: error]]
            let precomputed = try XCTUnwrap(PortableFlagsConfiguration.fromString(try wire(flags: [digest: flag()], attributes: attributes)).precomputed)
            XCTAssertEqual(precomputed.evaluationError(for: failed) != nil, valid, dependencyKey)
            XCTAssertEqual(precomputed.assignments.failedFlags[failed] == nil, valid, dependencyKey)
        }
    }

    private let evaluationError: [String: Any] = ["reason": "ERROR", "errorCode": "GENERAL"]
    private let digest = "9817872c144b018abd77e3915bd77e2c27f4f534dccff8ffaca27361e3a5e1ee"
    private let salt = "000102030405060708090a0b0c0d0e0f"
    private var encoding: [String: Any] {
        ["obfuscated": true, "obfuscation": ["scheme": "flag-key-sha256-v1", "salt": salt]]
    }

    private func flag(type: String = "boolean", value: Any = true) -> [String: Any] {
        [
            "allocationKey": "allocation", "variationKey": "variant", "variationType": type,
            "variationValue": value, "reason": "TARGETING_MATCH", "doLog": true, "serialId": 42,
        ]
    }

    private func flag(dependencies: Any) -> [String: Any] {
        flag().merging(["dependencyEvaluations": dependencies]) { _, replacement in replacement }
    }

    private func dependency(_ key: String) -> [String: Any] {
        ["flagKey": key, "isPresentInAssignment": true]
    }

    private func wire(flags: [String: Any]? = nil, entry: [String: Any] = [:], attributes: [String: Any] = [:]) throws -> String {
        let attributes = ["createdAt": "2026-01-01T00:00:00Z", "flags": flags ?? ["flag": flag()]]
            .merging(attributes) { _, replacement in replacement }
        let precomputed = ["response": try string(["data": ["attributes": attributes]])] as [String: Any]
        return try string(["version": 1, "precomputed": precomputed.merging(entry) { _, replacement in replacement }])
    }

    /// The browser's rules fixture: the Boolean flag `browser-flag`, which serves `on` (true) to every subject, in `prod`.
    private let rulesResponse = "EgRwcm9kGigKDGJyb3dzZXItZmxhZxIYEAQaAigBIhAKCmFsbG9jYXRpb24iAiADKgJvbg=="

    /// A string with a rules entry, and a precomputed entry when `precomputed` is not `nil`.
    private func rulesWire(_ rules: Any, precomputed: Any? = nil) throws -> String {
        var envelope: [String: Any] = ["version": 1, "rules": rules]
        envelope["precomputed"] = precomputed
        return try string(envelope)
    }

    private static func urlSafeUnpadded(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// The network parser, as `FlagAssignmentsFetcher` reads a response.
    private func network(_ response: String) throws -> FlagAssignmentsResponse {
        let data = Data(response.utf8)
        return try FlagsNumericJSON.decode(FlagAssignmentsResponse.self, from: data).addingKeySpellings(from: data)
    }

    /// The keys of a codec map as strings. Only for keys without two spellings that Swift compares as equal.
    private func keys<Keys: Sequence>(_ keys: Keys) -> Set<String> where Keys.Element == Data {
        Set(keys.map { String(decoding: $0, as: UTF8.self) })
    }

    private func byKey<Value>(_ map: [Data: Value]) -> [String: Value] {
        Dictionary(map.map { (String(decoding: $0.key, as: UTF8.self), $0.value) }) { first, _ in first }
    }

    private func string(_ object: [String: Any]) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: object, options: .sortedKeys), as: UTF8.self)
    }

    private func json(_ string: String) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(string.utf8)) as? [String: Any])
    }
}

private extension PortableFlagsConfiguration {
    /// Every error of the configuration, in the browser's order for the parse error: configuration, rules, precomputed.
    var errors: [Failure] {
        [configurationError, rulesError, precomputedError].compactMap { $0 }
    }
}
