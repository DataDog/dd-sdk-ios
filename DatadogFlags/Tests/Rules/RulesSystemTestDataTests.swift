/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest

@_spi(Internal)
@testable import DatadogFlags

#if targetEnvironment(simulator) || targetEnvironment(macCatalyst) || os(macOS)
private let canReadTheBuildCheckout = true
#else
private let canReadTheBuildCheckout = false
#endif

/// Runs the shared `ffe-system-test-data` cases against `RulesEvaluator`. `make feature-flags-fixtures-pull` fetches them
/// into the git-ignored `DatadogFlags/Fixtures/rules` folder, at the commits pinned by the `rules-*` sources of
/// `ci/feature-flags-precomputed-fixtures.json`.
final class RulesSystemTestDataTests: XCTestCase {
    /// A fixed clock. No case tests an exact clock boundary: the allocation windows run from 2022 to 2050.
    private let now = Date(timeIntervalSince1970: 1_796_083_200) // 2026-12-01T00:00:00Z

    /// Cases whose expected result needs the JSON configuration, by flag key. The backend converter leaves these flags
    /// out of `ufc.pb`, or turns their malformed JSON into a valid protobuf shape.
    private static let skippedFlags: [String: String] = {
        var skipped: [String: String] = [:]
        let omitted = "The backend converter leaves this flag out of ufc.pb, so the flag is not found."
        for flag in [
            "invalid-gt-condition-flag", "invalid-one-of-condition-flag", "invalid-is-null-condition-flag",
            "malformed-allocations-flag", "operator-grease-flag", "variant-type-mismatch-flag",
            "split-features-first-valid-key",
            "semver-invalid-comparand-syntax-test", "semver-invalid-comparand-consecutive-dots-test",
            "semver-invalid-comparand-dot-suffix-test", "semver-invalid-comparand-vprefix-test",
            "semver-invalid-comparand-leading-zero-test", "semver-invalid-comparand-non-string-test",
            // The converter accepts only three-part versions.
            "semver-version-parts-one-part-comparand-test", "semver-version-parts-two-part-comparand-test",
            "semver-version-parts-four-part-comparand-test", "semver-version-parts-five-part-comparand-test",
        ] {
            skipped[flag] = omitted
        }
        // The converter writes the split without its missing `shards` field, which is a valid unsharded split.
        // The server's evaluator also serves it.
        skipped["missing-split-shards-flag"] = "The protobuf split is valid, so there is no PARSE_ERROR to report."
        return skipped
    }()

    /// Case files that the fetch copies but whose cases do not apply here, with the reason.
    private static let skippedFiles: [String: String] = [
        "test-case-disabled-flag.json": "The backend converter leaves disabled flags out of the protobuf.",
        "test-case-null-shard-range-isolation.json": "The converter turns the null range into an empty range, so the protobuf has no error to report.",
        "backtracking.json": "The suite enables these cases only for a linear-time regex engine. ICU backtracks, so some cases would take seconds or more.",
    ]

    // MARK: - Core suite

    func testCoreCasesAgainstTheBackendProtobuf() throws {
        let data = try Data(contentsOf: fixture("rules-resources/generated/canonical-evaluator/ufc.pb"))
        let evaluator = RulesEvaluator(configuration: try RulesConfigurationDecoder.decode(data))

        var executed = 0
        var skipped = 0
        for file in try caseFiles(in: "evaluation-cases") {
            for (index, testCase) in try cases(in: "evaluation-cases/" + file).enumerated() where testCase.applies {
                guard Self.skippedFlags[testCase.flag] == nil else {
                    skipped += 1
                    continue
                }
                executed += 1
                check(testCase, evaluator: evaluator, name: "\(file)#\(index)")
            }
        }
        // The pins can move, so the counts can change; at fe24ed2c, 376 cases run and 18 are skipped.
        XCTAssertGreaterThan(executed, 0)
        XCTAssertGreaterThan(skipped, 0)
    }

    func testCoreCasesAgainstTheSharedPortableConfiguration() throws {
        // The shared portable string has the same `ufc.pb` as a rules entry, in the form that the other SDKs read.
        let wire = try String(contentsOf: fixture("rules-resources/generated/canonical-evaluator/configuration-wire.json"), encoding: .utf8)
        let parsed = PortableFlagsConfiguration.fromString(wire)
        XCTAssertNil(parsed.configurationError)
        XCTAssertNil(parsed.rulesError)
        XCTAssertNil(parsed.precomputed)
        let rules = try XCTUnwrap(parsed.rules)
        XCTAssertEqual(
            PortableFlagsConfiguration.Rules.base64Decode(rules.response),
            try Data(contentsOf: fixture("rules-resources/generated/canonical-evaluator/ufc.pb"))
        )
        XCTAssertEqual(
            try JSONSerialization.jsonObject(with: Data(parsed.toString().utf8)) as? NSDictionary,
            try JSONSerialization.jsonObject(with: Data(wire.utf8)) as? NSDictionary
        )

        var executed = 0
        for file in try caseFiles(in: "evaluation-cases") {
            for (index, testCase) in try cases(in: "evaluation-cases/" + file).enumerated()
            where testCase.applies && Self.skippedFlags[testCase.flag] == nil {
                executed += 1
                check(testCase, evaluator: rules.evaluator, name: "wire:\(file)#\(index)")
            }
        }
        // The same cases run as against `ufc.pb`: 376 at fe24ed2c.
        XCTAssertGreaterThan(executed, 0)
    }

    // MARK: - Dependent flags suite

    func testDependentFlagsSuite() throws {
        let configuration = try UFCTestConverter.configuration(fromJSON: Data(contentsOf: fixture("evaluation-suites/dependent-flags/ufc-config.json")))
        let evaluator = RulesEvaluator(configuration: configuration)
        let cases = try cases(in: "evaluation-suites/dependent-flags/cases/dependent-flags.json")

        for (index, testCase) in cases.enumerated() where testCase.applies {
            let name = "dependent-flags.json#\(index)"
            let evaluation = check(testCase, evaluator: evaluator, name: name)
            guard case .dictionary(let expectations)? = testCase.json["expectations"], let evaluation else {
                continue
            }
            // Evaluation events: one per prerequisite, then the requested flag. Exposures: each logged prerequisite
            // that is present in the assignment, then the requested flag if it succeeded.
            var evaluationEvents = evaluation.dependencies.map { dependency -> [String: String?] in
                guard case .failed(let error) = dependency.outcome else {
                    return ["flag": dependency.flagKey, "errorCode": nil]
                }
                return ["flag": dependency.flagKey, "errorCode": error.code.rawValue]
            }
            evaluationEvents.append(["flag": testCase.flag, "errorCode": evaluation.error?.code.rawValue])
            var exposures = evaluation.dependencies.compactMap { dependency -> [String: String?]? in
                guard dependency.isPresentInAssignment, case .assigned(let assignment) = dependency.outcome, assignment.doLog else {
                    return nil
                }
                return ["flag": dependency.flagKey, "allocation": assignment.allocationKey, "variant": assignment.variationKey, "errorCode": nil]
            }
            if let assignment = evaluation.assignment, assignment.doLog {
                exposures.append(["flag": testCase.flag, "allocation": assignment.allocationKey, "variant": assignment.variationKey, "errorCode": nil])
            }
            let exact = expectations["noUnmatchedEvents"] == .bool(true)
            assertEvents(evaluationEvents, match: expectations["evaluationEvents"], exact: exact, "\(name) evaluation events")
            assertEvents(exposures, match: expectations["exposures"], exact: exact, "\(name) exposures")
        }
        XCTAssertFalse(cases.isEmpty)
    }

    // MARK: - Regex suite

    /// The suite is for evaluators with the Rust dialect and a linear-time engine. `RulesRegex` translates the dialect,
    /// but ICU backtracks. The suite's README enables `backtracking.json` only for a linear-time engine, so it is
    /// skipped, and the other case files run.
    func testRegexSuite() throws {
        let configuration = try UFCTestConverter.configuration(fromJSON: Data(contentsOf: fixture("evaluation-suites/regex/ufc-config.json")))
        let evaluator = RulesEvaluator(configuration: configuration)

        var executed = 0
        for file in try caseFiles(in: "evaluation-suites/regex/cases") {
            for (index, testCase) in try cases(in: "evaluation-suites/regex/cases/" + file).enumerated() where testCase.applies {
                executed += 1
                check(testCase, evaluator: evaluator, name: "\(file)#\(index)")
            }
        }
        XCTAssertFalse(try caseFiles(in: "evaluation-suites/regex/cases").contains("backtracking.json"))
        // At fe24ed2c, 57 cases run, from literals.json, semantics.json and unsupported-syntax.json.
        XCTAssertGreaterThan(executed, 0)
    }

    // MARK: - Experimentation opt-out

    /// The `capabilities` of the core cases give the results with an experimentation opt-out, as the browser SDK runs
    /// them: 28 in immediate mode and 44 in future-experiments-only mode. `ufc.pb` has no randomization activations at
    /// this commit, so the cases run against `ufc-config.json`, converted with `UFCTestConverter` for the flags that
    /// `ufc.pb` has. Immediate mode reads no activation, so its cases also run against `ufc.pb`.
    func testExperimentationOptOutCases() throws {
        let protobuf = try RulesConfigurationDecoder.decode(Data(contentsOf: fixture("rules-resources/generated/canonical-evaluator/ufc.pb")))
        XCTAssertTrue(
            protobuf.flags.values.allSatisfy { flag in flag.allocations.allSatisfy { $0.randomizationActivatedAt == nil } },
            "ufc.pb has activations now, so run the future-experiments-only cases against it too"
        )
        guard case .dictionary(var root) = try JSONDecoder().decode(AnyValue.self, from: Data(contentsOf: fixture("ufc-config.json"))),
              case .dictionary(let flags)? = root["flags"] else {
            return XCTFail("Invalid ufc-config.json")
        }
        root["flags"] = .dictionary(flags.filter { protobuf.flags[$0.key] != nil })
        let converted = RulesEvaluator(configuration: try UFCTestConverter.configuration(fromJSON: JSONEncoder().encode(AnyValue.dictionary(root))))
        let backend = RulesEvaluator(configuration: protobuf)

        let modes: [(capability: String, mode: FlagsClient.ExperimentationOptOutMode)] = [
            ("experimentationOptOutImmediate", .immediate),
            ("experimentationOptOutFutureExperimentsOnly", .futureExperimentsOnly),
        ]
        var executed: [String: Int] = [:]
        for file in try caseFiles(in: "evaluation-cases") {
            for (index, testCase) in try cases(in: "evaluation-cases/" + file).enumerated() where testCase.applies {
                for (capability, mode) in modes {
                    guard let expected = testCase.json["capabilities"]?.dictionaryValue?[capability]?.dictionaryValue else {
                        continue
                    }
                    executed[capability, default: 0] += 1
                    let name = "\(file)#\(index) \(capability)"
                    check(testCase, evaluator: converted, name: name, expected: expected, optOutMode: mode)
                    if mode == .immediate {
                        check(testCase, evaluator: backend, name: name + " (ufc.pb)", expected: expected, optOutMode: mode)
                    }
                }
            }
        }
        // At fe24ed2c, 28 cases run in immediate mode and 44 in future-experiments-only mode.
        for (capability, _) in modes {
            XCTAssertGreaterThan(executed[capability, default: 0], 0, capability)
        }
    }

    // MARK: - Case runner

    private struct EvaluationCase {
        let json: [String: AnyValue]
        var flag: String { json["flag"]?.stringValue ?? "" }

        /// Applies the `_skip` and `_include` platform filters for `ios`.
        var applies: Bool {
            func platforms(_ key: String) -> [String]? {
                json[key]?.arrayValue?.compactMap { platform in
                    guard case .dictionary(let platform) = platform else {
                        return nil
                    }
                    return platform["platform"]?.stringValue
                }
            }
            if let skipped = platforms("_skip"), skipped.contains("ios") {
                return false
            }
            if let included = platforms("_include") {
                return included.contains("ios")
            }
            return true
        }
    }

    /// Evaluates a case with the getter for its `variationType`, and checks the value, the reason, the error code,
    /// and the serial ID, `doLog` and features when the case specifies them. `expected` replaces the case's `result`,
    /// for a capability. `optOutMode` builds the subject's opt-out policy from `dd_experimentation_opt_out_at`, as the
    /// core does: an invalid value returns `INVALID_CONTEXT` before the flag is evaluated.
    @discardableResult
    private func check(
        _ testCase: EvaluationCase,
        evaluator: RulesEvaluator,
        name: String,
        expected expectedResult: [String: AnyValue]? = nil,
        optOutMode: FlagsClient.ExperimentationOptOutMode = .disabled
    ) -> RulesEvaluation<AnyValue>? {
        let json = testCase.json
        guard let expected = expectedResult ?? json["result"]?.dictionaryValue, let variationType = json["variationType"]?.stringValue else {
            XCTFail("\(name): invalid case")
            return nil
        }
        var attributes: [String: AnyValue] = [:]
        if case .dictionary(let values)? = json["attributes"] {
            attributes = values
        }
        let context = RulesEvaluationContext(targetingKey: json["targetingKey"]?.stringValue, attributes: attributes)
        let defaultValue = json["defaultValue"] ?? .null

        let optOut: ExperimentationOptOut?
        do {
            optOut = try FlagsEvaluationContext(targetingKey: "", attributes: attributes).experimentationOptOut(mode: optOutMode)
        } catch {
            XCTAssertTrue(Self.isEqual(defaultValue, expected["value"] ?? .null), "\(name): expected value \(String(describing: expected["value"]))")
            XCTAssertEqual(expected["reason"], .string("ERROR"), name)
            XCTAssertEqual(expected["errorCode"], .string("INVALID_CONTEXT"), name)
            return nil
        }

        let evaluation: RulesEvaluation<AnyValue>
        switch variationType {
        case "BOOLEAN":
            guard case .bool(let value) = defaultValue else {
                XCTFail("\(name): invalid default value")
                return nil
            }
            evaluation = evaluator.evaluate(flagKey: testCase.flag, defaultValue: value, context: context, now: now, experimentationOptOut: optOut).mapValue(AnyValue.bool)
        case "STRING":
            evaluation = evaluator.evaluate(flagKey: testCase.flag, defaultValue: defaultValue.stringValue ?? "", context: context, now: now, experimentationOptOut: optOut)
                .mapValue(AnyValue.string)
        case "INTEGER":
            evaluation = evaluator.evaluate(flagKey: testCase.flag, defaultValue: defaultValue.integer ?? 0, context: context, now: now, experimentationOptOut: optOut)
                .mapValue(AnyValue.int)
        case "NUMERIC":
            evaluation = evaluator.evaluate(flagKey: testCase.flag, defaultValue: defaultValue.number ?? 0, context: context, now: now, experimentationOptOut: optOut)
                .mapValue(AnyValue.double)
        case "JSON":
            evaluation = evaluator.evaluate(flagKey: testCase.flag, defaultValue: defaultValue, context: context, now: now, experimentationOptOut: optOut)
        default:
            XCTFail("\(name): unknown variation type \(variationType)")
            return nil
        }

        let summary = "\(name) \(testCase.flag): \(evaluation.reason.rawValue) \(evaluation.error?.code.rawValue ?? "") \(evaluation.value)"
        if let value = expected["value"] {
            XCTAssertTrue(Self.isEqual(evaluation.value, value), "\(summary): expected value \(value)")
        }
        XCTAssertEqual(evaluation.reason.rawValue, expected["reason"]?.stringValue, summary)
        if expected["errorCode"] != nil || expected["reason"] != .string("ERROR") {
            XCTAssertEqual(evaluation.error?.code.rawValue, expected["errorCode"]?.stringValue, summary)
        }
        // `serialId: null` requires no serial ID. An absent `serialId` leaves it unspecified.
        if let serialID = expected["serialId"] {
            XCTAssertEqual(evaluation.assignment?.serialID, serialID.integer, summary)
        }
        if case .bool(let doLog)? = expected["doLog"] {
            XCTAssertEqual(evaluation.assignment?.doLog, doLog, summary)
        }
        if case .dictionary(let features)? = expected["features"] {
            let actual = evaluation.assignment?.features ?? RulesSplitFeatures()
            for (destination, values) in [("HOOK", actual.hook), ("EXPOSURE", actual.exposure), ("EVALUATION", actual.evaluation)] {
                let actualValues = AnyValue.dictionary(values.mapValues(\.anyValue))
                XCTAssertTrue(Self.isEqual(actualValues, features[destination] ?? .dictionary([:])), "\(summary): \(destination) features \(actualValues)")
            }
        }
        return evaluation
    }

    /// Checks events against ordered matchers. Each event is used by the first matcher that matches it. A matcher field
    /// set to `null` requires the field to be absent or null.
    private func assertEvents(_ events: [[String: String?]], match matchers: AnyValue?, exact: Bool, _ name: String) {
        guard case .array(let matchers)? = matchers else {
            return
        }
        var remaining = events
        for case .dictionary(let matcher) in matchers {
            let count = matcher["_count"]?.integer ?? 1
            var matched = 0
            var index = 0
            while index < remaining.count && matched < count {
                let event = remaining[index]
                let matches = matcher.allSatisfy { key, value in
                    key == "_count" || (value == .null ? (event[key] ?? nil) == nil : (event[key] ?? nil) == value.stringValue)
                }
                if matches {
                    remaining.remove(at: index)
                    matched += 1
                } else {
                    index += 1
                }
            }
            XCTAssertEqual(matched, count, "\(name): \(matcher) in \(events)")
        }
        if exact {
            XCTAssertTrue(remaining.isEmpty, "\(name): unmatched \(remaining)")
        }
    }

    /// Compares JSON values by value: an integer equals a double of the same value.
    private static func isEqual(_ lhs: AnyValue, _ rhs: AnyValue) -> Bool {
        switch (lhs, rhs) {
        case let (.int(integer), .double(double)), let (.double(double), .int(integer)):
            return Double(exactly: integer) == double
        case let (.dictionary(left), .dictionary(right)):
            return left.count == right.count && left.allSatisfy { key, value in right[key].map { isEqual(value, $0) } ?? false }
        case let (.array(left), .array(right)):
            return left.count == right.count && zip(left, right).allSatisfy(isEqual)
        default:
            return lhs == rhs
        }
    }

    // MARK: - Fixtures

    /// The fetched folder of each upstream path, as the `rules-*` sources of `ci/feature-flags-precomputed-fixtures.json`
    /// write them.
    private static let fetchedFolders: [(upstream: String, folder: String)] = [
        ("ufc-config.json", "core/ufc-config.json"),
        ("evaluation-cases", "core"),
        ("rules-resources/generated/canonical-evaluator", "canonical-evaluator"),
        ("evaluation-suites/dependent-flags", "dependent-flags"),
        ("evaluation-suites/regex", "regex"),
    ]

    /// The fetched file or folder of `path`, an upstream path of ffe-system-test-data.
    private func fixture(_ path: String) throws -> URL {
        // A physical device cannot read the build machine's checkout through `#filePath`.
        try XCTSkipUnless(canReadTheBuildCheckout, "The shared rules fixtures load from the build machine's checkout")
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // Rules
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // DatadogFlags
            .appendingPathComponent("Fixtures/rules")
        guard let match = Self.fetchedFolders.first(where: { path == $0.upstream || path.hasPrefix($0.upstream + "/") }) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: path])
        }
        // Each source folder has the `SOURCE.json` of its snapshot.
        let source = root.appendingPathComponent(String(match.folder.prefix { $0 != "/" }))
        guard FileManager.default.fileExists(atPath: source.appendingPathComponent("SOURCE.json").path) else {
            XCTFail("The shared rules fixtures are missing. Run `make feature-flags-fixtures-pull`.")
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: source.path])
        }
        return root.appendingPathComponent(match.folder + path.dropFirst(match.upstream.count))
    }

    /// The case files in `directory`, without the files that the fetch adds and the skipped files.
    private func caseFiles(in directory: String) throws -> [String] {
        let files = try FileManager.default.contentsOfDirectory(atPath: fixture(directory).path)
            .filter { $0.hasSuffix(".json") && !["index.json", "SOURCE.json", "ufc-config.json"].contains($0) && Self.skippedFiles[$0] == nil }
            .sorted()
        XCTAssertFalse(files.isEmpty, "No case files in \(directory)")
        return files
    }

    private func cases(in path: String) throws -> [EvaluationCase] {
        let cases = try JSONDecoder().decode([AnyValue].self, from: Data(contentsOf: fixture(path)))
        return cases.compactMap { testCase in
            guard case .dictionary(let json) = testCase else {
                return nil
            }
            return EvaluationCase(json: json)
        }
    }
}

private extension RulesEvaluation {
    func mapValue(_ transform: (T) -> AnyValue) -> RulesEvaluation<AnyValue> {
        RulesEvaluation<AnyValue>(
            flagKey: flagKey,
            value: transform(value),
            variant: variant,
            reason: reason,
            error: error,
            assignment: assignment,
            evaluationTimestampMs: evaluationTimestampMs,
            observeFullEvaluationData: observeFullEvaluationData,
            dependencies: dependencies
        )
    }
}

private extension RulesFeatureValue {
    var anyValue: AnyValue {
        switch self {
        case .string(let value): return .string(value)
        case .number(let value): return .double(value)
        case .boolean(let value): return .bool(value)
        }
    }
}
