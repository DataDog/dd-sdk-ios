/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
import TestUtilities
import DatadogInternal

@_spi(Internal)
@testable import DatadogFlags

final class PrecomputedConfigurationFetcherTests: XCTestCase {
    private let featureScope = FeatureScopeMock()
    private let now = Date(timeIntervalSince1970: 1_700_000_000.250)

    /// A response body as the server sends it: the portable configuration needs `createdAt`, which the mock leaves out.
    private static let body: Data = {
        // swiftlint:disable force_try force_cast
        var response = try! JSONSerialization.jsonObject(with: .mockAnyFlagAssignmentsResponse()) as! [String: Any]
        var data = response["data"] as! [String: Any]
        var attributes = data["attributes"] as! [String: Any]
        attributes["createdAt"] = "2026-01-01T00:00:00Z"
        data["attributes"] = attributes
        response["data"] = data
        return try! JSONSerialization.data(withJSONObject: response, options: .sortedKeys)
        // swiftlint:enable force_try force_cast
    }()

    private func makeFetcher(
        mode: FlagsClient.ExperimentationOptOutMode = .disabled,
        body: Data = PrecomputedConfigurationFetcherTests.body,
        headers: [String: String]? = nil,
        onRequest: @escaping (URLRequest) -> Void = { _ in }
    ) -> PrecomputedConfigurationFetcher {
        let fetcher = FlagAssignmentsFetcher(
            customEndpoint: nil,
            customHeaders: nil,
            flagSelection: nil,
            featureScope: featureScope,
            fetch: { request, completion in
                onRequest(request)
                // swiftlint:disable:next force_unwrapping
                let response = HTTPURLResponse(url: .mockAny(), statusCode: 200, httpVersion: nil, headerFields: headers)!
                completion(.success((body, response)))
            }
        )
        return PrecomputedConfigurationFetcher(
            fetcher: fetcher,
            experimentationOptOutMode: mode,
            dateProvider: DateProviderMock(now: now)
        )
    }

    private func fetch(
        _ fetcher: PrecomputedConfigurationFetcher,
        context: FlagsEvaluationContext = .mockAny()
    ) -> Result<PortableFlagsConfiguration.Precomputed, FlagsError>? {
        let completed = expectation(description: "completed")
        var captured: Result<PortableFlagsConfiguration.Precomputed, FlagsError>?
        fetcher.fetch(for: context) { result in
            captured = result
            completed.fulfill()
        }
        // The fetch completes on utility queues, which a busy machine can delay by more than a second.
        wait(for: [completed], timeout: 5)
        return captured
    }

    func testFetchReturnsDetachedConfiguration() throws {
        // Given
        let context = FlagsEvaluationContext(targetingKey: "user-1", attributes: ["plan": .string("premium")])
        let fetcher = makeFetcher(headers: ["ETag": "\"abc123\""])

        // When
        let configuration = try XCTUnwrap(fetch(fetcher, context: context)?.get())

        // Then
        XCTAssertEqual(configuration.response, String(decoding: Self.body, as: UTF8.self))
        XCTAssertEqual(configuration.context, ["targetingKey": .string("user-1"), "plan": .string("premium")])
        XCTAssertEqual(try XCTUnwrap(configuration.fetchedAt), 1_700_000_000_250, accuracy: 0.5)
        XCTAssertEqual(configuration.etag, "\"abc123\"")
        XCTAssertEqual(configuration.assignments.flags, FlagAssignmentsResponse.mockAny().flags)
    }

    func testFetchedConfigurationIsTheSameAfterASaveAndLoad() throws {
        // Given
        let context = FlagsEvaluationContext(targetingKey: "user-1", attributes: ["plan": .string("premium"), "age": .int(30)])
        let configuration = try XCTUnwrap(fetch(makeFetcher(headers: ["ETag": "v1"]), context: context)?.get())

        // When
        let saved = try PortableFlagsConfiguration(precomputed: configuration).toString()
        let loaded = try XCTUnwrap(PortableFlagsConfiguration.fromString(saved).precomputed)

        // Then
        XCTAssertEqual(loaded.response, configuration.response)
        XCTAssertEqual(loaded.context, configuration.context)
        XCTAssertEqual(loaded.fetchedAt, configuration.fetchedAt)
        XCTAssertEqual(loaded.etag, configuration.etag)
        XCTAssertEqual(loaded.assignments, configuration.assignments)
    }

    func testFetchReadsErrorRecordsAndDependenciesLikeASavedString() throws {
        // Given: a body with dependency evaluations, a valid and an invalid error record, and an assignment with the reason
        // ERROR, which belongs in `flagEvaluationErrors`. FlagsClient's own parser ignores all of them.
        func flag(_ extra: [String: Any] = [:]) -> [String: Any] {
            var flag: [String: Any] = [
                "allocationKey": "allocation", "variationKey": "on", "variationType": "boolean",
                "variationValue": true, "reason": "TARGETING_MATCH", "doLog": true,
            ]
            flag.merge(extra) { _, new in new }
            return flag
        }
        let attributes: [String: Any] = [
            "createdAt": "2026-01-01T00:00:00Z",
            "flags": [
                "root": flag([
                    "dependencyEvaluations": [
                        ["flagKey": "parent", "isPresentInAssignment": true],
                        ["flagKey": "missing", "reason": "ERROR", "errorCode": "FLAG_NOT_FOUND"],
                    ],
                ]),
                "parent": flag(),
                "error-reason": flag(["reason": "ERROR"]),
            ],
            "flagEvaluationErrors": [
                "failed": [
                    "reason": "ERROR", "errorCode": "GENERAL", "errorMessage": "Could not evaluate",
                    "dependencyEvaluations": [["flagKey": "parent", "isPresentInAssignment": false]],
                ],
                "invalid": ["reason": "ERROR"],
            ],
        ]
        let body = try JSONSerialization.data(withJSONObject: ["data": ["attributes": attributes]], options: .sortedKeys)
        let context = FlagsEvaluationContext(targetingKey: "user-1")

        // When
        let fetched = try XCTUnwrap(fetch(makeFetcher(body: body), context: context)?.get())
        let wire = try JSONSerialization.data(
            withJSONObject: ["version": 1, "precomputed": ["response": String(decoding: body, as: UTF8.self)]],
            options: .sortedKeys
        )
        let decoded = try XCTUnwrap(PortableFlagsConfiguration.fromString(String(decoding: wire, as: UTF8.self)).precomputed)

        // Then: the fetch reads the body with the codec's parser, so it keeps what a decoded string keeps.
        XCTAssertEqual(fetched.evaluationErrors, [Data("failed".utf8): .init(errorCode: "GENERAL", errorMessage: "Could not evaluate")])
        XCTAssertEqual(fetched.dependencyEvaluations, [
            Data("root".utf8): [
                .evaluated(flagKey: "parent", isPresentInAssignment: true), .failed(flagKey: "missing", errorCode: "FLAG_NOT_FOUND", errorMessage: nil),
            ],
            Data("failed".utf8): [.evaluated(flagKey: "parent", isPresentInAssignment: false)],
        ])
        XCTAssertEqual(Set(fetched.assignments.flags.keys), ["root", "parent"])
        XCTAssertEqual(fetched.assignments.failedFlags, [
            "error-reason": PortableFlagsConfiguration.invalidFlagMessage,
            "invalid": PortableFlagsConfiguration.invalidEvaluationErrorMessage,
        ])
        XCTAssertEqual(fetched.evaluationErrors, decoded.evaluationErrors)
        XCTAssertEqual(fetched.dependencyEvaluations, decoded.dependencyEvaluations)
        XCTAssertEqual(fetched.assignments, decoded.assignments)
    }

    func testFetchSendsTheContextAsFlagsClientDoes() throws {
        // One request format for both paths: typed values. The server converts them for each condition, so `30` and
        // `"30"` give the same flags, and the server reads `-0` as `"-0"`, where `JSON.stringify` writes `"0"`.
        let context = FlagsEvaluationContext(
            targetingKey: "user-1",
            attributes: [
                "plan": .string("pro"), "age": .double(30), "count": .int(9_007_199_254_740_993),
                "beta": .bool(true), "nothing": .null, "prefs": .dictionary(["theme": .string("dark")]),
            ]
        )
        var body: Data?
        let fetcher = makeFetcher(onRequest: { body = $0.httpBody })

        // When
        _ = fetch(fetcher, context: context)

        // Then
        let flagsClientRequest = try URLRequest.flagAssignmentsRequest(
            url: XCTUnwrap(URL(string: "https://example.com/precompute-assignments")),
            evaluationContext: context,
            context: .mockAny(),
            customHeaders: nil,
            flagSelection: nil
        )
        func subject(of data: Data?) throws -> NSDictionary? {
            let document = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(data)) as? [String: Any])
            return ((document["data"] as? [String: Any])?["attributes"] as? [String: Any])?["subject"] as? NSDictionary
        }
        XCTAssertEqual(try subject(of: body), try subject(of: flagsClientRequest.httpBody))
        let attributes = try XCTUnwrap(subject(of: body)?["targeting_attributes"] as? [String: Any])
        XCTAssertEqual(attributes["age"] as? Double, 30)
        XCTAssertEqual(attributes["beta"] as? Bool, true)
        XCTAssertEqual(attributes["plan"] as? String, "pro")
        XCTAssertEqual(attributes["prefs"] as? String, #"{"theme":"dark"}"#, "A nested value is its JSON text")
        XCTAssertNil(attributes["targetingKey"], "The targeting key is sent as `targeting_key` only")
    }

    func testFetchRejectsABodyThatIsNotAPortableConfiguration() {
        // The network parser accepts a body without `createdAt`, but a saved string needs it, as in the browser.
        let result = fetch(makeFetcher(body: .mockAnyFlagAssignmentsResponse()))

        guard case .failure(.invalidResponse) = result else {
            return XCTFail("Expected invalidResponse, got \(String(describing: result))")
        }
    }

    func testMalformedFlagFailsOnlyThatFlagAsInTheBrowser() throws {
        // Given: a valid flag, a flag with a value of the wrong type, and a flag without most fields.
        let valid: [String: Any] = [
            "allocationKey": "allocation", "variationKey": "on", "variationType": "boolean",
            "variationValue": true, "reason": "TARGETING_MATCH", "doLog": true,
        ]
        var wrongType = valid
        wrongType["variationValue"] = "not-a-boolean"
        let attributes: [String: Any] = [
            "createdAt": "2026-01-01T00:00:00Z",
            "flags": ["valid": valid, "wrong-type": wrongType, "missing-fields": ["variationType": "boolean"]],
        ]
        let body = try JSONSerialization.data(withJSONObject: ["data": ["attributes": attributes]])
        // FlagsClient's parser rejects the whole body for one malformed flag.
        XCTAssertThrowsError(try JSONDecoder().decode(FlagAssignmentsResponse.self, from: body))

        // When
        let fetched = try XCTUnwrap(fetch(makeFetcher(body: body))?.get())

        // Then: as in the browser and in a saved string, only the malformed flags fail.
        XCTAssertEqual(Array(fetched.assignments.flags.keys), ["valid"])
        XCTAssertEqual(fetched.assignments.failedFlags, [
            "wrong-type": PortableFlagsConfiguration.invalidFlagMessage,
            "missing-fields": PortableFlagsConfiguration.invalidFlagMessage,
        ])
    }

    func testFetchKeepsNilEtagWhenHeaderIsAbsentOrEmpty() throws {
        for headers in [nil, ["ETag": ""]] as [[String: String]?] {
            // When
            let configuration = try XCTUnwrap(fetch(makeFetcher(headers: headers))?.get())

            // Then
            XCTAssertNil(configuration.etag, "headers: \(String(describing: headers))")
        }
    }

    func testFetchSendsTheAssignmentTokenButKeepsItOutOfTheConfiguration() throws {
        // Given
        var capturedRequest: URLRequest?
        let context = FlagsEvaluationContext(
            targetingKey: "user-1",
            attributes: ["plan": .string("premium"), "dd_assignment_token": .string("header.payload.signature")]
        )
        let fetcher = makeFetcher(onRequest: { capturedRequest = $0 })

        // When
        let configuration = try XCTUnwrap(fetch(fetcher, context: context)?.get())

        // Then
        XCTAssertEqual(capturedRequest?.value(forHTTPHeaderField: "DD-Assignment-Token"), "header.payload.signature")
        XCTAssertNil(configuration.context?["dd_assignment_token"])
        XCTAssertEqual(configuration.context?["plan"], .string("premium"))
    }

    func testFetchRejectsMalformedOptOutWithoutARequest() {
        // Given
        var requestCount = 0
        let fetcher = makeFetcher(mode: .immediate, onRequest: { _ in requestCount += 1 })
        let context = FlagsEvaluationContext(
            targetingKey: "user-1",
            attributes: ["dd_experimentation_opt_out_at": .int(1)]
        )

        // When
        let result = fetch(fetcher, context: context)

        // Then
        guard case .failure(.invalidContext) = result else {
            return XCTFail("Expected invalidContext, got \(String(describing: result))")
        }
        XCTAssertEqual(requestCount, 0)
    }

    func testFetchRejectsAContextThatNoSavedEntryCouldMatchWithoutARequest() {
        // A NaN or an infinite number never equals itself, and the saved context replaces a custom `targetingKey`
        // attribute with the targeting key. `FlagsClient` still sends such values, a non-finite number as `null`.
        let unmatchable: [[String: AnyValue]] = [
            ["score": .double(.nan)], ["score": .double(.infinity)], ["list": .array([.double(-.infinity)])],
            ["prefs": .dictionary(["ratio": .double(.nan)])], ["targetingKey": .string("other-user")],
        ]
        for attributes in unmatchable {
            // Given
            var requestCount = 0
            let fetcher = makeFetcher(onRequest: { _ in requestCount += 1 })

            // When
            let result = fetch(fetcher, context: FlagsEvaluationContext(targetingKey: "user-1", attributes: attributes))

            // Then
            guard case .failure(.invalidContext) = result else {
                return XCTFail("Expected invalidContext for \(attributes), got \(String(describing: result))")
            }
            XCTAssertEqual(requestCount, 0, "\(attributes)")
        }

        var requestCount = 0
        let result = fetch(
            makeFetcher(onRequest: { _ in requestCount += 1 }),
            context: FlagsEvaluationContext(targetingKey: "user-1", attributes: ["score": .double(1.5), "list": .array([.double(-0.0)])])
        )
        guard case .success = result else {
            return XCTFail("Expected a configuration, got \(String(describing: result))")
        }
        XCTAssertEqual(requestCount, 1)
    }

    func testFetchRejectsAContextTooDeepToSaveWithoutARequest() {
        // The saved string can hold 97 levels in a context value, below the 3 levels of the envelope, the entry and the context.
        func nested(_ depth: Int) -> AnyValue { (1..<depth).reduce(AnyValue.array([])) { inner, _ in .array([inner]) } }
        for (depth, valid) in [(97, true), (98, false)] {
            // Given
            var requestCount = 0
            let fetcher = makeFetcher(onRequest: { _ in requestCount += 1 })
            let context = FlagsEvaluationContext(targetingKey: "user-1", attributes: ["list": nested(depth)])

            // When
            let result = fetch(fetcher, context: context)

            // Then
            if valid {
                guard case .success(let fetched) = result else {
                    return XCTFail("Expected a configuration, got \(String(describing: result))")
                }
                let wire = try? PortableFlagsConfiguration(precomputed: fetched).toString()
                XCTAssertNotNil(wire.flatMap { PortableFlagsConfiguration.fromString($0).precomputed })
            } else {
                guard case .failure(.invalidContext) = result else {
                    return XCTFail("Expected invalidContext, got \(String(describing: result))")
                }
            }
            XCTAssertEqual(requestCount, valid ? 1 : 0, "\(depth)")
        }
    }

    func testFetchSendsInitializationThenContextChangeDiagnostics() throws {
        // Given
        var bodies: [[String: Any]] = []
        let fetcher = makeFetcher(onRequest: { request in
            if let body = request.httpBody,
               let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
                bodies.append(json)
            }
        })

        // When
        _ = fetch(fetcher)
        _ = fetch(fetcher)

        // Then
        XCTAssertEqual(bodies.count, 2)
        let diagnostics = bodies.map { $0["diagnostics"] as? [String: Any] }
        let fetches = diagnostics.map { $0?["fetch"] as? [String: Any] }
        XCTAssertEqual(fetches[0]?["sequence"] as? Int, 1)
        XCTAssertEqual(fetches[0]?["trigger"] as? String, "initialization")
        XCTAssertEqual(fetches[1]?["sequence"] as? Int, 2)
        XCTAssertEqual(fetches[1]?["trigger"] as? String, "context_change")
        let instanceIDs = diagnostics.map { ($0?["sdk"] as? [String: Any])?["instance_id"] as? String }
        XCTAssertNotNil(instanceIDs[0])
        XCTAssertEqual(instanceIDs[0], instanceIDs[1])
    }

    func testFetchPropagatesNetworkErrors() {
        // Given
        let fetcher = PrecomputedConfigurationFetcher(
            fetcher: FlagAssignmentsFetcher(
                customEndpoint: nil,
                customHeaders: nil,
                flagSelection: nil,
                featureScope: featureScope,
                fetch: { _, completion in completion(.failure(URLError(.notConnectedToInternet))) }
            ),
            dateProvider: DateProviderMock(now: now)
        )

        // When
        let result = fetch(fetcher)

        // Then
        guard case .failure(.networkError) = result else {
            return XCTFail("Expected networkError, got \(String(describing: result))")
        }
    }

    func testFetchRejectsAnUndecodableBody() {
        // When
        let result = fetch(makeFetcher(body: Data("not json".utf8)))

        // Then
        guard case .failure(.invalidResponse) = result else {
            return XCTFail("Expected invalidResponse, got \(String(describing: result))")
        }
    }

    func testFetchCompletesWhenTheCallerReleasesTheFetcherBeforeTheContextArrives() throws {
        // Given: a one-shot caller that keeps no reference to the fetcher, and an SDK context that arrives later.
        let scope = DeferredContextScope()
        var requestCount = 0
        var fetcher: PrecomputedConfigurationFetcher? = PrecomputedConfigurationFetcher(
            fetcher: FlagAssignmentsFetcher(
                customEndpoint: nil,
                customHeaders: nil,
                flagSelection: nil,
                featureScope: scope,
                fetch: { _, completion in
                    requestCount += 1
                    // swiftlint:disable:next force_unwrapping
                    let response = HTTPURLResponse(url: .mockAny(), statusCode: 200, httpVersion: nil, headerFields: nil)!
                    completion(.success((Self.body, response)))
                }
            ),
            dateProvider: DateProviderMock(now: now)
        )
        let completed = expectation(description: "completed")
        var result: Result<PortableFlagsConfiguration.Precomputed, FlagsError>?
        fetcher?.fetch(for: .mockAny()) { captured in
            result = captured
            completed.fulfill()
        }

        // When
        fetcher = nil
        scope.completeContext()

        // Then: as in `fetch(_:context:)`, allow for utility queues that a busy machine delays.
        wait(for: [completed], timeout: 5)
        XCTAssertEqual(requestCount, 1)
        XCTAssertNoThrow(try XCTUnwrap(result).get())
    }

    func testFetchForwardsTheOptOutPolicyAndChecksTheAcknowledgement() throws {
        // The fetch sends the requested opt-out mode, accepts a response that acknowledges the same cutoff, and rejects
        // one that acknowledges another cutoff.
        let cutoff = "2026-10-21T12:00:00Z"
        let context = FlagsEvaluationContext(targetingKey: "user-1", attributes: ["dd_experimentation_opt_out_at": .string(cutoff)])
        for (acknowledged, accepted) in [(cutoff, true), ("2026-10-22T12:00:00Z", false)] {
            // Given
            let attributes: [String: Any] = [
                "createdAt": "2026-01-01T00:00:00Z", "flags": [String: Any](),
                "evaluation_options": ["experimentation_opt_out_mode": "future_experiments_only", "dd_experimentation_opt_out_at": acknowledged],
            ]
            let body = try JSONSerialization.data(withJSONObject: ["data": ["attributes": attributes]])
            var request: URLRequest?
            let fetcher = makeFetcher(mode: .futureExperimentsOnly, body: body, onRequest: { request = $0 })

            // When
            let result = fetch(fetcher, context: context)

            // Then
            let document = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request?.httpBody)) as? [String: Any])
            let options = ((document["data"] as? [String: Any])?["attributes"] as? [String: Any])?["evaluation_options"] as? [String: Any]
            XCTAssertEqual(options?["experimentation_opt_out_mode"] as? String, "future_experiments_only")
            switch result {
            case .success?: XCTAssertTrue(accepted, acknowledged)
            case .failure(.invalidResponse)?: XCTAssertFalse(accepted, acknowledged)
            default: XCTFail("Unexpected result \(String(describing: result))")
            }
        }
    }

    func testFetchChecksTheOptOutAcknowledgementAsTheBrowserDoes() throws {
        // The browser's `acknowledgesExperimentationOptOut`, which accepts more responses than FlagsClient's check.
        let cutoff = "2026-10-19T12:00:00Z"
        let optedOut = FlagsEvaluationContext(targetingKey: "user-1", attributes: ["dd_experimentation_opt_out_at": .string(cutoff)])
        let cases: [(FlagsClient.ExperimentationOptOutMode, Any?, Bool)] = [
            // Opt-out disabled: only an acknowledged opt-out is rejected. FlagsClient also rejects a cutoff or another mode.
            (.disabled, nil, true),
            (.disabled, ["experimentation_opt_out_mode": "unknown"], true),
            (.disabled, ["dd_experimentation_opt_out_at": cutoff], true),
            (.disabled, "not an object", true),
            (.disabled, ["experimentation_opt_out": true], false),
            (.disabled, ["experimentation_opt_out_mode": "immediate"], false),
            (.disabled, ["experimentation_opt_out_mode": "future_experiments_only"], false),
            // Immediate: only the literal `true`, with no mode or the immediate mode. The cutoff is not read.
            (.immediate, ["experimentation_opt_out": true], true),
            (.immediate, ["experimentation_opt_out": true, "experimentation_opt_out_mode": "immediate"], true),
            (.immediate, ["experimentation_opt_out": true, "dd_experimentation_opt_out_at": "2000-01-01T00:00:00Z"], true),
            // The browser's "rejects acknowledgement %j" cases.
            (.immediate, nil, false),
            (.immediate, ["experimentation_opt_out": false], false),
            (.immediate, ["experimentation_opt_out": "true"], false),
            (.immediate, ["experimentation_opt_out": 1], false),
            (.immediate, ["experimentation_opt_out": NSNull()], false),
        ]
        for (mode, acknowledgement, accepted) in cases {
            // Given
            var attributes: [String: Any] = ["createdAt": "2026-01-01T00:00:00Z", "flags": [String: Any]()]
            attributes["evaluation_options"] = acknowledgement
            let body = try JSONSerialization.data(withJSONObject: ["data": ["attributes": attributes]])
            var request: URLRequest?
            let fetcher = makeFetcher(mode: mode, body: body, onRequest: { request = $0 })
            let label = "\(mode) \(String(describing: acknowledgement))"

            // When
            let result = fetch(fetcher, context: optedOut)

            // Then: an opted-out context sends its mode, as in the browser.
            let document = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request?.httpBody)) as? [String: Any], label)
            let options = ((document["data"] as? [String: Any])?["attributes"] as? [String: Any])?["evaluation_options"] as? [String: Any]
            XCTAssertEqual(options?["experimentation_opt_out_mode"] as? String, mode == .immediate ? "immediate" : nil, label)
            switch result {
            case .success?: XCTAssertTrue(accepted, label)
            case .failure(.invalidResponse)?: XCTAssertFalse(accepted, label)
            default: XCTFail("Unexpected result \(String(describing: result)), \(label)")
            }
        }
    }

    func testFetchRejectsInvalidOptOutInputWithoutARequestAsTheBrowserDoes() {
        // The browser's "rejects invalid opt-out input %j before fetching or evaluation" cases, in both opt-out modes.
        let invalid: [AnyValue] = [
            .null, .bool(true), .bool(false), .int(42), .dictionary([:]), .array([]),
            .string(""), .string("garbage"), .string("2026-01-01 00:00:00Z"),
        ]
        for mode in [FlagsClient.ExperimentationOptOutMode.immediate, .futureExperimentsOnly] {
            for value in invalid {
                // Given
                var requestCount = 0
                let fetcher = makeFetcher(mode: mode, onRequest: { _ in requestCount += 1 })
                let context = FlagsEvaluationContext(targetingKey: "user-1", attributes: ["dd_experimentation_opt_out_at": value])

                // When
                let result = fetch(fetcher, context: context)

                // Then
                guard case .failure(.invalidContext) = result else {
                    XCTFail("Expected invalidContext, got \(String(describing: result)), \(mode) \(value)")
                    continue
                }
                XCTAssertEqual(requestCount, 0, "\(mode) \(value)")
            }
        }
    }

    // MARK: - SPI

    func testTheSPIFetchesWithTheFetcherOfTheFlagsFeature() throws {
        // Given
        let core = FeatureRegistrationCoreMock()
        var request: URLRequest?
        let fetcher = FlagAssignmentsFetcher(customEndpoint: nil, customHeaders: nil, flagSelection: nil, featureScope: featureScope) { sent, completion in
            request = sent
            // swiftlint:disable:next force_unwrapping
            let response = HTTPURLResponse(url: .mockAny(), statusCode: 200, httpVersion: nil, headerFields: nil)!
            completion(.success((Self.body, response)))
        }
        try core.register(feature: FlagsFeature(configuration: .init(), featureScope: featureScope, core: core, flagAssignmentsFetcher: fetcher))
        let context = FlagsEvaluationContext(targetingKey: "user-1", attributes: ["dd_experimentation_opt_out_at": .string("2026-01-01T00:00:00Z")])

        // When
        let completed = expectation(description: "completed")
        var captured: Result<PortableFlagsConfiguration, FlagsError>?
        Flags.fetchPrecomputedConfiguration(for: context, experimentationOptOutMode: .immediate, in: core) { result in
            captured = result
            completed.fulfill()
        }
        wait(for: [completed], timeout: 5)

        // Then: the request carries the opt-out mode, and the response that does not acknowledge it is rejected.
        let body = try XCTUnwrap(request?.httpBody.map { String(decoding: $0, as: UTF8.self) })
        XCTAssertTrue(body.contains("evaluation_options"), body)
        guard case .failure(.invalidResponse) = captured else {
            return XCTFail("Expected invalidResponse, got \(String(describing: captured))")
        }
    }

    func testTheSPIReturnsAConfigurationWithThePrecomputedEntry() throws {
        // Given
        let core = FeatureRegistrationCoreMock()
        let fetcher = FlagAssignmentsFetcher(customEndpoint: nil, customHeaders: nil, flagSelection: nil, featureScope: featureScope) { _, completion in
            // swiftlint:disable:next force_unwrapping
            let response = HTTPURLResponse(url: .mockAny(), statusCode: 200, httpVersion: nil, headerFields: nil)!
            completion(.success((Self.body, response)))
        }
        try core.register(feature: FlagsFeature(configuration: .init(), featureScope: featureScope, core: core, flagAssignmentsFetcher: fetcher))

        // When
        let completed = expectation(description: "completed")
        var captured: Result<PortableFlagsConfiguration, FlagsError>?
        Flags.fetchPrecomputedConfiguration(for: FlagsEvaluationContext(targetingKey: "user-1"), in: core) { result in
            captured = result
            completed.fulfill()
        }
        wait(for: [completed], timeout: 5)

        // Then
        let configuration = try XCTUnwrap(captured?.get())
        XCTAssertEqual(configuration.precomputed?.response, String(decoding: Self.body, as: UTF8.self))
        XCTAssertEqual(configuration.precomputed?.context, ["targetingKey": .string("user-1")])
        XCTAssertNil(configuration.rules)
    }

    func testTheSPIFailsBeforeFlagsIsEnabled() {
        let completed = expectation(description: "completed")
        Flags.fetchPrecomputedConfiguration(for: .mockAny(), in: FeatureRegistrationCoreMock()) { result in
            guard case .failure(.clientNotInitialized) = result else {
                return XCTFail("Expected clientNotInitialized, got \(result)")
            }
            completed.fulfill()
        }
        wait(for: [completed], timeout: 5)
    }
}

/// A feature scope that delivers the SDK context only when the test calls `completeContext()`.
private final class DeferredContextScope: FeatureScope, @unchecked Sendable {
    let dataStore: any DataStore = NOPDataStore()
    let telemetry: any Telemetry = NOPTelemetry()
    private var contextCallback: ((DatadogContext) -> Void)?

    func context(_ block: @escaping (DatadogContext) -> Void) { contextCallback = block }
    func completeContext() {
        contextCallback?(.mockAny())
        contextCallback = nil
    }
    func eventWriteContext(bypassConsent: Bool, _ block: @escaping (DatadogContext, Writer) -> Void) { }
    func send(message: FeatureMessage, else fallback: @escaping () -> Void) { fallback() }
    func set<Context>(context: @escaping () -> Context?) where Context: AdditionalContext { }
    func set(anonymousId: String?) { }
}
