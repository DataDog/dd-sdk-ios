/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
import CryptoKit
import TestUtilities
import DatadogInternal

@_spi(Internal)
@testable import DatadogFlags

extension FlagsError {
    /// The reason of `responseSigningFailed(reason:)`, or `nil` for another error.
    var responseSigningFailureReason: Flags.ResponseSigningFailureReason? {
        guard case .responseSigningFailed(let reason) = self else {
            return nil
        }
        return reason
    }
}

extension Flags.Configuration {
    /// Response signing is internal in this SDK version, so tests set it after the public initializer.
    init(customFlagsEndpoint: URL?, experimentalResponseSigning: Flags.ResponseSigningConfiguration) {
        self.init(customFlagsEndpoint: customFlagsEndpoint)
        self.experimentalResponseSigning = experimentalResponseSigning
    }
}

private typealias Transport = (URLRequest, @escaping (Result<(Data, HTTPURLResponse), Error>) -> Void) -> Void

private let signingTestEndpoint = URL(string: "https://flags.example.test/precompute-assignments")!
private let stagingEndpoint = URL(string: "https://preview.ff-cdn.datad0g.com/precompute-assignments")!

private func signingReason<T>(_ result: Result<T, FlagsError>?) -> Flags.ResponseSigningFailureReason? {
    guard case .failure(let error)? = result else {
        return nil
    }
    return error.responseSigningFailureReason
}

/// Response signing in the flags fetch and the repository: the rules of this change only. The shared corpus runs
/// every response case through the full verify path (`FlagsResponseSigningCorpusTests`), and the rules of each
/// verifier have their own tests (`FlagsResponseSignatureTests`, `FlagsSigningChainVerifierTests`). The age limits
/// of `Flags.Configuration` have their tests in `FlagsRepositoryTests`.
final class FlagsResponseSigningTests: XCTestCase {
    // MARK: - Helpers

    private func makeRepository(
        _ fetcher: any FlagAssignmentsFetching,
        clock: any DateProvider = DateProviderMock(now: Date(timeIntervalSince1970: 100)),
        store: any DataStore = DataStoreMock(),
        name: String = "signed",
        expireAfter: TimeInterval? = nil,
        uptime: @escaping () -> TimeInterval = FlagsMonotonicClock.now,
        experimentationOptOutMode: FlagsClient.ExperimentationOptOutMode = .disabled,
        scheduleExpirationCheck: FlagsInitializationTimeoutScheduler? = nil,
        scheduleExpiry: ((TimeInterval, @escaping () -> Void) -> Void)? = nil
    ) -> FlagsRepository {
        FlagsRepository(
            clientName: name,
            flagAssignmentsFetcher: fetcher,
            dateProvider: clock,
            featureScope: FeatureScopeMock(dataStore: store),
            flagSelection: nil,
            initializationTimeout: nil,
            expireAfter: expireAfter,
            uptime: uptime,
            experimentationOptOutMode: experimentationOptOutMode,
            scheduleExpirationCheck: scheduleExpirationCheck,
            scheduleExpiry: scheduleExpiry
        )
    }

    /// A fetcher with response signing. `roots` `nil` pins `root-a`, and `[]` uses the built-in trust of `endpoint`.
    private func signingFetcher(
        mode: Flags.ResponseSigningMode = .required,
        endpoint: URL? = signingTestEndpoint,
        roots: [Data]? = nil,
        expireVerifiedFlags: Bool = false,
        flagSelection: CanonicalFlagSelection? = nil,
        customHeaders: [String: String]? = nil,
        scope: FeatureScopeMock = FeatureScopeMock(context: .mockWith(source: "ios")),
        clock: any DateProvider = DateProviderMock(now: Date(timeIntervalSince1970: SigningChainFixture.now)),
        floorStore: any FlagsSigningFloorStore = InMemorySigningFloorStore(),
        signingFetch: @escaping Transport = { _, _ in XCTFail("No signed request expected") },
        fetch: @escaping Transport = { _, _ in XCTFail("Signing never sends an unsigned request") }
    ) throws -> FlagAssignmentsFetcher {
        FlagAssignmentsFetcher(
            customEndpoint: endpoint,
            customHeaders: customHeaders,
            flagSelection: flagSelection,
            featureScope: scope,
            responseSigning: .init(
                mode: mode,
                trustedRootCertificates: try roots ?? [SigningChainFixture.root("root-a")],
                expireVerifiedFlags: expireVerifiedFlags
            ),
            dateProvider: clock,
            floorStore: floorStore,
            signingFetch: signingFetch,
            fetch: fetch
        )
    }

    /// Answers each request with `body`, `status`, and the headers that `headers` returns.
    private func respond(
        _ body: Data = .mockAnyFlagAssignmentsResponse(),
        status: Int = 200,
        url: URL? = nil,
        headers: @escaping (URLRequest) throws -> [String: String] = { _ in [:] }
    ) -> Transport {
        return { request, complete in
            do {
                let fields = try headers(request)
                let response = HTTPURLResponse(url: url ?? request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: fields)
                complete(.success((body, try XCTUnwrap(response))))
            } catch {
                complete(.failure(error))
            }
        }
    }

    /// Answers with `body` and a proof of `credential` for `signedBody` (by default `body`).
    private func signed(
        _ body: Data = .mockAnyFlagAssignmentsResponse(),
        by credential: String = "two-intermediates",
        for signedBody: Data? = nil
    ) throws -> Transport {
        let fixture = try SigningChainFixture.credential(credential)
        return respond(body) { try fixture.signedHeaders(request: $0, body: signedBody ?? body) }
    }

    @discardableResult
    private func fetch(
        _ fetcher: FlagAssignmentsFetcher,
        _ context: FlagsEvaluationContext = .init(targetingKey: "subject")
    ) throws -> Result<FlagAssignmentsResponse, FlagsError> {
        let done = expectation(description: "fetch")
        var result: Result<FlagAssignmentsResponse, FlagsError>?
        fetcher.flagAssignments(for: context) {
            result = $0
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
        return try XCTUnwrap(result)
    }

    @discardableResult
    private func setContext(
        _ repository: FlagsRepository,
        _ context: FlagsEvaluationContext = .init(targetingKey: "subject")
    ) throws -> Result<Void, FlagsError> {
        let done = expectation(description: "context")
        var result: Result<Void, FlagsError>?
        repository.setEvaluationContext(context) {
            result = $0
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
        return try XCTUnwrap(result)
    }

    private func signingEvents(_ scope: FeatureScopeMock) -> [(id: String, attributes: [String: String])] {
        scope.telemetryMock.messages.compactMap { message in
            guard case let .debug(id, text, attributes) = message, text == "flags.response_signing" else {
                return nil
            }
            return (id, (attributes ?? [:]).mapValues { "\($0)" })
        }
    }

    private func eventIDs(_ scope: FeatureScopeMock) -> [String] { signingEvents(scope).map(\.id) }

    private func waitForAnEvent(_ scope: FeatureScopeMock) {
        wait(for: [expectation(for: NSPredicate { _, _ in !self.signingEvents(scope).isEmpty }, evaluatedWith: nil)], timeout: 2)
    }

    private func makeVerifier(
        mode: Flags.ResponseSigningMode = .required,
        store: any FlagsSigningFloorStore = MinimumNotBeforeStoreMock(),
        buildFloor: UInt64 = 0,
        uptime: @escaping () -> TimeInterval = FlagsMonotonicClock.now
    ) throws -> FlagsResponseVerifier {
        FlagsResponseVerifier(
            configuration: .init(mode: mode, trustedRootCertificates: [try SigningChainFixture.root("root-a")], buildFloor: buildFloor),
            floorStore: store,
            uptime: uptime
        )
    }

    private func preparedRequest(_ verifier: FlagsResponseVerifier) throws -> URLRequest {
        var request = URLRequest(url: signingTestEndpoint)
        request.httpMethod = "POST"
        request.httpBody = Data("{}".utf8)
        request.setValue("fixture-token", forHTTPHeaderField: "dd-client-token")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        return try verifier.prepare(request)
    }

    /// Verifies a response that `credential` signed at `signedAt`, at the device time `now` (by default `signedAt`).
    @discardableResult
    private func verify(
        _ verifier: FlagsResponseVerifier,
        _ credential: String = "two-intermediates",
        minimumNotBefore: UInt64? = nil,
        signedAt: TimeInterval = SigningChainFixture.now,
        at now: TimeInterval? = nil
    ) throws -> FlagsResponseVerification {
        let request = try preparedRequest(verifier)
        let body = Data.mockAnyFlagAssignmentsResponse()
        let headers = try SigningChainFixture.credential(credential)
            .signedHeaders(request: request, body: body, now: signedAt, minimumNotBefore: minimumNotBefore)
        let response = try XCTUnwrap(HTTPURLResponse(url: signingTestEndpoint, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers))
        return try verifier.verify(request: request, response: response, body: body, now: Date(timeIntervalSince1970: now ?? signedAt))
    }

    private func assertRejects(
        _ reason: FlagsSigningError,
        _ message: String = "",
        file: StaticString = #filePath,
        line: UInt = #line,
        _ body: () throws -> Void
    ) {
        XCTAssertThrowsError(try body(), message, file: file, line: line) {
            XCTAssertEqual(FlagsSigningRejection.of($0)?.reason, reason, message, file: file, line: line)
        }
    }

    private func anchorKey() throws -> String {
        SHA256.hash(data: try SigningChainFixture.root("root-a")).map { String(format: "%02x", $0) }.joined()
    }

    private func floorKey() throws -> String { FlagsResponseVerifier.leafFloorKey(try anchorKey()) }

    private func highWaterMarkKey() throws -> String { FlagsResponseVerifier.highWaterMarkKey(try anchorKey()) }

    // MARK: - Opt-in and the custom endpoint

    private func capturedRequest(
        responseSigning: Flags.ResponseSigningConfiguration?,
        endpoint: URL? = nil
    ) throws -> (request: URLRequest, response: FlagAssignmentsResponse) {
        var captured: URLRequest?
        let transport: Transport = { request, complete in
            captured = request
            complete(.success((.mockAnyFlagAssignmentsResponse(), .mockAny())))
        }
        let scope = FeatureScopeMock(context: .mockWith(source: "ios"))
        let fetcher = responseSigning.map {
            FlagAssignmentsFetcher(
                customEndpoint: endpoint,
                customHeaders: nil,
                flagSelection: nil,
                featureScope: scope,
                responseSigning: $0,
                floorStore: InMemorySigningFloorStore(),
                signingFetch: { _, _ in XCTFail("An opted-out client must not use the signing transport") },
                fetch: transport
            )
        } ?? FlagAssignmentsFetcher(customEndpoint: endpoint, customHeaders: nil, flagSelection: nil, featureScope: scope, fetch: transport)
        let response = try fetch(fetcher).get()
        return (try XCTUnwrap(captured), response)
    }

    /// The body encodes a dictionary, so compare decoded JSON instead of key order.
    private func jsonBody(_ request: URLRequest) throws -> NSDictionary {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? NSDictionary)
    }

    func testOptedOutClientSendsTodaysRequestAndHandlesResponsesAsToday() throws {
        let today = try capturedRequest(responseSigning: nil)
        for configuration in [Flags.ResponseSigningConfiguration(), .init(mode: .off)] {
            let optedOut = try capturedRequest(responseSigning: configuration)
            XCTAssertEqual(optedOut.request.url, today.request.url)
            XCTAssertEqual(optedOut.request.httpMethod, today.request.httpMethod)
            XCTAssertEqual(try jsonBody(optedOut.request), try jsonBody(today.request))
            XCTAssertEqual(optedOut.request.allHTTPHeaderFields, today.request.allHTTPHeaderFields)
            XCTAssertEqual(optedOut.response.flags, today.response.flags)
            XCTAssertNil(optedOut.response.verification)
            XCTAssertNil(optedOut.response.responseSigningCacheScope)
        }
        let headers = today.request.allHTTPHeaderFields ?? [:]
        XCTAssertNil(today.request.value(forHTTPHeaderField: "X-stream"))
        XCTAssertFalse(headers.keys.contains { $0.lowercased().hasPrefix(FlagsResponseSignature.prefix) })
        for name in ["Accept-Signature", "Content-Digest", "x-dd-feature-flags-signing"] {
            XCTAssertNil(today.request.value(forHTTPHeaderField: name), name)
        }
        // The default feature configuration installs no signing component.
        let feature = FlagsFeature(configuration: .init(), featureScope: FeatureScopeMock(), core: FeatureRegistrationCoreMock())
        XCTAssertEqual(feature.flagAssignmentsFetcher.responseSigningMode, .off)
        XCTAssertTrue(feature.messageReceiver is ExposureTrackingConsent)
    }

    /// A custom or proxy endpoint has no built-in root. It fails closed in `required`: no request, `unsupported-site`,
    /// and no flags. In `observe` it is a no-op that sends the opted-out request. On a Datadog flags endpoint, and
    /// without a custom endpoint, the feature installs the signing scope receiver.
    func testACustomEndpointFailsClosedInRequiredAndIsANoOpInObserve() throws {
        for endpoint in [
            URL(string: "https://proxy.example.test/precompute-assignments"),
            URL(string: "https://attacker-preview.ff-cdn.datad0g.com/precompute-assignments")
        ] {
            let label = endpoint?.absoluteString ?? "nil"
            do {
                let dd = DD.mockWith(logger: CoreLoggerMock())
                defer { dd.reset() }
                let required = Flags.ResponseSigningConfiguration(mode: .required)
                let feature = FlagsFeature(
                    configuration: .init(customFlagsEndpoint: endpoint, experimentalResponseSigning: required),
                    featureScope: FeatureScopeMock(),
                    core: FeatureRegistrationCoreMock()
                )
                XCTAssertEqual(feature.flagAssignmentsFetcher.responseSigningMode, .required, label)
                XCTAssertEqual(dd.logger.errorLogs.count, 1, label)
                XCTAssertTrue(dd.logger.warnLogs.isEmpty, label)
                XCTAssertTrue(try XCTUnwrap(dd.logger.errorLog?.message).contains("Remove `required`, or use `observe`"), label)
                let fetcher = FlagAssignmentsFetcher(
                    customEndpoint: endpoint,
                    customHeaders: nil,
                    flagSelection: nil,
                    featureScope: FeatureScopeMock(context: .mockWith(source: "ios")),
                    responseSigning: required.effective(customFlagsEndpoint: endpoint),
                    floorStore: InMemorySigningFloorStore(),
                    signingFetch: { _, _ in XCTFail("Required signing outside staging must not send a request") },
                    fetch: { _, _ in XCTFail("Required signing outside staging must not send a request") }
                )
                for _ in 0..<2 {
                    XCTAssertEqual(signingReason(try fetch(fetcher)), .unsupportedSite, label)
                }
                let repository = makeRepository(fetcher)
                XCTAssertEqual(signingReason(try setContext(repository)), .unsupportedSite, label)
                XCTAssertEqual(repository.state.currentState, .error, label)
                XCTAssertNil(repository.flagAssignments(), label)
                repository.flush()
            }
            let dd = DD.mockWith(logger: CoreLoggerMock())
            defer { dd.reset() }
            let observe = Flags.ResponseSigningConfiguration(mode: .observe)
            let gated = observe.effective(customFlagsEndpoint: endpoint)
            XCTAssertEqual(gated.mode, .off, label)
            XCTAssertEqual(dd.logger.warnLogs.count, 1, label)
            XCTAssertTrue(dd.logger.errorLogs.isEmpty, label)
            XCTAssertTrue(try XCTUnwrap(dd.logger.warnLog?.message).contains("flags are not verified"), label)
            let feature = FlagsFeature(
                configuration: .init(customFlagsEndpoint: endpoint, experimentalResponseSigning: observe),
                featureScope: FeatureScopeMock(),
                core: FeatureRegistrationCoreMock()
            )
            XCTAssertEqual(feature.flagAssignmentsFetcher.responseSigningMode, .off, label)
            XCTAssertTrue(feature.messageReceiver is ExposureTrackingConsent, label)
            let sent = try capturedRequest(responseSigning: gated, endpoint: endpoint).request
            let today = try capturedRequest(responseSigning: nil, endpoint: endpoint).request
            XCTAssertEqual(sent.allHTTPHeaderFields, today.allHTTPHeaderFields, label)
            XCTAssertEqual(try jsonBody(sent), try jsonBody(today), label)
        }
        // No custom endpoint: the SDK uses the Datadog flags endpoint of the site, which has a built-in root.
        let defaultEndpoint = FlagsFeature(
            configuration: .init(experimentalResponseSigning: .init(mode: .required)),
            featureScope: FeatureScopeMock(),
            core: FeatureRegistrationCoreMock()
        )
        XCTAssertEqual(defaultEndpoint.flagAssignmentsFetcher.responseSigningMode, .required)
        let staging = FlagsFeature(
            configuration: .init(customFlagsEndpoint: stagingEndpoint, experimentalResponseSigning: .init(mode: .observe)),
            featureScope: FeatureScopeMock(),
            core: FeatureRegistrationCoreMock()
        )
        XCTAssertEqual(staging.flagAssignmentsFetcher.responseSigningMode, .observe)
        let receivers = try XCTUnwrap(staging.messageReceiver as? FlagsContextReceivers)
        XCTAssertTrue(receivers.receivers.contains { $0 is FlagsSigningScopeReceiver })
        XCTAssertTrue(receivers.receivers.contains { $0 is ExposureTrackingConsent })
        // Both receivers get the context message.
        XCTAssertTrue(receivers.receive(message: .context(.mockWith(trackingConsent: .granted)), from: PassthroughCoreMock()))
    }

    func testRequiredNeedsAnExplicitAnchorAndObserveDoesNotInventOne() throws {
        var request = URLRequest(url: signingTestEndpoint)
        request.httpMethod = "POST"
        request.httpBody = Data("{}".utf8)
        request.setValue("test", forHTTPHeaderField: "dd-client-token")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        XCTAssertThrowsError(try FlagsResponseVerifier(configuration: .init(mode: .required)).prepare(request))
        let observing = FlagsResponseVerifier(configuration: .init(mode: .observe))
        let prepared = try observing.prepare(request)
        XCTAssertEqual(
            prepared.value(forHTTPHeaderField: "Content-Digest"),
            "sha-256=:" + Data(SHA256.hash(data: Data("{}".utf8))).base64EncodedString() + ":"
        )
        XCTAssertNotNil(prepared.value(forHTTPHeaderField: "Accept-Signature"))
        // An unsupported site has no pinned root, so the SDK sends no `x-dd-feature-flags-signing` hint.
        XCTAssertNil(prepared.value(forHTTPHeaderField: "x-dd-feature-flags-signing"))
        // The RFC 9421 headers replace the v1 request headers.
        for name in ["signature-version", "request-nonce", "signed-headers"] {
            XCTAssertNil(prepared.value(forHTTPHeaderField: FlagsResponseSignature.prefix + name), name)
        }
        // Each request has a new nonce.
        XCTAssertNotEqual(
            try observing.prepare(request).value(forHTTPHeaderField: "Accept-Signature"),
            prepared.value(forHTTPHeaderField: "Accept-Signature")
        )
    }

    // MARK: - The fetcher

    func testSignedRequestMapsAssignmentAuthorizationRejection() throws {
        let body = Data(#"{"errors":[{"status":"401","code":"ASSIGNMENT_AUTHORIZATION_FAILED"}]}"#.utf8)
        for mode in [Flags.ResponseSigningMode.required, .observe] {
            let fetcher = try signingFetcher(mode: mode, endpoint: stagingEndpoint, roots: [], signingFetch: respond(body, status: 401))
            guard case .failure(.assignmentAuthorizationFailed) = try fetch(fetcher) else {
                return XCTFail("\(mode)")
            }
        }
    }

    func testActualFetcherUsesEffectiveRequestAndNativeCryptoBeforeAdmission() throws {
        let fixture = try SigningChainFixture.credential("two-intermediates")
        let clock = DateProviderMock(now: Date(timeIntervalSince1970: SigningChainFixture.now))
        let scope = FeatureScopeMock()
        let body = Data.mockAnyFlagAssignmentsResponse()
        var validProof = true
        let fetcher = try signingFetcher(
            endpoint: URL(string: "https://flags.example.test/assign?dd_env=prod&x=a%2Fb"),
            customHeaders: ["dd-client-token": "effective-override"],
            scope: scope,
            clock: clock,
            signingFetch: respond(body) { request in
                XCTAssertEqual(request.value(forHTTPHeaderField: "dd-client-token"), "effective-override")
                return try validProof ? fixture.signedHeaders(request: request, body: body) : [:]
            }
        )
        XCTAssertTrue(fetcher.isVerified(try fetch(fetcher, .mockAny()).get().verification, at: clock.now))
        validProof = false
        for _ in 0..<2 {
            XCTAssertEqual(signingReason(try fetch(fetcher, .mockAny())), .missingProof)
        }
        // required reports failures only. Both failures have the same id, so RUM keeps one for each session.
        XCTAssertEqual(eventIDs(scope), Array(repeating: "flags.response_signing:required:unverified:missing-proof:missing-proof", count: 2))
    }

    /// Every mode sends no `X-stream`. A redirect fails a signed fetch, and `off` uses the ordinary transport.
    func testFetcherModesAndRedirectFailures() throws {
        for mode in [Flags.ResponseSigningMode.off, .observe, .required] {
            for redirected in [false, true] {
                var signedCalls = 0
                var ordinaryCalls = 0
                let fetcher = try signingFetcher(
                    mode: mode,
                    endpoint: nil,
                    scope: FeatureScopeMock(),
                    signingFetch: { request, complete in
                        signedCalls += 1
                        XCTAssertNil(request.value(forHTTPHeaderField: "X-stream"))
                        let url = redirected ? URL(string: "https://unexpected.example.test/")! : request.url!
                        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: [:])!
                        complete(.success((.mockAnyFlagAssignmentsResponse(), response)))
                    },
                    fetch: { request, complete in
                        ordinaryCalls += 1
                        XCTAssertNil(request.value(forHTTPHeaderField: "X-stream"))
                        XCTAssertNil(request.value(forHTTPHeaderField: FlagsResponseSignature.prefix + "signature-version"))
                        complete(.success((.mockAnyFlagAssignmentsResponse(), .mockAny())))
                    }
                )
                switch try fetch(fetcher, .mockAny()) {
                case .success(let response):
                    XCTAssertTrue(mode == .off || (mode == .observe && !redirected))
                    XCTAssertNil(response.verification)
                case .failure:
                    XCTAssertTrue(mode == .required || (mode == .observe && redirected))
                }
                XCTAssertEqual(ordinaryCalls, mode == .off ? 1 : 0)
                XCTAssertEqual(signedCalls, mode == .off ? 0 : 1)
            }
        }
    }

    func testMoreThanFourRootsFailPrepareClosedInRequiredAndUnsignedInObserve() throws {
        let roots = try Array(repeating: SigningChainFixture.root("root-a"), count: 5)
        for mode in [Flags.ResponseSigningMode.required, .observe] {
            var sent: [URLRequest] = []
            let reply = respond()
            let fetcher = try signingFetcher(mode: mode, roots: roots, signingFetch: { request, complete in
                sent.append(request)
                reply(request, complete)
            })
            switch (mode, try fetch(fetcher)) {
            case (.required, .failure(let error)) where error.responseSigningFailureReason == .invalidCertificate:
                XCTAssertTrue(sent.isEmpty)
            case (.observe, .success(let response)):
                XCTAssertNil(response.verification)
                // observe sends the ordinary request, with no signing headers.
                XCTAssertEqual(sent.count, 1)
                XCTAssertNil(sent.first?.value(forHTTPHeaderField: FlagsResponseSignature.prefix + "request-nonce"))
            case (_, let result):
                XCTFail("\(mode): \(result)")
            }
        }
    }

    func testSigningFailureReturnsTheReasonCodeAndLogsItOnce() throws {
        for mode in [Flags.ResponseSigningMode.required, .observe] {
            let dd = DD.mockWith(logger: CoreLoggerMock())
            defer { dd.reset() }
            // Signed for a different body: the signature does not match.
            let fetcher = try signingFetcher(mode: mode, signingFetch: signed(for: Data("{}".utf8)))
            for _ in 0..<2 {
                switch (mode, try fetch(fetcher)) {
                case (.required, .failure(let error)): XCTAssertEqual(error.responseSigningFailureReason, .invalidSignature)
                case (.observe, .success(let response)): XCTAssertNil(response.verification)
                case (_, let result): XCTFail("\(mode): \(result)")
                }
            }
            let expected = "Flag response signing failed (invalid-signature): the signature does not match the request and response. The response changed in transit. Rule: response-digest."
            let logs = mode == .required ? dd.logger.errorMessages : dd.logger.warnMessages
            XCTAssertEqual(logs.filter { $0.hasPrefix("Flag response signing failed") }, [mode == .required ? expected : expected + " Flags are not verified."], "\(mode)")
        }
    }

    func testEveryReasonCodeIsKebabCaseWithALogMessageAndAPublicReason() {
        let codes: [(FlagsSigningError, Flags.ResponseSigningFailureReason, String)] = [
            (.unsupportedRequest, .unsupportedRequest, "unsupported-request"),
            (.unavailableCrypto, .unavailableCrypto, "unavailable-crypto"),
            (.missingAnchor, .missingAnchor, "missing-anchor"),
            (.missingProof, .missingProof, "missing-proof"),
            (.invalidProof, .invalidProof, "invalid-proof"),
            (.responseTooLarge, .responseTooLarge, "response-too-large"),
            (.invalidCertificate, .invalidCertificate, "invalid-certificate"),
            (.invalidSignature, .invalidSignature, "invalid-signature"),
            (.expiredProof, .expiredProof, "expired-proof"),
            (.unsupportedSite, .unsupportedSite, "unsupported-site"),
            (.revokedCertificate, .revokedCertificate, "revoked-certificate")
        ]
        for (code, publicReason, raw) in codes {
            XCTAssertEqual(code.rawValue, raw)
            XCTAssertEqual(code.publicReason, publicReason, raw)
            XCTAssertEqual(publicReason.rawValue, raw)
            XCTAssertTrue(code.logMessage.hasPrefix("Flag response signing failed (\(raw)): "), raw)
            XCTAssertTrue(code.logMessage.hasSuffix("."), raw)
        }
        XCTAssertEqual(Flags.ResponseSigningFailureReason(rawValue: "missing-proof"), .missingProof)
        XCTAssertEqual(
            FlagsSigningError.missingProof.logMessage,
            "Flag response signing failed (missing-proof): the response has no signature headers. A proxy, CDN or custom endpoint removed the signature headers, or the organization is not enrolled."
        )
    }

    // MARK: - The repository in `required` and `observe`

    func testObserveCacheRemainsBoundedAcrossContextsAndTrustScopes() throws {
        let store = SigningDataStoreSpy()
        let fetcher = SigningLifecycleFetcher(mode: .observe)
        let active = makeRepository(fetcher, store: store)
        for index in 0..<3 {
            fetcher.responseSigningCacheScope = "scope-\(index)"
            active.setEvaluationContext(FlagsEvaluationContext(targetingKey: "subject-\(index)")) { _ in }
            fetcher.completeVerified(index: index, expiry: 200)
            active.flush()
        }
        XCTAssertEqual(store.keys.count, 1)
        let restored = makeRepository(fetcher, store: store)
        XCTAssertNotNil(restored.flagAssignment(for: "flag"))
        restored.flush()
        fetcher.responseSigningCacheScope = "scope-0"
        let otherScope = makeRepository(fetcher, store: store)
        XCTAssertNil(otherScope.flagAssignment(for: "flag"))
        otherScope.flush()
        fetcher.responseSigningCacheScope = nil
        active.reset()
        active.flush()
        XCTAssertTrue(store.keys.isEmpty)
    }

    func testRequiredKeepsLatestContextWhenSignedCompletionsAreReordered() {
        let fetcher = SigningLifecycleFetcher(mode: .required)
        let repository = makeRepository(fetcher, experimentationOptOutMode: .immediate)
        defer { repository.flush() }
        repository.setEvaluationContext(FlagsEvaluationContext(targetingKey: "a")) { _ in }
        repository.setEvaluationContext(FlagsEvaluationContext(targetingKey: "b")) { _ in }
        fetcher.completeVerified(index: 1, expiry: 200)
        fetcher.completeVerified(index: 0, expiry: 200)
        XCTAssertNotNil(repository.flagAssignment(for: "flag"))
        XCTAssertEqual(repository.context?.targetingKey, "b")
    }

    func testProofCannotBeRestoredFromOrdinaryPersistence() throws {
        var data = FlagsData(flags: ["flag": .mockAnyBoolean()], context: .mockAny(), date: Date())
        data.verification = .init(scope: UUID(), verifiedAt: 1, expiresAt: 300)
        let encoded = try JSONEncoder().encode(data)
        XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains("verification"))
        XCTAssertNil(try JSONDecoder().decode(FlagsData.self, from: encoded).verification)
    }

    func testRequiredMemoryExpiresAndCannotCrossContextOrRestart() {
        let clock = DateProviderMock(now: Date(timeIntervalSince1970: 100))
        let fetcher = SigningLifecycleFetcher(mode: .required)
        let repository = makeRepository(fetcher, clock: clock)
        defer { repository.flush() }
        repository.setEvaluationContext(FlagsEvaluationContext(targetingKey: "one")) { _ in }
        fetcher.completeVerified(index: 0, expiry: 200)
        XCTAssertNotNil(repository.flagAssignment(for: "flag"))
        clock.now = Date(timeIntervalSince1970: 200)
        XCTAssertNil(repository.flagAssignment(for: "flag"))
        XCTAssertNil(repository.flagAssignments())
        clock.now = Date(timeIntervalSince1970: 150)
        repository.setEvaluationContext(FlagsEvaluationContext(targetingKey: "two")) { _ in }
        XCTAssertNil(repository.flagAssignment(for: "flag"))
        fetcher.completions[1](.failure(.invalidResponse))
        XCTAssertNil(repository.flagAssignment(for: "flag"))
        let restarted = makeRepository(fetcher, clock: clock)
        defer { restarted.flush() }
        XCTAssertNil(restarted.flagAssignment(for: "flag"))
    }

    func testRequiredSkipsDiskAndRejectsUnverifiedForeignOrExpiredProofs() {
        let store = SigningDataStoreSpy()
        let fetcher = SigningLifecycleFetcher(mode: .required)
        let repository = makeRepository(fetcher, store: store)
        defer { repository.flush() }
        XCTAssertEqual(store.reads, 0)
        let context = FlagsEvaluationContext(targetingKey: "same")
        let proofs: [FlagsResponseVerification?] = [
            nil,
            .init(scope: UUID(), verifiedAt: 90, expiresAt: 200),
            .init(scope: fetcher.scope, verifiedAt: 90, expiresAt: 100)
        ]
        for (index, proof) in proofs.enumerated() {
            repository.setEvaluationContext(context) { result in
                guard case .failure = result else {
                    return XCTFail("invalid proof admitted")
                }
            }
            var response = FlagAssignmentsResponse(flags: ["flag": .mockAnyBoolean()])
            response.verification = proof
            response.verification?.cacheScope = fetcher.responseSigningCacheScope
            response.responseSigningCacheScope = fetcher.responseSigningCacheScope
            fetcher.completions[index](.success(response))
            XCTAssertNil(repository.flagAssignment(for: "flag"))
        }
        repository.setEvaluationContext(context) { _ in }
        fetcher.completeVerified(index: 3, expiry: 200)
        XCTAssertNotNil(repository.flagAssignment(for: "flag"))
        repository.flush()
        XCTAssertEqual(store.writes, 0)
        repository.reset()
        repository.flush()
        XCTAssertEqual(store.removals, 0)
    }

    func testRequiredRejectionPersistsNothingAndRestartLoadsNoUnverifiedFlags() throws {
        let body = try JSONEncoder().encode(FlagAssignmentsResponse(flags: ["flag": .mockAnyBoolean()]))
        let tampered = try JSONEncoder().encode(FlagAssignmentsResponse(flags: ["flag": .mockAnyBoolean(), "extra": .mockAnyBoolean()]))
        let clock = DateProviderMock(now: Date(timeIntervalSince1970: SigningChainFixture.now))
        let store = SigningDataStoreSpy()
        let context = FlagsEvaluationContext(targetingKey: "same")

        // An earlier unsigned client left flags on disk under the same client name.
        let unsigned = makeRepository(
            FlagAssignmentsFetcherMock { _, completion in
                completion(.success(FlagAssignmentsResponse(flags: ["flag": .mockAnyBoolean()])))
            },
            clock: clock,
            store: store
        )
        unsigned.setEvaluationContext(context) { _ in }
        unsigned.flush()
        XCTAssertEqual(store.writes, 1)
        let seededKeys = store.keys
        let seededReads = store.reads

        // The proof signs `body`, but the edge returns other bytes.
        func requiredRepository() throws -> FlagsRepository {
            let fetcher = try signingFetcher(endpoint: nil, scope: FeatureScopeMock(dataStore: store), clock: clock, signingFetch: signed(tampered, for: body))
            return makeRepository(fetcher, clock: clock, store: store)
        }
        let repository = try requiredRepository()
        XCTAssertNotNil(signingReason(try setContext(repository, context)), "required admitted an invalid response")
        repository.flush()
        XCTAssertNil(repository.flagAssignment(for: "flag"))
        XCTAssertNil(repository.flagAssignments())
        XCTAssertEqual(store.writes, 1, "required wrote flag data after a rejection")
        XCTAssertEqual(store.keys, seededKeys)

        let restarted = try requiredRepository()
        defer { restarted.flush() }
        XCTAssertNil(restarted.flagAssignment(for: "flag"))
        XCTAssertNil(restarted.flagAssignments())
        XCTAssertEqual(store.reads - store.signingFloorReads, seededReads, "required read the unverified disk cache")
    }

    func testRequiredResetAndNewContextRejectLateVerifiedCallbacks() {
        let fetcher = SigningLifecycleFetcher(mode: .required)
        let repository = makeRepository(fetcher)
        defer { repository.flush() }
        repository.setEvaluationContext(.init(targetingKey: "old")) { _ in }
        repository.setEvaluationContext(.init(targetingKey: "new")) { _ in }
        fetcher.completeVerified(index: 0, expiry: 200)
        XCTAssertNil(repository.flagAssignment(for: "flag"))
        repository.reset()
        fetcher.completeVerified(index: 1, expiry: 200)
        XCTAssertNil(repository.flagAssignment(for: "flag"))
    }

    func testObservePersistenceHasFreshScopedNamespaceAndNeverReadsLegacy() throws {
        let store = DataStoreMock()
        let context = FlagsEvaluationContext(targetingKey: "same")
        let legacy = try JSONEncoder().encode(FlagsData(flags: ["legacy": .mockAnyBoolean()], context: context, date: Date(timeIntervalSince1970: 100)))
        store.setValue(legacy, forKey: "signed", version: dataStoreDefaultKeyVersion)
        let fetcher = SigningLifecycleFetcher(mode: .observe)
        let repository = makeRepository(fetcher, store: store)
        defer { repository.flush() }
        XCTAssertNil(repository.flagAssignment(for: "legacy"))
        repository.setEvaluationContext(context) { _ in }
        fetcher.completeVerified(index: 0, expiry: 200)
        repository.flush()
        XCTAssertNotNil(store.value(forKey: FlagsResponseVerifier.cacheKey(clientName: "signed")))
        XCTAssertEqual(store.value(forKey: "signed")?.data(), legacy)
        let same = makeRepository(fetcher, store: store)
        defer { same.flush() }
        XCTAssertNotNil(same.flagAssignment(for: "flag"))
        fetcher.responseSigningCacheScope = "scope-b"
        XCTAssertNil(repository.flagAssignment(for: "flag"))
        let changed = makeRepository(fetcher, store: store)
        defer { changed.flush() }
        XCTAssertNil(changed.flagAssignment(for: "flag"))
        changed.reset()
        XCTAssertEqual(store.value(forKey: "signed")?.data(), legacy)
    }

    func testSigningScopeChangeRejectsLateSuccessAndFallback() {
        for mode in [Flags.ResponseSigningMode.observe, .required] {
            let fetcher = SigningLifecycleFetcher(mode: mode)
            let repository = makeRepository(fetcher)
            defer { repository.flush() }
            let context = FlagsEvaluationContext(targetingKey: "same")
            repository.setEvaluationContext(context) { _ in }
            fetcher.completeVerified(index: 0, expiry: 200)
            repository.setEvaluationContext(context) { _ in }
            var late = FlagAssignmentsResponse(flags: ["late": .mockAnyBoolean()])
            late.responseSigningCacheScope = "scope-a"
            late.verification = .init(scope: fetcher.scope, verifiedAt: 100, expiresAt: 200, cacheScope: "scope-a")
            fetcher.responseSigningCacheScope = "scope-b"
            XCTAssertNil(repository.flagAssignment(for: "flag"))
            fetcher.completions[1](.success(late))
            XCTAssertNil(repository.flagAssignment(for: "late"))
            XCTAssertNil(repository.flagAssignment(for: "flag"))
        }
    }

    func testObservePreservesVerifiedFallbackAfterUnverifiedRefresh() {
        let fetcher = SigningLifecycleFetcher(mode: .observe)
        let repository = makeRepository(fetcher)
        defer { repository.flush() }
        let context = FlagsEvaluationContext(targetingKey: "same")
        repository.setEvaluationContext(context) { _ in }
        fetcher.completeVerified(index: 0, expiry: 200)
        repository.setEvaluationContext(context) { _ in }
        var unverified = FlagAssignmentsResponse(flags: [:])
        unverified.responseSigningCacheScope = fetcher.responseSigningCacheScope
        fetcher.completions[1](.success(unverified))
        XCTAssertNil(repository.flagAssignment(for: "flag"))
        repository.setEvaluationContext(context) { _ in }
        fetcher.completions[2](.failure(.invalidResponse))
        XCTAssertNotNil(repository.flagAssignment(for: "flag"))
    }

    // MARK: - Feature lifetime

    func testFeatureLifetimeReleaseInvalidatesRetainedCachePendingCallbackAndFutureRequests() throws {
        let body = try JSONEncoder().encode(FlagAssignmentsResponse(flags: ["flag": .mockAnyBoolean()]))
        for mode in [Flags.ResponseSigningMode.observe, .required] {
            let clock = DateProviderMock(now: Date(timeIntervalSince1970: SigningChainFixture.now))
            let started = expectation(description: "second response waiting")
            var calls = 0
            var pending: (() -> Void)?
            let reply = try signed(body)
            let fetcher = try signingFetcher(mode: mode, endpoint: nil, scope: FeatureScopeMock(), clock: clock, signingFetch: { request, complete in
                calls += 1
                guard calls > 1 else {
                    return reply(request, complete)
                }
                pending = { reply(request, complete) }
                started.fulfill()
            })
            var lifetime: FlagsSigningLifetime? = FlagsSigningLifetime(fetcher: fetcher)
            let repository = makeRepository(fetcher, clock: clock, name: "retained")
            defer { repository.flush() }
            let context = FlagsEvaluationContext(targetingKey: "same")
            if case .failure(let error) = try setContext(repository, context) {
                XCTFail("\(error)")
            }
            XCTAssertNotNil(repository.flagAssignment(for: "flag"))
            let stopped = expectation(description: "late completion rejected")
            repository.setEvaluationContext(context) { result in
                guard case .failure(.clientNotInitialized) = result else {
                    XCTFail("stopped feature admitted a pending response")
                    return stopped.fulfill()
                }
                stopped.fulfill()
            }
            wait(for: [started], timeout: 2)
            XCTAssertNotNil(lifetime)
            lifetime = nil
            XCTAssertNil(fetcher.responseSigningCacheScope)
            XCTAssertNil(repository.flagAssignment(for: "flag"))
            XCTAssertNil(repository.flagAssignments())
            XCTAssertNil(fetcher.updateResponseSigningCacheScope(.mockWith(clientToken: "late", env: "late")))
            try XCTUnwrap(pending)()
            wait(for: [stopped], timeout: 2)
            XCTAssertNil(repository.flagAssignment(for: "flag"))
            guard case .failure(.clientNotInitialized) = try setContext(repository, context) else {
                return XCTFail("stopped feature started a new request")
            }
            XCTAssertEqual(calls, 2)
        }
    }

    /// The lifetime invalidates the signing session only. A fetcher with signing off has no session to invalidate.
    func testFeatureLifetimeInvalidatesOnlyTheSigningSession() throws {
        let fetcher = FlagAssignmentsFetcher(
            customEndpoint: stagingEndpoint,
            customHeaders: nil,
            flagSelection: nil,
            featureScope: FeatureScopeMock(),
            responseSigning: .init(mode: .required)
        )
        XCTAssertNotNil(fetcher.responseSigningSession)
        var lifetime: FlagsSigningLifetime? = FlagsSigningLifetime(fetcher: fetcher)
        XCTAssertNotNil(lifetime)
        XCTAssertFalse(fetcher.hasInvalidatedSigningSession)
        lifetime = nil
        XCTAssertTrue(fetcher.hasInvalidatedSigningSession)

        let off = FlagAssignmentsFetcher(
            customEndpoint: nil,
            customHeaders: nil,
            flagSelection: nil,
            featureScope: FeatureScopeMock(),
            fetch: { _, complete in complete(.success((.mockAnyFlagAssignmentsResponse(), .mockAny()))) }
        )
        XCTAssertNil(off.responseSigningSession, "Signing off has no signing session")
        off.invalidateResponseSigningLifetime()
        if case .failure(let error) = try fetch(off, .mockAny()) {
            XCTFail("\(error)")
        }
    }

    // MARK: - The signing scope

    func testSigningScopeSeparatesEveryIdentityAndConfigurationInput() {
        var request = URLRequest(url: URL(string: "https://example.test/assign?dd_env=prod")!)
        request.setValue("token-a", forHTTPHeaderField: "dd-client-token")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        func scope(
            _ value: URLRequest,
            environment: String = "prod",
            configuration: Flags.ResponseSigningConfiguration = .init(mode: .observe, trustedRootCertificates: [Data([1])])
        ) -> String {
            FlagsResponseVerifier(configuration: configuration).cacheScope(request: value, environment: environment, customHeaderNames: ["x-custom"])
        }
        let original = scope(request)
        XCTAssertNotEqual(original, scope(request, environment: "staging"))
        for (header, value) in [("dd-client-token", "token-b"), ("authorization", "Bearer test"), ("x-custom", "new")] {
            var changed = request
            changed.setValue(value, forHTTPHeaderField: header)
            XCTAssertNotEqual(original, scope(changed), header)
        }
        // RUM can start, stop or change during a session, so the application ID is not in the scope.
        var withApplicationID = request
        withApplicationID.setValue("app-b", forHTTPHeaderField: "dd-application-id")
        XCTAssertEqual(original, scope(withApplicationID))
        var changed = request
        changed.url = URL(string: "https://other.example.test/assign?dd_env=prod")!
        XCTAssertNotEqual(original, scope(changed))
        XCTAssertNotEqual(original, scope(request, configuration: .init(mode: .required, trustedRootCertificates: [Data([1])])))
        XCTAssertNotEqual(original, scope(request, configuration: .init(mode: .observe, trustedRootCertificates: [Data([2])])))
    }

    func testSigningCacheScopeIncludesFlagSelection() throws {
        let context = DatadogContext.mockWith(clientToken: "token", env: "staging")
        func scope(_ selection: CanonicalFlagSelection?) throws -> String? {
            try signingFetcher(mode: .observe, endpoint: nil, roots: [], flagSelection: selection, scope: FeatureScopeMock())
                .updateResponseSigningCacheScope(context)
        }
        let unselected = try XCTUnwrap(scope(nil))
        let selected = try XCTUnwrap(scope(CanonicalFlagSelection(tags: ["mobile"], keyPatterns: [])))
        XCTAssertNotEqual(unselected, selected)
        XCTAssertNotEqual(selected, try scope(CanonicalFlagSelection(tags: ["web"], keyPatterns: [])))
    }

    /// The core context messages update the signing scope before the next request. RUM can start, stop or change
    /// during a session, so it never changes the scope.
    func testSigningScopeFollowsTheCoreContextButNotRUM() throws {
        let fetcher = try signingFetcher(mode: .observe, endpoint: nil, roots: [], scope: FeatureScopeMock())
        let receiver = FlagsSigningScopeReceiver(fetcher: fetcher)
        func context(env: String = "staging", rum: RUMCoreContext? = nil) -> DatadogContext {
            .mockWith(clientToken: "token", env: env, source: "ios", additionalContext: rum.map { [$0] } ?? [])
        }
        XCTAssertTrue(receiver.receive(message: .context(context()), from: PassthroughCoreMock()))
        let original = try XCTUnwrap(fetcher.responseSigningCacheScope)
        let changes: [(name: String, context: DatadogContext, changesTheScope: Bool)] = [
            ("RUM starts after init", context(rum: .mockWith(applicationID: "app-a", sessionID: UUID())), false),
            ("the RUM session changes", context(rum: .mockWith(applicationID: "app-a", sessionID: UUID())), false),
            ("the RUM application ID changes", context(rum: .mockWith(applicationID: "app-b", sessionID: UUID())), false),
            ("RUM stops", context(), false),
            ("the env changes", context(env: "prod"), true),
            ("the env changes back", context(), false)
        ]
        for change in changes {
            XCTAssertTrue(receiver.receive(message: .context(change.context), from: PassthroughCoreMock()), change.name)
            XCTAssertEqual(fetcher.responseSigningCacheScope != original, change.changesTheScope, change.name)
        }
        // With no input change, the update returns the same scope.
        XCTAssertEqual(fetcher.updateResponseSigningCacheScope(context(rum: .mockWith(applicationID: "app-a"))), original)
    }

    func testRUMApplicationIDChangeDuringAFetchKeepsTheVerifiedResponse() throws {
        func context(_ applicationID: String) -> DatadogContext {
            .mockWith(clientToken: "token", env: "staging", source: "ios", additionalContext: [RUMCoreContext.mockWith(applicationID: applicationID)])
        }
        let clock = DateProviderMock(now: Date(timeIntervalSince1970: SigningChainFixture.now))
        let reply = try signed()
        var fetcher: FlagAssignmentsFetcher?
        fetcher = try signingFetcher(scope: FeatureScopeMock(context: context("app-a")), clock: clock, signingFetch: { request, complete in
            // The transcript still binds the application ID of this request.
            XCTAssertEqual(request.value(forHTTPHeaderField: "dd-application-id"), "app-a")
            // The RUM application ID changes while the request is in flight.
            fetcher?.updateResponseSigningCacheScope(context("app-b"))
            reply(request, complete)
        })
        let response = try fetch(try XCTUnwrap(fetcher)).get()
        XCTAssertEqual(response.responseSigningCacheScope, fetcher?.responseSigningCacheScope)
        XCTAssertEqual(fetcher?.isVerified(response.verification, at: clock.now), true)
    }

    // MARK: - Proof expiry (`expireVerifiedFlags`)

    /// The time rules of `FlagsResponseVerification.isValid` and the stale age of each mode. One row for each rule.
    func testProofValidityAndStaleAge() throws {
        let scope = UUID()
        func proof(_ verifiedAt: TimeInterval, _ expiresAt: TimeInterval, monotonic: (baseline: TimeInterval, uptime: TimeInterval)? = nil) -> FlagsResponseVerification {
            var proof = FlagsResponseVerification(scope: scope, verifiedAt: verifiedAt, expiresAt: expiresAt)
            proof.monotonicBaseline = monotonic?.baseline
            proof.verifiedUptime = monotonic?.uptime ?? 0
            return proof
        }
        struct Row {
            let name: String
            let proof: FlagsResponseVerification
            let at: TimeInterval
            var uptime: TimeInterval = 0
            var staleAge: TimeInterval = 0
            var otherScope = false
            let valid: Bool
        }
        let wallClock = proof(100, 200)
        let monotonic = proof(100, 200, monotonic: (100, 1_000))
        let stepBack = proof(1_000, 1_300, monotonic: (1_000, 50))
        let lateVerification = proof(1_290, 1_300, monotonic: (1_290, 50))
        let rows = [
            Row(name: "at expires-at the proof is not fresh", proof: wallClock, at: 200, valid: false),
            Row(name: "a stale age keeps an expired proof", proof: wallClock, at: 200, staleAge: .infinity, valid: true),
            Row(name: "another scope never", proof: wallClock, at: 200, staleAge: .infinity, otherScope: true, valid: false),
            Row(name: "a 30 s step back keeps the proof fresh", proof: wallClock, at: 70, valid: true),
            Row(name: "a larger step back is expiry", proof: wallClock, at: 69, valid: false),
            Row(name: "a larger step back keeps a stale proof", proof: wallClock, at: 69, staleAge: .infinity, valid: true),
            Row(name: "40 s into a stale age of 50 s", proof: monotonic, at: 240, uptime: 1_140, staleAge: 50, valid: true),
            Row(name: "a wall clock step back does not extend the stale age", proof: monotonic, at: 100, uptime: 1_160, staleAge: 50, valid: false),
            Row(name: "a wall clock step forward ends the stale age", proof: monotonic, at: 250, uptime: 1_100, staleAge: 50, valid: false),
            Row(name: "a stale age of 0 trusts a fresh proof only", proof: monotonic, at: 201, uptime: 1_101, valid: false),
            Row(name: "no stale limit", proof: monotonic, at: 201, uptime: 1_101, staleAge: .infinity, valid: true),
            Row(name: "no stale limit, another scope", proof: monotonic, at: 201, uptime: 1_101, staleAge: .infinity, otherScope: true, valid: false),
            Row(name: "before 300 monotonic seconds", proof: stepBack, at: 1_270, uptime: 340, valid: true),
            Row(name: "301 monotonic seconds and a 21 s wall step back", proof: stepBack, at: 1_280, uptime: 351, valid: false),
            Row(name: "301 monotonic seconds with no stale limit", proof: stepBack, at: 1_280, uptime: 351, staleAge: .infinity, valid: true),
            Row(name: "no monotonic start: the wall clock decides", proof: proof(1_000, 1_300), at: 1_280, uptime: 351, valid: true),
            Row(name: "the baseline keeps the age at verification", proof: lateVerification, at: 1_290, uptime: 70, valid: false),
            Row(name: "a later step back does not restore the proof", proof: lateVerification, at: 1_280, uptime: 90, valid: false),
            Row(name: "a later larger step back does not restore the proof", proof: lateVerification, at: 1_265, uptime: 100, valid: false)
        ]
        for row in rows {
            let valid = row.proof.isValid(
                at: Date(timeIntervalSince1970: row.at),
                scope: row.otherScope ? UUID() : scope,
                staleAge: row.staleAge,
                uptime: row.uptime
            )
            XCTAssertEqual(valid, row.valid, row.name)
        }
        XCTAssertEqual(stepBack.effectiveTime(at: Date(timeIntervalSince1970: 1_280), uptime: 351), 1_301)
        XCTAssertEqual(lateVerification.effectiveTime(at: Date(timeIntervalSince1970: 1_290), uptime: 70), 1_310)

        // `required` keeps the expired verified flags with no limit, unless `expireVerifiedFlags` is set. The stale age
        // of `Flags.Configuration.expireAfter` counts from the request, in every mode.
        XCTAssertFalse(Flags.ResponseSigningConfiguration(mode: .required).expireVerifiedFlags)
        let staleAges: [(Flags.ResponseSigningConfiguration, TimeInterval)] = [
            (.init(mode: .required), .infinity),
            (.init(mode: .required, expireVerifiedFlags: true), 0),
            (.init(mode: .observe), 0),
            (.init(mode: .off), 0)
        ]
        for (configuration, staleAge) in staleAges {
            XCTAssertEqual(configuration.effectiveStaleAge, staleAge, "\(configuration.mode)")
            let fetcher = FlagAssignmentsFetcher(
                customEndpoint: stagingEndpoint,
                customHeaders: nil,
                flagSelection: nil,
                featureScope: FeatureScopeMock(),
                responseSigning: configuration
            )
            XCTAssertEqual(fetcher.responseSigningStaleAge, staleAge, "\(configuration.mode)")
        }

        // The verifier records the monotonic time of the verification.
        let verified = try verify(try makeVerifier(uptime: { 77 }))
        XCTAssertEqual(verified.verifiedUptime, 77)
        XCTAssertEqual(verified.monotonicBaseline, SigningChainFixture.now)
    }

    /// A `required` repository over `SigningLifecycleFetcher` at device time 100. It records its proof timers.
    private final class ExpiryHarness {
        let fetcher = SigningLifecycleFetcher(mode: .required)
        let clock = DateProviderMock(now: Date(timeIntervalSince1970: 100))
        let store = SigningDataStoreSpy()
        let states = SigningStateRecorder()
        var timers: [(delay: TimeInterval, work: () -> Void)] = []
        var results: [Result<Void, FlagsError>] = []
        /// When set, a proof timer moves the clock to this time and fires at once.
        var fireTimersAt: TimeInterval?
        lazy var repository: FlagsRepository = makeRepository()

        init(strict: Bool) {
            fetcher.trustExpired = !strict
            repository.state.addListener(states)
        }

        func makeRepository() -> FlagsRepository {
            FlagsRepository(
                clientName: "signed",
                flagAssignmentsFetcher: fetcher,
                dateProvider: clock,
                featureScope: FeatureScopeMock(dataStore: store),
                flagSelection: nil,
                initializationTimeout: nil,
                scheduleExpiry: { [unowned self] delay, work in
                    guard let time = self.fireTimersAt else {
                        return self.timers.append((delay, work))
                    }
                    self.at(time)
                    work()
                }
            )
        }

        func set(_ key: String = "subject") {
            repository.setEvaluationContext(FlagsEvaluationContext(targetingKey: key)) { [unowned self] in self.results.append($0) }
        }

        func at(_ time: TimeInterval) { clock.now = Date(timeIntervalSince1970: time) }
        func fireTimers() { timers.forEach { $0.work() } }
        func failRefresh(index: Int) { fetcher.completions[index](.failure(.networkError(URLError(.notConnectedToInternet)))) }
        var hasFlag: Bool { repository.flagAssignment(for: "flag") != nil }
        var state: FlagsClientState { repository.state.currentState }
    }

    /// The proof of a verified response expires at `expires-at`. By default `required` keeps the last verified flags as
    /// `stale`. With `expireVerifiedFlags` (strict) the state is `error` and evaluations return defaults.
    func testRequiredProofExpiry() {
        /// A failed refresh serves the verified flags as `stale`. Then the timer or a read expires the proof.
        func afterAFailedRefresh(viaTimer: Bool) -> (name: String, run: (ExpiryHarness, Bool) -> Void) {
            ("after a failed refresh, \(viaTimer ? "the timer" : "a read") expires the stale proof", { h, strict in
                h.set()
                h.fetcher.completeVerified(index: 0, expiry: 200)
                h.set()
                h.failRefresh(index: 1)
                XCTAssertEqual(h.state, .stale)
                XCTAssertTrue(h.hasFlag)
                h.at(200)
                if viaTimer {
                    h.fireTimers()
                }
                XCTAssertEqual(h.hasFlag, !strict)
                XCTAssertEqual(h.state, strict ? .error : .stale)
                // The listener gets the error event once, and no event when the state stays stale.
                XCTAssertEqual(h.states.states.last, strict ? .error : .stale)
                XCTAssertEqual(h.states.states.filter { $0 == .error }.count, strict ? 1 : 0)
            })
        }
        let scenarios: [(name: String, run: (ExpiryHarness, Bool) -> Void)] = [
            afterAFailedRefresh(viaTimer: true),
            afterAFailedRefresh(viaTimer: false),
            ("the timer fires at expires-at, and a new verified response restores ready", { h, strict in
                h.set()
                h.fetcher.completeVerified(index: 0, expiry: 200)
                XCTAssertEqual(h.state, .ready)
                XCTAssertEqual(h.timers.map(\.delay), [100])
                h.at(200)
                h.fireTimers()
                XCTAssertEqual(h.state, strict ? .error : .stale)
                XCTAssertEqual(h.hasFlag, !strict, "The last verified flags stay in use")
                h.set()
                h.fetcher.completeVerified(index: 1, expiry: 500)
                XCTAssertEqual(h.state, .ready)
                XCTAssertTrue(h.hasFlag)
                XCTAssertEqual(h.timers.map(\.delay), [100, 300])
                // Required mode persists no flag data, so a restart starts with defaults.
                h.repository.flush()
                XCTAssertTrue(h.store.keys.isEmpty)
                let restarted = h.makeRepository()
                XCTAssertNil(restarted.flagAssignment(for: "flag"))
                restarted.flush()
            }),
            ("a read after expires-at applies the expiry without the timer", { h, strict in
                h.set()
                h.fetcher.completeVerified(index: 0, expiry: 200)
                h.at(250)
                XCTAssertEqual(h.hasFlag, !strict)
                XCTAssertEqual(h.state, strict ? .error : .stale)
            }),
            ("without expireAfter, the stale flags have no limit", { h, strict in
                h.set()
                h.fetcher.completeVerified(index: 0, expiry: 200)
                h.at(100 + 365 * 24 * 60 * 60)
                h.fireTimers()
                XCTAssertEqual(h.hasFlag, !strict)
                XCTAssertEqual(h.state, strict ? .error : .stale)
            }),
            ("the proof expires after the install and before the completion", { h, strict in
                // The timer fires first. Strict: the completion gets `expired-proof`, and the repository reports it.
                h.at(150)
                h.fireTimersAt = 200
                h.set()
                h.fetcher.completeVerified(index: 0, expiry: 200)
                XCTAssertEqual(h.results.count, 1)
                XCTAssertEqual(signingReason(h.results.last), strict ? Flags.ResponseSigningFailureReason.expiredProof : nil)
                XCTAssertEqual(h.state, strict ? .error : .stale)
                XCTAssertEqual(h.hasFlag, !strict)
                XCTAssertEqual(h.fetcher.expiredProofReports, strict ? 1 : 0)
            }),
            ("a 30 s clock step back keeps the proof fresh, a larger step is expiry, and the return restores ready", { h, strict in
                h.set()
                h.fetcher.completeVerified(index: 0, expiry: 200) // verified at 100
                h.at(70)
                XCTAssertTrue(h.hasFlag)
                XCTAssertEqual(h.state, .ready)
                h.at(69)
                XCTAssertEqual(h.hasFlag, !strict)
                XCTAssertEqual(h.state, strict ? .error : .stale)
                h.at(150)
                XCTAssertTrue(h.hasFlag)
                XCTAssertEqual(h.state, .ready)
            }),
            ("a failed refresh between the clock step and the return wins: the client stays stale", { h, strict in
                guard !strict else {
                    return
                }
                h.set()
                h.fetcher.completeVerified(index: 0, expiry: 200)
                h.at(69)
                XCTAssertTrue(h.hasFlag)
                XCTAssertEqual(h.state, .stale)
                h.set()
                h.failRefresh(index: 1)
                XCTAssertEqual(h.state, .stale)
                h.at(150)
                XCTAssertTrue(h.hasFlag)
                XCTAssertEqual(h.state, .stale)
            }),
            ("the proof expires while a refresh reconciles, and the pending request is kept", { h, strict in
                h.set("a")
                h.fetcher.completeVerified(index: 0, expiry: 200)
                h.set("b")
                XCTAssertEqual(h.state, .reconciling)
                h.at(200)
                h.fireTimers()
                XCTAssertEqual(h.state, strict ? .error : .stale)
                XCTAssertEqual(h.results.count, 1, "The request for `b` is kept")
                h.fetcher.completeVerified(index: 1, expiry: 500)
                XCTAssertEqual(h.state, .ready)
                XCTAssertTrue(h.hasFlag)
            })
        ]
        for strict in [false, true] {
            for scenario in scenarios {
                XCTContext.runActivity(named: "\(scenario.name), strict: \(strict)") { _ in
                    let harness = ExpiryHarness(strict: strict)
                    scenario.run(harness, strict)
                    harness.repository.flush()
                }
            }
        }
    }

    /// `Flags.Configuration.expireAfter` also ends the stale verified flags in `required`. It counts from the request.
    func testExpireAfterEndsTheStaleVerifiedFlagsInRequired() {
        let fetcher = SigningLifecycleFetcher(mode: .required)
        fetcher.trustExpired = true
        let clock = DateProviderMock(now: Date(timeIntervalSince1970: 100))
        var uptime: TimeInterval = 0
        var proofTimers: [() -> Void] = []
        var ageChecks: [(delay: TimeInterval, work: () -> Void)] = []
        let repository = makeRepository(
            fetcher,
            clock: clock,
            expireAfter: 150,
            uptime: { uptime },
            scheduleExpirationCheck: { ageChecks.append(($0, $1)); return {} },
            scheduleExpiry: { proofTimers.append($1) }
        )
        defer { repository.flush() }
        repository.setEvaluationContext(FlagsEvaluationContext(targetingKey: "subject")) { _ in }
        fetcher.completeVerified(index: 0, expiry: 200)
        XCTAssertEqual(ageChecks.map(\.delay), [150])
        clock.now = Date(timeIntervalSince1970: 200)
        uptime = 100
        proofTimers.forEach { $0() }
        XCTAssertEqual(repository.state.currentState, .stale)
        XCTAssertNotNil(repository.flagAssignment(for: "flag"))
        clock.now = Date(timeIntervalSince1970: 250)
        uptime = 150
        ageChecks[0].work()
        XCTAssertEqual(repository.state.currentState, .error)
        XCTAssertNil(repository.flagAssignment(for: "flag"))
    }

    /// The real fetcher verifies a fixture proof that expires 300 s after it was issued. Each point moves the clock of
    /// the repository past `expires-at` at another time: after the install, before the admission, or between the
    /// admission and the install, where one clock read decides. The default installs the flags as `stale`. Strict
    /// policy (`expireVerifiedFlags`) fails a response that is not installed yet with `expired-proof`.
    func testRealFetcherAppliesExpireVerifiedFlagsAtEachPointOfTheFetch() throws {
        enum Point: CaseIterable { case afterInstall, beforeAdmission, betweenAdmissionAndInstall }
        let now = SigningChainFixture.now
        for point in Point.allCases {
            for strict in [false, true] {
                let label = "\(point), strict: \(strict)"
                let clock = SteppingDateProvider(Date(timeIntervalSince1970: point == .beforeAdmission ? now + 400 : now))
                let scope = FeatureScopeMock(context: .mockWith(source: "ios"))
                var offline = false
                let reply = try signed()
                let fetcher = try signingFetcher(expireVerifiedFlags: strict, scope: scope, floorStore: MinimumNotBeforeStoreMock(), signingFetch: { request, complete in
                    guard !offline else {
                        return complete(.failure(URLError(.notConnectedToInternet)))
                    }
                    if point == .betweenAdmissionAndInstall {
                        // The next repository read is the admission check. Every later read is after `expires-at`.
                        clock.step(to: Date(timeIntervalSince1970: now + 400))
                    }
                    reply(request, complete)
                })
                var timers = 0
                let repository = makeRepository(fetcher, clock: clock, scheduleExpiry: { _, _ in timers += 1 })
                defer { repository.flush() }
                let listener = SigningStateRecorder()
                repository.state.addListener(listener)
                defer { repository.state.removeListener(listener) }
                let failed = strict && point != .afterInstall
                XCTAssertEqual(signingReason(try setContext(repository)), failed ? Flags.ResponseSigningFailureReason.expiredProof : nil, label)
                if failed {
                    XCTAssertNil(repository.flagAssignments(), label)
                    XCTAssertEqual(repository.state.currentState, .error, label)
                    // The repository decided `expired-proof`, and the fetcher reports it once.
                    waitForAnEvent(scope)
                    XCTAssertEqual(eventIDs(scope), ["flags.response_signing:required:unverified:expired-proof"], label)
                    if point == .betweenAdmissionAndInstall {
                        XCTAssertFalse(listener.states.contains(.ready) || listener.states.contains(.stale), "\(listener.states)")
                        XCTAssertEqual(timers, 0, "No proof timer for a snapshot that was not installed")
                    }
                    continue
                }
                XCTAssertTrue(eventIDs(scope).isEmpty, label)
                switch point {
                case .afterInstall:
                    let proof = try XCTUnwrap(repository.assignmentsSnapshot()?.verification, label)
                    XCTAssertEqual(repository.state.currentState, .ready, label)
                    clock.set(Date(timeIntervalSince1970: now + 300))
                    XCTAssertFalse(fetcher.isVerified(proof, at: clock.now), label)
                    XCTAssertEqual(fetcher.isTrusted(proof, at: clock.now), !strict, label)
                    XCTAssertEqual(repository.flagAssignments().map { !$0.isEmpty } ?? false, !strict, label)
                    XCTAssertEqual(repository.state.currentState, strict ? .error : .stale, label)
                case .betweenAdmissionAndInstall:
                    XCTAssertEqual(repository.state.currentState, .stale, label)
                    XCTAssertFalse(listener.states.contains(.ready), "\(listener.states)")
                    XCTAssertEqual(repository.flagAssignments(), .mockAny(), label)
                case .beforeAdmission:
                    XCTAssertEqual(repository.state.currentState, .stale, "Not ready: the proof expired before admission")
                    XCTAssertEqual(repository.flagAssignments(), .mockAny(), label)
                    // The response is the verified fallback: a failed refresh of the same context keeps serving it.
                    offline = true
                    try setContext(repository)
                    XCTAssertEqual(repository.state.currentState, .stale, label)
                    XCTAssertEqual(repository.flagAssignments(), .mockAny(), label)
                }
            }
        }
    }

    /// `expireVerifiedFlags` applies to `required` only. In `observe`, an expired proof must not make older verified
    /// flags win the failure fallback over newer unverified flags.
    func testObserveFallbackDoesNotPreferAnExpiredVerifiedResponse() throws {
        let clock = DateProviderMock(now: Date(timeIntervalSince1970: SigningChainFixture.now))
        let verified = try signed(try JSONEncoder().encode(FlagAssignmentsResponse(flags: ["old": .mockAnyBoolean()])))
        let unverified = respond(try JSONEncoder().encode(FlagAssignmentsResponse(flags: ["new": .mockAnyBoolean()])))
        var calls = 0
        let fetcher = try signingFetcher(mode: .observe, clock: clock, floorStore: MinimumNotBeforeStoreMock(), signingFetch: { request, complete in
            calls += 1
            switch calls {
            case 1: verified(request, complete)
            case 2: unverified(request, complete)
            default: complete(.failure(URLError(.notConnectedToInternet)))
            }
        })
        let repository = makeRepository(fetcher, clock: clock, name: "observe-fallback", scheduleExpiry: { _, _ in })
        defer { repository.flush() }
        for _ in 0..<3 {
            try setContext(repository)
            if calls == 2 {
                XCTAssertNotNil(repository.flagAssignment(for: "new"))
                // The fixture proof expires 300 s after it was issued.
                clock.now = Date(timeIntervalSince1970: SigningChainFixture.now + 300)
            }
        }
        XCTAssertEqual(calls, 3)
        XCTAssertEqual(repository.state.currentState, .stale)
        XCTAssertNotNil(repository.flagAssignment(for: "new"), "observe restored the expired verified flags")
        XCTAssertNil(repository.flagAssignment(for: "old"))
    }

    // MARK: - Leaf floor (minimum leaf not-before, DRAFT wire)

    /// `two-intermediates` has an older leaf than `rotated-lower-intermediate`. Both chains share the upper intermediate.
    func testLeafFloorRevokesAnOlderLeafAndSurvivesARestart() throws {
        let store = MinimumNotBeforeStoreMock()
        let verifier = try makeVerifier(store: store)
        let oldLeaf = try SigningChainFixture.credential("two-intermediates")
        let newLeaf = try SigningChainFixture.credential("rotated-lower-intermediate")
        XCTAssertEqual(oldLeaf.intermediates.last, newLeaf.intermediates.last, "The chains share the upper intermediate")
        let floor = try newLeaf.leafNotBefore()
        XCTAssertGreaterThan(floor, try oldLeaf.leafNotBefore())

        // Without a stored floor, both leaves verify.
        XCTAssertNoThrow(try verify(verifier))
        XCTAssertFalse(try verify(verifier, "rotated-lower-intermediate", minimumNotBefore: floor).ignoredMinimumNotBefore)
        XCTAssertEqual(store.values[try floorKey()], floor)
        // The old leaf is now revoked. The new leaf still verifies.
        assertRejects(.revokedCertificate) { try verify(verifier) }
        XCTAssertNoThrow(try verify(verifier, "rotated-lower-intermediate"))
        // A restart creates a new verifier with the same persisted store.
        assertRejects(.revokedCertificate) { try verify(try makeVerifier(store: store)) }
    }

    /// A covered minimum leaf not-before value raises the stored leaf floor. A value lower than the stored one, or later
    /// than the leaf of its response, changes nothing: a response never revokes its own leaf. Intermediates are
    /// never compared.
    func testMinimumLeafNotBeforeUpdatesTheLeafFloor() throws {
        let chain = try SigningChainFixture.credential("one-intermediate")
        let leaf = try chain.leafNotBefore()
        let between = try chain.oldestNotBefore() + 1
        XCTAssertLessThanOrEqual(between, leaf)
        let rows: [(name: String, values: [UInt64], stored: UInt64?, ignored: Bool)] = [
            ("the leaf not-before", [leaf], leaf, false),
            ("a lower value after a higher value", [leaf, leaf - 1], leaf, false),
            ("a value later than the leaf", [leaf + 1], nil, true),
            ("a value later than the intermediate and not later than the leaf", [between], between, false)
        ]
        for row in rows {
            let store = MinimumNotBeforeStoreMock()
            let verifier = try makeVerifier(store: store)
            var proof: FlagsResponseVerification?
            for value in row.values {
                proof = try verify(verifier, "one-intermediate", minimumNotBefore: value)
            }
            XCTAssertEqual(proof?.ignoredMinimumNotBefore, row.ignored, row.name)
            XCTAssertEqual(store.values[try floorKey()], row.stored, row.name)
            XCTAssertNoThrow(try verify(verifier, "one-intermediate"), row.name)
        }
    }

    func testRevokedChainFailsClosedInRequiredAndIsReportedInObserve() throws {
        // The floor is the newer leaf, so the older `two-intermediates` leaf is revoked.
        let floor = try SigningChainFixture.credential("rotated-lower-intermediate").leafNotBefore()
        for mode in [Flags.ResponseSigningMode.required, .observe] {
            let store = MinimumNotBeforeStoreMock()
            store.values[try floorKey()] = floor
            let scope = FeatureScopeMock(context: .mockWith(source: "ios"))
            let fetcher = try signingFetcher(mode: mode, endpoint: nil, scope: scope, floorStore: store, signingFetch: signed())
            switch (mode, try fetch(fetcher)) {
            case (.required, .failure(let error)): XCTAssertEqual(error.responseSigningFailureReason, .revokedCertificate)
            case (.observe, .success(let response)): XCTAssertNil(response.verification)
            case (_, let result): XCTFail("\(mode): \(result)")
            }
            XCTAssertTrue(eventIDs(scope).contains("flags.response_signing:\(mode):unverified:revoked-certificate"), "\(mode)")
        }
    }

    /// iOS only: a slow first read must not skip the floor in `required` mode.
    func testRequiredWaitsForASlowFloorReadAndNeverSkipsTheCheck() throws {
        let persisted = DataStoreMock()
        let floor = try SigningChainFixture.credential("rotated-lower-intermediate").leafNotBefore()
        DataStoreSigningFloorStore(dataStore: persisted).store(floor, forKey: try floorKey())
        let slow = SlowDataStore(wrapping: persisted, delay: 1)
        let required = try makeVerifier(store: DataStoreSigningFloorStore(dataStore: slow, readTimeout: 0.1))
        assertRejects(.revokedCertificate) { try verify(required) }

        // `observe` waits only for the short read timeout. The next verification uses the finished read.
        let observeStore = DataStoreSigningFloorStore(dataStore: slow, readTimeout: 0.1)
        let observe = try makeVerifier(mode: .observe, store: observeStore)
        XCTAssertNoThrow(try verify(observe))
        XCTAssertEqual(observeStore.value(forKey: try floorKey(), waitForRead: true), floor)
        XCTAssertThrowsError(try verify(observe))
    }

    // MARK: - Clock floor (build floor and high-water mark)

    func testBuildFloorRejectsALeafThatExpiredBeforeTheRelease() throws {
        let floor = FlagsResponseVerifier.buildFloor
        XCTAssertLessThanOrEqual(Double(floor), Date().timeIntervalSince1970)
        XCTAssertEqual(Flags.ResponseSigningConfiguration(mode: .required).buildFloor, floor)
        let deviceNow = Double(floor) - 86_400
        let leaf = try FlagsSigningCertificate(der: SigningChainFixture.credential("two-intermediates").leaf, role: .leaf)
        XCTAssertLessThan(leaf.notAfter, Double(floor))
        XCTAssertLessThan(SigningChainFixture.now, deviceNow)
        // The leaf is valid at the fixture clock. With the floor, the device clock cannot go back to that time.
        let withFloor = try makeVerifier(buildFloor: floor)
        assertRejects(.expiredProof) { try verify(withFloor, at: deviceNow) }
        assertRejects(.expiredProof) { try verify(withFloor) }
        XCTAssertNoThrow(try verify(try makeVerifier()))
    }

    func testHighWaterMarkRejectsAnOlderProofAfterAClockRollbackAndARestart() throws {
        let store = MinimumNotBeforeStoreMock()
        let verifier = try makeVerifier(store: store)
        let earlier = SigningChainFixture.now
        let later = earlier + 3_600
        let leaf = try FlagsSigningCertificate(der: SigningChainFixture.credential("two-intermediates").leaf, role: .leaf)
        XCTAssertLessThanOrEqual(leaf.notBefore, earlier)
        XCTAssertGreaterThan(leaf.notAfter, later + 300)
        XCTAssertNoThrow(try verify(verifier, signedAt: later))
        XCTAssertEqual(store.values[try highWaterMarkKey()], UInt64(later))
        // The device clock goes back 1 h. A proof that is valid at that time is rejected.
        for current in [verifier, try makeVerifier(store: store)] {
            assertRejects(.expiredProof) { try verify(current, signedAt: earlier) }
        }
    }

    func testHighWaterMarkMovesAtMostThirtySecondsPastTheDeviceClock() throws {
        let store = MinimumNotBeforeStoreMock()
        let verifier = try makeVerifier(store: store)
        let now = SigningChainFixture.now
        for attempt in 0..<3 {
            let proof = try verify(verifier, signedAt: now + 30, at: now)
            XCTAssertEqual(store.values[try highWaterMarkKey()], UInt64(now + 30))
            XCTAssertEqual(proof.verifiedAt, now, "verifiedAt is the device clock")
            // The baseline is the later of the effective time and `issued-at`.
            XCTAssertEqual(proof.monotonicBaseline, now + 30)
            // The mark of a response applies from the next verification.
            XCTAssertEqual(proof.timeFloor, attempt == 0 ? 0 : now + 30)
        }
    }

    // MARK: - Floor stores

    /// Every store keeps the highest value of each key, and a restart reads it.
    func testEveryFloorStoreKeepsTheHighestValueAcrossARestart() {
        let missingEntitlement = KeychainMock()
        missingEntitlement.fails = true
        missingEntitlement.failureStatus = errSecMissingEntitlement
        let rows: [(name: String, store: () -> any FlagsSigningFloorStore)] = [
            ("the file store", { [data = DataStoreMock()] in DataStoreSigningFloorStore(dataStore: data) }),
            ("the Keychain", { [keychain = KeychainMock()] in KeychainSigningFloorStore(fileStore: nil, keychain: keychain) }),
            ("no Keychain entitlement: the file store", { [data = DataStoreMock()] in
                KeychainSigningFloorStore(fileStore: DataStoreSigningFloorStore(dataStore: data), keychain: missingEntitlement)
            })
        ]
        for row in rows {
            let first = row.store()
            XCTAssertNil(row.store().value(forKey: "anchor", waitForRead: true), row.name)
            first.store(20, forKey: "anchor")
            first.store(10, forKey: "anchor")
            XCTAssertEqual(first.value(forKey: "anchor", waitForRead: true), 20, row.name)
            XCTAssertNil(first.value(forKey: "other", waitForRead: true), row.name)
            let restarted = row.store()
            XCTAssertEqual(restarted.value(forKey: "anchor", waitForRead: true), 20, row.name)
            restarted.store(15, forKey: "anchor")
            XCTAssertEqual(row.store().value(forKey: "anchor", waitForRead: true), 20, row.name)
            restarted.store(30, forKey: "anchor")
            XCTAssertEqual(row.store().value(forKey: "anchor", waitForRead: true), 30, row.name)
        }
        XCTAssertNil(DataStoreSigningFloorStore(dataStore: DataStoreMock()).value(forKey: "anchor", waitForRead: false))
    }

    func testKeychainStoreKeepsTheHighWaterMarkAcrossARestartAndIgnoresTheFileStore() throws {
        let keychain = KeychainMock()
        let caches = DataStoreMock()
        // With a Keychain entitlement, the store never reads or migrates a file value.
        DataStoreSigningFloorStore(dataStore: caches).store(42, forKey: try floorKey())
        let store = KeychainSigningFloorStore(fileStore: DataStoreSigningFloorStore(dataStore: caches), keychain: keychain)
        XCTAssertNil(store.value(forKey: try floorKey(), waitForRead: true))
        XCTAssertNil(keychain.items[try floorKey()])

        let later = SigningChainFixture.now + 3_600
        XCTAssertNoThrow(try verify(try makeVerifier(store: store), signedAt: later))
        XCTAssertEqual(keychain.items[try highWaterMarkKey()], Data(String(UInt64(later)).utf8))
        let restarted = try makeVerifier(store: KeychainSigningFloorStore(fileStore: nil, keychain: keychain))
        assertRejects(.expiredProof) { try verify(restarted) }
    }

    /// A failed Keychain write keeps the values in memory, and the response is accepted. A failed read (before the first
    /// unlock) is not cached as "no value": the next read applies the stored floor.
    func testKeychainFailuresKeepTheValuesInMemory() throws {
        let failing = KeychainMock()
        failing.fails = true
        let store = KeychainSigningFloorStore(fileStore: nil, keychain: failing)
        XCTAssertNil(store.value(forKey: try floorKey(), waitForRead: true))
        let verifier = try makeVerifier(store: store)
        XCTAssertNoThrow(try verify(verifier, signedAt: SigningChainFixture.now + 3_600))
        XCTAssertTrue(failing.items.isEmpty)
        assertRejects(.expiredProof) { try verify(verifier) }

        let locked = KeychainMock()
        locked.items[try floorKey()] = Data("42".utf8)
        locked.failingReads = 1
        let unlocking = KeychainSigningFloorStore(fileStore: nil, keychain: locked)
        XCTAssertNil(unlocking.value(forKey: try floorKey(), waitForRead: true))
        XCTAssertEqual(unlocking.value(forKey: try floorKey(), waitForRead: true), 42)
        // The value in memory stays a lower bound while reads fail.
        unlocking.store(50, forKey: try highWaterMarkKey())
        locked.failingReads = 1
        XCTAssertEqual(unlocking.value(forKey: try highWaterMarkKey(), waitForRead: true), 50)
    }

    /// Two stores of one Keychain never lower a value that the other wrote, with or without shared values (two cores).
    func testKeychainStoresNeverLowerAValueThatAnotherStoreWrote() throws {
        let key = try highWaterMarkKey()
        let keychain = KeychainMock()
        let first = KeychainSigningFloorStore(fileStore: nil, keychain: keychain)
        let second = KeychainSigningFloorStore(fileStore: nil, keychain: keychain)
        XCTAssertNil(second.value(forKey: key, waitForRead: true))
        first.store(200, forKey: key)
        // `second` read no value before. Its lower write must not replace the value of `first`.
        second.store(100, forKey: key)
        XCTAssertEqual(keychain.items[key], Data("200".utf8))
        XCTAssertEqual(KeychainSigningFloorStore(fileStore: nil, keychain: keychain).value(forKey: key, waitForRead: true), 200)
        second.store(300, forKey: key)
        XCTAssertEqual(keychain.items[key], Data("300".utf8))

        let sharedKeychain = KeychainMock()
        sharedKeychain.items[key] = Data("100".utf8)
        let shared = KeychainSigningFloorStore.SharedValues()
        let core1 = KeychainSigningFloorStore(fileStore: nil, keychain: sharedKeychain, shared: shared)
        let core2 = KeychainSigningFloorStore(fileStore: nil, keychain: sharedKeychain, shared: shared)
        XCTAssertEqual(core1.value(forKey: key, waitForRead: true), 100)
        XCTAssertEqual(core2.value(forKey: key, waitForRead: true), 100)
        core2.store(200, forKey: key)
        // `core1` read 100 before. It now uses 200, and its lower write keeps 200.
        XCTAssertEqual(core1.value(forKey: key, waitForRead: true), 200)
        core1.store(150, forKey: key)
        XCTAssertEqual(sharedKeychain.items[key], Data("200".utf8))
        XCTAssertEqual(core2.value(forKey: key, waitForRead: true), 200)
    }

    /// Without a Keychain entitlement the file is the store. A write before its slow first read finished must not
    /// replace a higher stored value.
    func testMissingEntitlementFallbackNeverLowersAnUnreadFileValue() throws {
        let keychain = KeychainMock()
        keychain.fails = true
        keychain.failureStatus = errSecMissingEntitlement
        let persisted = DataStoreMock()
        DataStoreSigningFloorStore(dataStore: persisted).store(100, forKey: try floorKey())
        let slow = SlowDataStore(wrapping: persisted, delay: 1)
        let store = KeychainSigningFloorStore(fileStore: DataStoreSigningFloorStore(dataStore: slow, readTimeout: 0.1), keychain: keychain)
        store.store(10, forKey: try floorKey())
        let restarted = KeychainSigningFloorStore(fileStore: DataStoreSigningFloorStore(dataStore: persisted), keychain: keychain)
        XCTAssertEqual(restarted.value(forKey: try floorKey(), waitForRead: true), 100)
    }

    func testSystemKeychainRoundTrip() throws {
        let keychain = SystemFlagsKeychain()
        let account = "test-round-trip"
        defer { keychain.delete(account: account) }
        do {
            try keychain.write(Data("1".utf8), account: account)
        } catch let failure as SystemFlagsKeychain.Failure where failure.status == errSecMissingEntitlement {
            throw XCTSkip("The test host has no Keychain entitlement.")
        }
        try keychain.write(Data("2".utf8), account: account)
        XCTAssertEqual(try keychain.read(account: account), Data("2".utf8))
        XCTAssertNil(try keychain.read(account: "test-absent-account"))
    }

    // MARK: - Signing telemetry (`flags.response_signing`)

    /// The `anchors` telemetry value of `telemetryFetcher`, which pins `root-a` only.
    private func rootAAnchors() throws -> String {
        try XCTUnwrap(FlagsResponseVerifier.anchorsValue(trust: .init(roots: [SigningChainFixture.root("root-a")], site: "datad0g.com")))
    }

    /// A staging fetcher that pins `root-a`. Its transport answers each request with the headers of `respond`.
    private func telemetryFetcher(
        mode: Flags.ResponseSigningMode,
        scope: FeatureScopeMock,
        body: Data = .mockAnyFlagAssignmentsResponse(),
        respond headers: @escaping (URLRequest) throws -> [String: String]
    ) throws -> FlagAssignmentsFetcher {
        try signingFetcher(mode: mode, endpoint: stagingEndpoint, scope: scope, signingFetch: respond(body, headers: headers), fetch: respond(body))
    }

    /// One event for each fetch result, with only the fields of the shared table. `observe` reports every result and
    /// `required` reports failures only. The SDK keeps no dedupe set: RUM telemetry deduplicates by id for each
    /// session, after its sampling.
    func testSigningTelemetrySendsOneEventForEachResultInEachMode() throws {
        let fixture = try SigningChainFixture.credential("two-intermediates")
        let body = Data.mockAnyFlagAssignmentsResponse()
        typealias Answer = (URLRequest) throws -> [String: String]
        let unsigned: Answer = { _ in [:] }
        let otherBody: Answer = { try fixture.signedHeaders(request: $0, body: Data("{}".utf8)) }
        let valid: Answer = { try fixture.signedHeaders(request: $0, body: body) }
        let noAlgorithm: Answer = {
            var signer = fixture.signer()
            signer.parameters = ";created=1"
            return try signer.sign($0, body: body).headers
        }
        let missingProof = "observe:unverified:missing-proof:missing-proof"
        let rows: [(mode: Flags.ResponseSigningMode, answers: [Answer], ids: [String])] = [
            (.observe, [unsigned, unsigned], [missingProof, missingProof]),
            (.observe, [otherBody, noAlgorithm, valid], [
                "observe:unverified:invalid-signature:response-digest", "observe:unverified:invalid-proof:parameter-alg", "observe:verified:"
            ]),
            (.required, [valid, unsigned], ["required:unverified:missing-proof:missing-proof"]),
            (.off, [unsigned], [])
        ]
        var attributes: [String: [String: String]] = [:]
        for row in rows {
            let scope = FeatureScopeMock(context: .mockWith(source: "ios", sdkVersion: "1.2.3"))
            var answers = row.answers
            let fetcher = try telemetryFetcher(mode: row.mode, scope: scope, body: body) { try answers.removeFirst()($0) }
            for _ in row.answers {
                try fetch(fetcher)
            }
            XCTAssertEqual(eventIDs(scope), row.ids.map { "flags.response_signing:" + $0 }, "\(row.mode)")
            for event in signingEvents(scope) {
                attributes[event.id] = event.attributes
            }
        }
        let anchors = try rootAAnchors()
        let shared = ["sdk_version": "1.2.3", "site": "datad0g.com", "anchors": anchors]
        XCTAssertEqual(
            attributes["flags.response_signing:" + missingProof],
            shared.merging(["mode": "observe", "result": "unverified", "reason": "missing-proof", "rule": "missing-proof"]) { $1 }
        )
        XCTAssertEqual(attributes["flags.response_signing:observe:unverified:invalid-proof:parameter-alg"]?["rule"], "parameter-alg")
        // A verified result also names the pinned root that validated the chain.
        XCTAssertEqual(
            attributes["flags.response_signing:observe:verified:"],
            shared.merging(["mode": "observe", "result": "verified", "anchor": String(anchors.dropFirst(2).dropLast(2))]) { $1 }
        )
    }

    /// The repository decides some `expired-proof` failures after the fetcher verified the response. The fetcher logs and
    /// reports them with the telemetry context of the request of that response.
    func testRepositoryDecidedExpiredProofIsReportedWithTheContextOfItsRequest() throws {
        let scope = FeatureScopeMock(context: .mockWith(source: "ios", sdkVersion: "1.2.3"))
        let fixture = try SigningChainFixture.credential("two-intermediates")
        let body = Data.mockAnyFlagAssignmentsResponse()
        let fetcher = try telemetryFetcher(mode: .required, scope: scope, body: body) { try fixture.signedHeaders(request: $0, body: body) }
        let proof = try? fetch(fetcher).get().verification
        XCTAssertEqual(proof?.telemetry, .init(sdkVersion: "1.2.3", site: "datad0g.com", anchors: try rootAAnchors()))
        XCTAssertTrue(signingEvents(scope).isEmpty, "`required` reports no verified result")

        // A proof without a telemetry context reports nothing.
        fetcher.reportExpiredProof(FlagsResponseVerification(scope: UUID(), verifiedAt: 0, expiresAt: 0))
        fetcher.reportExpiredProof(proof)
        waitForAnEvent(scope)
        let events = signingEvents(scope)
        XCTAssertEqual(events.map(\.id), ["flags.response_signing:required:unverified:expired-proof"])
        XCTAssertEqual(
            events.first?.attributes,
            [
                "mode": "required", "result": "unverified", "reason": "expired-proof", "sdk_version": "1.2.3", "site": "datad0g.com",
                "anchors": try rootAAnchors()
            ]
        )
    }

    /// F6: the edge reason for an unsigned response goes to the debug log and to observe telemetry only.
    func testSigningSkippedReasonIsReportedButNeverTrusted() throws {
        let header = "x-datadog-feature-flags-signing-skipped"
        for (mode, value, reported) in [
            (Flags.ResponseSigningMode.observe, "request_digest_mismatch", "request_digest_mismatch"),
            (.observe, "Not A Token!", "invalid"),
            (.observe, String(repeating: "a", count: 65), "invalid"),
            (.required, "request_digest_mismatch", "request_digest_mismatch")
        ] {
            let dd = DD.mockWith(logger: CoreLoggerMock())
            defer { dd.reset() }
            let scope = FeatureScopeMock(context: .mockWith(source: "ios", sdkVersion: "1.2.3"))
            let result = try fetch(try telemetryFetcher(mode: mode, scope: scope) { _ in [header: value] })
            // The header changes nothing: the response is still an unsigned response.
            switch (mode, result) {
            case (.observe, .success(let response)): XCTAssertNil(response.verification)
            case (.required, .failure(let error)): XCTAssertEqual(error.responseSigningFailureReason, .missingProof)
            case (_, let result): XCTFail("Unexpected \(mode) outcome: \(result)")
            }
            XCTAssertTrue(dd.logger.debugMessages.contains { $0.contains("Signing skipped: \(reported).") }, value)
            XCTAssertFalse(dd.logger.recordedLogs.contains { $0.message.contains("Not A Token") }, value)
            let events = signingEvents(scope)
            XCTAssertEqual(events.count, 1, value)
            if mode == .observe {
                XCTAssertEqual(events.first?.id, "flags.response_signing:observe:unverified:missing-proof:missing-proof:skipped=\(reported)")
                XCTAssertEqual(events.first?.attributes["signing_skipped"], reported)
            } else {
                XCTAssertEqual(events.first?.id, "flags.response_signing:required:unverified:missing-proof:missing-proof")
                XCTAssertNil(events.first?.attributes["signing_skipped"])
            }
        }
    }

    func testSigningTelemetrySiteNeverCarriesAURL() {
        let cases: [(String?, String)] = [
            ("https://preview.ff-cdn.datad0g.com/precompute-assignments", "datad0g.com"),
            ("https://preview.ff-cdn.datadoghq.com/precompute-assignments", "datadoghq.com"),
            ("https://preview.ff-cdn.us3.datadoghq.com/x", "us3.datadoghq.com"),
            ("https://preview.ff-cdn.datadoghq.eu/x", "datadoghq.eu"),
            ("https://proxy.example.test/precompute-assignments", "custom"),
            ("https://preview.ff-cdn.example.test/x", "custom"),
            ("https://preview.ff-cdn.evildatadoghq.com/x", "custom"),
            ("https://preview.ff-cdn.evildatadoghq.eu/x", "custom"),
            ("https://preview.ff-cdn.evildatad0g.com/x", "custom"),
            ("https://preview.ff-cdn.datadoghq.com.example.test/x", "custom"),
            ("https://preview.ff-cdn.ap1.datadoghq.com/x", "ap1.datadoghq.com"),
            (nil, "custom"),
        ]
        for (url, site) in cases {
            XCTAssertEqual(FlagAssignmentsFetcher.signingSite(url.flatMap(URL.init(string:))), site, url ?? "nil")
        }
    }

    // MARK: - Required mode matches contexts by wire identity

    func testWireIdentityComparesTheBytesOfNestedValuesAndKeys() {
        let nfc = "caf\u{E9}", nfd = "cafe\u{301}"
        func context(value: AnyValue, key: String = "k", attribute: String = "a") -> FlagsEvaluationContext {
            FlagsEvaluationContext(targetingKey: key, attributes: [attribute: value])
        }
        let nested = AnyValue.dictionary(["list": .array([.string(nfc), .int(1)])])
        XCTAssertTrue(context(value: nested).hasSameWireIdentity(as: context(value: nested)))
        let decomposed = AnyValue.dictionary(["list": .array([.string(nfd), .int(1)])])
        XCTAssertEqual(context(value: nested), context(value: decomposed))
        XCTAssertFalse(context(value: nested).hasSameWireIdentity(as: context(value: decomposed)))
        XCTAssertFalse(context(value: .null, attribute: nfc).hasSameWireIdentity(as: context(value: .null, attribute: nfd)))
        XCTAssertFalse(context(value: .null, key: nfc).hasSameWireIdentity(as: context(value: .null, key: nfd)))
        XCTAssertFalse(context(value: .int(1)).hasSameWireIdentity(as: context(value: .int(2))))
        XCTAssertFalse(context(value: .null).hasSameWireIdentity(as: FlagsEvaluationContext(targetingKey: "k")))
    }

    /// Numbers match by the bytes that the request encoder writes, not by `AnyValue` equality.
    func testWireIdentityOfNumbersMatchesTheEncodedRequestBytes() throws {
        func context(_ value: AnyValue) -> FlagsEvaluationContext {
            FlagsEvaluationContext(targetingKey: "k", attributes: ["a": .array([value])])
        }
        // `.int(1)` and `.double(1)` encode as `1` but are not equal. `0.0` and `-0.0` are equal but encode differently.
        XCTAssertNotEqual(AnyValue.int(1), .double(1))
        XCTAssertTrue(context(.int(1)).hasSameWireIdentity(as: context(.double(1))))
        XCTAssertEqual(AnyValue.double(0), .double(-0.0))
        XCTAssertFalse(context(.double(0)).hasSameWireIdentity(as: context(.double(-0.0))))
        let values: [AnyValue] = [
            .int(0), .int(1), .int(-1), .int(10_000_000_000_000_000), .int(Int.max), .int(Int.min),
            .double(0), .double(-0.0), .double(1), .double(-1), .double(1.5), .double(0.1), .double(1e16),
            .double(9.223372036854776e18), .double(-9.223372036854776e18), .bool(true), .string("1"), .null
        ]
        let encoder = JSONEncoder.dd.default()
        for lhs in values {
            for rhs in values {
                let sameBytes = try encoder.encode(["a": [lhs]]) == encoder.encode(["a": [rhs]])
                XCTAssertEqual(context(lhs).hasSameWireIdentity(as: context(rhs)), sameBytes, "\(lhs) and \(rhs)")
            }
        }
    }

    /// A precomposed and a decomposed context are equal Swift values with different wire bytes. `required` never serves
    /// the proof of one for the other, after the first response or while both requests overlap. The failure of the
    /// newer request still applies.
    func testRequiredNeverServesOrAdmitsAProofForAnotherWireIdentity() {
        let precomposed = FlagsEvaluationContext(targetingKey: "caf\u{E9}")
        let decomposed = FlagsEvaluationContext(targetingKey: "cafe\u{301}")
        XCTAssertEqual(precomposed, decomposed, "Swift strings compare by canonical equivalence")
        for overlapping in [false, true] {
            let fetcher = SigningLifecycleFetcher(mode: .required)
            let repository = makeRepository(fetcher)
            repository.setEvaluationContext(precomposed) { _ in }
            if !overlapping {
                fetcher.completeVerified(index: 0, expiry: 200)
                XCTAssertNotNil(repository.flagAssignment(for: "flag"))
            }
            repository.setEvaluationContext(decomposed) { _ in }
            if overlapping {
                fetcher.completeVerified(index: 0, expiry: 200)
                XCTAssertNotEqual(repository.state.currentState, .ready, "an older response for another wire identity published ready")
            }
            XCTAssertNil(repository.flagAssignment(for: "flag"), "overlapping: \(overlapping)")
            fetcher.completions[1](.failure(.networkError(URLError(.notConnectedToInternet))))
            XCTAssertNil(repository.flagAssignment(for: "flag"), "overlapping: \(overlapping)")
            XCTAssertEqual(repository.state.currentState, .error, "overlapping: \(overlapping)")
            repository.flush()
        }
    }

    // MARK: - Verified response headers

    func testSignedResponseReportsOnlyTheVerifiedFlagSelectionIgnoredValue() throws {
        XCTAssertEqual(
            try selectionIgnoredErrors(mode: .required, signed: ["content-type": "application/json", "dd-flag-selection-ignored": "too_many_values"]),
            ["`Flags.Configuration.flagSelection` was ignored by the server (too_many_values). Loaded the full flag configuration."]
        )
        // A listed header that is absent is verified as absent, and nothing is reported.
        XCTAssertEqual(try selectionIgnoredErrors(mode: .required), [])
        // `observe` accepts a response that fails verification, but it never reads the raw header of a signed request.
        // A header that a proxy added after signing is not covered, so it is not verified and the SDK ignores it.
        XCTAssertEqual(try selectionIgnoredErrors(mode: .observe, added: ["dd-flag-selection-ignored": "too_many_values"]), [])
    }

    /// A verified response header value never reaches the logs or the telemetry. They carry fixed values only.
    func testVerifiedResponseHeaderValuesNeverReachLogsOrTelemetry() throws {
        let secret = "secret-header-value-1234"
        let errors = try selectionIgnoredErrors(
            mode: .observe,
            signed: ["content-type": "application/json", "dd-flag-selection-ignored": secret]
        ) { logger, scope in
            XCTAssertFalse(logger.recordedLogs.contains { $0.message.contains(secret) }, "A log carries a header value")
            XCTAssertFalse(scope.telemetryMock.messages.contains { String(describing: $0).contains(secret) }, "Telemetry carries a header value")
            XCTAssertTrue(logger.recordedLogs.contains { $0.message.contains("(unknown)") })
        }
        XCTAssertEqual(errors.count, 1)
    }

    /// Fetches once with a flag selection through the signed path, and returns the error logs.
    private func selectionIgnoredErrors(
        mode: Flags.ResponseSigningMode,
        signed: [String: String] = ["content-type": "application/json"],
        added: [String: String] = [:],
        inspect: ((CoreLoggerMock, FeatureScopeMock) -> Void)? = nil
    ) throws -> [String] {
        let dd = DD.mockWith(logger: CoreLoggerMock())
        defer { dd.reset() }
        let scope = FeatureScopeMock(context: .mockWith(source: "ios"))
        let fixture = try SigningChainFixture.credential("two-intermediates")
        let body = Data.mockAnyFlagAssignmentsResponse()
        let fetcher = try signingFetcher(
            mode: mode,
            endpoint: nil,
            flagSelection: CanonicalFlagSelection(tags: ["mobile"], keyPatterns: []),
            scope: scope,
            signingFetch: respond(body) { request in
                try fixture.signedHeaders(request: request, body: body, responseHeaders: signed).merging(added) { $1 }
            }
        )
        XCTAssertEqual(try fetch(fetcher, .mockAny()).get().flags, .mockAny())
        inspect?(dd.logger, scope)
        return dd.logger.errorMessages
    }
}

/// Test-CA-issued certificate-chain credentials and pinned roots from the shared `response-signing-chain` source.
internal struct SigningChainFixture {
    /// The shared `now` of the chain fixtures, from `chain/manifest.json` (1795089600, 2026-11-19T12:00:00Z).
    /// It is inside every fixture leaf's validity.
    static let now: TimeInterval = {
        guard let url = try? url("manifest", "json"),
            let data = try? Data(contentsOf: url),
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let now = (json["now"] as? NSNumber)?.doubleValue
        else {
            XCTFail("The chain manifest has no `now`. Run `make feature-flags-fixtures-pull`.")
            return 0
        }
        return now
    }()

    let key: P256.Signing.PrivateKey
    let leaf: Data
    let intermediates: [Data]

    private struct Credential: Decodable {
        let private_key_pkcs8_der_base64: String
        let certificate_der_base64: String
        let intermediates_der_base64: [String]
    }

    private static func url(_ name: String, _ ext: String) throws -> URL {
        try SharedSigningFixtures.url("response-signing-chain", name, ext)
    }

    static func credential(_ name: String) throws -> SigningChainFixture {
        let credential = try JSONDecoder().decode(Credential.self, from: Data(contentsOf: url(name, "json")))
        return SigningChainFixture(
            key: try P256.Signing.PrivateKey(
                derRepresentation: XCTUnwrap(Data(base64Encoded: credential.private_key_pkcs8_der_base64))
            ),
            leaf: try XCTUnwrap(Data(base64Encoded: credential.certificate_der_base64)),
            intermediates: try credential.intermediates_der_base64.map { try XCTUnwrap(Data(base64Encoded: $0)) }
        )
    }

    static func root(_ name: String) throws -> Data {
        let pem = try String(contentsOf: url(name, "pem"), encoding: .ascii)
        let body = pem.split(separator: "\n").filter { !$0.hasPrefix("-----") }.joined()
        return try XCTUnwrap(Data(base64Encoded: body))
    }

    /// The shared test signer (`ResponseSigningTestSigner`) with this credential, signing at `now`.
    func signer(now: TimeInterval = SigningChainFixture.now) -> ResponseSigningTestSigner {
        var signer = ResponseSigningTestSigner(key: key)
        signer.leaf = leaf
        signer.intermediates = intermediates
        signer.now = now
        return signer
    }

    /// Edge-equivalent proof headers for a prepared `request` and `body`. The response has `responseHeaders`, and the
    /// minimum leaf not-before header when `minimumNotBefore` is set. The signature covers the act-on headers.
    func signedHeaders(
        request: URLRequest,
        body: Data,
        now: TimeInterval = SigningChainFixture.now,
        minimumNotBefore: UInt64? = nil,
        responseHeaders: [String: String] = ["content-type": "application/json"]
    ) throws -> [String: String] {
        var edge = signer(now: now)
        edge.responseHeaders = responseHeaders
        if let minimumNotBefore {
            edge.responseHeaders[FlagsResponseSignature.prefix + "minimum-leaf-not-before"] = String(minimumNotBefore)
        }
        return try edge.sign(request, body: body).headers
    }

    /// The lowest `notBefore` of the leaf and the intermediates.
    func oldestNotBefore() throws -> UInt64 {
        let chain = try [FlagsSigningCertificate(der: leaf, role: .leaf)]
            + intermediates.map { try FlagsSigningCertificate(der: $0, role: .intermediate) }
        return UInt64(chain.map(\.notBefore).min() ?? 0)
    }

    func leafNotBefore() throws -> UInt64 {
        UInt64(try FlagsSigningCertificate(der: leaf, role: .leaf).notBefore)
    }
}

/// Answers reads after a delay on another queue, like a slow disk.
private final class SlowDataStore: DataStore {
    private let wrapped: DataStoreMock
    private let delay: TimeInterval

    init(wrapping wrapped: DataStoreMock, delay: TimeInterval) {
        self.wrapped = wrapped
        self.delay = delay
    }

    func setValue(_ value: Data, forKey key: String, version: DataStoreKeyVersion) {
        wrapped.setValue(value, forKey: key, version: version)
    }

    func value(forKey key: String, callback: @escaping (DataStoreValueResult) -> Void) {
        DispatchQueue.global().asyncAfter(deadline: .now() + delay) { [wrapped] in
            wrapped.value(forKey: key, callback: callback)
        }
    }

    func removeValue(forKey key: String) { wrapped.removeValue(forKey: key) }
    func clearAllData() { wrapped.clearAllData() }
    func flush() { wrapped.flush() }
}

private final class SigningStateRecorder: FlagsStateListener {
    private let lock = NSLock()
    private var recorded: [FlagsClientState] = []
    var states: [FlagsClientState] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }
    func flagsStateDidChange(_ newState: FlagsClientState) {
        lock.lock()
        recorded.append(newState)
        lock.unlock()
    }
}

/// A settable clock. After `step(to:)`, it returns the current time for one more read, then the new time.
private final class SteppingDateProvider: DateProvider, @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date
    private var next: Date?

    init(_ now: Date) {
        current = now
    }

    func set(_ date: Date) {
        lock.lock()
        current = date
        next = nil
        lock.unlock()
    }

    func step(to date: Date) {
        lock.lock()
        next = date
        lock.unlock()
    }

    var now: Date {
        lock.lock()
        defer { lock.unlock() }
        let value = current
        if let next {
            current = next
            self.next = nil
        }
        return value
    }
}

private final class KeychainMock: FlagsKeychain {
    var items: [String: Data] = [:]
    var fails = false
    /// The number of next reads that fail, for example before the first unlock.
    var failingReads = 0
    var failureStatus = errSecNotAvailable
    func read(account: String) throws -> Data? {
        if fails || failingReads > 0 {
            failingReads = max(0, failingReads - 1)
            throw SystemFlagsKeychain.Failure(status: failureStatus)
        }
        return items[account]
    }
    func write(_ data: Data, account: String) throws {
        if fails {
            throw SystemFlagsKeychain.Failure(status: failureStatus)
        }
        items[account] = data
    }
}

private final class MinimumNotBeforeStoreMock: FlagsSigningFloorStore {
    var values: [String: UInt64] = [:]
    func value(forKey anchor: String, waitForRead: Bool) -> UInt64? { values[anchor] }
    func store(_ value: UInt64, forKey anchor: String) {
        values[anchor] = max(values[anchor] ?? 0, value)
    }
}

/// Shared signing fixtures are git-ignored and fetched by `make feature-flags-fixtures-pull`, like the precomputed corpus.
internal enum SharedSigningFixtures {
    static func url(_ folder: String, _ name: String, _ ext: String) throws -> URL {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // Client
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // DatadogFlags
            .appendingPathComponent("Fixtures")
            .appendingPathComponent(folder)
            .appendingPathComponent(name + "." + ext)
        guard FileManager.default.fileExists(atPath: url.path) else {
            XCTFail("Shared fixture \(folder)/\(name).\(ext) is missing. Run `make feature-flags-fixtures-pull`.")
            throw CocoaError(.fileNoSuchFile)
        }
        return url
    }
}

private final class SigningLifecycleFetcher: FlagAssignmentsFetching {
    let responseSigningMode: Flags.ResponseSigningMode
    let scope = UUID()
    var responseSigningCacheScope: String? = "scope-a"
    var completions: [(Result<FlagAssignmentsResponse, FlagsError>) -> Void] = []
    init(mode: Flags.ResponseSigningMode) { responseSigningMode = mode }
    /// `true` is a stale age with no limit.
    var trustExpired: Bool {
        get { staleAge > 0 }
        set { staleAge = newValue ? .infinity : 0 }
    }
    var staleAge: TimeInterval = 0
    var responseSigningStaleAge: TimeInterval { staleAge }
    var expiredProofReports = 0
    func reportExpiredProof(_ proof: FlagsResponseVerification?) { expiredProofReports += 1 }
    func isVerified(_ proof: FlagsResponseVerification?, at now: Date) -> Bool {
        proof?.cacheScope == responseSigningCacheScope && proof?.isValid(at: now, scope: scope) == true
    }
    func isTrusted(_ proof: FlagsResponseVerification?, at now: Date) -> Bool {
        proof?.cacheScope == responseSigningCacheScope
            && proof?.isValid(at: now, scope: scope, staleAge: staleAge) == true
    }
    func flagAssignments(
        for evaluationContext: FlagsEvaluationContext,
        experimentationOptOut: ExperimentationOptOut?,
        diagnostics: FlagsRequestDiagnostics.Snapshot?,
        assignmentToken: String?,
        completion: @escaping (Result<FlagAssignmentsResponse, FlagsError>) -> Void
    ) {
        completions.append(completion)
    }
    func completeVerified(index: Int, expiry: TimeInterval) {
        var response = FlagAssignmentsResponse(flags: ["flag": .mockAnyBoolean()])
        response.verification = .init(
            scope: scope,
            verifiedAt: 100,
            expiresAt: expiry,
            cacheScope: responseSigningCacheScope
        )
        response.responseSigningCacheScope = responseSigningCacheScope
        completions[index](.success(response))
    }
}

private final class SigningDataStoreSpy: DataStore {
    private let store = DataStoreMock()
    var keys = Set<String>()
    var reads = 0
    var writes = 0
    var removals = 0
    /// Reads of the signing floor file store (no Keychain entitlement). They are not flag data.
    var signingFloorReads = 0
    func value(forKey key: String, callback: @escaping (DataStoreValueResult) -> Void) {
        reads += 1
        let floorKinds = [FlagsResponseVerifier.leafFloorKey(""), FlagsResponseVerifier.highWaterMarkKey("")]
        if floorKinds.contains(where: { key.hasPrefix(DataStoreSigningFloorStore.keyPrefix + $0) }) {
            signingFloorReads += 1
        }
        store.value(forKey: key, callback: callback)
    }
    func setValue(_ value: Data, forKey key: String, version: DataStoreKeyVersion) {
        writes += 1
        keys.insert(key)
        store.setValue(value, forKey: key, version: version)
    }
    func removeValue(forKey key: String) {
        removals += 1
        keys.remove(key)
        store.removeValue(forKey: key)
    }
    func clearAllData() {}
    func flush() {}
}
