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

/// The browser's `fetchRulesConfiguration` tests, and its "rules-based GET" flag selection tests, ported.
final class RulesConfigurationFetcherTests: XCTestCase {
    /// The rules response of the browser's `rules-v1-wire.json` test data: the environment "prod", and one boolean flag,
    /// `test-flag`. It serves "on" to every subject, with the reason TARGETING_MATCH where `country` is "US", and SPLIT elsewhere.
    private static let response = """
        CgQIABAAEgRwcm9kGm0KCXRlc3QtZmxhZxJgCAAQBBoECAAoASIsCgphbGxvY2F0aW9uEAAaDBIKCgRzYWx0EAEYZCIMCgQIABBkEAAYByABKAEiJgoIZmFsbG\
        JhY2saDBIKCgRzYWx0EAEYZCIMCgQIABBkEAAYByACIgYSBAoCCAMiAgoAKgJvbioDb2ZmKgJVUyoHY291bnRyeTIEXlVTJDoJCgExCgEyCgEzSgYqBAgAEAJQAA==
        """
    // swiftlint:disable:next force_unwrapping
    private static let body = Data(base64Encoded: response)!
    private static let rulesURL = "https://ufc-client.ff-cdn.datadoghq.com/api/v2/feature-flagging/config/rules-based/client"

    private let featureScope = FeatureScopeMock(
        context: .mockWith(site: .us1, clientToken: "test-token", service: "", env: "test", source: "ios", sdkVersion: "3.6.0")
    )
    private let dateProvider = DateProviderMock(now: Date(timeIntervalSince1970: 1_700_000_000.250))
    private var logger = CoreLoggerMock()
    private var dd: DDMock<CoreLoggerMock>?
    /// The requests of every fetch of the test, in order.
    private var requests: [URLRequest] = []

    override func setUp() {
        super.setUp()
        logger = CoreLoggerMock()
        dd = DD.mockWith(logger: logger)
    }

    override func tearDown() {
        dd?.reset()
        super.tearDown()
    }

    private func makeFetcher(
        statusCode: Int = 200,
        headers: [String: String]? = nil,
        body: Data = RulesConfigurationFetcherTests.body,
        customEndpoint: URL? = nil,
        customHeaders: [String: String]? = nil,
        onRequest: @escaping (URLRequest) -> Void = { _ in }
    ) -> RulesConfigurationFetcher {
        let fetcher = FlagAssignmentsFetcher(
            customEndpoint: customEndpoint,
            customHeaders: customHeaders,
            flagSelection: nil,
            featureScope: featureScope,
            fetch: { [weak self] request, completion in
                self?.requests.append(request)
                onRequest(request)
                // swiftlint:disable:next force_unwrapping
                let response = HTTPURLResponse(url: request.url!, statusCode: statusCode, httpVersion: nil, headerFields: headers)!
                completion(.success((body, response)))
            }
        )
        return RulesConfigurationFetcher(fetcher: fetcher, dateProvider: dateProvider)
    }

    private func fetch(
        _ fetcher: RulesConfigurationFetcher,
        flagSelection: Flags.FlagSelection? = nil
    ) -> Result<PortableFlagsConfiguration, FlagsError>? {
        let completed = expectation(description: "completed")
        var captured: Result<PortableFlagsConfiguration, FlagsError>?
        fetcher.fetch(flagSelection: flagSelection) { result in
            captured = result
            completed.fulfill()
        }
        // The fetch completes on utility queues, which a busy machine can delay by more than a second.
        wait(for: [completed], timeout: 5)
        return captured
    }

    // MARK: - Request and response

    func testFetchDecodesTheResponseAndSendsTheBrowserRequest() throws {
        // Given: a clock that moves on while the request is in flight.
        let start = dateProvider.now
        let fetcher = makeFetcher(headers: ["ETag": "\"v1\""], onRequest: { [dateProvider] _ in
            dateProvider.now = start.addingTimeInterval(60)
        })

        // When
        let configuration = try XCTUnwrap(fetch(fetcher)?.get())

        // Then: the codec's rules entry, with `fetchedAt` taken before the request, as in the browser.
        let rules = try XCTUnwrap(configuration.rules)
        XCTAssertEqual(rules.configuration.environmentName, "prod")
        XCTAssertNotNil(rules.configuration.flags["test-flag"])
        XCTAssertEqual(rules.body, Self.body)
        XCTAssertEqual(rules.response, Self.body.base64EncodedString())
        XCTAssertEqual(try XCTUnwrap(rules.fetchedAt), 1_700_000_000_250, accuracy: 0.5)
        XCTAssertEqual(rules.etag, "\"v1\"")
        XCTAssertNil(configuration.precomputed)
        XCTAssertNil(configuration.rulesError)

        XCTAssertEqual(requests.count, 1)
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertNil(request.httpBody)
        XCTAssertEqual(request.url?.absoluteString, Self.rulesURL + "?dd_env=test")
        XCTAssertEqual(request.allHTTPHeaderFields, [
            "Accept": "application/protobuf",
            "DD-Client-Library-Language": "dd-sdk-ios",
            "DD-Client-Library-Version": "3.6.0",
            "dd-client-token": "test-token",
        ])
        XCTAssertTrue(logger.recordedLogs.isEmpty)
        XCTAssertTrue(featureScope.telemetryMock.messages.isEmpty)
    }

    func testFetchSendsTheSourceOfABridgeSDK() throws {
        // Given
        featureScope.contextMock = .mockWith(env: "test", source: "react-native", sdkVersion: "2.0.0")

        // When
        _ = fetch(makeFetcher())

        // Then: the values of the precomputed body's `source`, as the browser sends its `sourcePayload` in both places.
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.value(forHTTPHeaderField: "DD-Client-Library-Language"), "react-native")
        XCTAssertEqual(request.value(forHTTPHeaderField: "DD-Client-Library-Version"), "2.0.0")
    }

    func testFetchSendsTheApplicationIDAndTheServiceAsThePrecomputedRequestDoes() throws {
        // Given
        featureScope.contextMock = .mockWith(
            site: .us1,
            clientToken: "test-token",
            service: "checkout-app",
            env: "test",
            additionalContext: [RUMCoreContext.mockWith(applicationID: "test-app-id")]
        )

        // When
        _ = fetch(makeFetcher())
        _ = fetch(makeFetcher(customEndpoint: URL(string: "https://proxy.example.com/rules"), customHeaders: ["DD-SERVICE": "custom"]))

        // Then: a custom header replaces the SDK value, in any letter case.
        XCTAssertEqual(requests[0].value(forHTTPHeaderField: "dd-application-id"), "test-app-id")
        XCTAssertEqual(requests[0].value(forHTTPHeaderField: "dd-service"), "checkout-app")
        XCTAssertEqual(requests[1].value(forHTTPHeaderField: "dd-service"), "custom")
        XCTAssertEqual(requests[1].allHTTPHeaderFields?.keys.filter { $0.lowercased() == "dd-service" }.count, 1)
    }

    func testFetchUsesTheRulesHostOfEachSite() {
        let hosts: [(DatadogSite, String)] = [
            (.us1, "ufc-client.ff-cdn.datadoghq.com"),
            (.us3, "ufc-client.ff-cdn.us3.datadoghq.com"),
            (.us5, "ufc-client.ff-cdn.us5.datadoghq.com"),
            (.eu1, "ufc-client.ff-cdn.datadoghq.eu"),
            (.ap1, "ufc-client.ff-cdn.ap1.datadoghq.com"),
            (.ap2, "ufc-client.ff-cdn.ap2.datadoghq.com"),
            (.uk1, "ufc-client.ff-cdn.uk1.datadoghq.com"),
        ]
        for (site, host) in hosts {
            // Given
            featureScope.contextMock = .mockWith(site: site, env: "test")

            // When
            _ = fetch(makeFetcher())

            // Then
            XCTAssertEqual(
                requests.last?.url?.absoluteString,
                "https://\(host)/api/v2/feature-flagging/config/rules-based/client?dd_env=test",
                "\(site)"
            )
        }
    }

    func testFetchSetsDDEnvAsURLSearchParamsDoes() {
        // `url.searchParams.set('dd_env', env)` writes a space as `+`, and percent-encodes every byte but letters, digits
        // and `*-._`. It replaces the first `dd_env` of a query, and removes the others.
        let cases: [(env: String, endpoint: URL?, expected: String)] = [
            ("", nil, Self.rulesURL + "?dd_env="),
            ("my env/\u{00E9}*~-._", nil, Self.rulesURL + "?dd_env=my+env%2F%C3%A9*%7E-._"),
            ("test", URL(string: "https://proxy.example.com/rules"), "https://proxy.example.com/rules?dd_env=test"),
            (
                "test",
                URL(string: "https://proxy.example.com/rules?a=1&dd_env=old&dd_env=other&b=2"),
                "https://proxy.example.com/rules?a=1&dd_env=test&b=2"
            ),
        ]
        for (env, endpoint, expected) in cases {
            // Given
            featureScope.contextMock = .mockWith(env: env)

            // When
            _ = fetch(makeFetcher(customEndpoint: endpoint))

            // Then
            XCTAssertEqual(requests.last?.url?.absoluteString, expected, env)
        }
    }

    func testFetchMatchesDDEnvByItsDecodedNameAsURLSearchParamsDoes() {
        // `URLSearchParams` decodes a name before it compares it: `+` is a space, then percent-decoding. So `%64d_env` and
        // `dd%5Fenv` are `dd_env`, and the first of them takes the value where it is. `dd+env` is `dd env`, and
        // `%2564d_env` is `%64d_env`: they are other parameters. The other parameters keep their encoding.
        let cases: [(query: String, expected: String)] = [
            ("%64d_env=old", "dd_env=test"),
            ("a=1&dd_env=old&%64d_env=other&b=%2F%7e", "a=1&dd_env=test&b=%2F%7e"),
            ("a=1&dd%5Fenv=old&dd_env=other&b=%2F%7e", "a=1&dd_env=test&b=%2F%7e"),
            ("%64%64%5F%65%6E%76&dd_env=other", "dd_env=test"),
            ("dd+env=old&%2564d_env=old", "dd+env=old&%2564d_env=old&dd_env=test"),
        ]
        for (query, expected) in cases {
            // When
            _ = fetch(makeFetcher(customEndpoint: URL(string: "https://proxy.example.com/rules?" + query)))

            // Then
            XCTAssertEqual(requests.last?.url?.absoluteString, "https://proxy.example.com/rules?" + expected, query)
        }
    }

    func testOnlyTheCustomEndpointReceivesTheCustomHeaders() throws {
        // Given
        let customHeaders = ["X-Custom-Header": "custom-value", "DD-Assignment-Token": "secret"]

        // When
        _ = fetch(makeFetcher(customEndpoint: URL(string: "https://proxy.example.com/rules"), customHeaders: customHeaders))
        _ = fetch(makeFetcher(customHeaders: customHeaders))

        // Then: as for the precomputed request, the reserved credential header is never sent from custom headers.
        XCTAssertEqual(requests[0].url?.absoluteString, "https://proxy.example.com/rules?dd_env=test")
        XCTAssertEqual(requests[0].value(forHTTPHeaderField: "X-Custom-Header"), "custom-value")
        XCTAssertNil(requests[0].value(forHTTPHeaderField: "DD-Assignment-Token"))
        XCTAssertEqual(requests[1].url?.absoluteString, Self.rulesURL + "?dd_env=test")
        XCTAssertNil(requests[1].value(forHTTPHeaderField: "X-Custom-Header"))
    }

    func testFetchFailsWithTheBrowserMessageWhenTheStatusIsNotOK() {
        let jsonAPIError = Data(#"{"errors":[{"status":"404","detail":"Environment not found"}]}"#.utf8)
        let cases: [(status: Int, contentType: String?, body: Data, message: String)] = [
            // The `detail` of the first JSON:API error, for both JSON types.
            (404, "application/json", jsonAPIError, "Environment not found"),
            (403, "application/vnd.api+json", Data(#"{"errors":[{"detail":"Forbidden"},{"detail":"Other"}]}"#.utf8), "Forbidden"),
            // A JSON body without `errors`.
            (500, "application/json", Data(#"{"message":"Internal"}"#.utf8), "Unknown error"),
            // Another type: the status text, which `HTTPURLResponse` does not have, as HTTP/2 has none in the browser.
            (500, "text/plain", Data("Internal Server Error".utf8), "Unknown error"),
            (503, nil, Data(), "Unknown error"),
            // The browser compares the whole header value, so a parameter makes it another type.
            (404, "application/json; charset=utf-8", jsonAPIError, "Unknown error"),
            // A status that is not OK, even with a body that decodes.
            (304, nil, Self.body, "Unknown error"),
        ]
        for (status, contentType, body, detail) in cases {
            // Given
            let fetcher = makeFetcher(statusCode: status, headers: contentType.map { ["Content-Type": $0] }, body: body)

            // When
            let result = fetch(fetcher)

            // Then
            guard case .failure(.networkError(let error))? = result else {
                XCTFail("Expected networkError, got \(String(describing: result)), \(status)")
                continue
            }
            let expected = FlagsConfigurationRequestError(statusCode: status, message: "Failed to fetch flag configuration: \(detail)")
            XCTAssertEqual(error as? FlagsConfigurationRequestError, expected, "\(status) \(String(describing: contentType))")
            XCTAssertEqual(error.localizedDescription, expected.message)
        }
    }

    func testFetchFailsWhenTheBodyDoesNotDecodeAsTheBrowserDoes() throws {
        // Given: a field with fewer bytes than its length. The browser's `configurationFromRulesBinary` throws for it.
        let fetcher = makeFetcher(body: Data([0x0A, 0x04]))

        // When
        let result = fetch(fetcher)

        // Then
        guard case .failure(.invalidResponse)? = result else {
            return XCTFail("Expected invalidResponse, got \(String(describing: result))")
        }
        let error = try XCTUnwrap(featureScope.telemetryMock.messages.firstError())
        XCTAssertTrue(error.message.hasPrefix("Failed to decode the rules-based configuration response"), error.message)
    }

    func testAnEmptyBodyIsAConfigurationWithoutFlags() throws {
        // As in the browser, an empty body is the protobuf of an empty configuration.
        let configuration = try XCTUnwrap(fetch(makeFetcher(body: Data()))?.get())

        XCTAssertEqual(configuration.rules?.configuration.flags.isEmpty, true)
    }

    func testFetchKeepsNilEtagWhenTheHeaderIsAbsentOrEmpty() throws {
        for headers in [nil, ["ETag": ""]] as [[String: String]?] {
            let configuration = try XCTUnwrap(fetch(makeFetcher(headers: headers))?.get())

            XCTAssertNil(configuration.rules?.etag, "headers: \(String(describing: headers))")
        }
    }

    func testFetchPropagatesNetworkErrors() {
        // Given
        let fetcher = RulesConfigurationFetcher(
            fetcher: FlagAssignmentsFetcher(
                customEndpoint: nil,
                customHeaders: nil,
                flagSelection: nil,
                featureScope: featureScope,
                fetch: { _, completion in completion(.failure(URLError(.notConnectedToInternet))) }
            ),
            dateProvider: dateProvider
        )

        // When
        let result = fetch(fetcher)

        // Then
        guard case .failure(.networkError(let error))? = result else {
            return XCTFail("Expected networkError, got \(String(describing: result))")
        }
        XCTAssertEqual((error as? URLError)?.code, .notConnectedToInternet)
    }

    func testFetchCompletesWhenTheCallerReleasesTheFetcherBeforeTheContextArrives() throws {
        // Given: a one-shot caller that keeps no reference to the fetcher, and an SDK context that arrives later.
        let scope = DeferredContextScope()
        var requestCount = 0
        var fetcher: RulesConfigurationFetcher? = RulesConfigurationFetcher(
            fetcher: FlagAssignmentsFetcher(
                customEndpoint: nil,
                customHeaders: nil,
                flagSelection: nil,
                featureScope: scope,
                fetch: { request, completion in
                    requestCount += 1
                    // swiftlint:disable:next force_unwrapping
                    let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    completion(.success((Self.body, response)))
                }
            ),
            dateProvider: dateProvider
        )
        let completed = expectation(description: "completed")
        var result: Result<PortableFlagsConfiguration, FlagsError>?
        fetcher?.fetch { captured in
            result = captured
            completed.fulfill()
        }

        // When
        fetcher = nil
        scope.completeContext()

        // Then
        wait(for: [completed], timeout: 5)
        XCTAssertEqual(requestCount, 1)
        XCTAssertNotNil(try XCTUnwrap(result).get().rules)
    }

    func testFetchNeedsNoFlagsClientAndNoFlagsEnable() throws {
        // Given: a core where Flags is not enabled, so no `FlagsClient` can exist.
        let core = PassthroughCoreMock(context: .mockWith(site: .eu1, clientToken: "core-token", env: "prod"))
        var request: URLRequest?
        let fetcher = RulesConfigurationFetcher(
            fetcher: FlagAssignmentsFetcher(
                customEndpoint: nil,
                customHeaders: nil,
                flagSelection: nil,
                featureScope: core.scope(for: FlagsFeature.self),
                fetch: { sent, completion in
                    request = sent
                    // swiftlint:disable:next force_unwrapping
                    let response = HTTPURLResponse(url: sent.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    completion(.success((Self.body, response)))
                }
            )
        )

        // When
        let configuration = try XCTUnwrap(fetch(fetcher)?.get())

        // Then: the request uses the core's context, and nothing is registered.
        XCTAssertNotNil(configuration.rules)
        XCTAssertEqual(request?.url?.absoluteString, "https://ufc-client.ff-cdn.datadoghq.eu/api/v2/feature-flagging/config/rules-based/client?dd_env=prod")
        XCTAssertEqual(request?.value(forHTTPHeaderField: "dd-client-token"), "core-token")
        XCTAssertNil(core.get(feature: FlagsFeature.self))
    }

    func testFetchedConfigurationRoundTripsThroughAStringAndEvaluates() throws {
        // Given
        let fetched = try XCTUnwrap(fetch(makeFetcher(headers: ["ETag": "v1"]))?.get())

        // When
        let loaded = PortableFlagsConfiguration.fromString(try fetched.toString())

        // Then: the string keeps the entry, and the loaded entry evaluates on the device with no other request.
        let rules = try XCTUnwrap(loaded.rules)
        XCTAssertNil(loaded.rulesError)
        XCTAssertNil(loaded.configurationError)
        XCTAssertEqual(rules.response, fetched.rules?.response)
        XCTAssertEqual(rules.fetchedAt, fetched.rules?.fetchedAt)
        XCTAssertEqual(rules.etag, "v1")
        for (country, reason) in [("US", RulesEvaluationReason.targetingMatch), ("FR", .split)] {
            let evaluation = rules.evaluator.evaluate(
                flagKey: "test-flag",
                defaultValue: false,
                context: RulesEvaluationContext(targetingKey: "user-1", attributes: ["country": .string(country)]),
                now: Date()
            )
            XCTAssertEqual(evaluation.value, true, country)
            XCTAssertEqual(evaluation.variant, "on", country)
            XCTAssertEqual(evaluation.reason, reason, country)
            XCTAssertNil(evaluation.error, country)
        }
        XCTAssertEqual(requests.count, 1)
    }

    // MARK: - Flag selection (the browser's "rules-based GET" cases)

    func testFetchAppendsRepeatedSelectionParametersToTheQuery() {
        // When
        _ = fetch(makeFetcher(), flagSelection: .init(tags: ["team:web", "beta"], keyPatterns: ["checkout", "ffe-*"]))

        // Then: in canonical order, after `dd_env`.
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(
            requests.first?.url?.absoluteString,
            Self.rulesURL + "?dd_env=test&selected_flag_tags=beta&selected_flag_tags=team%3Aweb"
                + "&selected_flag_key_patterns=checkout&selected_flag_key_patterns=ffe-%2A"
        )
        XCTAssertTrue(logger.errorMessages.isEmpty)
    }

    func testFetchPercentEncodesSelectionValuesAsTheBrowserDoes() {
        let cases = [
            ("ffe-*", "ffe-%2A"),
            ("a b", "a%20b"),
            ("(x)!", "%28x%29%21"),
            ("it's", "it%27s"),
            ("~a-b_c.d", "~a-b_c.d"),
            ("\u{00E9}", "%C3%A9"),
        ]
        for (value, encoded) in cases {
            // When
            _ = fetch(makeFetcher(), flagSelection: .init(keyPatterns: [value]))

            // Then
            XCTAssertEqual(requests.last?.url?.absoluteString, Self.rulesURL + "?dd_env=test&selected_flag_key_patterns=\(encoded)", value)
        }
    }

    func testFetchLeavesTheRequestUnchangedWithoutASelection() {
        for selection in [nil, Flags.FlagSelection(tags: []), Flags.FlagSelection(tags: [" "], keyPatterns: [""])] {
            // When
            _ = fetch(makeFetcher(), flagSelection: selection)

            // Then
            XCTAssertEqual(requests.last?.url?.absoluteString, Self.rulesURL + "?dd_env=test", "\(String(describing: selection))")
        }
        XCTAssertTrue(logger.recordedLogs.isEmpty)
        XCTAssertTrue(featureScope.telemetryMock.messages.isEmpty)
    }

    func testFetchDropsAnOverLimitSelectionAndLoadsTheFullConfiguration() throws {
        // When
        let result = fetch(makeFetcher(), flagSelection: .init(tags: [String(repeating: "t", count: 201)]))

        // Then
        XCTAssertNotNil(try XCTUnwrap(result).get().rules)
        XCTAssertEqual(requests.first?.url?.absoluteString, Self.rulesURL + "?dd_env=test")
        XCTAssertEqual(
            logger.errorMessages,
            ["`flagSelection` was not sent (invalid_tag: each tag is at most 200 UTF-8 bytes). Loading the full flag configuration."]
        )
        let debug = try XCTUnwrap(featureScope.telemetryMock.messages.firstDebug())
        XCTAssertEqual(debug.message, "Flag selection dropped")
        XCTAssertEqual(debug.attributes?.count, 1)
        XCTAssertEqual(debug.attributes?["reason"] as? String, "invalid_tag")
    }

    func testFetchSendsOneRequestWithoutTheSelectionWhenTheURLWouldExceed8192Bytes() throws {
        // Given
        let keyPatterns = (0..<31).map { "\($0)".padding(toLength: 200, withPad: "*", startingAt: 0) }

        // When
        let result = fetch(makeFetcher(), flagSelection: .init(keyPatterns: keyPatterns))

        // Then
        XCTAssertNotNil(try XCTUnwrap(result).get().rules)
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(requests.first?.url?.absoluteString, Self.rulesURL + "?dd_env=test")
        XCTAssertEqual(
            logger.errorMessages,
            ["`flagSelection` was not sent (too_many_values: the request URL is at most 8192 bytes). Loading the full flag configuration."]
        )
        let telemetry = featureScope.telemetryMock.messages
        XCTAssertEqual(telemetry.count, 1)
        let debug = try XCTUnwrap(telemetry.firstDebug())
        XCTAssertEqual(debug.message, "Flag selection dropped")
        XCTAssertEqual(debug.attributes?["reason"] as? String, "too_many_values")
        XCTAssertFalse(featureScope.telemetryMock.description.contains(keyPatterns[0]))
    }

    func testFetchSendsTheSelectionWhenTheURLIsExactly8192Bytes() {
        // Given: the browser's computation of a selection that makes the URL exactly 8,192 bytes long.
        let keyPatterns = (0..<31).map { "\($0)".padding(toLength: 200, withPad: "k", startingAt: 0) }
        let patternsLength = keyPatterns.reduce(0) { $0 + "&selected_flag_key_patterns=".count + $1.count }
        let tagRoom = 8_192 - (Self.rulesURL + "?dd_env=test").count - patternsLength
        let tagCount = (tagRoom + 199) / 200
        let tagValueBytes = tagRoom - tagCount * "&selected_flag_tags=".count
        let tags = (0..<tagCount).map { index in
            "\(index)".padding(toLength: tagValueBytes / tagCount + (index < tagValueBytes % tagCount ? 1 : 0), withPad: "t", startingAt: 0)
        }

        // When
        _ = fetch(makeFetcher(), flagSelection: .init(tags: tags, keyPatterns: keyPatterns))

        // Then
        XCTAssertEqual(requests.first?.url?.absoluteString.utf8.count, 8_192)
        XCTAssertTrue(logger.errorMessages.isEmpty)
    }

    func testFetchReportsASelectionIgnoredByTheServerAndKeepsTheFullConfiguration() throws {
        // When
        let result = fetch(makeFetcher(headers: ["DD-Flag-Selection-Ignored": "too_many_values"]), flagSelection: .init(tags: ["beta"]))

        // Then
        XCTAssertNotNil(try XCTUnwrap(result).get().rules)
        XCTAssertEqual(
            logger.errorMessages,
            ["`flagSelection` was ignored by the server (too_many_values). Loaded the full flag configuration."]
        )
        let telemetry = featureScope.telemetryMock.messages
        XCTAssertEqual(telemetry.count, 1)
        let debug = try XCTUnwrap(telemetry.firstDebug())
        XCTAssertEqual(debug.message, "Flag selection ignored")
        XCTAssertEqual(debug.attributes?.count, 1)
        XCTAssertEqual(debug.attributes?["reason"] as? String, "too_many_values")
        XCTAssertFalse(featureScope.telemetryMock.description.contains("beta"))
    }

    func testFetchReportsAnIgnoredReasonThatTheServerDoesNotSendAsUnknown() throws {
        // A proxy behind a custom endpoint controls this header, so its content must not reach logs or telemetry.
        _ = fetch(makeFetcher(headers: ["DD-Flag-Selection-Ignored": "token=secret"]), flagSelection: .init(tags: ["beta"]))

        XCTAssertEqual(logger.errorMessages, ["`flagSelection` was ignored by the server (unknown). Loaded the full flag configuration."])
        XCTAssertEqual(try XCTUnwrap(featureScope.telemetryMock.messages.firstDebug()).attributes?["reason"] as? String, "unknown")
    }

    func testFetchDoesNotReportAnIgnoredSelectionWhenTheBodyDoesNotDecode() {
        // As for `FlagsClient`, an ignored selection is reported only once the configuration is accepted.
        let result = fetch(
            makeFetcher(headers: ["DD-Flag-Selection-Ignored": "too_many_values"], body: Data([0x0A, 0x04])),
            flagSelection: .init(tags: ["beta"])
        )

        guard case .failure(.invalidResponse)? = result else {
            return XCTFail("Expected invalidResponse, got \(String(describing: result))")
        }
        XCTAssertTrue(logger.errorMessages.isEmpty)
        XCTAssertNil(featureScope.telemetryMock.messages.firstDebug())
    }

    func testFetchDoesNotReadTheIgnoredHeaderWhenNoSelectionWasSent() {
        // When: no selection, and a selection that is dropped because the URL would be too long.
        _ = fetch(makeFetcher(headers: ["DD-Flag-Selection-Ignored": "too_many_values"]))
        let tooLong = (0..<31).map { "\($0)".padding(toLength: 200, withPad: "*", startingAt: 0) }
        _ = fetch(makeFetcher(headers: ["DD-Flag-Selection-Ignored": "too_many_values"]), flagSelection: .init(keyPatterns: tooLong))

        // Then: only the dropped selection is reported.
        XCTAssertEqual(logger.errorMessages.count, 1)
        XCTAssertFalse(logger.errorMessages.contains { $0.contains("ignored") })
        XCTAssertFalse(featureScope.telemetryMock.messages.contains { $0.asDebug?.message == "Flag selection ignored" })
    }

    func testFetchReportsADroppedSelectionOnEveryCall() throws {
        // Given
        let fetcher = makeFetcher()
        let selection = Flags.FlagSelection(tags: [String(repeating: "t", count: 201)])

        // When
        _ = fetch(fetcher, flagSelection: selection)
        _ = fetch(fetcher, flagSelection: selection)

        // Then
        XCTAssertEqual(logger.errorMessages.count, 2)
        let debugs = featureScope.telemetryMock.messages.compactMap { $0.asDebug }
        XCTAssertEqual(debugs.count, 2)
        XCTAssertEqual(debugs.last?.message, "Flag selection dropped")
        XCTAssertEqual(debugs.last?.attributes?["reason"] as? String, "invalid_tag")
    }

    // MARK: - SPI

    func testTheSPIFetchesWithTheFetcherOfTheFlagsFeature() throws {
        // Given
        let core = FeatureRegistrationCoreMock()
        let fetcher = FlagAssignmentsFetcher(customEndpoint: nil, customHeaders: nil, flagSelection: nil, featureScope: featureScope) { request, completion in
            // swiftlint:disable:next force_unwrapping
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["ETag": "\"v1\""])!
            completion(.success((Self.body, response)))
        }
        try core.register(feature: FlagsFeature(configuration: .init(), featureScope: featureScope, core: core, flagAssignmentsFetcher: fetcher))

        // When
        let completed = expectation(description: "completed")
        var captured: Result<PortableFlagsConfiguration, FlagsError>?
        Flags.fetchRulesConfiguration(in: core) { result in
            captured = result
            completed.fulfill()
        }
        wait(for: [completed], timeout: 5)

        // Then
        let configuration = try XCTUnwrap(captured?.get())
        XCTAssertEqual(configuration.rules?.response, Self.response)
        XCTAssertEqual(configuration.rules?.etag, "\"v1\"")
        XCTAssertNil(configuration.precomputed)
    }

    func testTheSPIFailsBeforeFlagsIsEnabled() {
        let completed = expectation(description: "completed")
        Flags.fetchRulesConfiguration(in: FeatureRegistrationCoreMock()) { result in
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
