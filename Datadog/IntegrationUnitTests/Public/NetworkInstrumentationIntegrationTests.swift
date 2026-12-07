/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
import TestUtilities
@_spi(Internal)
import DatadogInternal

@testable import DatadogRUM
@testable import DatadogTrace
@testable import DatadogCore

class NetworkInstrumentationIntegrationTests: XCTestCase {
    // swiftlint:disable implicitly_unwrapped_optional
    private var core: DatadogCoreProxy!
    // swiftlint:enable implicitly_unwrapped_optional

    override func tearDownWithError() throws {
        try core?.flushAndTearDown()
        core = nil
    }

    /// First-party hosts traced by the Trace-enabled core.
    private static let tracedHosts: URLSessionInstrumentation.FirstPartyHostsTracing = .traceWithHeaders(
        hostsWithHeaders: ["www.example.com": [.datadog]],
        sampleRate: 100
    )

    /// Creates the core with Trace tracking `www.example.com` as a first-party host.
    ///
    /// The `URLSessionInstrumentation` is registered before Trace, as `Datadog.initialize` does.
    private func setUpTraceCore(trackDetailedTimings: Bool = false) throws {
        try setUpCore(
            urlSessionInstrumentation: URLSessionInstrumentation(
                firstPartyHostsTracing: Self.tracedHosts,
                trackDetailedTimings: trackDetailedTimings
            )
        )

        var config = Trace.Configuration(urlSessionTracking: Trace.Configuration.URLSessionTracking())
        config.traceIDGenerator = RelativeTracingUUIDGenerator(startingFrom: .init(idHi: 10, idLo: 100))
        config.spanIDGenerator = RelativeSpanIDGenerator(startingFrom: 100, advancingByCount: 1)

        Trace.enable(
            with: config,
            in: core
        )
    }

    /// Creates the core and registers the given `URLSessionInstrumentation` in it (or none if `nil`).
    ///
    /// It must be called before enabling any feature that tracks network requests.
    private func setUpCore(urlSessionInstrumentation: URLSessionInstrumentation?) throws {
        core = DatadogCoreProxy(
            context: .mockWith(
                env: "test",
                version: "1.1.1",
                serverTimeOffset: 123
            )
        )
        if let urlSessionInstrumentation {
            try core.register(urlSessionInstrumentation: urlSessionInstrumentation)
        }
    }

    func testParentSpanPropagation() throws {
        let expectation = expectation(description: "request completes")
        // Given
        try setUpTraceCore(trackDetailedTimings: true)
        let request: URLRequest = .mockWith(url: .mockAny())
        let span = Tracer.shared(in: core).startRootSpan(operationName: "root")
        let server = ServerMock(delivery: .success(response: .mockResponseWith(statusCode: 200), data: .mock(ofSize: 10)))
        let session = server.getInterceptedURLSession(delegate: SessionDataDelegateMock())

        // When
        span.setActive() // start root span

        session
            .dataTask(with: request) { _,_,_ in
                span.finish() // finish root span
                expectation.fulfill()
            }
            .resume()

        // Then
        waitForExpectations(timeout: 1)
        let matchers = try core.waitAndReturnSpanMatchers()
        XCTAssertEqual(matchers.count, 2)

        let matcher1 = try XCTUnwrap(matchers.first)
        try XCTAssertEqual(matcher1.operationName(), "root")
        try XCTAssertEqual(matcher1.traceID(), .init(idHi: 10, idLo: 100))
        try XCTAssertEqual(matcher1.spanID(), .init(rawValue: 100))
        try XCTAssertEqual(matcher1.metrics.isRootSpan(), 1)

        let matcher2 = try XCTUnwrap(matchers.last)
        try XCTAssertEqual(matcher2.operationName(), "urlsession.request")
        try XCTAssertEqual(matcher2.traceID(), .init(idHi: 10, idLo: 100))
        try XCTAssertEqual(matcher2.parentSpanID(), .init(rawValue: 100))
        try XCTAssertEqual(matcher2.spanID(), .init(rawValue: 101))
    }

    func testResourceAttributesProvider_givenURLSessionDataTaskRequestWithCompletionHandler() throws {
        try setUpCore(urlSessionInstrumentation: URLSessionInstrumentation(trackDetailedTimings: true))

        let providerExpectation = expectation(description: "provider called")
        var providerInfo: (resp: URLResponse?, data: Data?, err: Error?)?

        RUM.enable(
            with: .init(
                applicationID: .mockAny(),
                urlSessionTracking: .init(
                    resourceAttributesProvider: { _, resp, data, err in
                        providerInfo = (resp, data, err)
                        providerExpectation.fulfill()
                        return [:]
                    }
                )
            ),
            in: core
        )

        let session = URLSession(
            configuration: .ephemeral,
            delegate: InstrumentedSessionDelegate(),
            delegateQueue: nil
        )
        let request = URLRequest(url: .mockAny())

        let taskExpectation = self.expectation(description: "task completed")
        var taskInfo: (resp: URLResponse?, data: Data?, err: Error?)?

        let task = session.dataTask(with: request) { data, resp, err in
            taskInfo = (resp, data, err)
            taskExpectation.fulfill()
        }
        task.resume()

        wait(for: [providerExpectation, taskExpectation], timeout: 10)
        XCTAssertEqual(providerInfo?.resp, taskInfo?.resp)
        let providerData = try XCTUnwrap(providerInfo?.data)
        XCTAssertTrue(providerData.count > 0, "Data should be available with detailed timings")
        XCTAssertEqual(providerData, taskInfo?.data)
        XCTAssertEqual(providerInfo?.err as? NSError, taskInfo?.err as? NSError)
    }

    // MARK: - Automatic mode

    func testAutomaticMode_resourceAttributesProvider_withCompletionHandler() throws {
        // Verifies that automatic mode passes response data to the provider for completion-handler tasks.
        try setUpCore(urlSessionInstrumentation: nil) // automatic mode only

        let providerExpectation = expectation(description: "provider called")
        var providerData: Data?

        RUM.enable(
            with: .init(
                applicationID: .mockAny(),
                urlSessionTracking: .init(
                    resourceAttributesProvider: { _, _, data, _ in
                        providerData = data
                        providerExpectation.fulfill()
                        return [:]
                    }
                )
            ),
            in: core
        )
        // No `URLSessionInstrumentation` registered: default configuration, automatic mode only

        let server = ServerMock(delivery: .success(response: .mockResponseWith(statusCode: 200), data: .mock(ofSize: 10)))
        let session = server.getInterceptedURLSession() // no session delegate
        let taskExpectation = expectation(description: "task completed")

        let task = session.dataTask(with: URLRequest.mockAny()) { _, _, _ in
            taskExpectation.fulfill()
        }
        task.resume()

        wait(for: [providerExpectation, taskExpectation], timeout: 5)
        _ = server.waitAndReturnRequests(count: 1)

        XCTAssertEqual(providerData?.count, 10, "Automatic mode must pass response data to provider for completion-handler tasks")
    }

    @available(iOS 16, tvOS 16, watchOS 8, *)
    func testAutomaticMode_resourceAttributesProvider_asyncAwaitDataFromURL_receivesData() async throws {
        try await assertProviderReceivesData { session in _ = try? await session.data(from: URL.mockAny()) }
    }

    @available(iOS 16, tvOS 16, watchOS 8, *)
    func testAutomaticMode_resourceAttributesProvider_asyncAwaitDataForRequest_receivesData() async throws {
        try await assertProviderReceivesData { session in _ = try? await session.data(for: URLRequest(url: URL.mockAny())) }
    }

    @available(iOS 16, tvOS 16, watchOS 8, *)
    private func assertProviderReceivesData(sending send: (URLSession) async -> Void) async throws {
        try setUpCore(urlSessionInstrumentation: nil) // automatic mode only

        let providerExpectation = expectation(description: "provider called")
        var providerData: Data?
        var providerResponse: URLResponse?
        let body: Data = .mock(ofSize: 10)

        RUM.enable(
            with: .init(
                applicationID: .mockAny(),
                urlSessionTracking: .init(
                    resourceAttributesProvider: { _, response, data, _ in
                        providerData = data
                        providerResponse = response
                        providerExpectation.fulfill()
                        return [:]
                    }
                )
            ),
            in: core
        )

        let server = ServerMock(
            delivery: .success(response: .mockResponseWith(statusCode: 200), data: body),
            skipIsMainThreadCheck: true
        )
        let session = server.getInterceptedURLSession()

        await send(session)

        await dd_fulfillment(for: [providerExpectation], timeout: 5)
        _ = server.waitAndReturnRequests(count: 1)

        XCTAssertEqual(providerData, body)
        XCTAssertNotNil(providerResponse)
    }

    func testAutomaticMode_traceEmitsSpan() throws {
        // Verifies that Trace creates a span for URLSession requests in automatic mode,
        // without detailed timings (`trackDetailedTimings: false`).
        try setUpTraceCore(trackDetailedTimings: false)

        let server = ServerMock(delivery: .success(response: .mockResponseWith(statusCode: 200), data: .mock(ofSize: 10)))
        let session = server.getInterceptedURLSession() // no session delegate — automatic mode only
        let taskExpectation = expectation(description: "task completed")

        let task = session.dataTask(with: URLRequest.mockAny()) { _, _, _ in
            taskExpectation.fulfill()
        }
        task.resume()

        wait(for: [taskExpectation], timeout: 5)
        _ = server.waitAndReturnRequests(count: 1)

        let matchers = try core.waitAndReturnSpanMatchers()
        let networkSpan = try XCTUnwrap(
            matchers.first(where: { (try? $0.operationName()) == "urlsession.request" }),
            "Trace must emit a urlsession.request span in automatic mode"
        )
        try XCTAssertEqual(networkSpan.operationName(), "urlsession.request")
    }

    func testAutomaticTraceRequestTimeRUMOwnershipWithReverseCompletion() throws {
        try setUpTraceCore(trackDetailedTimings: false)
        RUM.enable(
            with: .init(applicationID: "rum-app", urlSessionTracking: nil),
            in: core
        )
        core.setUserInfo(id: "user-a")
        core.setAccountInfo(id: "account-a")

        let monitor = RUMMonitor.shared(in: core)
        monitor.startView(key: "view-a", name: "View A")
        monitor.startAction(type: .swipe, name: "Action A")
        core.flush()
        let contextA = try currentRUMContext()
        try assertUsableRUMContext(contextA)

        let coordinator = HeldURLProtocolCoordinator()
        let session = coordinator.makeSession()
        defer {
            coordinator.deactivate()
            session.invalidateAndCancel()
        }
        let requestA = makeHeldRequest(path: "a", marker: "A", callerHeader: "caller-a")
        let requestB = makeHeldRequest(path: "b", marker: "B", callerHeader: "caller-b", baggage: "custom=keep-b")
        let startedA = expectation(description: "request A reached URLProtocol start")
        let startedB = expectation(description: "request B reached URLProtocol start")
        coordinator.setOnStart { marker in
            if marker == "A" { startedA.fulfill() }
            if marker == "B" { startedB.fulfill() }
        }

        let completedA = expectation(description: "request A completed")
        let completedB = expectation(description: "request B completed")
        let taskA = session.dataTask(with: requestA) { data, response, error in
            coordinator.recordURLSessionCompletion(marker: "A", response: response, data: data, error: error)
            completedA.fulfill()
        }
        taskA.resume()
        wait(for: [startedA], timeout: 5)
        XCTAssertEqual(coordinator.request(for: "A")?.value(forHTTPHeaderField: "x-caller-header"), "caller-a")

        monitor.stopAction(type: .swipe, name: "Action A")
        monitor.startView(key: "view-b", name: "View B")
        monitor.startAction(type: .swipe, name: "Action B")
        core.setUserInfo(id: "user-b")
        core.setAccountInfo(id: "account-b")
        core.flush()
        let contextB = try currentRUMContext()
        try assertUsableRUMContext(contextB)
        XCTAssertNotEqual(contextA.viewID, contextB.viewID)
        XCTAssertNotEqual(contextA.userActionID, contextB.userActionID)

        let taskB = session.dataTask(with: requestB) { data, response, error in
            coordinator.recordURLSessionCompletion(marker: "B", response: response, data: data, error: error)
            completedB.fulfill()
        }
        taskB.resume()
        wait(for: [startedB], timeout: 5)
        XCTAssertEqual(coordinator.request(for: "B")?.value(forHTTPHeaderField: "x-caller-header"), "caller-b")

        coordinator.release(marker: "B")
        wait(for: [completedB], timeout: 5)
        coordinator.release(marker: "A")
        wait(for: [completedA], timeout: 5)
        core.flush()

        XCTAssertEqual(coordinator.startedMarkers.sorted(), ["A", "B"])
        XCTAssertEqual(coordinator.releasedMarkers, ["B", "A"])
        XCTAssertEqual(coordinator.completedMarkers, ["B", "A"])
        try assertURLSessionCompletion(for: coordinator, marker: "A")
        try assertURLSessionCompletion(for: coordinator, marker: "B")

        let spans = try core.waitAndReturnSpanMatchers()
        XCTAssertEqual(spans.count, 2)
        XCTAssertTrue(try spans.allSatisfy { try $0.operationName() == "urlsession.request" })
        let spanA = try XCTUnwrap(spans.first(where: { (try? $0.resource()) == "https://www.example.com/request-ownership/a" }))
        let spanB = try XCTUnwrap(spans.first(where: { (try? $0.resource()) == "https://www.example.com/request-ownership/b" }))
        try assertRUMTags(spanA, equalTo: contextA)
        try assertRUMTags(spanB, equalTo: contextB)
        try assertSpanTraceIdentity(spanA, request: coordinator.request(for: "A"))
        try assertSpanTraceIdentity(spanB, request: coordinator.request(for: "B"))
        try assertCompletionUserAndAccount(spanA, userID: "user-b", accountID: "account-b")
        try assertCompletionUserAndAccount(spanB, userID: "user-b", accountID: "account-b")
        try assertTraceHeaders(
            for: coordinator.request(for: "A"),
            expectedBaggage: "session.id=\(contextA.sessionID),user.id=user-a,account.id=account-a",
            callerHeader: "caller-a"
        )
        try assertTraceHeaders(
            for: coordinator.request(for: "B"),
            expectedBaggage: "account.id=account-b,custom=keep-b,session.id=\(contextB.sessionID),user.id=user-b",
            callerHeader: "caller-b"
        )
    }

    func testAutomaticTraceMergesBaggageWithoutRUMAndCleansUpCancelledRequest() throws {
        try setUpTraceCore(trackDetailedTimings: false)
        core.setUserInfo(id: "sdk-user")
        core.setAccountInfo(id: "sdk-account")
        core.flush()

        let coordinator = HeldURLProtocolCoordinator()
        let session = coordinator.makeSession()
        defer {
            coordinator.deactivate()
            session.invalidateAndCancel()
        }
        let started = expectation(description: "Both requests reached the transport")
        started.expectedFulfillmentCount = 2
        coordinator.setOnStart { _ in started.fulfill() }
        let completed = expectation(description: "Successful and cancelled requests completed")
        completed.expectedFulfillmentCount = 2
        let tasks = ["success", "cancelled"].map { marker in
            session.dataTask(with: makeHeldRequest(path: marker, marker: marker, callerHeader: marker, baggage: "app.key=value")) { data, response, error in
                coordinator.recordURLSessionCompletion(marker: marker, response: response, data: data, error: error)
                completed.fulfill()
            }
        }
        defer { tasks.forEach { $0.cancel() } }
        tasks.forEach { $0.resume() }
        wait(for: [started], timeout: 5)

        for marker in ["success", "cancelled"] {
            XCTAssertEqual(
                coordinator.request(for: marker)?.value(forHTTPHeaderField: "baggage"),
                "account.id=sdk-account,app.key=value,user.id=sdk-user"
            )
        }
        coordinator.release(marker: "success")
        tasks[1].cancel()
        wait(for: [completed], timeout: 5)
        core.flush()

        try assertURLSessionCompletion(for: coordinator, marker: "success")
        let cancelled = try XCTUnwrap(coordinator.completionReceipt(for: "cancelled"))
        XCTAssertEqual(cancelled.count, 1)
        XCTAssertTrue(cancelled.hasError)
        XCTAssertEqual(coordinator.activeProtocolCount, 0)
        let spans = try core.waitAndReturnSpanMatchers()
        XCTAssertEqual(spans.count, 2)
        for marker in ["success", "cancelled"] {
            let span = try XCTUnwrap(spans.first { (try? $0.resource()) == "https://www.example.com/request-ownership/\(marker)" })
            try assertSpanTraceIdentity(span, request: coordinator.request(for: marker))
        }
    }

    func testAutomaticTraceRequestBeforeRUMDoesNotAdoptLaterOwnership() throws {
        try setUpTraceCore(trackDetailedTimings: false)
        core.setUserInfo(id: "user-before")
        core.setAccountInfo(id: "account-before")
        core.flush()

        let coordinator = HeldURLProtocolCoordinator()
        let session = coordinator.makeSession()
        defer {
            coordinator.deactivate()
            session.invalidateAndCancel()
        }
        let started = expectation(description: "request reached URLProtocol start")
        coordinator.setOnStart { marker in
            if marker == "before-rum" { started.fulfill() }
        }
        let completed = expectation(description: "request completed")
        let request = makeHeldRequest(path: "before-rum", marker: "before-rum", callerHeader: "caller-before")
        let task = session.dataTask(with: request) { data, response, error in
            coordinator.recordURLSessionCompletion(marker: "before-rum", response: response, data: data, error: error)
            completed.fulfill()
        }
        task.resume()
        wait(for: [started], timeout: 5)
        let requestAtStart = try XCTUnwrap(coordinator.request(for: "before-rum"))

        RUM.enable(
            with: .init(applicationID: "late-rum-app", urlSessionTracking: nil),
            in: core
        )
        let monitor = RUMMonitor.shared(in: core)
        monitor.startView(key: "late-view", name: "Late View")
        monitor.startAction(type: .swipe, name: "Late Action")
        core.setUserInfo(id: "user-after")
        core.setAccountInfo(id: "account-after")
        core.flush()
        let lateContext = try currentDatadogContext()
        let lateRUMContext = try XCTUnwrap(lateContext.additionalContext(ofType: RUMCoreContext.self))
        XCTAssertFalse(lateRUMContext.applicationID.isEmpty)
        XCTAssertFalse(lateRUMContext.sessionID.isEmpty)
        XCTAssertFalse(try XCTUnwrap(lateRUMContext.viewID).isEmpty)
        XCTAssertFalse(try XCTUnwrap(lateRUMContext.userActionID).isEmpty)
        XCTAssertEqual(lateContext.userInfo?.id, "user-after")
        XCTAssertEqual(lateContext.accountInfo?.id, "account-after")

        coordinator.release(marker: "before-rum")
        wait(for: [completed], timeout: 5)
        core.flush()

        XCTAssertEqual(coordinator.startedMarkers, ["before-rum"])
        XCTAssertEqual(coordinator.releasedMarkers, ["before-rum"])
        XCTAssertEqual(coordinator.completedMarkers, ["before-rum"])
        try assertURLSessionCompletion(for: coordinator, marker: "before-rum")

        let spans = try core.waitAndReturnSpanMatchers()
        XCTAssertEqual(spans.count, 1)
        XCTAssertTrue(try spans.allSatisfy { try $0.operationName() == "urlsession.request" })
        let span = try XCTUnwrap(spans.first)
        XCTAssertNil(try? span.meta.custom(keyPath: "meta._dd.application.id"), "no-RUM application tag")
        XCTAssertNil(try? span.meta.custom(keyPath: "meta._dd.session.id"), "no-RUM session tag")
        XCTAssertNil(try? span.meta.custom(keyPath: "meta._dd.view.id"), "no-RUM view tag")
        XCTAssertNil(try? span.meta.custom(keyPath: "meta._dd.action.id"), "no-RUM action tag")
        try assertCompletionUserAndAccount(span, userID: "user-after", accountID: "account-after")
        try assertSpanTraceIdentity(span, request: requestAtStart)
        try assertTraceHeaders(
            for: requestAtStart,
            expectedBaggage: "user.id=user-before,account.id=account-before",
            callerHeader: "caller-before"
        )
    }

    func testDetailedTimingsTraceRequestTimeRUMOwnershipWithReverseCompletion() throws {
        try setUpTraceCore(trackDetailedTimings: true)
        RUM.enable(
            with: .init(applicationID: "rum-app", urlSessionTracking: nil),
            in: core
        )
        core.setUserInfo(id: "user-a")
        core.setAccountInfo(id: "account-a")

        let monitor = RUMMonitor.shared(in: core)
        monitor.startView(key: "view-a", name: "View A")
        monitor.startAction(type: .swipe, name: "Action A")
        core.flush()
        let contextA = try currentRUMContext()
        try assertUsableRUMContext(contextA)

        let coordinator = HeldURLProtocolCoordinator()
        let completedA = expectation(description: "delegate A completed")
        let completedB = expectation(description: "delegate B completed")
        let metricsA = expectation(description: "delegate A collected metrics")
        let metricsB = expectation(description: "delegate B collected metrics")
        let delegate = SessionDelegateSpy(
            onMetrics: { marker in
                if marker == "A" { metricsA.fulfill() }
                if marker == "B" { metricsB.fulfill() }
            },
            onCompletion: { marker in
                if marker == "A" { completedA.fulfill() }
                if marker == "B" { completedB.fulfill() }
            }
        )
        let session = coordinator.makeSession(delegate: delegate)
        XCTAssertTrue(session.delegate === delegate)
        defer {
            coordinator.deactivate()
            session.invalidateAndCancel()
        }
        let requestA = makeHeldRequest(path: "a", marker: "A", callerHeader: "caller-a")
        let requestB = makeHeldRequest(path: "b", marker: "B", callerHeader: "caller-b", baggage: "custom=keep-b")
        let startedA = expectation(description: "request A reached URLProtocol start")
        let startedB = expectation(description: "request B reached URLProtocol start")
        coordinator.setOnStart { marker in
            if marker == "A" { startedA.fulfill() }
            if marker == "B" { startedB.fulfill() }
        }

        let taskA = session.dataTask(with: requestA)
        taskA.resume()
        wait(for: [startedA], timeout: 5)
        XCTAssertEqual(coordinator.request(for: "A")?.value(forHTTPHeaderField: "x-caller-header"), "caller-a")

        monitor.stopAction(type: .swipe, name: "Action A")
        monitor.startView(key: "view-b", name: "View B")
        monitor.startAction(type: .swipe, name: "Action B")
        core.setUserInfo(id: "user-b")
        core.setAccountInfo(id: "account-b")
        core.flush()
        let contextB = try currentRUMContext()
        try assertUsableRUMContext(contextB)
        XCTAssertNotEqual(contextA.viewID, contextB.viewID)
        XCTAssertNotEqual(contextA.userActionID, contextB.userActionID)

        let taskB = session.dataTask(with: requestB)
        taskB.resume()
        wait(for: [startedB], timeout: 5)
        XCTAssertEqual(coordinator.request(for: "B")?.value(forHTTPHeaderField: "x-caller-header"), "caller-b")

        XCTAssertTrue(delegate.metricsMarkers.isEmpty)
        XCTAssertTrue(delegate.completedMarkers.isEmpty)
        coordinator.release(marker: "B")
        wait(for: [completedB, metricsB], timeout: 5)
        coordinator.release(marker: "A")
        wait(for: [completedA, metricsA], timeout: 5)
        core.flush()

        XCTAssertEqual(coordinator.startedMarkers.sorted(), ["A", "B"])
        XCTAssertEqual(coordinator.releasedMarkers, ["B", "A"])
        XCTAssertEqual(delegate.completedMarkers, ["B", "A"])
        XCTAssertEqual(delegate.metricsMarkers.sorted(), ["A", "B"])
        try assertSessionDelegateCallbacks(for: delegate, marker: "A", task: taskA)
        try assertSessionDelegateCallbacks(for: delegate, marker: "B", task: taskB)

        let spans = try core.waitAndReturnSpanMatchers()
        XCTAssertEqual(spans.count, 2)
        XCTAssertTrue(try spans.allSatisfy { try $0.operationName() == "urlsession.request" })
        let spanA = try XCTUnwrap(spans.first(where: { (try? $0.resource()) == "https://www.example.com/request-ownership/a" }))
        let spanB = try XCTUnwrap(spans.first(where: { (try? $0.resource()) == "https://www.example.com/request-ownership/b" }))
        try assertRUMTags(spanA, equalTo: contextA)
        try assertRUMTags(spanB, equalTo: contextB)
        try assertSpanTraceIdentity(spanA, request: coordinator.request(for: "A"))
        try assertSpanTraceIdentity(spanB, request: coordinator.request(for: "B"))
        try assertCompletionUserAndAccount(spanA, userID: "user-b", accountID: "account-b")
        try assertCompletionUserAndAccount(spanB, userID: "user-b", accountID: "account-b")
        try assertTraceHeaders(
            for: coordinator.request(for: "A"),
            expectedBaggage: "session.id=\(contextA.sessionID),user.id=user-a,account.id=account-a",
            callerHeader: "caller-a"
        )
        try assertTraceHeaders(
            for: coordinator.request(for: "B"),
            expectedBaggage: "account.id=account-b,custom=keep-b,session.id=\(contextB.sessionID),user.id=user-b",
            callerHeader: "caller-b"
        )
    }

    func testDetailedTimingsTraceRequestBeforeRUMDoesNotAdoptLaterOwnership() throws {
        try setUpTraceCore(trackDetailedTimings: true)
        core.setUserInfo(id: "user-before")
        core.setAccountInfo(id: "account-before")
        core.flush()

        let coordinator = HeldURLProtocolCoordinator()
        let completed = expectation(description: "delegate completed")
        let metrics = expectation(description: "delegate collected metrics")
        let delegate = SessionDelegateSpy(
            onMetrics: { marker in
                if marker == "before-rum" { metrics.fulfill() }
            },
            onCompletion: { marker in
                if marker == "before-rum" { completed.fulfill() }
            }
        )
        let session = coordinator.makeSession(delegate: delegate)
        XCTAssertTrue(session.delegate === delegate)
        defer {
            coordinator.deactivate()
            session.invalidateAndCancel()
        }
        let started = expectation(description: "request reached URLProtocol start")
        coordinator.setOnStart { marker in
            if marker == "before-rum" { started.fulfill() }
        }
        let request = makeHeldRequest(path: "before-rum", marker: "before-rum", callerHeader: "caller-before")
        let task = session.dataTask(with: request)
        task.resume()
        wait(for: [started], timeout: 5)
        let requestAtStart = try XCTUnwrap(coordinator.request(for: "before-rum"))

        RUM.enable(
            with: .init(applicationID: "late-rum-app", urlSessionTracking: nil),
            in: core
        )
        let monitor = RUMMonitor.shared(in: core)
        monitor.startView(key: "late-view", name: "Late View")
        monitor.startAction(type: .swipe, name: "Late Action")
        core.setUserInfo(id: "user-after")
        core.setAccountInfo(id: "account-after")
        core.flush()
        let lateContext = try currentDatadogContext()
        let lateRUMContext = try XCTUnwrap(lateContext.additionalContext(ofType: RUMCoreContext.self))
        XCTAssertFalse(lateRUMContext.applicationID.isEmpty)
        XCTAssertFalse(lateRUMContext.sessionID.isEmpty)
        XCTAssertFalse(try XCTUnwrap(lateRUMContext.viewID).isEmpty)
        XCTAssertFalse(try XCTUnwrap(lateRUMContext.userActionID).isEmpty)
        XCTAssertEqual(lateContext.userInfo?.id, "user-after")
        XCTAssertEqual(lateContext.accountInfo?.id, "account-after")

        XCTAssertTrue(delegate.metricsMarkers.isEmpty)
        XCTAssertTrue(delegate.completedMarkers.isEmpty)
        coordinator.release(marker: "before-rum")
        wait(for: [completed, metrics], timeout: 5)
        core.flush()

        XCTAssertEqual(coordinator.startedMarkers, ["before-rum"])
        XCTAssertEqual(coordinator.releasedMarkers, ["before-rum"])
        XCTAssertEqual(delegate.completedMarkers, ["before-rum"])
        XCTAssertEqual(delegate.metricsMarkers, ["before-rum"])
        try assertSessionDelegateCallbacks(for: delegate, marker: "before-rum", task: task)

        let spans = try core.waitAndReturnSpanMatchers()
        XCTAssertEqual(spans.count, 1)
        XCTAssertTrue(try spans.allSatisfy { try $0.operationName() == "urlsession.request" })
        let span = try XCTUnwrap(spans.first)
        XCTAssertNil(try? span.meta.custom(keyPath: "meta._dd.application.id"), "no-RUM application tag")
        XCTAssertNil(try? span.meta.custom(keyPath: "meta._dd.session.id"), "no-RUM session tag")
        XCTAssertNil(try? span.meta.custom(keyPath: "meta._dd.view.id"), "no-RUM view tag")
        XCTAssertNil(try? span.meta.custom(keyPath: "meta._dd.action.id"), "no-RUM action tag")
        try assertCompletionUserAndAccount(span, userID: "user-after", accountID: "account-after")
        try assertSpanTraceIdentity(span, request: requestAtStart)
        try assertTraceHeaders(
            for: requestAtStart,
            expectedBaggage: "user.id=user-before,account.id=account-before",
            callerHeader: "caller-before"
        )
    }

    private func assertSessionDelegateCallbacks(
        for delegate: SessionDelegateSpy,
        marker: String,
        task: URLSessionTask
    ) throws {
        let receipt = try XCTUnwrap(delegate.receipt(for: marker))
        XCTAssertEqual(receipt.taskIdentifiers, Set([task.taskIdentifier]))
        XCTAssertEqual(receipt.dataCallbacks, 1)
        XCTAssertEqual(receipt.body, Data("ok".utf8))
        XCTAssertEqual(receipt.completionCount, 1)
        XCTAssertEqual(receipt.statusCode, 200)
        XCTAssertFalse(receipt.hasError)
        XCTAssertEqual(receipt.metrics.count, 1)
        let metrics = try XCTUnwrap(receipt.metrics.first)
        XCTAssertTrue(metrics.interval.start.timeIntervalSinceReferenceDate.isFinite)
        XCTAssertTrue(metrics.interval.end.timeIntervalSinceReferenceDate.isFinite)
        XCTAssertGreaterThan(metrics.interval.duration, 0)
        XCTAssertTrue(metrics.interval.duration.isFinite)
        let attachment = XCTAttachment(string: "marker=\(marker) task=\(task.taskIdentifier) data=\(receipt.dataCallbacks) metrics=\(receipt.metrics.count) completions=\(receipt.completionCount) duration=\(metrics.interval.duration) transactions=\(metrics.transactionCount)")
        attachment.name = "Session delegate callback receipts"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func currentRUMContext() throws -> RUMCoreContext {
        let context = try currentDatadogContext()
        return try XCTUnwrap(context.additionalContext(ofType: RUMCoreContext.self))
    }

    private func currentDatadogContext() throws -> DatadogContext {
        let expectation = expectation(description: "current RUM context")
        var result: DatadogContext?
        core.scope(for: RUMFeature.self).context { context in
            result = context
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 5)
        return try XCTUnwrap(result)
    }

    private func assertUsableRUMContext(_ context: RUMCoreContext) throws {
        XCTAssertFalse(context.applicationID.isEmpty)
        XCTAssertFalse(context.sessionID.isEmpty)
        XCTAssertFalse(try XCTUnwrap(context.viewID).isEmpty)
        XCTAssertFalse(try XCTUnwrap(context.userActionID).isEmpty)
    }

    private func assertURLSessionCompletion(
        for coordinator: HeldURLProtocolCoordinator,
        marker: String
    ) throws {
        let receipt = try XCTUnwrap(coordinator.completionReceipt(for: marker))
        XCTAssertEqual(receipt.count, 1)
        XCTAssertEqual(receipt.statusCode, 200)
        XCTAssertEqual(receipt.body, Data("ok".utf8))
        XCTAssertFalse(receipt.hasError)
    }

    private func makeHeldRequest(path: String, marker: String, callerHeader: String, baggage: String? = nil) -> URLRequest {
        var request = URLRequest(url: URL(string: "https://www.example.com/request-ownership/\(path)")!)
        request.setValue(marker, forHTTPHeaderField: "x-request-marker")
        request.setValue(callerHeader, forHTTPHeaderField: "x-caller-header")
        if let baggage {
            request.setValue(baggage, forHTTPHeaderField: "baggage")
        }
        return request
    }

    private func assertRUMTags(_ span: SpanMatcher, equalTo context: RUMCoreContext) throws {
        try XCTAssertEqual(span.meta.custom(keyPath: "meta._dd.application.id"), context.applicationID)
        try XCTAssertEqual(span.meta.custom(keyPath: "meta._dd.session.id"), context.sessionID)
        XCTAssertEqual(
            try? span.meta.custom(keyPath: "meta._dd.view.id"),
            context.viewID,
            "request-time view owner"
        )
        XCTAssertEqual(
            try? span.meta.custom(keyPath: "meta._dd.action.id"),
            context.userActionID,
            "request-time action owner"
        )
    }

    private func assertCompletionUserAndAccount(_ span: SpanMatcher, userID: String, accountID: String) throws {
        try XCTAssertEqual(span.meta.userID(), userID)
        try XCTAssertEqual(span.meta.accountID(), accountID)
    }

    private func assertSpanTraceIdentity(_ span: SpanMatcher, request: URLRequest?) throws {
        let request = try XCTUnwrap(request)
        let spanTraceID = try XCTUnwrap(try span.traceID())
        let requestTraceIDString = try XCTUnwrap(request.value(forHTTPHeaderField: "x-datadog-trace-id"))
        let requestTraceID = try XCTUnwrap(UInt64(requestTraceIDString))
        XCTAssertEqual(spanTraceID.idLo, requestTraceID)
        let tags = try XCTUnwrap(request.value(forHTTPHeaderField: "x-datadog-tags"))
        let traceIDHighHex = try XCTUnwrap(
            tags.split(separator: ",")
                .first(where: { $0.hasPrefix("_dd.p.tid=") })?
                .split(separator: "=", maxSplits: 1)
                .last
        )
        XCTAssertEqual(spanTraceID.idHi, try XCTUnwrap(UInt64(traceIDHighHex, radix: 16)))
        let spanID = try XCTUnwrap(try span.spanID())
        let requestSpanIDString = try XCTUnwrap(request.value(forHTTPHeaderField: "x-datadog-parent-id"))
        let requestSpanID = try XCTUnwrap(UInt64(requestSpanIDString))
        XCTAssertEqual(spanID.rawValue, requestSpanID)
    }

    private func assertTraceHeaders(
        for request: URLRequest?,
        expectedBaggage: String,
        callerHeader: String
    ) throws {
        let request = try XCTUnwrap(request)
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-caller-header"), callerHeader)
        XCTAssertEqual(request.value(forHTTPHeaderField: "baggage"), expectedBaggage)
        XCTAssertNotNil(request.value(forHTTPHeaderField: "x-datadog-trace-id"))
        XCTAssertNotNil(request.value(forHTTPHeaderField: "x-datadog-parent-id"))
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-datadog-sampling-priority"), "1")
        XCTAssertNotNil(request.value(forHTTPHeaderField: "x-datadog-tags"))
    }

    // MARK: - Detailed timings

    func testDetailedTimings_doesNotDoubleTrackRequest_withSessionDelegate() throws {
        // Verifies that collecting detailed timings (SDK task delegate) on top of the automatic tracking
        // (`resume` / completion handler / `setState:` swizzling) does not track a single request twice.
        try setUpCore(urlSessionInstrumentation: URLSessionInstrumentation(trackDetailedTimings: true))

        let providerExpectation = expectation(description: "provider called once")
        providerExpectation.assertForOverFulfill = true

        RUM.enable(
            with: .init(
                applicationID: .mockAny(),
                urlSessionTracking: .init(
                    resourceAttributesProvider: { _, _, _, _ in
                        providerExpectation.fulfill()
                        return [:]
                    }
                )
            ),
            in: core
        )

        let server = ServerMock(delivery: .success(response: .mockResponseWith(statusCode: 200), data: .mock(ofSize: 10)))
        let session = server.getInterceptedURLSession(delegate: SessionDataDelegateMock())
        let taskExpectation = expectation(description: "task completed")

        let task = session.dataTask(with: URLRequest.mockAny()) { _, _, _ in
            taskExpectation.fulfill()
        }
        task.resume()

        wait(for: [providerExpectation, taskExpectation], timeout: 5)
        _ = server.waitAndReturnRequests(count: 1)

        let resourceMatchers = try core.waitAndReturnRUMEventMatchers().filter { (try? $0.eventType()) == "resource" }
        XCTAssertEqual(resourceMatchers.count, 1, "Request must be tracked exactly once — detailed timings must not double-report the same task")
    }

    func testDetailedTimings_resourceAttributesProvider_withSessionDelegate_withoutCompletionHandler() throws {
        // Verifies that detailed timings capture response data via the SDK task delegate's `didReceive` callback
        // for a session with a custom delegate, even when the task has no completion handler.
        try assertDetailedTimingsCaptureResponseData(sessionDelegate: SessionDataDelegateMock())
    }

    func testDetailedTimings_resourceAttributesProvider_withoutSessionDelegate_withoutCompletionHandler() throws {
        // Verifies that detailed timings do not depend on a session delegate: a session without any delegate
        // gets the SDK task delegate too, so response data is captured even without a completion handler.
        try assertDetailedTimingsCaptureResponseData(sessionDelegate: nil)
    }

    private func assertDetailedTimingsCaptureResponseData(
        sessionDelegate: URLSessionDelegate?,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        try setUpCore(urlSessionInstrumentation: URLSessionInstrumentation(trackDetailedTimings: true))

        let providerExpectation = expectation(description: "provider called")
        var providerData: Data?

        RUM.enable(
            with: .init(
                applicationID: .mockAny(),
                urlSessionTracking: .init(
                    resourceAttributesProvider: { _, _, data, _ in
                        providerData = data
                        providerExpectation.fulfill()
                        return [:]
                    }
                )
            ),
            in: core
        )

        // Use an explicit non-media type so body capture does not depend on MIME sniffing the mocked bytes.
        let responseData = Data("{\"key\":42}".utf8)
        let server = ServerMock(
            delivery: .success(response: .mockWith(statusCode: 200, mimeType: "application/json"), data: responseData)
        )
        let session = server.getInterceptedURLSession(delegate: sessionDelegate)

        // No completion handler — data is captured via the SDK task delegate's `didReceive` callback
        let task = session.dataTask(with: URLRequest.mockAny())
        task.resume()

        // The SDK task delegate is attached in the `resume` hook, whether or not the session has a delegate.
        let taskDelegate = try XCTUnwrap(task.delegate, "The SDK task delegate must be attached to the task", file: file, line: line)
        XCTAssertEqual(String(describing: type(of: taskDelegate)), "DatadogURLSessionTaskDelegate", file: file, line: line)

        wait(for: [providerExpectation], timeout: 5)
        _ = server.waitAndReturnRequests(count: 1)

        XCTAssertEqual(providerData, responseData, "Detailed timings must capture response data for tasks without completion handlers", file: file, line: line)
    }

    func testDetailedTimings_whenTaskWasResumedBeforeSDKStarted_itDoesNotCrashOnNextResume() throws {
        // A task delegate can only be set before the task first resumes. A task resumed before the SDK
        // started, then suspended, is `.suspended` again when resumed after the SDK started: setting the
        // SDK task delegate raises "Cannot set task delegate after resumption", which must be caught so
        // the task falls back to automatic tracking.
        let coordinator = HeldURLProtocolCoordinator()
        let session = coordinator.makeSession()
        defer {
            coordinator.deactivate()
            session.invalidateAndCancel()
        }
        let completed = expectation(description: "task completed")
        let task = session.dataTask(with: makeHeldRequest(path: "early", marker: "early", callerHeader: "caller-early")) { _, _, _ in
            completed.fulfill()
        }

        // Given - the task is resumed before the SDK is initialized, then suspended
        task.resume()
        task.suspend()
        // URLSession can publish the state change after `suspend()` returns.
        let suspended = expectation(description: "task is suspended")
        wait(until: { task.state == .suspended }, andThenFulfill: suspended)
        wait(for: [suspended], timeout: 5)

        // When - the SDK is initialized with detailed timings and RUM URLSession tracking
        // `Datadog.initialize` registers the ObjC exception handler (`objc_rethrow`) before enabling features;
        // this test uses a core proxy, so it registers the same handler explicitly.
        registerObjcExceptionHandlerOnce()
        try setUpCore(urlSessionInstrumentation: URLSessionInstrumentation(trackDetailedTimings: true))
        RUM.enable(with: .init(applicationID: .mockAny(), urlSessionTracking: .init()), in: core)

        // Then - resuming the task again does not crash
        task.resume()
        XCTAssertEqual(task.state, .running)
        XCTAssertNotEqual(
            task.delegate.map { String(describing: type(of: $0)) },
            "DatadogURLSessionTaskDelegate",
            "The SDK task delegate cannot be attached to a task that was already resumed"
        )

        task.cancel()
        wait(for: [completed], timeout: 5)
    }

    func testDetailedTimings_whenTaskCompletes_itReleasesTheSDKTaskDelegate() throws {
        try assertTaskDelegatesAreReleasedOnCompletion(sessionDelegate: nil, makeCustomerTaskDelegate: nil)
    }

    func testDetailedTimings_whenTaskWithSessionDelegateCompletes_itReleasesTheSDKTaskDelegate() throws {
        try assertTaskDelegatesAreReleasedOnCompletion(sessionDelegate: SessionDataDelegateMock(), makeCustomerTaskDelegate: nil)
    }

    func testDetailedTimings_whenTaskWithCustomerTaskDelegateCompletes_itReleasesBothTaskDelegates() throws {
        try assertTaskDelegatesAreReleasedOnCompletion(sessionDelegate: nil, makeCustomerTaskDelegate: { InstrumentedSessionDelegate() })
    }

    /// Verifies that the SDK task delegate (and the customer task delegate it wraps) do not outlive the task,
    /// so detailed timings don't reintroduce the leak of the v3 dummy session delegates.
    private func assertTaskDelegatesAreReleasedOnCompletion(
        sessionDelegate: URLSessionDelegate?,
        makeCustomerTaskDelegate: (() -> URLSessionTaskDelegate)?,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        try setUpCore(urlSessionInstrumentation: URLSessionInstrumentation(trackDetailedTimings: true))
        RUM.enable(with: .init(applicationID: .mockAny(), urlSessionTracking: .init()), in: core)

        let server = ServerMock(delivery: .success(response: .mockResponseWith(statusCode: 200), data: .mock(ofSize: 10)))
        let session = server.getInterceptedURLSession(delegate: sessionDelegate)
        defer { session.invalidateAndCancel() }

        weak var weakTask: URLSessionTask?
        weak var weakSDKDelegate: URLSessionTaskDelegate?
        weak var weakCustomerDelegate: URLSessionTaskDelegate?
        let completed = expectation(description: "task completed")

        // Given - a task that only the system references once it is resumed, as in a typical app
        autoreleasepool {
            // The customer task delegate is created here, so that only the task references it.
            let task = session.dataTask(with: URLRequest.mockAny()) { _, _, _ in completed.fulfill() }
            task.delegate = makeCustomerTaskDelegate?()
            weakCustomerDelegate = task.delegate
            task.resume()

            weakTask = task
            weakSDKDelegate = task.delegate
        }
        XCTAssertEqual(
            weakSDKDelegate.map { String(describing: type(of: $0)) },
            "DatadogURLSessionTaskDelegate",
            "The SDK task delegate must be attached to the task",
            file: file,
            line: line
        )

        // When - the task completes
        wait(for: [completed], timeout: 5)
        _ = server.waitAndReturnRequests(count: 1)

        // Then - the task, the SDK task delegate and the customer task delegate are released
        let released = expectation(description: "task and delegates released")
        wait(
            until: { weakTask == nil && weakSDKDelegate == nil && weakCustomerDelegate == nil },
            andThenFulfill: released
        )
        wait(for: [released], timeout: 5)
    }

    private class InstrumentedSessionDelegate: NSObject, URLSessionDataDelegate {}
}

private final class HeldURLProtocolCoordinator {
    struct CompletionReceipt: Equatable {
        var count: Int
        var statusCode: Int?
        var body: Data?
        var hasError: Bool
    }

    private let lock = NSLock()
    private var protocols: [String: HeldURLProtocol] = [:]
    private var requests: [String: URLRequest] = [:]
    private var started: [String] = []
    private var released: [String] = []
    private var completed: [String] = []
    private var completionReceipts: [String: CompletionReceipt] = [:]
    private var active = true
    private var onStart: ((String) -> Void)?

    var startedMarkers: [String] { snapshot { started } }
    var releasedMarkers: [String] { snapshot { released } }
    var completedMarkers: [String] { snapshot { completed } }
    var activeProtocolCount: Int { snapshot { protocols.count } }

    func makeSession() -> URLSession {
        HeldURLProtocol.setActiveCoordinator(self)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HeldURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    func makeSession(delegate: SessionDelegateSpy) -> URLSession {
        HeldURLProtocol.setActiveCoordinator(self)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HeldURLProtocol.self]
        return URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
    }

    func deactivate() {
        lock.lock()
        active = false
        protocols.removeAll()
        onStart = nil
        lock.unlock()
        HeldURLProtocol.clearActiveCoordinator(self)
    }

    func setOnStart(_ callback: @escaping (String) -> Void) {
        lock.lock()
        onStart = callback
        lock.unlock()
    }

    func recordStart(protocolInstance: HeldURLProtocol, request: URLRequest) {
        guard let marker = request.value(forHTTPHeaderField: "x-request-marker") else {
            return
        }
        lock.lock()
        guard active else {
            lock.unlock()
            protocolInstance.terminate()
            return
        }
        protocols[marker] = protocolInstance
        requests[marker] = request
        started.append(marker)
        let callback = onStart
        lock.unlock()
        callback?(marker)
    }

    func recordURLSessionCompletion(marker: String, response: URLResponse?, data: Data?, error: Error?) {
        lock.lock()
        var receipt = completionReceipts[marker] ?? CompletionReceipt(count: 0, statusCode: nil, body: nil, hasError: false)
        receipt.count += 1
        receipt.statusCode = (response as? HTTPURLResponse)?.statusCode
        receipt.body = data
        receipt.hasError = error != nil
        completionReceipts[marker] = receipt
        completed.append(marker)
        lock.unlock()
    }

    func request(for marker: String) -> URLRequest? {
        lock.lock()
        defer { lock.unlock() }
        return requests[marker]
    }

    func release(marker: String) {
        lock.lock()
        let protocolInstance = protocols.removeValue(forKey: marker)
        released.append(marker)
        lock.unlock()
        protocolInstance?.finishLoading()
    }

    func remove(protocolInstance: HeldURLProtocol) {
        lock.lock()
        protocols = protocols.filter { $0.value !== protocolInstance }
        lock.unlock()
    }

    func completionReceipt(for marker: String) -> CompletionReceipt? {
        lock.lock()
        defer { lock.unlock() }
        return completionReceipts[marker]
    }

    private func snapshot<T>(_ read: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return read()
    }
}

private final class SessionDelegateSpy: NSObject, URLSessionDataDelegate {
    struct MetricsReceipt {
        var interval: DateInterval
        var transactionCount: Int
    }

    struct CallbackReceipt {
        var taskIdentifiers: Set<Int> = []
        var dataCallbacks = 0
        var body = Data()
        var metrics: [MetricsReceipt] = []
        var completionCount = 0
        var statusCode: Int?
        var hasError = false
    }

    private let lock = NSLock()
    private let onMetrics: (String) -> Void
    private let onCompletion: (String) -> Void
    private var receipts: [String: CallbackReceipt] = [:]
    private var metricsOrder: [String] = []
    private var completionOrder: [String] = []

    init(onMetrics: @escaping (String) -> Void, onCompletion: @escaping (String) -> Void) {
        self.onMetrics = onMetrics
        self.onCompletion = onCompletion
    }

    var metricsMarkers: [String] {
        lock.lock()
        defer { lock.unlock() }
        return metricsOrder
    }

    var completedMarkers: [String] {
        lock.lock()
        defer { lock.unlock() }
        return completionOrder
    }

    func receipt(for marker: String) -> CallbackReceipt? {
        lock.lock()
        defer { lock.unlock() }
        return receipts[marker]
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let marker = dataTask.originalRequest?.value(forHTTPHeaderField: "x-request-marker") ?? "missing-marker"
        lock.lock()
        var receipt = receipts[marker] ?? CallbackReceipt()
        receipt.taskIdentifiers.insert(dataTask.taskIdentifier)
        receipt.dataCallbacks += 1
        receipt.body.append(data)
        receipts[marker] = receipt
        lock.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        let marker = task.originalRequest?.value(forHTTPHeaderField: "x-request-marker") ?? "missing-marker"
        lock.lock()
        var receipt = receipts[marker] ?? CallbackReceipt()
        receipt.taskIdentifiers.insert(task.taskIdentifier)
        receipt.metrics.append(MetricsReceipt(interval: metrics.taskInterval, transactionCount: metrics.transactionMetrics.count))
        receipts[marker] = receipt
        metricsOrder.append(marker)
        lock.unlock()
        onMetrics(marker)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let marker = task.originalRequest?.value(forHTTPHeaderField: "x-request-marker") ?? "missing-marker"
        lock.lock()
        var receipt = receipts[marker] ?? CallbackReceipt()
        receipt.taskIdentifiers.insert(task.taskIdentifier)
        receipt.completionCount += 1
        receipt.statusCode = (task.response as? HTTPURLResponse)?.statusCode
        receipt.hasError = error != nil
        receipts[marker] = receipt
        completionOrder.append(marker)
        lock.unlock()
        onCompletion(marker)
    }
}

private final class HeldURLProtocol: URLProtocol {
    private static let coordinatorLock = NSLock()
    private static var activeCoordinator: HeldURLProtocolCoordinator?
    private weak var coordinator: HeldURLProtocolCoordinator?

    static func setActiveCoordinator(_ coordinator: HeldURLProtocolCoordinator) {
        coordinatorLock.lock()
        activeCoordinator = coordinator
        coordinatorLock.unlock()
    }

    static func clearActiveCoordinator(_ coordinator: HeldURLProtocolCoordinator) {
        coordinatorLock.lock()
        if activeCoordinator === coordinator {
            activeCoordinator = nil
        }
        coordinatorLock.unlock()
    }

    private static func currentCoordinator() -> HeldURLProtocolCoordinator? {
        coordinatorLock.lock()
        let coordinator = activeCoordinator
        coordinatorLock.unlock()
        return coordinator
    }

    override class func canInit(with request: URLRequest) -> Bool {
        request.value(forHTTPHeaderField: "x-request-marker") != nil
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override init(request: URLRequest, cachedResponse: CachedURLResponse?, client: URLProtocolClient?) {
        coordinator = Self.currentCoordinator()
        super.init(request: request, cachedResponse: cachedResponse, client: client)
    }

    override func startLoading() {
        guard let coordinator else {
            terminate()
            return
        }
        coordinator.recordStart(protocolInstance: self, request: request)
    }

    override func stopLoading() {
        coordinator?.remove(protocolInstance: self)
    }

    func terminate() {
        client?.urlProtocol(self, didFailWithError: URLError(.cancelled))
    }

    func finishLoading() {
        guard let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Length": "2"]) else {
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("ok".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

#if os(iOS)
import Network

final class URLSessionResourceCompletionTests: XCTestCase {
    @MainActor
    func testWhenResponseBodyIsMissing_itReportsNetworkError() throws {
        try runTransfer(.missingBody)
    }

    @MainActor
    func testWhenResponseBodyIsIncomplete_itReportsNetworkError() throws {
        try runTransfer(.partialBody)
    }

    @MainActor
    func testWhenResponseBodyCompletes_itReportsResource() throws {
        try runTransfer(.complete)
    }

    @MainActor
    func testWhenHEADResponseSucceeds_itReportsEmptyResource() throws {
        try runTransfer(.head)
    }

    @MainActor
    func testWhenResponseHasNoContent_itReportsEmptyResource() throws {
        try runTransfer(.noContent)
    }

    @MainActor
    func testWhenConnectionClosesBeforeResponse_itReportsNetworkError() throws {
        try runTransfer(.noResponse)
    }

    @MainActor
    func testWhenResponseBodyFailsAfterNavigation_itKeepsStartingView() throws {
        try runTransfer(.partialBody, transition: .view)
    }

    @MainActor
    func testWhenResponseBodyFailsAfterSessionStop_itKeepsStartingSessionAndView() throws {
        try runTransfer(.partialBody, transition: .session)
    }

    @MainActor
    func testWhenHTTPErrorResponseCompletes_itReportsResource() throws {
        try runTransfer(.httpError)
    }

    private enum Transition { case none, view, session }

    @MainActor
    private func runTransfer(_ mode: ControlledHTTPResponseServer.Mode, transition: Transition = .none) throws {
        XCTAssertTrue(Thread.isMainThread)
        let ready = expectation(description: "local listener ready")
        let requestReceived = expectation(description: "native request received")
        let headersWritten = mode == .noResponse ? nil : expectation(description: "HTTP headers written")
        let server = try ControlledHTTPResponseServer(mode: mode, ready: ready, requestReceived: requestReceived, headersWritten: headersWritten)
        server.start()
        wait(for: [ready], timeout: 5)
        let port = try XCTUnwrap(server.port)
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/transfer/\(UUID().uuidString)"))
        let core = DatadogCoreProxy(context: .mockWith(env: "test", version: "1.1.1", serverTimeOffset: 0))
        defer {
            let stopped = expectation(description: "listener and connections cancelled")
            server.stop(completion: { stopped.fulfill() })
            wait(for: [stopped], timeout: 5)
            XCTAssertEqual(server.activeConnections, 0)
            XCTAssertTrue(server.listenerCancelled)
            XCTAssertNoThrow(try core.flushAndTearDown())
        }
        try core.register(urlSessionInstrumentation: URLSessionInstrumentation(trackDetailedTimings: true))
        RUM.enable(with: .init(applicationID: "resource-transfer", urlSessionTracking: .init(), trackFrustrations: true), in: core)
        let monitor = RUMMonitor.shared(in: core)
        monitor.startView(key: "transfer-owner", name: "Transfer Owner")
        monitor.startAction(type: .tap, name: "Transfer Action")
        core.flush()
        let owner = try rumContext(core)
        let completed = expectation(description: "URLSession native completion")
        let invalidated = expectation(description: "URLSession invalidation")
        let headers = mode == .noResponse ? nil : expectation(description: "URLSession received HTTP headers")
        let firstData = mode.body.isEmpty ? nil : expectation(description: "URLSession received initial body byte")
        let delegate = ResourceTransferDelegateSpy(headers: headers, firstData: firstData, completed: completed, invalidated: invalidated)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = []
        configuration.timeoutIntervalForRequest = 5
        configuration.timeoutIntervalForResource = 8
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: .main)
        defer {
            session.invalidateAndCancel()
            wait(for: [invalidated], timeout: 5)
        }
        var request = URLRequest(url: url)
        request.httpMethod = mode == .head ? "HEAD" : mode == .noResponse ? "POST" : "GET"
        let task = session.dataTask(with: request)
        task.resume()
        wait(for: [requestReceived], timeout: 5)
        if let headersWritten { wait(for: [headersWritten], timeout: 5) }
        if mode != .missingBody, let headers { wait(for: [headers], timeout: 5) }
        if let firstData { wait(for: [firstData], timeout: 5) }
        if !mode.body.isEmpty {
            guard delegate.completionCount == 0, delegate.response?.statusCode == mode.status,
                  delegate.data == Data(mode.body.prefix(1)), server.sentBodyBytes == 1 else {
                XCTFail("Body transfer must expose headers and its first byte while still pending")
                return
            }
        }
        core.flush()
        var current = owner
        if transition != .none {
            if transition == .session { monitor.stopSession() }
            monitor.startView(key: "transfer-peer", name: "Transfer Peer")
            monitor.startAction(type: .tap, name: "Peer Action")
            core.flush()
            current = try rumContext(core)
            XCTAssertNotEqual(current.viewID, owner.viewID)
            if transition == .session { XCTAssertNotEqual(current.sessionID, owner.sessionID) }
        }
        let completionsBeforeRelease = delegate.completionCount
        let serverBodyBytesBeforeRelease = server.sentBodyBytes
        let receivedBytesBeforeRelease = delegate.data.count
        let headersBeforeRelease = delegate.responseCount
        if mode == .missingBody || mode == .partialBody {
            XCTAssertEqual(completionsBeforeRelease, 0, "Transfer must still be pending before body release")
            XCTAssertNil(delegate.error)
            XCTAssertEqual(server.sentBodyBytes, mode == .partialBody ? 1 : 0)
            if mode == .partialBody { XCTAssertEqual(delegate.response?.statusCode, 200) }
        }
        server.finishBody()
        if mode == .missingBody, let headers { wait(for: [headers], timeout: 5) }
        wait(for: [completed], timeout: 8)
        core.flush()
        monitor.stopAction(type: .tap, name: transition == .none ? "Transfer Action" : "Peer Action")
        monitor.stopView(key: transition == .none ? "transfer-owner" : "transfer-peer")
        core.flush()
        let events = try core.waitAndReturnRUMEventMatchers()
        let resources: [RUMResourceEvent] = try events.filter { try $0.eventType() == "resource" }.map { try $0.model() }
        let errors: [RUMErrorEvent] = try events.filter { try $0.eventType() == "error" }.map { try $0.model() }
        let actions: [RUMActionEvent] = try events.filter { try $0.eventType() == "action" }.map { try $0.model() }
        let receipt: [String: Any] = [
            "mode": String(describing: mode), "requestCount": server.requestCount,
            "serverBodyBytes": server.sentBodyBytes, "responseCallbacks": delegate.responseCount,
            "serverBodyBytesBeforeRelease": serverBodyBytesBeforeRelease, "receivedBytesBeforeRelease": receivedBytesBeforeRelease,
            "headersBeforeRelease": headersBeforeRelease,
            "completionCallbacks": delegate.completionCount, "completionsBeforeRelease": completionsBeforeRelease, "receivedBytes": delegate.data.count,
            "receivedStatus": delegate.response?.statusCode ?? 0, "completionStatus": delegate.completionResponse?.statusCode ?? 0,
            "errorDomain": delegate.error?.domain ?? "", "errorCode": delegate.error?.code ?? 0,
            "ownerView": owner.viewID ?? "", "ownerSession": owner.sessionID,
            "currentView": current.viewID ?? "", "currentSession": current.sessionID,
            "resources": resources.count, "errors": errors.count
        ]
        let attachment = XCTAttachment(data: try JSONSerialization.data(withJSONObject: receipt, options: [.sortedKeys]), uniformTypeIdentifier: "public.json")
        attachment.name = "native-transfer-receipt"; attachment.lifetime = .keepAlways; add(attachment)
        let serialized = events.map { String(decoding: $0.jsonData, as: UTF8.self) }.joined(separator: "\n")
        let telemetry = XCTAttachment(string: serialized)
        telemetry.name = "serialized-rum-events"; telemetry.lifetime = .keepAlways; add(telemetry)
        XCTAssertEqual(server.requestCount, 1)
        XCTAssertEqual(server.sentBodyBytes, mode.body.count)
        XCTAssertEqual(delegate.completionCount, 1)
        XCTAssertEqual(delegate.responseCount, mode == .noResponse ? 0 : 1)
        XCTAssertEqual(delegate.response?.statusCode, mode.status)
        XCTAssertEqual(delegate.completionResponse?.statusCode, mode.status)
        XCTAssertEqual(delegate.data, mode.body)
        XCTAssertEqual(delegate.error != nil, mode.isFailure)
        if mode.isFailure {
            XCTAssertEqual(delegate.error?.domain, NSURLErrorDomain)
            XCTAssertEqual(resources.count, 0)
            XCTAssertEqual(errors.count, 1)
            let error = try XCTUnwrap(errors.first)
            XCTAssertEqual(error.error.source, .network)
            XCTAssertEqual(error.error.category, .network)
            XCTAssertEqual(error.error.resource?.url, url.absoluteString)
            XCTAssertEqual(error.error.resource?.statusCode, Int64(mode.status ?? 0))
            XCTAssertEqual(error.view.id, owner.viewID)
            XCTAssertEqual(error.session.id, owner.sessionID)
        } else {
            XCTAssertEqual(errors.count, 0)
            XCTAssertEqual(resources.count, 1)
            let resource = try XCTUnwrap(resources.first)
            XCTAssertEqual(resource.resource.url, url.absoluteString)
            XCTAssertEqual(resource.resource.statusCode, Int64(mode.status!))
            XCTAssertEqual(resource.view.id, owner.viewID)
            XCTAssertEqual(resource.session.id, owner.sessionID)
        }
        let currentActions = actions.filter { $0.action.target?.name == (transition == .none ? "Transfer Action" : "Peer Action") }
        XCTAssertEqual(currentActions.count, 1)
        let currentAction = try XCTUnwrap(currentActions.first)
        XCTAssertEqual(currentAction.view.id, current.viewID)
        XCTAssertEqual(currentAction.session.id, current.sessionID)
        XCTAssertEqual(actions.filter { $0.action.target?.name == "Transfer Action" }.count, 1)
        XCTAssertEqual(currentAction.action.resource?.count, transition == .none && !mode.isFailure ? 1 : 0)
        XCTAssertEqual(currentAction.action.error?.count, transition == .none && mode.isFailure ? 1 : 0)
        if transition == .none && mode.isFailure {
            XCTAssertEqual(currentAction.action.frustration?.type, [.errorTap])
        } else {
            XCTAssertNil(currentAction.action.frustration)
        }
    }

    private func rumContext(_ core: DatadogCoreProxy) throws -> RUMCoreContext {
        let ready = expectation(description: "RUM context available")
        var value: RUMCoreContext?
        core.scope(for: RUMFeature.self).context { context in
            value = context.additionalContext(ofType: RUMCoreContext.self)
            ready.fulfill()
        }
        wait(for: [ready], timeout: 5)
        return try XCTUnwrap(value)
    }
}

private final class ResourceTransferDelegateSpy: NSObject, URLSessionDataDelegate {
    let headers: XCTestExpectation?
    let firstData: XCTestExpectation?
    let completed: XCTestExpectation
    let invalidated: XCTestExpectation
    var response: HTTPURLResponse?
    var completionResponse: HTTPURLResponse?
    var data = Data()
    var error: NSError?
    var responseCount = 0
    var completionCount = 0

    init(headers: XCTestExpectation?, firstData: XCTestExpectation?, completed: XCTestExpectation, invalidated: XCTestExpectation) {
        self.headers = headers; self.firstData = firstData; self.completed = completed; self.invalidated = invalidated
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        XCTAssertTrue(Thread.isMainThread)
        self.response = response as? HTTPURLResponse
        responseCount += 1
        headers?.fulfill()
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        XCTAssertTrue(Thread.isMainThread)
        let isFirstData = self.data.isEmpty
        self.data.append(data)
        if isFirstData { firstData?.fulfill() }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {}
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        XCTAssertTrue(Thread.isMainThread)
        completionResponse = task.response as? HTTPURLResponse
        self.error = error as NSError?
        completionCount += 1
        completed.fulfill()
    }
    func urlSession(_ session: URLSession, didBecomeInvalidWithError error: Error?) { invalidated.fulfill() }
}

private final class ControlledHTTPResponseServer {
    enum Mode {
        case missingBody, partialBody, complete, head, noContent, noResponse, httpError
        var status: Int? { self == .noResponse ? nil : self == .noContent ? 204 : self == .httpError ? 404 : 200 }
        var isFailure: Bool { self == .missingBody || self == .partialBody || self == .noResponse }
        var body: Data { self == .partialBody ? Data("part".utf8) : self == .complete || self == .httpError ? Data("body".utf8) : Data() }
    }
    private let listener: NWListener
    private let mode: Mode
    private let ready: XCTestExpectation
    private let requestReceived: XCTestExpectation
    private let headersWritten: XCTestExpectation?
    private var connections: [NWConnection] = []
    private var requestConnection: NWConnection?
    private var onStopped: (() -> Void)?
    private(set) var requestCount = 0
    private(set) var sentBodyBytes = 0
    private(set) var activeConnections = 0
    private(set) var listenerCancelled = false
    var port: UInt16? { listener.port?.rawValue }

    init(mode: Mode, ready: XCTestExpectation, requestReceived: XCTestExpectation, headersWritten: XCTestExpectation?) throws {
        self.mode = mode; self.ready = ready; self.requestReceived = requestReceived; self.headersWritten = headersWritten
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
    }

    func start() {
        listener.stateUpdateHandler = { [weak self] state in
            guard let self else {
                return
            }
            switch state {
            case .ready: ready.fulfill()
            case .failed: XCTFail("Local transfer listener failed")
            case .cancelled: listenerCancelled = true; finishStopIfReady()
            default: break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else {
                connection.cancel()
                return
            }
            connections.append(connection); activeConnections += 1
            connection.stateUpdateHandler = { [weak self] state in
                if case .cancelled = state { self?.activeConnections -= 1; self?.finishStopIfReady() }
            }
            connection.start(queue: .main)
            receiveRequest(connection, buffered: Data())
        }
        listener.start(queue: .main)
    }

    private func receiveRequest(_ connection: NWConnection, buffered: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self, weak connection] data, _, complete, error in
            guard let self, let connection else {
                return
            }
            let bytes = buffered + (data ?? Data())
            guard String(decoding: bytes, as: UTF8.self).contains("\r\n\r\n") else {
                if error == nil && !complete && bytes.count < 16_384 {
                    receiveRequest(connection, buffered: bytes)
                } else {
                    XCTFail("Incomplete native HTTP request")
                    connection.cancel()
                }
                return
            }
            XCTAssertTrue(Thread.isMainThread)
            requestCount += 1
            guard requestCount == 1 else {
                XCTFail("Unexpected repeated native request")
                connection.cancel()
                return
            }
            requestConnection = connection
            if let status = mode.status {
                let length = mode.isFailure ? 128 : mode == .head ? 128 : mode.body.count
                let noSniff = mode == .missingBody || !mode.body.isEmpty ? "X-Content-Type-Options: nosniff\r\n" : ""
                let header = "HTTP/1.1 \(status) Response\r\nContent-Length: \(length)\r\nContent-Type: text/plain\r\n" + noSniff + "Connection: close\r\n\r\n"
                let initialBody = mode.body.prefix(1)
                sentBodyBytes = initialBody.count
                connection.send(content: Data(header.utf8) + initialBody, completion: .contentProcessed { [weak self] error in
                    XCTAssertTrue(Thread.isMainThread)
                    XCTAssertNil(error)
                    self?.headersWritten?.fulfill()
                })
            }
            requestReceived.fulfill()
        }
    }

    func finishBody() {
        guard let connection = requestConnection else {
            XCTFail("No native connection to complete")
            return
        }
        let remainingBody = mode.body.dropFirst(sentBodyBytes)
        XCTAssertTrue(Thread.isMainThread)
        sentBodyBytes += remainingBody.count
        if remainingBody.isEmpty {
            connection.cancel()
        } else {
            connection.send(content: remainingBody, completion: .contentProcessed { [weak connection] error in
                XCTAssertNil(error)
                connection?.cancel()
            })
        }
    }

    func stop(completion: @escaping () -> Void) {
        onStopped = completion
        connections.forEach { $0.cancel() }
        listener.cancel()
        finishStopIfReady()
    }

    private func finishStopIfReady() {
        if listenerCancelled && activeConnections == 0 {
            let completion = onStopped; onStopped = nil
            requestConnection = nil; connections.removeAll()
            completion?()
        }
    }
}
#endif

/// Verifies that each request carries exactly one trace context, recorded by exactly one feature, whatever features
/// track `URLSession` and whatever order they were enabled in.
///
/// RUM records every request not on its disallow list, so when it tracks `URLSession` it injects the headers and the
/// backend derives the span from the RUM resource. Otherwise, Trace records and injects first-party requests.
class URLSessionEnableOrderIntegrationTests: XCTestCase {
    // swiftlint:disable implicitly_unwrapped_optional
    private var core: DatadogCoreProxy!
    // swiftlint:enable implicitly_unwrapped_optional

    override func tearDownWithError() throws {
        try core?.flushAndTearDown()
        core = nil
    }

    /// The features tracking `URLSession`, in the order they are enabled.
    private enum Setup {
        case rumOnly
        case traceOnly
        case rumThenTrace
        case traceThenRUM

        var recordsInRUM: Bool { self != .traceOnly }
    }

    // MARK: - Automatic mode

    func testRUMOnly() throws { try verifyOneTraceContext(.rumOnly, activeSpan: false, trackDetailedTimings: false) }
    func testRUMOnly_withActiveSpan() throws { try verifyOneTraceContext(.rumOnly, activeSpan: true, trackDetailedTimings: false) }
    func testTraceOnly() throws { try verifyOneTraceContext(.traceOnly, activeSpan: false, trackDetailedTimings: false) }
    func testTraceOnly_withActiveSpan() throws { try verifyOneTraceContext(.traceOnly, activeSpan: true, trackDetailedTimings: false) }
    func testRUMThenTrace() throws { try verifyOneTraceContext(.rumThenTrace, activeSpan: false, trackDetailedTimings: false) }
    func testRUMThenTrace_withActiveSpan() throws { try verifyOneTraceContext(.rumThenTrace, activeSpan: true, trackDetailedTimings: false) }
    func testTraceThenRUM() throws { try verifyOneTraceContext(.traceThenRUM, activeSpan: false, trackDetailedTimings: false) }
    func testTraceThenRUM_withActiveSpan() throws { try verifyOneTraceContext(.traceThenRUM, activeSpan: true, trackDetailedTimings: false) }

    // MARK: - Detailed timings

    func testDetailedTimings_RUMOnly() throws { try verifyOneTraceContext(.rumOnly, activeSpan: false, trackDetailedTimings: true) }
    func testDetailedTimings_RUMOnly_withActiveSpan() throws { try verifyOneTraceContext(.rumOnly, activeSpan: true, trackDetailedTimings: true) }
    func testDetailedTimings_TraceOnly() throws { try verifyOneTraceContext(.traceOnly, activeSpan: false, trackDetailedTimings: true) }
    func testDetailedTimings_TraceOnly_withActiveSpan() throws { try verifyOneTraceContext(.traceOnly, activeSpan: true, trackDetailedTimings: true) }
    func testDetailedTimings_RUMThenTrace() throws { try verifyOneTraceContext(.rumThenTrace, activeSpan: false, trackDetailedTimings: true) }
    func testDetailedTimings_RUMThenTrace_withActiveSpan() throws { try verifyOneTraceContext(.rumThenTrace, activeSpan: true, trackDetailedTimings: true) }
    func testDetailedTimings_TraceThenRUM() throws { try verifyOneTraceContext(.traceThenRUM, activeSpan: false, trackDetailedTimings: true) }
    func testDetailedTimings_TraceThenRUM_withActiveSpan() throws { try verifyOneTraceContext(.traceThenRUM, activeSpan: true, trackDetailedTimings: true) }

    // MARK: - Helpers

    private func verifyOneTraceContext(_ setup: Setup, activeSpan: Bool, trackDetailedTimings: Bool) throws {
        // Given
        core = DatadogCoreProxy()
        try core.register(
            urlSessionInstrumentation: .init(
                firstPartyHostsTracing: .traceWithHeaders(
                    hostsWithHeaders: ["www.example.com": [.datadog, .tracecontext]],
                    sampleRate: 100
                ),
                trackDetailedTimings: trackDetailedTimings
            )
        )

        let enableRUM = { RUM.enable(with: .init(applicationID: "app-id", urlSessionTracking: .init()), in: self.core) }
        let enableTrace = { Trace.enable(with: .init(sampleRate: 100, urlSessionTracking: .init()), in: self.core) }

        switch setup {
        case .rumOnly:
            enableRUM()
            if activeSpan {
                // An active span needs a tracer; Trace is enabled without tracking `URLSession`.
                Trace.enable(with: .init(sampleRate: 100), in: core)
            }
        case .traceOnly:
            enableTrace()
        case .rumThenTrace:
            enableRUM()
            enableTrace()
        case .traceThenRUM:
            enableTrace()
            enableRUM()
        }

        if setup.recordsInRUM {
            RUMMonitor.shared(in: core).startView(key: "view", name: "View")
        }
        core.flush()

        let span = activeSpan ? Tracer.shared(in: core).startRootSpan(operationName: "active-span") : nil
        span?.setActive()

        // When
        let request = try sendURLSessionRequest(to: .mockAny()) {
            span?.finish()
        }

        // Then
        let headers = try TraceContextHeaders(request: request)

        let spans = try core.waitAndReturnSpanMatchers()
        let networkSpans = try spans.filter { try $0.operationName() == "urlsession.request" }
        let resources = try core.waitAndReturnRUMEventMatchers().filter { try $0.eventType() == "resource" }

        let recordedTraceID: TraceID
        let recordedSpanID: SpanID
        let recordedParentSpanID: SpanID?

        if setup.recordsInRUM {
            XCTAssertEqual(request.value(forHTTPHeaderField: "x-datadog-origin"), "rum", "RUM injects the headers")
            XCTAssertTrue(networkSpans.isEmpty, "Trace must not record a request RUM records")
            XCTAssertEqual(resources.count, 1, "RUM records the request once")

            let resource = try XCTUnwrap(resources.first)
            let traceIDString: String = try XCTUnwrap(resource.attribute(forKeyPath: "_dd.trace_id"))
            let spanIDString: String = try XCTUnwrap(resource.attribute(forKeyPath: "_dd.span_id"))
            recordedTraceID = try XCTUnwrap(TraceID(traceIDString, representation: .hexadecimal))
            recordedSpanID = try XCTUnwrap(SpanID(spanIDString, representation: .decimal))
            let parentSpanIDString: String? = try? resource.attribute(forKeyPath: "_dd.parent_span_id")
            recordedParentSpanID = parentSpanIDString.flatMap { SpanID($0, representation: .decimal) }
        } else {
            XCTAssertNil(request.value(forHTTPHeaderField: "x-datadog-origin"), "Trace injects the headers")
            XCTAssertTrue(resources.isEmpty)
            XCTAssertEqual(networkSpans.count, 1, "Trace records the request once")

            let networkSpan = try XCTUnwrap(networkSpans.first)
            recordedTraceID = try XCTUnwrap(networkSpan.traceID())
            recordedSpanID = try XCTUnwrap(networkSpan.spanID())
            recordedParentSpanID = try networkSpan.parentSpanID()
        }

        // The Datadog and W3C headers carry the same trace context, the one of the recorded request.
        XCTAssertEqual(headers.datadogTraceID, recordedTraceID, "x-datadog-* trace ID must match the recorded request")
        XCTAssertEqual(headers.datadogSpanID, recordedSpanID, "x-datadog-parent-id must match the recorded request")
        XCTAssertEqual(headers.w3cTraceID, recordedTraceID, "traceparent trace ID must match the recorded request")
        XCTAssertEqual(headers.w3cSpanID, recordedSpanID, "traceparent span ID must match the recorded request")

        if let activeSpanContext = span?.context.dd {
            XCTAssertEqual(recordedTraceID, activeSpanContext.traceID, "The request joins the active span's trace")
            XCTAssertEqual(recordedParentSpanID, activeSpanContext.spanID, "The request is parented to the active span")
        } else if let recordedParentSpanID {
            XCTAssertEqual(recordedParentSpanID, SpanID(rawValue: 0), "Without an active span, the request starts a trace")
        }
    }
}

/// The trace context the request carries in its Datadog (`x-datadog-*`) and W3C (`traceparent`) headers.
private struct TraceContextHeaders {
    let datadogTraceID: TraceID
    let datadogSpanID: SpanID
    let w3cTraceID: TraceID
    let w3cSpanID: SpanID

    init(request: URLRequest) throws {
        let traceIDLow = try XCTUnwrap(request.value(forHTTPHeaderField: "x-datadog-trace-id").flatMap { UInt64($0) })
        let tags = try XCTUnwrap(request.value(forHTTPHeaderField: "x-datadog-tags"))
        let traceIDHighHex = try XCTUnwrap(
            tags.split(separator: ",")
                .first(where: { $0.hasPrefix("_dd.p.tid=") })?
                .split(separator: "=", maxSplits: 1)
                .last
        )
        let traceIDHigh = try XCTUnwrap(UInt64(traceIDHighHex, radix: 16))
        datadogTraceID = TraceID(idHi: traceIDHigh, idLo: traceIDLow)
        datadogSpanID = try XCTUnwrap(request.value(forHTTPHeaderField: "x-datadog-parent-id").flatMap { UInt64($0) }.map { SpanID(rawValue: $0) })

        // traceparent: 00-<32 hex trace ID>-<16 hex span ID>-<flags>
        let traceparent = try XCTUnwrap(request.value(forHTTPHeaderField: "traceparent")).split(separator: "-")
        XCTAssertEqual(traceparent.count, 4)
        w3cTraceID = try XCTUnwrap(TraceID(String(traceparent[1]), representation: .hexadecimal))
        w3cSpanID = try XCTUnwrap(UInt64(traceparent[2], radix: 16).map { SpanID(rawValue: $0) })
    }
}
