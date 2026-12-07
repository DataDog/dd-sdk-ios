/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
import TestUtilities
@_spi(Internal)
@testable import DatadogInternal

class NetworkInstrumentationFeatureTests: XCTestCase {
    // swiftlint:disable implicitly_unwrapped_optional
    private var core: SingleFeatureCoreMock<NetworkInstrumentationFeature>!
    private var handler: URLSessionHandlerMock!
    // swiftlint:enable implicitly_unwrapped_optional

    override func setUpWithError() throws {
        try super.setUpWithError()

        core = SingleFeatureCoreMock()
        handler = URLSessionHandlerMock()
        try core.register(urlSessionHandler: handler)
    }

    override func tearDown() {
        // Flush the feature's serial queue before releasing the core to ensure
        // all pending async blocks (especially from the concurrent test) complete
        // before the feature is deallocated. Without this, a block executing past
        // `guard let self = self` holds the feature alive, causing deallocation
        // on a background thread — which can race with the next test's swizzles
        // via `_unswizzle`'s transient IMP resets.
        core?.get(feature: NetworkInstrumentationFeature.self)?.flush()
        core = nil
        handler = nil
        super.tearDown()
    }

    // MARK: - Test Helpers

    /// Sets up a test with interception expectations.
    /// Returns server, start expectation, and complete expectation.
    private func setupInterceptionTest(
        dataSize: Int = 10,
        error: NSError? = nil,
        skipIsMainThreadCheck: Bool = false,
        expectedFulfillmentCount: Int = 1
    ) -> (ServerMock, XCTestExpectation, XCTestExpectation) {
        let notifyInterceptionDidStart = expectation(description: "Notify interception did start")
        notifyInterceptionDidStart.expectedFulfillmentCount = expectedFulfillmentCount
        let notifyInterceptionDidComplete = expectation(description: "Notify interception did complete")
        notifyInterceptionDidComplete.expectedFulfillmentCount = expectedFulfillmentCount

        let delivery: ServerMock.Delivery = error.map { .failure(error: $0) } ?? .success(response: .mockWith(statusCode: 200, mimeType: "application/json"), data: .mock(ofSize: dataSize))
        let server = ServerMock(delivery: delivery, skipIsMainThreadCheck: true)

        scopeHandler(to: server)
        handler.onInterceptionDidStart = { _ in notifyInterceptionDidStart.fulfill() }
        handler.onInterceptionDidComplete = { _ in notifyInterceptionDidComplete.fulfill() }

        return (server, notifyInterceptionDidStart, notifyInterceptionDidComplete)
    }

    /// Scopes `handler` to traffic produced by `server`'s URLSession. The resume swizzle is
    /// process-global, so foreign URLSession activity in the test process would otherwise reach
    /// the handler.
    private func scopeHandler(to server: ServerMock) {
        // When Swift access a member of a value stored as a weak reference (like `server?.isMyRequest(req)`
        // below), that call is wrapped by a scope that does the equivalent of temporarily holding it by a
        // strong reference, effectively extending its lifetime.
        //
        // The purpose of such mechanism is to prevent the situation where, if this code is running on a
        // specific thread, and code running on a different thread drops the last strong reference to the
        // object, the object does not get deallocated while being accessed by the original thread.
        //
        // When that happens, the object will be held only by the temporary reference, and as soon as the
        // call is over, its reference count will be decreased and the object will be released on the
        // specific thread that was temporarily holding it.
        //
        // This happens occasionally in these tests, causing a precondition failure and therefore a crash.
        // To avoid this, the server mocks need to be created with `skipIsMainThreadCheck` set to true to
        // bypass this check.
        XCTAssert(server.skipIsMainThreadCheck, "ServerMocks passed to this method must be created with skipIsMainThreadCheck set to `true`.")
        handler.shouldInterceptRequest = { [weak server] req in server?.isMyRequest(req) ?? false }
    }

    /// Replaces `core` with a core whose feature uses the changed configuration, keeping `handler` registered and the
    /// instrumentation started if it was. The configuration of a feature is set when it is created.
    private func reconfigure(_ change: (inout URLSessionInstrumentation) -> Void) throws {
        let feature = core.get(feature: NetworkInstrumentationFeature.self)
        feature?.flush()
        var configuration = feature?.configuration ?? .init()
        change(&configuration)
        core = SingleFeatureCoreMock()
        try core.register(urlSessionInstrumentation: configuration)
        try core.register(urlSessionHandler: handler)
        if feature?.isBound == true {
            try URLSessionInstrumentation.enableOrThrow(in: core)
        }
    }

    /// Configures first-party hosts tracing for the given hosts.
    private func configureFirstPartyHosts(_ hostsWithHeaders: [String: Set<TracingHeaderType>]) throws {
        try reconfigure { $0.firstPartyHostsTracing = .traceWithHeaders(hostsWithHeaders: hostsWithHeaders) }
    }

    /// Enables detailed timings and starts the instrumentation.
    private func enableDetailedTimings() throws {
        try reconfigure { $0.trackDetailedTimings = true }
        try URLSessionInstrumentation.enableOrThrow(in: core)
    }

    // MARK: - Detailed Timings Mode

    func testDetailedTimings_capturesMetricsForDataTaskWithURL() throws {
        let (server, notifyInterceptionDidStart, notifyInterceptionDidComplete) = setupInterceptionTest()

        // Given
        try URLSessionInstrumentation.enableOrThrow(in: core)
        // Detailed timings mode
        let delegate = SessionDataDelegateMock()
        try enableDetailedTimings()

        // Session with delegate
        let session = server.getInterceptedURLSession(delegate: delegate)

        // When - using data task with URL
        let task = session.dataTask(with: URL.mockAny())
        task.resume()

        // Then
        wait(
            for: [
                notifyInterceptionDidStart,
                notifyInterceptionDidComplete
            ],
            timeout: 5,
            enforceOrder: true
        )
        _ = server.waitAndReturnRequests(count: 1)

        let interception = try XCTUnwrap(handler.interceptions.first).value
        XCTAssertEqual(interception.trackingMode, .detailedTimings, "Task should use detailed timings mode")
        XCTAssertNotNil(interception.metrics, "Detailed timings mode should capture URLSessionTaskMetrics")
        XCTAssertEqual(interception.data?.count, 10, "Detailed timings mode should capture data")
        XCTAssertEqual(interception.responseSize, 10, "Should capture response size")
        XCTAssertNotNil(interception.completion, "Should capture completion")
    }

    func testDetailedTimings_capturesMetricsForDataTaskWithURLRequest() throws {
        let notifyRequestMutation = expectation(description: "Notify request mutation")
        let notifyInterceptionDidStart = expectation(description: "Notify interception did start")
        let notifyInterceptionDidComplete = expectation(description: "Notify interception did complete")
        let server = ServerMock(delivery: .success(response: .mockWith(statusCode: 200, mimeType: "application/json"), data: .mock(ofSize: 10)), skipIsMainThreadCheck: true)

        handler.onRequestMutation = { _, _, _ in notifyRequestMutation.fulfill() }
        handler.onInterceptionDidStart = { _ in notifyInterceptionDidStart.fulfill() }
        handler.onInterceptionDidComplete = { _ in notifyInterceptionDidComplete.fulfill() }
        scopeHandler(to: server)

        // Given
        let url: URL = .mockAny()
        try configureFirstPartyHosts([url.host!: [.datadog]])
        try URLSessionInstrumentation.enableOrThrow(in: core)
        // Detailed timings mode
        let delegate = SessionDataDelegateMock()
        try enableDetailedTimings()
        // Session with delegate
        let session = server.getInterceptedURLSession(delegate: delegate)

        // When - using data task with URLRequest
        session
            .dataTask(with: URLRequest(url: url))
            .resume()

        // Then
        wait(
            for: [
                notifyRequestMutation,
                notifyInterceptionDidStart,
                notifyInterceptionDidComplete
            ],
            timeout: 5,
            enforceOrder: true
        )
        _ = server.waitAndReturnRequests(count: 1)

        let interception = try XCTUnwrap(handler.interceptions.first).value
        XCTAssertEqual(interception.trackingMode, .detailedTimings, "Task should use detailed timings mode")
        XCTAssertNotNil(interception.metrics, "Detailed timings mode should capture URLSessionTaskMetrics")
        XCTAssertEqual(interception.data?.count, 10, "Detailed timings mode should capture data")
        XCTAssertEqual(interception.responseSize, 10, "Should capture response size")
        XCTAssertNotNil(interception.completion, "Should capture completion")
    }

    func testDetailedTimings_capturesMetricsForUploadTask() throws {
        let (server, notifyInterceptionDidStart, notifyInterceptionDidComplete) = setupInterceptionTest(skipIsMainThreadCheck: true)

        // Given
        try URLSessionInstrumentation.enableOrThrow(in: core)
        // Detailed timings mode
        let delegate = SessionDataDelegateMock()
        try enableDetailedTimings()
        // Session with delegate
        let session = server.getInterceptedURLSession(delegate: delegate)

        // When - using upload task
        let task = session.uploadTask(with: URLRequest(url: URL.mockAny()), from: Data.mockRandom(ofSize: 20))
        task.resume()

        // Then
        wait(
            for: [
                notifyInterceptionDidStart,
                notifyInterceptionDidComplete
            ],
            timeout: 5,
            enforceOrder: true
        )

        _ = server.waitAndReturnRequests(count: 1)

        let interception = try XCTUnwrap(handler.interceptions.first).value
        XCTAssertEqual(interception.trackingMode, .detailedTimings, "Task should use detailed timings mode")
        XCTAssertNotNil(interception.metrics, "Detailed timings mode should capture URLSessionTaskMetrics")
        XCTAssertEqual(interception.data?.count, 10, "Detailed timings mode should capture data")
        XCTAssertEqual(interception.responseSize, 10, "Should capture response size")
        XCTAssertNotNil(interception.completion, "Should capture completion")
    }

    func testDetailedTimings_capturesMetricsForDownloadTask() throws {
        let (server, notifyInterceptionDidStart, notifyInterceptionDidComplete) = setupInterceptionTest(skipIsMainThreadCheck: true)

        // Given
        try URLSessionInstrumentation.enableOrThrow(in: core)
        // Detailed timings mode
        let delegate = SessionDataDelegateMock()
        try enableDetailedTimings()

        // Session with delegate
        let session = server.getInterceptedURLSession(delegate: delegate)

        // When - using download task
        let task = session.downloadTask(with: URL.mockAny())
        task.resume()

        // Then
        wait(
            for: [
                notifyInterceptionDidStart,
                notifyInterceptionDidComplete
            ],
            timeout: 5,
            enforceOrder: true
        )
        _ = server.waitAndReturnRequests(count: 1)

        let interception = try XCTUnwrap(handler.interceptions.first).value
        XCTAssertEqual(interception.trackingMode, .detailedTimings, "Download task should use detailed timings mode")
        XCTAssertNotNil(interception.metrics, "Detailed timings mode should capture URLSessionTaskMetrics")
        XCTAssertNil(interception.data, "Data not captured for download tasks (saved to file)")
        XCTAssertEqual(interception.responseSize, 10, "Should capture response size")
        XCTAssertNotNil(interception.completion, "Should capture completion")
    }

    @available(iOS 16, tvOS 16, watchOS 8, *)
    func testDetailedTimings_capturesMetricsForAsyncDataFromURL() async throws {
        /// Testing only 16.0 or above because 15.0 has ThreadSanitizer issues with async APIs
        let (server, notifyInterceptionDidStart, notifyInterceptionDidComplete) = setupInterceptionTest(skipIsMainThreadCheck: true)

        // Given
        try URLSessionInstrumentation.enableOrThrow(in: core)
        // Detailed timings mode
        let delegate = SessionDataDelegateMock()
        try enableDetailedTimings()

        // Session with delegate
        let session = server.getInterceptedURLSession(delegate: delegate)

        // When - using async data API with delegate
        _ = try await session.data(from: URL.mockAny(), delegate: delegate)

        // Then
        await dd_fulfillment(
            for: [
                notifyInterceptionDidStart,
                notifyInterceptionDidComplete
            ],
            timeout: 5,
            enforceOrder: true
        )

        _ = server.waitAndReturnRequests(count: 1)

        let interception = try XCTUnwrap(handler.interceptions.first).value
        XCTAssertEqual(interception.trackingMode, .detailedTimings, "Task should use detailed timings mode")
        XCTAssertNotNil(interception.metrics, "Detailed timings mode should capture URLSessionTaskMetrics")
        XCTAssertEqual(interception.data?.count, 10, "Async data APIs deliver data through the swizzled private completion handler")
        XCTAssertEqual(interception.responseSize, 10, "Should capture response size")
        XCTAssertNotNil(interception.completion, "Should capture completion")
    }

    @available(iOS 16, tvOS 16, watchOS 8, *)
    func testDetailedTimings_capturesMetricsForAsyncDataWithSessionDelegate() async throws {
        /// Testing only 16.0 or above because 15.0 has ThreadSanitizer issues with async APIs
        let (server, notifyInterceptionDidStart, notifyInterceptionDidComplete) = setupInterceptionTest(skipIsMainThreadCheck: true)

        // Given
        try URLSessionInstrumentation.enableOrThrow(in: core)
        // Detailed timings mode
        let delegate = SessionDataDelegateMock()
        try enableDetailedTimings()

        // Session with delegate
        let session = server.getInterceptedURLSession(delegate: delegate)

        // When - using async data API without delegate
        _ = try await session.data(from: URL.mockAny())

        // Then
        await dd_fulfillment(
            for: [
                notifyInterceptionDidStart,
                notifyInterceptionDidComplete
            ],
            timeout: 5,
            enforceOrder: true
        )

        _ = server.waitAndReturnRequests(count: 1)

        let interception = try XCTUnwrap(handler.interceptions.first).value
        XCTAssertEqual(interception.trackingMode, .detailedTimings, "Task should use detailed timings mode")
        XCTAssertNotNil(interception.metrics, "Detailed timings mode should capture URLSessionTaskMetrics")
        XCTAssertEqual(interception.data?.count, 10, "Async data APIs deliver data through the swizzled private completion handler")
        XCTAssertEqual(interception.responseSize, 10, "Should capture response size")
        XCTAssertNotNil(interception.completion, "Should capture completion")
    }

    @available(iOS 16, tvOS 16, watchOS 8, *)
    func testDetailedTimings_capturesMetricsForAsyncDataWithPerTaskDelegate() async throws {
        /// Testing only 16.0 or above because 15.0 has ThreadSanitizer issues with async APIs
        let (server, notifyInterceptionDidStart, notifyInterceptionDidComplete) = setupInterceptionTest(skipIsMainThreadCheck: true)

        // Given
        try URLSessionInstrumentation.enableOrThrow(in: core)
        // Detailed timings mode
        let delegate = SessionDataDelegateMock()
        try enableDetailedTimings()

        // Session without delegate
        let session = server.getInterceptedURLSession(delegate: nil)

        // When - using async data API with delegate
        _ = try await session.data(from: URL.mockAny(), delegate: delegate)

        // Then
        await dd_fulfillment(
            for: [
                notifyInterceptionDidStart,
                notifyInterceptionDidComplete
            ],
            timeout: 5,
            enforceOrder: true
        )

        _ = server.waitAndReturnRequests(count: 1)

        let interception = try XCTUnwrap(handler.interceptions.first).value
        XCTAssertEqual(interception.trackingMode, .detailedTimings, "Task should use detailed timings mode")
        XCTAssertNotNil(interception.metrics, "Detailed timings mode should capture URLSessionTaskMetrics")
        XCTAssertEqual(interception.data?.count, 10, "Async data APIs deliver data through the swizzled private completion handler")
        XCTAssertEqual(interception.responseSize, 10, "Should capture response size")
        XCTAssertNotNil(interception.completion, "Should capture completion")
    }

    @available(iOS 16, tvOS 16, watchOS 8, *)
    func testDetailedTimings_capturesMetricsForAsyncUploadWithPerTaskDelegate() async throws {
        /// Testing only 16.0 or above because 15.0 has ThreadSanitizer issues with async APIs
        let (server, notifyInterceptionDidStart, notifyInterceptionDidComplete) = setupInterceptionTest(skipIsMainThreadCheck: true)

        // Given
        try URLSessionInstrumentation.enableOrThrow(in: core)
        // Detailed timings mode
        let delegate = SessionDataDelegateMock()
        try enableDetailedTimings()

        // Session without delegate
        let session = server.getInterceptedURLSession(delegate: nil)

        // When - using async upload API with delegate
        _ = try await session.upload(for: URLRequest(url: URL.mockAny()), from: Data.mockRandom(ofSize: 20), delegate: delegate)

        // Then
        await dd_fulfillment(
            for: [
                notifyInterceptionDidStart,
                notifyInterceptionDidComplete
            ],
            timeout: 5,
            enforceOrder: true
        )

        _ = server.waitAndReturnRequests(count: 1)

        let interception = try XCTUnwrap(handler.interceptions.first).value
        XCTAssertEqual(interception.trackingMode, .detailedTimings, "Task should use detailed timings mode")
        XCTAssertNotNil(interception.metrics, "Detailed timings mode should capture URLSessionTaskMetrics")
        XCTAssertNil(interception.data, "Data is not captured when using Async API")
        XCTAssertEqual(interception.responseSize, 10, "Should capture response size")
        XCTAssertNotNil(interception.completion, "Should capture completion")
    }

    @available(iOS 16, tvOS 16, watchOS 8, *)
    func testDetailedTimings_capturesMetricsForAsyncUploadWithSessionDelegate() async throws {
        /// Testing only 16.0 or above because 15.0 has ThreadSanitizer issues with async APIs
        let (server, notifyInterceptionDidStart, notifyInterceptionDidComplete) = setupInterceptionTest(skipIsMainThreadCheck: true)

        // Given
        try URLSessionInstrumentation.enableOrThrow(in: core)
        // Detailed timings mode
        let delegate = SessionDataDelegateMock()
        try enableDetailedTimings()

        // Session with delegate
        let session = server.getInterceptedURLSession(delegate: delegate)

        // When - using async upload API
        _ = try await session.upload(for: URLRequest(url: URL.mockAny()), from: Data.mockRandom(ofSize: 20))

        // Then
        await dd_fulfillment(
            for: [
                notifyInterceptionDidStart,
                notifyInterceptionDidComplete
            ],
            timeout: 5,
            enforceOrder: true
        )

        _ = server.waitAndReturnRequests(count: 1)

        let interception = try XCTUnwrap(handler.interceptions.first).value
        XCTAssertEqual(interception.trackingMode, .detailedTimings, "Task should use detailed timings mode")
        XCTAssertNotNil(interception.metrics, "Detailed timings mode should capture URLSessionTaskMetrics")
        XCTAssertNil(interception.data, "Async APIs return data directly to caller, bypassing delegate's didReceive")
        XCTAssertEqual(interception.responseSize, 10, "Should capture response size")
        XCTAssertNotNil(interception.completion, "Should capture completion")
    }

    @available(iOS 16, tvOS 16, watchOS 8, *)
    func testDetailedTimings_capturesMetricsForAsyncDataTaskWithURLRequest() async throws {
        /// Testing only 16.0 or above because 15.0 has ThreadSanitizer issues with async APIs
        let notifyInterceptionDidStart = expectation(description: "Notify interception did start")
        let notifyInterceptionDidComplete = expectation(description: "Notify interception did complete")
        let server = ServerMock(
            delivery: .success(response: .mockResponseWith(statusCode: 200), data: .mock(ofSize: 10)),
            skipIsMainThreadCheck: true
        )

        handler.onInterceptionDidStart = { interception in
            XCTAssertTrue(interception.isFirstPartyRequest)
            notifyInterceptionDidStart.fulfill()
        }
        handler.onInterceptionDidComplete = { _ in notifyInterceptionDidComplete.fulfill() }
        scopeHandler(to: server)

        // Given
        try URLSessionInstrumentation.enableOrThrow(in: core)

        let url: URL = .mockAny()
        try configureFirstPartyHosts([url.host!: [.datadog]])

        // Detailed timings mode
        let delegate = SessionDataDelegateMock()
        try enableDetailedTimings()

        // Session with delegate
        let session = server.getInterceptedURLSession(delegate: delegate)

        // When - using async data API with delegate
        _ = try await session.data(for: URLRequest(url: url), delegate: delegate)

        // Then
        await dd_fulfillment(
            for: [
                notifyInterceptionDidStart,
                notifyInterceptionDidComplete
            ],
            timeout: 5,
            enforceOrder: true
        )

        _ = server.waitAndReturnRequests(count: 1)

        let interception = try XCTUnwrap(handler.interceptions.first).value
        XCTAssertEqual(interception.trackingMode, .detailedTimings, "Task should use detailed timings mode")
        XCTAssertNotNil(interception.metrics, "Detailed timings mode should capture URLSessionTaskMetrics")
        XCTAssertEqual(interception.data?.count, 10, "Async data APIs deliver data through the swizzled private completion handler")
        XCTAssertEqual(interception.responseSize, 10, "Should capture response size")
        XCTAssertNotNil(interception.completion, "Should capture completion")
    }

    func testDetailedTimings_capturesMetricsForCombineDataTask() throws {
        /// Testing only 16.0 or above because 15.0 has ThreadSanitizer issues with async APIs
        guard #available(iOS 16, tvOS 16, *) else {
            return
        }

        let (server, notifyInterceptionDidStart, notifyInterceptionDidComplete) = setupInterceptionTest(skipIsMainThreadCheck: true)

        // Given
        try URLSessionInstrumentation.enableOrThrow(in: core)
        // Detailed timings mode
        let delegate = SessionDataDelegateMock()
        try enableDetailedTimings()

        // Session with delegate
        let session = server.getInterceptedURLSession(delegate: delegate)

        // When using data task publisher
        let cancellable = session.dataTaskPublisher(for: URL.mockAny())
            .sink(
                receiveCompletion: { _ in },
                receiveValue: { _ in }
            )

        // Then
        wait(
            for: [
                notifyInterceptionDidStart,
                notifyInterceptionDidComplete
            ],
            timeout: 5,
            enforceOrder: true
        )

        _ = server.waitAndReturnRequests(count: 1)
        _ = cancellable // extend lifetime of Combine subscription

        let interception = try XCTUnwrap(handler.interceptions.first).value
        XCTAssertEqual(interception.trackingMode, .detailedTimings, "Task should use detailed timings mode")
        XCTAssertNotNil(interception.metrics, "Detailed timings mode should capture URLSessionTaskMetrics")
        XCTAssertEqual(interception.data?.count, 10, "Detailed timings mode should capture data")
        XCTAssertEqual(interception.responseSize, 10, "Should capture response size")
        XCTAssertNotNil(interception.completion, "Should capture completion")
    }

    func testDetailedTimings_capturesMetricsForCompletionHandlerDataTask() throws {
        let (server, notifyInterceptionDidStart, notifyInterceptionDidComplete) = setupInterceptionTest(skipIsMainThreadCheck: true)

        // Given
        try URLSessionInstrumentation.enableOrThrow(in: core)
        // Detailed timings mode
        let delegate = SessionDataDelegateMock()
        try enableDetailedTimings()

        // Session with delegate
        let session = server.getInterceptedURLSession(delegate: delegate)

        // When - using completion handler data task
        let task = session.dataTask(with: URL.mockAny()) { _, _, _ in }
        task.resume()

        // Then
        wait(
            for: [
                notifyInterceptionDidStart,
                notifyInterceptionDidComplete
            ],
            timeout: 5,
            enforceOrder: true
        )
        _ = server.waitAndReturnRequests(count: 1)

        let interception = try XCTUnwrap(handler.interceptions.first).value
        XCTAssertEqual(interception.trackingMode, .detailedTimings, "Task should use detailed timings mode")
        XCTAssertNotNil(interception.metrics, "Detailed timings mode should capture URLSessionTaskMetrics")
        XCTAssertEqual(interception.data?.count, 10, "Detailed timings mode should capture data")
        XCTAssertEqual(interception.responseSize, 10, "Should capture response size")
        XCTAssertNotNil(interception.completion, "Should capture completion")
    }

    func testDetailedTimings_capturesMetricsForCompletionHandlerUploadTask() throws {
        let (server, notifyInterceptionDidStart, notifyInterceptionDidComplete) = setupInterceptionTest(skipIsMainThreadCheck: true)

        // Given
        try URLSessionInstrumentation.enableOrThrow(in: core)
        // Detailed timings mode
        let delegate = SessionDataDelegateMock()
        try enableDetailedTimings()

        // Session with delegate
        let session = server.getInterceptedURLSession(delegate: delegate)

        // When - using completion handler upload task
        let task = session.uploadTask(
            with: URLRequest(url: URL.mockAny()),
            from: Data.mockRandom(ofSize: 20)
        ) { _, _, _ in }
        task.resume()

        // Then
        wait(
            for: [
                notifyInterceptionDidStart,
                notifyInterceptionDidComplete
            ],
            timeout: 5,
            enforceOrder: true
        )

        _ = server.waitAndReturnRequests(count: 1)

        let interception = try XCTUnwrap(handler.interceptions.first).value
        XCTAssertEqual(interception.trackingMode, .detailedTimings, "Task should use detailed timings mode")
        XCTAssertNotNil(interception.metrics, "Detailed timings mode should capture URLSessionTaskMetrics")
        XCTAssertNil(interception.data, "Upload tasks with completion handler don't capture data via delegate")
        XCTAssertEqual(interception.responseSize, 10, "Should capture response size")
        XCTAssertNotNil(interception.completion, "Should capture completion")
    }

    func testDetailedTimings_doesNotBufferMediaResponseBody() throws {
        // Regression test for RUM-16927.
        let notifyInterceptionDidComplete = expectation(description: "Notify interception did complete")
        let server = ServerMock(
            delivery: .success(
                response: .mockWith(statusCode: 200, mimeType: "image/jpeg"),
                data: .mockRandom(ofSize: 1_024) // well under the 512 KB cap
            ),
            skipIsMainThreadCheck: true
        )
        handler.onInterceptionDidComplete = { _ in notifyInterceptionDidComplete.fulfill() }
        scopeHandler(to: server)

        try URLSessionInstrumentation.enableOrThrow(in: core)
        let delegate = SessionDataDelegateMock()
        try enableDetailedTimings()
        let session = server.getInterceptedURLSession(delegate: delegate)

        session.dataTask(with: URL.mockAny()).resume()

        wait(for: [notifyInterceptionDidComplete], timeout: 5)
        _ = server.waitAndReturnRequests(count: 1)

        let interception = try XCTUnwrap(handler.interceptions.first).value
        XCTAssertNil(interception.data, "Media response body must not be buffered")
    }

    func testDetailedTimings_truncatesBodyAtSizeCap() throws {
        // Regression test for RUM-16927.
        let notifyInterceptionDidComplete = expectation(description: "Notify interception did complete")
        let overCapSize = NetworkInstrumentationFeature.maxBufferedBodySize + 1_024
        let server = ServerMock(
            delivery: .success(
                response: .mockWith(statusCode: 200, mimeType: "application/json"),
                data: .mockRandom(ofSize: overCapSize)
            ),
            skipIsMainThreadCheck: true
        )
        handler.onInterceptionDidComplete = { _ in notifyInterceptionDidComplete.fulfill() }
        scopeHandler(to: server)

        try URLSessionInstrumentation.enableOrThrow(in: core)
        let delegate = SessionDataDelegateMock()
        try enableDetailedTimings()
        let session = server.getInterceptedURLSession(delegate: delegate)

        session.dataTask(with: URL.mockAny()).resume()

        wait(for: [notifyInterceptionDidComplete], timeout: 5)
        _ = server.waitAndReturnRequests(count: 1)

        let interception = try XCTUnwrap(handler.interceptions.first).value
        XCTAssertNil(interception.data)
    }

    // MARK: - Automatic Mode

    func testAutomaticMode_tracksTasksWithoutDelegateRegistration() throws {
        let (server, notifyInterceptionDidStart, notifyInterceptionDidComplete) = setupInterceptionTest()

        // Given - Automatic mode (no delegate class)
        try URLSessionInstrumentation.enableOrThrow(in: core)
        // Session without delegate
        let session = server.getInterceptedURLSession(delegate: nil)

        // When - using data task completion handler
        let task = session.dataTask(with: URL.mockAny()) { _, _, _ in }
        task.resume()

        // Then
        wait(
            for: [
                notifyInterceptionDidStart,
                notifyInterceptionDidComplete
            ],
            timeout: 5,
            enforceOrder: true
        )
        _ = server.waitAndReturnRequests(count: 1)

        let interception = try XCTUnwrap(handler.interceptions.first).value
        XCTAssertEqual(interception.trackingMode, .automatic, "Task should be in automatic mode")
        XCTAssertNil(interception.metrics, "Automatic mode should not capture URLSessionTaskMetrics")
        XCTAssertEqual(interception.data?.count, 10, "Data should be captured by completion handler")
        XCTAssertEqual(interception.responseSize, 10, "Should capture response size")
        XCTAssertNotNil(interception.completion, "Should capture completion")
        XCTAssertNotNil(interception.startDate, "Should capture approximate start date")
        XCTAssertNotNil(interception.endDate, "Should capture approximate end date")
    }

    func testAutomaticMode_whenTaskIsResumedTwice_itMutatesAndStartsItOnlyOnce() throws {
        let (server, notifyInterceptionDidStart, notifyInterceptionDidComplete) = setupInterceptionTest()

        try configureFirstPartyHosts(["example.com": [.datadog]])
        try URLSessionInstrumentation.enableOrThrow(in: core)
        let session = server.getInterceptedURLSession(delegate: nil)
        let mutations = ReadWriteLock(wrappedValue: 0)
        let url = try XCTUnwrap(URL(string: "https://example.com/repeated-resume-\(UUID().uuidString)"))
        handler.onRequestMutation = { request, _, _ in
            if request.url == url {
                mutations.mutate { $0 += 1 }
            }
        }

        let task = session.dataTask(with: url)
        task.resume()
        task.resume()

        wait(
            for: [notifyInterceptionDidStart, notifyInterceptionDidComplete],
            timeout: 5,
            enforceOrder: false
        )
        _ = server.waitAndReturnRequests(count: 1)

        XCTAssertEqual(mutations.wrappedValue, 1)
        XCTAssertEqual(handler.interceptions.count, 1)
    }

    func testAutomaticMode_whenTaskSuspendsAndResumes_itKeepsOnePreparedLifecycle() throws {
        #if os(watchOS)
        throw XCTSkip("watchOS ignores URLProtocol stubs; this test must keep native transport pending.")
        #else
        let url = URL(string: "https://example.com/suspend-resume")!
        try configureFirstPartyHosts(["example.com": [.datadog]])
        handler.shouldInterceptRequest = { $0.url == url }
        let mutations = ReadWriteLock(wrappedValue: 0)
        handler.onRequestMutation = { [weak handler = handler] request, _, _ in
            guard request.url == url else {
                return
            }
            mutations.mutate { $0 += 1 }
            var prepared = request
            prepared.setValue("retained", forHTTPHeaderField: "X-Preparation")
            handler?.modifiedRequest = prepared
        }
        let started = expectation(description: "One start across suspend/resume")
        let completed = expectation(description: "One completion across suspend/resume")
        let appCompleted = expectation(description: "Native cancellation completes")
        handler.onInterceptionDidStart = { _ in started.fulfill() }
        handler.onInterceptionDidComplete = { _ in completed.fulfill() }
        try URLSessionInstrumentation.enableOrThrow(in: core)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PendingRequestURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let task = session.dataTask(with: url) { _, _, error in
            XCTAssertEqual((error as NSError?)?.code, NSURLErrorCancelled)
            appCompleted.fulfill()
        }

        task.resume()
        waitForState(.running, of: task)
        task.suspend()
        waitForState(.suspended, of: task)
        task.resume()
        waitForState(.running, of: task)
        task.cancel()
        wait(for: [started, completed, appCompleted], timeout: 5)
        core.get(feature: NetworkInstrumentationFeature.self)?.flush()

        XCTAssertEqual(mutations.wrappedValue, 1)
        XCTAssertEqual(handler.interceptions.count, 1)
        XCTAssertEqual(task.currentRequest?.value(forHTTPHeaderField: "X-Preparation"), "retained")
        XCTAssertNotNil(handler.interceptions.first?.value.completion)
        #endif
    }

    /// Waits for `task` to report `state`. URLSession can publish a state change after `resume()` or `suspend()` returns.
    private func waitForState(_ state: URLSessionTask.State, of task: URLSessionTask) {
        let reached = expectation(description: "Task reaches state \(state.rawValue)")
        wait(until: { task.state == state }, andThenFulfill: reached)
        wait(for: [reached], timeout: 5)
    }

    private final class PendingRequestURLProtocol: URLProtocol {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() { }
        override func stopLoading() { }
    }

    func testAutomaticMode_whenCancelledDuringPreparation_itCompletesOnce() throws {
        #if os(watchOS)
        throw XCTSkip("watchOS ignores URLProtocol stubs; this test must keep native transport pending.")
        #else
        try configureFirstPartyHosts(["example.com": [.datadog]])
        let feature = try XCTUnwrap(core.get(feature: NetworkInstrumentationFeature.self))
        let url = URL(string: "https://example.com/cancel-during-preparation")!
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PendingRequestURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let nativeCompleted = expectation(description: "Native cancellation completes")
        let task = session.dataTask(with: url) { _, _, error in
            XCTAssertEqual((error as NSError?)?.code, NSURLErrorCancelled)
            nativeCompleted.fulfill()
        }
        let completed = expectation(description: "Interception completes once")
        let order = ReadWriteLock(wrappedValue: [String]())
        handler.shouldInterceptRequest = { $0.url == url }
        handler.onInterceptionDidStart = { _ in order.mutate { $0.append("start") } }
        handler.onInterceptionDidComplete = { interception in
            XCTAssertEqual((interception.completion?.error as NSError?)?.code, NSURLErrorCancelled)
            order.mutate { $0.append("complete") }
            completed.fulfill()
        }
        let mutationEntered = expectation(description: "Preparation entered")
        let cancellationEntered = expectation(description: "Cancellation attempted")
        let resumeReturned = expectation(description: "Resume returned")
        let cancelReturned = expectation(description: "Cancel returned")
        let releaseMutation = DispatchSemaphore(value: 0)
        defer {
            releaseMutation.signal()
            handler.onRequestMutation = nil
        }
        handler.onRequestMutation = { request, _, _ in
            guard request.url == url else {
                return
            }
            mutationEntered.fulfill()
            XCTAssertEqual(releaseMutation.wait(timeout: .now() + 5), .success)
        }
        try URLSessionInstrumentation.enableOrThrow(in: core)

        DispatchQueue.global().async {
            task.resume()
            resumeReturned.fulfill()
        }
        wait(for: [mutationEntered], timeout: 5)
        DispatchQueue.global().async {
            cancellationEntered.fulfill()
            task.cancel()
            cancelReturned.fulfill()
        }
        wait(for: [cancellationEntered], timeout: 5)
        // Release from this independent thread: cancel may be waiting on preparation's task lock.
        releaseMutation.signal()
        wait(for: [resumeReturned, cancelReturned, nativeCompleted, completed], timeout: 5)
        feature.flush()

        XCTAssertEqual(order.wrappedValue, ["start", "complete"])
        XCTAssertEqual(handler.interceptions.count, 1)
        XCTAssertEqual(task.state, .completed)
        #endif
    }

    func testAutomaticMode_whenCompletedTaskResumes_itDoesNotInstrumentAgain() throws {
        let (server, started, completed) = setupInterceptionTest()
        try configureFirstPartyHosts(["example.com": [.datadog]])
        let feature = try XCTUnwrap(core.get(feature: NetworkInstrumentationFeature.self))
        let url = try XCTUnwrap(URL(string: "https://example.com/completed-resume"))
        let mutations = ReadWriteLock(wrappedValue: 0)
        handler.onRequestMutation = { request, _, _ in
            if request.url == url { mutations.mutate { $0 += 1 } }
        }
        try URLSessionInstrumentation.enableOrThrow(in: core)
        let session = server.getInterceptedURLSession()
        defer { session.finishTasksAndInvalidate() }
        let task = session.dataTask(with: url)
        task.resume()
        wait(for: [started, completed], timeout: 5, enforceOrder: true)
        feature.flush()
        _ = server.waitAndReturnRequests(count: 1)

        task.resume()
        feature.flush()
        XCTAssertEqual(mutations.wrappedValue, 1)
        XCTAssertEqual(handler.interceptions.count, 1)
        XCTAssertNotNil(handler.interceptions.first?.value.completion)
    }

    func testDetailedTimings_whenResumedTwice_itMutatesOnceAndPreservesMetrics() throws {
        let (server, started, completed) = setupInterceptionTest()
        let url = try XCTUnwrap(URL(string: "https://example.com/registered-repeated-resume"))
        let mutations = ReadWriteLock(wrappedValue: 0)
        try configureFirstPartyHosts(["example.com": [.datadog]])
        handler.onRequestMutation = { request, _, _ in
            if request.url == url { mutations.mutate { $0 += 1 } }
        }
        try URLSessionInstrumentation.enableOrThrow(in: core)
        try enableDetailedTimings()
        let session = server.getInterceptedURLSession(delegate: SessionDataDelegateMock())
        defer { session.finishTasksAndInvalidate() }
        let task = session.dataTask(with: url)

        task.resume()
        task.resume()
        wait(for: [started, completed], timeout: 5, enforceOrder: true)
        core.get(feature: NetworkInstrumentationFeature.self)?.flush()
        _ = server.waitAndReturnRequests(count: 1)

        let interception = try XCTUnwrap(handler.interceptions.first?.value)
        XCTAssertEqual(mutations.wrappedValue, 1)
        XCTAssertEqual(handler.interceptions.count, 1)
        XCTAssertEqual(interception.trackingMode, .detailedTimings)
        XCTAssertNotNil(interception.metrics)
        XCTAssertNotNil(interception.completion)
    }

    func testAutomaticMode_whenCancelledBeforeFirstResume_itDoesNotInstrument() throws {
        try configureFirstPartyHosts(["example.com": [.datadog]])
        let feature = try XCTUnwrap(core.get(feature: NetworkInstrumentationFeature.self))
        let url = URL(string: "https://example.com/cancel-before-resume")!
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let nativeCompleted = expectation(description: "Unstarted task finishes cancellation")
        let task = session.dataTask(with: url) { _, _, error in
            XCTAssertEqual((error as NSError?)?.code, NSURLErrorCancelled)
            nativeCompleted.fulfill()
        }
        let mutations = ReadWriteLock(wrappedValue: 0)
        handler.shouldInterceptRequest = { $0.url == url }
        handler.onRequestMutation = { _, _, _ in mutations.mutate { $0 += 1 } }
        try URLSessionInstrumentation.enableOrThrow(in: core)

        task.cancel()
        wait(for: [nativeCompleted], timeout: 5)
        XCTAssertEqual(task.state, .completed)
        task.resume()
        feature.flush()

        XCTAssertEqual(mutations.wrappedValue, 0)
        XCTAssertTrue(handler.interceptions.isEmpty)
    }

    func testAutomaticMode_whenTwoSDKInstancesObserveTask_eachPreparesOnceWithoutBeingRetained() throws {
        try assertTwoSDKInstancesPrepareOnce(mode: .automatic)
    }

    func testDetailedTimings_whenTwoSDKInstancesObserveTask_eachPreparesOnceWithoutBeingRetained() throws {
        try assertTwoSDKInstancesPrepareOnce(mode: .detailedTimings)
    }

    private func assertTwoSDKInstancesPrepareOnce(mode: TrackingMode) throws {
        let (server, firstStarted, firstCompleted) = setupInterceptionTest()
        let url = URL(string: "https://example.com/multiple-sdk-instances")!
        let configuration = URLSessionInstrumentation(
            firstPartyHostsTracing: .traceWithHeaders(hostsWithHeaders: ["example.com": [.datadog]]),
            trackDetailedTimings: mode == .detailedTimings
        )
        try reconfigure { $0 = configuration }
        let session = server.getInterceptedURLSession(delegate: mode == .detailedTimings ? SessionDataDelegateMock() : nil)
        defer { session.invalidateAndCancel() }
        var retainedTask: URLSessionTask?
        weak var firstFeature: NetworkInstrumentationFeature?
        weak var secondFeature: NetworkInstrumentationFeature?
        let mutations = ReadWriteLock(wrappedValue: [Int: Int]())
        let secondStarted = expectation(description: "Second SDK starts once")
        let secondCompleted = expectation(description: "Second SDK completes once")

        try autoreleasepool {
            let secondCore = SingleFeatureCoreMock<NetworkInstrumentationFeature>()
            let secondHandler = URLSessionHandlerMock()
            secondHandler.shouldInterceptRequest = { $0.url == url }
            secondHandler.onInterceptionDidStart = { _ in secondStarted.fulfill() }
            secondHandler.onInterceptionDidComplete = { _ in secondCompleted.fulfill() }
            try secondCore.register(urlSessionInstrumentation: configuration)
            try secondCore.register(urlSessionHandler: secondHandler)
            for (index, instanceHandler) in [handler!, secondHandler].enumerated() {
                instanceHandler.onRequestMutation = { [weak instanceHandler] request, _, _ in
                    guard request.url == url else {
                        return
                    }
                    mutations.mutate { $0[index, default: 0] += 1 }
                    var modified = request
                    modified.setValue("prepared", forHTTPHeaderField: "X-Instance-\(index)")
                    instanceHandler?.modifiedRequest = modified
                }
            }
            try URLSessionInstrumentation.enableOrThrow(in: core)
            try URLSessionInstrumentation.enableOrThrow(in: secondCore)
            firstFeature = core.get(feature: NetworkInstrumentationFeature.self)
            secondFeature = secondCore.get(feature: NetworkInstrumentationFeature.self)
            let task = session.dataTask(with: url)
            retainedTask = task
            task.resume()
            task.resume()
            wait(for: [firstStarted, firstCompleted, secondStarted, secondCompleted], timeout: 5)
            firstFeature?.flush()
            secondFeature?.flush()
            task.resume()
            firstFeature?.flush()
            secondFeature?.flush()

            let request = try XCTUnwrap(server.waitAndReturnRequests(count: 1).first)
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Instance-0"), "prepared")
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Instance-1"), "prepared")
            XCTAssertTrue(server.isMyRequest(try XCTUnwrap(task.currentRequest)), "Preparation preserves URLSession configuration headers")
            XCTAssertEqual(mutations.wrappedValue, [0: 1, 1: 1])
            XCTAssertEqual(handler.interceptions.count, 1)
            XCTAssertEqual(secondHandler.interceptions.count, 1)
            for instanceHandler in [handler!, secondHandler] {
                let interception = try XCTUnwrap(instanceHandler.interceptions.first?.value)
                XCTAssertEqual(interception.trackingMode, mode)
                XCTAssertEqual(interception.metrics != nil, mode == .detailedTimings)
                XCTAssertNotNil(interception.completion)
            }
            core = nil
        }

        XCTAssertEqual(retainedTask?.state, .completed)
        XCTAssertNil(firstFeature, "A live task must not retain the first SDK instance")
        XCTAssertNil(secondFeature, "A live task must not retain the second SDK instance")
    }

    func testAutomaticMode_tracksAsyncAwaitTasks() async throws {
        /// Testing only 16.0 or above because 15.0 has ThreadSanitizer issues with async APIs
        guard #available(iOS 16, tvOS 16, *) else {
            return
        }

        let (server, notifyInterceptionDidStart, notifyInterceptionDidComplete) = setupInterceptionTest(skipIsMainThreadCheck: true)

        // Given - Automatic mode
        try URLSessionInstrumentation.enableOrThrow(in: core)
        // Session without delegate
        let session = server.getInterceptedURLSession()

        // When - using async data API
        let url = URL.mockAny()
        _ = try? await session.data(from: url)

        // Then
        await dd_fulfillment(
            for: [
                notifyInterceptionDidStart,
                notifyInterceptionDidComplete
            ],
            timeout: 5,
            enforceOrder: true
        )

        _ = server.waitAndReturnRequests(count: 1)

        let interception = try XCTUnwrap(handler.interceptions.first).value
        XCTAssertEqual(interception.trackingMode, .automatic, "Task should be in automatic mode")
        XCTAssertNil(interception.metrics, "Automatic mode should not capture URLSessionTaskMetrics")
        XCTAssertEqual(interception.data?.count, 10, "Async data APIs deliver data through the swizzled private completion handler")
        XCTAssertEqual(interception.responseSize, 10, "Should capture response size")
        XCTAssertNotNil(interception.completion, "Should capture completion")
        XCTAssertNotNil(interception.startDate, "Should capture approximate start date")
        XCTAssertNotNil(interception.endDate, "Should capture approximate end date")
    }

    func testAutomaticMode_tracksTaskWithURL() throws {
        let (server, notifyInterceptionDidStart, notifyInterceptionDidComplete) = setupInterceptionTest()

        // Given - Automatic mode
        try URLSessionInstrumentation.enableOrThrow(in: core)
        // Session without delegate
        let session = server.getInterceptedURLSession(delegate: nil)

        // When - using data task
        let task = session.dataTask(with: URL.mockAny())
        task.resume()

        // Then
        wait(
            for: [
                notifyInterceptionDidStart,
                notifyInterceptionDidComplete
            ],
            timeout: 5,
            enforceOrder: true
        )
        _ = server.waitAndReturnRequests(count: 1)

        let interception = try XCTUnwrap(handler.interceptions.first).value
        XCTAssertEqual(interception.trackingMode, .automatic, "Task should be in automatic mode")
        XCTAssertNil(interception.metrics, "Automatic mode should not capture URLSessionTaskMetrics")
        XCTAssertNil(interception.data, "Data should not be captured in automatic mode")
        XCTAssertEqual(interception.responseSize, 10, "Should capture response size")
        XCTAssertNotNil(interception.completion, "Should capture completion")
        XCTAssertNotNil(interception.startDate, "Should capture approximate start date")
        XCTAssertNotNil(interception.endDate, "Should capture approximate end date")
    }

    func testAutomaticMode_tracksTaskWithURLRequest() throws {
        let (server, notifyInterceptionDidStart, notifyInterceptionDidComplete) = setupInterceptionTest()

        // Given - Enable automatic mode
        try URLSessionInstrumentation.enableOrThrow(in: core)
        let session = server.getInterceptedURLSession(delegate: nil)

        // When
        let request = URLRequest(url: URL.mockAny())
        session.dataTask(with: request).resume()

        // Then
        wait(
            for: [
                notifyInterceptionDidStart,
                notifyInterceptionDidComplete
            ],
            timeout: 5,
            enforceOrder: true
        )
        _ = server.waitAndReturnRequests(count: 1)

        let interception = try XCTUnwrap(handler.interceptions.first).value
        XCTAssertEqual(interception.trackingMode, .automatic, "Task should be in automatic mode")
        XCTAssertNil(interception.metrics, "Automatic mode should not capture URLSessionTaskMetrics")
        XCTAssertNil(interception.data, "Data should not be captured in automatic mode")
        XCTAssertEqual(interception.responseSize, 10, "Should capture response size")
        XCTAssertNotNil(interception.completion, "Should capture completion")
        XCTAssertNotNil(interception.startDate, "Should capture approximate start date")
        XCTAssertNotNil(interception.endDate, "Should capture approximate end date")
    }

    func testAutomaticMode_tracksCombineTasks() throws {
        guard #available(iOS 16, tvOS 16, *) else {
            return
        }

        let (server, notifyInterceptionDidStart, notifyInterceptionDidComplete) = setupInterceptionTest()

        // Given - Enable automatic mode
        try URLSessionInstrumentation.enableOrThrow(in: core)
        let session = server.getInterceptedURLSession(delegate: nil)

        // When
        let cancellable = session.dataTaskPublisher(for: URL.mockAny())
            .sink(
                receiveCompletion: { _ in },
                receiveValue: { _ in }
            )

        // Then
        wait(
            for: [
                notifyInterceptionDidStart,
                notifyInterceptionDidComplete
            ],
            timeout: 5,
            enforceOrder: true
        )

        _ = server.waitAndReturnRequests(count: 1)
        _ = cancellable // extend lifetime of Combine subscription

        let interception = try XCTUnwrap(handler.interceptions.first).value
        XCTAssertEqual(interception.trackingMode, .automatic, "Task should be in automatic mode")
        XCTAssertNil(interception.metrics, "Automatic mode should not capture URLSessionTaskMetrics")
        XCTAssertEqual(interception.data?.count, 10, "Data should be captured via completion handler")
        XCTAssertEqual(interception.responseSize, 10, "Should capture response size")
        XCTAssertNotNil(interception.completion, "Should capture completion")
        XCTAssertNotNil(interception.startDate, "Should capture approximate start date")
        XCTAssertNotNil(interception.endDate, "Should capture approximate end date")
    }

    func testAutomaticMode_tracksUploadTaskWithCompletionHandler() throws {
        guard #available(iOS 16, tvOS 16, *) else {
            return
        }

        let (server, notifyInterceptionDidStart, notifyInterceptionDidComplete) = setupInterceptionTest()

        // Given - Enable automatic mode
        try URLSessionInstrumentation.enableOrThrow(in: core)
        let session = server.getInterceptedURLSession(delegate: nil)

        // When
        let task = session.uploadTask(
            with: URLRequest(url: URL.mockAny()),
            from: Data.mockRandom(ofSize: 20)
        ) { _, _, _ in }
        task.resume()

        // Then
        wait(
            for: [
                notifyInterceptionDidStart,
                notifyInterceptionDidComplete
            ],
            timeout: 5,
            enforceOrder: true
        )

        _ = server.waitAndReturnRequests(count: 1)

        let interception = try XCTUnwrap(handler.interceptions.first).value
        XCTAssertEqual(interception.trackingMode, .automatic, "Task should be in automatic mode")
        XCTAssertNil(interception.metrics, "Automatic mode should not capture URLSessionTaskMetrics")
        XCTAssertNil(interception.data, "Upload tasks don't capture response data in automatic mode")
        XCTAssertEqual(interception.responseSize, 10, "Should capture response size")
        XCTAssertNotNil(interception.completion, "Should capture completion")
        XCTAssertNotNil(interception.startDate, "Should capture approximate start date")
        XCTAssertNotNil(interception.endDate, "Should capture approximate end date")
    }

    func testAutomaticMode_tracksUploadTaskWithoutCompletionHandler() throws {
        guard #available(iOS 16, tvOS 16, *) else {
            return
        }

        let (server, notifyInterceptionDidStart, notifyInterceptionDidComplete) = setupInterceptionTest()

        // Given - Enable automatic mode
        try URLSessionInstrumentation.enableOrThrow(in: core)
        let session = server.getInterceptedURLSession(delegate: nil)

        // When
        let task = session.uploadTask(with: URLRequest(url: URL.mockAny()), from: Data.mockRandom(ofSize: 20))
        task.resume()

        // Then
        wait(
            for: [
                notifyInterceptionDidStart,
                notifyInterceptionDidComplete
            ],
            timeout: 5,
            enforceOrder: true
        )

        _ = server.waitAndReturnRequests(count: 1)

        let interception = try XCTUnwrap(handler.interceptions.first).value
        XCTAssertEqual(interception.trackingMode, .automatic, "Task should be in automatic mode")
        XCTAssertNil(interception.metrics, "Automatic mode should not capture URLSessionTaskMetrics")
        XCTAssertNil(interception.data, "Data should not be captured in automatic mode")
        XCTAssertEqual(interception.responseSize, 10, "Should capture response size")
        XCTAssertNotNil(interception.completion, "Should capture completion")
        XCTAssertNotNil(interception.startDate, "Should capture approximate start date")
        XCTAssertNotNil(interception.endDate, "Should capture approximate end date")
    }

    @available(iOS 16, tvOS 16, watchOS 8, *)
    func testAutomaticMode_tracksAsyncUploadTasks() async throws {
        let (server, notifyInterceptionDidStart, notifyInterceptionDidComplete) = setupInterceptionTest()

        // Given - Enable automatic mode
        try URLSessionInstrumentation.enableOrThrow(in: core)
        let session = server.getInterceptedURLSession(delegate: nil)

        // When - Use async/await upload API
        _ = try? await session.upload(for: URLRequest(url: URL.mockAny()), from: Data.mockRandom(ofSize: 20))

        // Then
        await dd_fulfillment(
            for: [
                notifyInterceptionDidStart,
                notifyInterceptionDidComplete
            ],
            timeout: 5,
            enforceOrder: true
        )

        _ = server.waitAndReturnRequests(count: 1)

        let interception = try XCTUnwrap(handler.interceptions.first).value
        XCTAssertEqual(interception.trackingMode, .automatic, "Task should be in automatic mode")
        XCTAssertNil(interception.metrics, "Automatic mode should not capture URLSessionTaskMetrics")
        XCTAssertNil(interception.data, "Data is not captured when using Async API")
        XCTAssertEqual(interception.responseSize, 10, "Should capture response size")
        XCTAssertNotNil(interception.completion, "Should capture completion")
        XCTAssertNotNil(interception.startDate, "Should capture approximate start date")
        XCTAssertNotNil(interception.endDate, "Should capture approximate end date")
    }

    func testAutomaticMode_tracksDownloadTask() throws {
        let (server, notifyInterceptionDidStart, notifyInterceptionDidComplete) = setupInterceptionTest()

        // Given - Enable automatic mode
        try URLSessionInstrumentation.enableOrThrow(in: core)
        let session = server.getInterceptedURLSession(delegate: nil)

        // When - using download task
        let task = session.downloadTask(with: URL.mockAny())
        task.resume()

        // Then
        wait(
            for: [
                notifyInterceptionDidStart,
                notifyInterceptionDidComplete
            ],
            timeout: 5,
            enforceOrder: true
        )
        _ = server.waitAndReturnRequests(count: 1)

        let interception = try XCTUnwrap(handler.interceptions.first).value
        XCTAssertEqual(interception.trackingMode, .automatic, "Download task should use automatic mode")
        XCTAssertNil(interception.metrics, "Automatic mode should not capture URLSessionTaskMetrics")
        XCTAssertNil(interception.data, "Data not captured in automatic mode for download tasks")
        XCTAssertEqual(interception.responseSize, 10, "Should capture response size")
        XCTAssertNotNil(interception.completion, "Should capture completion")
        XCTAssertNotNil(interception.startDate, "Should capture approximate start date")
        XCTAssertNotNil(interception.endDate, "Should capture approximate end date")
    }

    func testAutomaticMode_doesNotCaptureMetricsEvenWithDelegate() throws {
        let (server, notifyInterceptionDidStart, notifyInterceptionDidComplete) = setupInterceptionTest()

        // Given - Enable ONLY automatic mode (detailed timings disabled)
        try URLSessionInstrumentation.enableOrThrow(in: core)

        // Session has a delegate, but detailed timings are not enabled
        let delegate = SessionDataDelegateMock()
        let session = server.getInterceptedURLSession(delegate: delegate)

        // When
        let task = session.dataTask(with: URL.mockAny())
        task.resume()

        // Then
        wait(
            for: [
                notifyInterceptionDidStart,
                notifyInterceptionDidComplete
            ],
            timeout: 5,
            enforceOrder: true
        )
        _ = server.waitAndReturnRequests(count: 1)

        let interception = try XCTUnwrap(handler.interceptions.first).value
        XCTAssertEqual(interception.trackingMode, .automatic, "Task should be in automatic mode")
        XCTAssertNil(interception.metrics, "Automatic mode should not capture URLSessionTaskMetrics")
        XCTAssertNil(interception.data, "Data is not captured in automatic mode")
        XCTAssertEqual(interception.responseSize, 10, "Should capture response size")
        XCTAssertNotNil(interception.completion, "Should capture completion")
        XCTAssertNotNil(interception.startDate, "Should capture approximate start date")
        XCTAssertNotNil(interception.endDate, "Should capture approximate end date")
    }

    // MARK: - Detailed Timings

    func testDetailedTimings_whenSessionHasNoDelegate_itCapturesMetricsAndData() throws {
        let (server, notifyInterceptionDidStart, notifyInterceptionDidComplete) = setupInterceptionTest()

        // Given
        try enableDetailedTimings()
        let session = server.getInterceptedURLSession(delegate: nil)

        // When - no delegate and no completion handler
        let url: URL = .mockRandom()
        session.dataTask(with: url).resume()

        // Then
        wait(for: [notifyInterceptionDidStart, notifyInterceptionDidComplete], timeout: 5, enforceOrder: true)
        _ = server.waitAndReturnRequests(count: 1)

        let interception = try XCTUnwrap(handler.interception(for: url))
        XCTAssertEqual(interception.trackingMode, .detailedTimings, "Every task should use detailed timings mode")
        XCTAssertNotNil(interception.metrics, "Should capture URLSessionTaskMetrics without any delegate registration")
        XCTAssertEqual(interception.data?.count, 10, "Should capture data through the SDK task delegate")
        XCTAssertEqual(interception.responseSize, 10, "Should capture response size")
        XCTAssertNotNil(interception.completion, "Should capture completion")
    }

    func testDetailedTimings_whenTaskHasCompletionHandler_itCapturesDataOnce() throws {
        let (server, notifyInterceptionDidStart, notifyInterceptionDidComplete) = setupInterceptionTest()

        // Given
        try enableDetailedTimings()
        let session = server.getInterceptedURLSession(delegate: nil)

        // When
        let url: URL = .mockRandom()
        session.dataTask(with: url) { _, _, _ in }.resume()

        // Then
        wait(for: [notifyInterceptionDidStart, notifyInterceptionDidComplete], timeout: 5, enforceOrder: true)
        _ = server.waitAndReturnRequests(count: 1)

        let interception = try XCTUnwrap(handler.interception(for: url))
        XCTAssertEqual(interception.trackingMode, .detailedTimings)
        XCTAssertNotNil(interception.metrics, "Should capture URLSessionTaskMetrics")
        XCTAssertEqual(interception.data?.count, 10, "Should capture data via completion handler without double-counting")
        XCTAssertNotNil(interception.completion, "Should capture completion")
    }

    func testDetailedTimings_whenUsingDownloadTask_itCapturesMetrics() throws {
        let (server, notifyInterceptionDidStart, notifyInterceptionDidComplete) = setupInterceptionTest()

        // Given
        try enableDetailedTimings()
        let session = server.getInterceptedURLSession(delegate: nil)

        // When
        let url: URL = .mockRandom()
        session.downloadTask(with: url).resume()

        // Then
        wait(for: [notifyInterceptionDidStart, notifyInterceptionDidComplete], timeout: 5, enforceOrder: true)
        _ = server.waitAndReturnRequests(count: 1)

        let interception = try XCTUnwrap(handler.interception(for: url))
        XCTAssertEqual(interception.trackingMode, .detailedTimings)
        XCTAssertNotNil(interception.metrics, "Should capture URLSessionTaskMetrics")
        XCTAssertNil(interception.data, "Data not captured for download tasks (saved to file)")
        XCTAssertEqual(interception.responseSize, 10, "Should capture response size")
        XCTAssertNotNil(interception.completion, "Should capture completion")
    }

    @available(iOS 16, tvOS 16, watchOS 8, *)
    func testDetailedTimings_whenUsingAsyncAPIWithoutDelegate_itCapturesAllValues() async throws {
        /// Testing only 16.0 or above because 15.0 has ThreadSanitizer issues with async APIs
        let (server, notifyInterceptionDidStart, notifyInterceptionDidComplete) = setupInterceptionTest(skipIsMainThreadCheck: true)

        // Given
        try enableDetailedTimings()
        let session = server.getInterceptedURLSession(delegate: nil)

        // When
        let url: URL = .mockRandom()
        _ = try await session.data(from: url)

        // Then
        await dd_fulfillment(for: [notifyInterceptionDidStart, notifyInterceptionDidComplete], timeout: 5, enforceOrder: true)
        _ = server.waitAndReturnRequests(count: 1)

        let interception = try XCTUnwrap(handler.interception(for: url))
        XCTAssertEqual(interception.trackingMode, .detailedTimings)
        XCTAssertNotNil(interception.metrics, "Should capture URLSessionTaskMetrics")
        XCTAssertEqual(interception.data?.count, 10, "Async data APIs deliver data through the swizzled private completion handler")
        XCTAssertNotNil(interception.completion, "Should capture completion")
    }

    func testDetailedTimings_forwardsMetricsAndDataToTheSessionDelegateExactlyOnce() throws {
        let (server, notifyInterceptionDidStart, notifyInterceptionDidComplete) = setupInterceptionTest()
        let sessionDelegateDidComplete = expectation(description: "Session delegate receives completion")

        // Given
        try enableDetailedTimings()
        let sessionDelegate = CountingDelegate()
        sessionDelegate.onComplete = { sessionDelegateDidComplete.fulfill() }
        let session = server.getInterceptedURLSession(delegate: sessionDelegate)

        // When
        let url: URL = .mockRandom()
        session.dataTask(with: url).resume()

        // Then
        wait(for: [notifyInterceptionDidStart, notifyInterceptionDidComplete, sessionDelegateDidComplete], timeout: 5)
        _ = server.waitAndReturnRequests(count: 1)

        XCTAssertEqual(sessionDelegate.metricsCount, 1, "The session delegate must receive the metrics exactly once")
        XCTAssertEqual(sessionDelegate.receivedBytes, 10, "The session delegate must receive the data exactly once")
        let interception = try XCTUnwrap(handler.interception(for: url))
        XCTAssertNotNil(interception.metrics)
        XCTAssertEqual(interception.data?.count, 10)
    }

    func testDetailedTimings_wrapsAnExistingTaskDelegate() throws {
        let (server, notifyInterceptionDidStart, notifyInterceptionDidComplete) = setupInterceptionTest()
        let taskDelegateDidComplete = expectation(description: "Task delegate receives completion")

        // Given
        try enableDetailedTimings()
        let session = server.getInterceptedURLSession(delegate: nil)
        let taskDelegate = CountingDelegate()
        taskDelegate.onComplete = { taskDelegateDidComplete.fulfill() }

        // When
        let url: URL = .mockRandom()
        let task = session.dataTask(with: url)
        task.delegate = taskDelegate
        task.resume()

        // Then
        let sdkDelegate = try XCTUnwrap(task.delegate as? DatadogURLSessionTaskDelegate, "The SDK task delegate replaces the task delegate once the task resumes")
        XCTAssertTrue(sdkDelegate.previousDelegate === taskDelegate, "The SDK task delegate must wrap the previous task delegate")

        wait(for: [notifyInterceptionDidStart, notifyInterceptionDidComplete, taskDelegateDidComplete], timeout: 5)
        _ = server.waitAndReturnRequests(count: 1)

        XCTAssertEqual(taskDelegate.metricsCount, 1, "The previous task delegate must receive the metrics exactly once")
        XCTAssertEqual(taskDelegate.receivedBytes, 10, "The previous task delegate must receive the data exactly once")
        XCTAssertNotNil(try XCTUnwrap(handler.interception(for: url)).metrics)
    }

    func testDetailedTimings_whenTaskDelegateDoesNotImplementCallbacks_itForwardsThemToTheSessionDelegate() throws {
        let (server, notifyInterceptionDidStart, notifyInterceptionDidComplete) = setupInterceptionTest()
        let sessionDelegateDidComplete = expectation(description: "Session delegate receives completion")

        // Given
        try enableDetailedTimings()
        let sessionDelegate = CountingDelegate()
        sessionDelegate.onComplete = { sessionDelegateDidComplete.fulfill() }
        let session = server.getInterceptedURLSession(delegate: sessionDelegate)

        // When - the task delegate implements none of the callbacks
        let url: URL = .mockRandom()
        let task = session.dataTask(with: url)
        task.delegate = EmptyTaskDelegate()
        task.resume()

        // Then
        wait(for: [notifyInterceptionDidStart, notifyInterceptionDidComplete, sessionDelegateDidComplete], timeout: 5)
        _ = server.waitAndReturnRequests(count: 1)

        XCTAssertEqual(sessionDelegate.metricsCount, 1, "The session delegate must receive the metrics exactly once")
        XCTAssertEqual(sessionDelegate.receivedBytes, 10, "The session delegate must receive the data exactly once")
    }

    func testDetailedTimings_forwardsCallbacksToAProxySessionDelegate() throws {
        let (server, notifyInterceptionDidStart, notifyInterceptionDidComplete) = setupInterceptionTest()
        let targetDidComplete = expectation(description: "Proxied delegate receives completion")

        // Given - a session delegate implementing callbacks through message forwarding (e.g. RxCocoa)
        try enableDetailedTimings()
        let target = CountingDelegate()
        target.onComplete = { targetDidComplete.fulfill() }
        let proxy = ForwardingDelegateProxy(target: target)
        let session = server.getInterceptedURLSession(delegate: proxy)

        // When
        session.dataTask(with: URL.mockRandom()).resume()

        // Then
        wait(for: [notifyInterceptionDidStart, notifyInterceptionDidComplete, targetDidComplete], timeout: 5)
        _ = server.waitAndReturnRequests(count: 1)

        XCTAssertEqual(target.metricsCount, 1, "The proxied delegate must receive the metrics exactly once")
        XCTAssertEqual(target.receivedBytes, 10, "The proxied delegate must receive the data exactly once")
    }

    func testDetailedTimings_whenPreviousDelegateFormsACircularChain_respondsToDoesNotRecurse() throws {
        // Given - a previous task delegate asking the SDK task delegate whether it responds to a selector
        let feature = try XCTUnwrap(core.get(feature: NetworkInstrumentationFeature.self))
        let circularDelegate = CircularDelegateProxy()
        let sdkDelegate = DatadogURLSessionTaskDelegate(previousDelegate: circularDelegate, task: .mockAny(), feature: feature)
        circularDelegate.forwardee = sdkDelegate

        // When
        let selector = #selector(URLSessionTaskDelegate.urlSession(_:task:didCompleteWithError:))
        let responds = sdkDelegate.responds(to: selector)

        // Then
        XCTAssertFalse(responds, "A circular responds(to:) chain must be broken instead of overflowing the stack")
        XCTAssertTrue(sdkDelegate.responds(to: #selector(URLSessionTaskDelegate.urlSession(_:task:didFinishCollecting:))))
    }

    func testDetailedTimings_whenTaskDelegateIsReleasedWithoutMetrics_itCompletesWithoutMetrics() throws {
        let feature = try XCTUnwrap(core.get(feature: NetworkInstrumentationFeature.self))
        var completed: [URLSessionTaskInterception] = []
        handler.onInterceptionDidComplete = { completed.append($0) }

        // Given
        let task = URLSessionTask.mockWith(request: .mockAny(), response: .mockAny())
        feature.intercept(task: task, with: nil, trackingMode: .detailedTimings)
        feature.task(task, didChangeToState: URLSessionTask.State.completed.rawValue)
        feature.flush()
        XCTAssertTrue(completed.isEmpty, "Must wait for metrics in detailed timings mode")

        // When - the SDK task delegate is released without receiving metrics (e.g. replaced by a delegate not forwarding them)
        autoreleasepool {
            _ = DatadogURLSessionTaskDelegate(previousDelegate: nil, task: task, feature: feature)
        }
        feature.flush()

        // Then
        XCTAssertEqual(completed.count, 1, "The interception must complete once, without metrics")
        XCTAssertNil(completed.first?.metrics)
        XCTAssertNotNil(completed.first?.fetchEndDate, "The approximate end date is used instead of metrics")
    }

    func testDetailedTimings_whenTaskDelegateIsReleasedAfterMetrics_itDoesNotCompleteTwice() throws {
        let feature = try XCTUnwrap(core.get(feature: NetworkInstrumentationFeature.self))
        var completed: [URLSessionTaskInterception] = []
        handler.onInterceptionDidComplete = { completed.append($0) }

        // Given
        let task = URLSessionTask.mockWith(request: .mockAny(), response: .mockAny())
        feature.intercept(task: task, with: nil, trackingMode: .detailedTimings)

        // When
        autoreleasepool {
            let sdkDelegate = DatadogURLSessionTaskDelegate(previousDelegate: nil, task: task, feature: feature)
            sdkDelegate.urlSession(.shared, task: task, didFinishCollecting: .mockAny())
        }
        feature.task(task, didChangeToState: URLSessionTask.State.completed.rawValue)
        feature.flush()

        // Then
        XCTAssertEqual(completed.count, 1)
        XCTAssertNotNil(completed.first?.metrics)
    }

    // MARK: - Configuration Resolution (Remote Configuration)

    func testResolve_whenNoRemoteTrace_itReturnsInCodeConfiguration() {
        XCTAssertNil(URLSessionInstrumentation.resolve(nil, applying: nil))
        let inCode = URLSessionInstrumentation(firstPartyHostsTracing: .trace(hosts: ["a.com"]), trackDetailedTimings: true)
        let resolved = URLSessionInstrumentation.resolve(inCode, applying: nil)
        XCTAssertEqual(resolved?.firstPartyHostsTracing?.firstPartyHosts.hosts, ["a.com"])
        XCTAssertEqual(resolved?.trackDetailedTimings, true)
    }

    func testResolve_whenRemoteTraceProvidesHosts_itConfiguresTracingWithoutInCodeConfiguration() throws {
        let trace = RemoteConfiguration.Trace(
            sampleRate: 55,
            traceContextInjection: .all,
            tracedHosts: [.init(host: "api.example.com", propagatorTypes: [.datadog, .b3])]
        )

        let resolved = try XCTUnwrap(URLSessionInstrumentation.resolve(nil, applying: trace))

        let tracing = try XCTUnwrap(resolved.firstPartyHostsTracing)
        XCTAssertEqual(tracing.firstPartyHosts, FirstPartyHosts(["api.example.com": [.datadog, .b3]]))
        XCTAssertEqual(tracing.sampleRate, 55)
        XCTAssertEqual(tracing.traceControlInjection, .all)
        XCTAssertFalse(resolved.trackDetailedTimings, "Remote configuration does not enable detailed timings")
    }

    func testResolve_whenRemoteTraceOmitsSampleRateAndInjection_itKeepsInCodeValues() throws {
        let inCode = URLSessionInstrumentation(firstPartyHostsTracing: .trace(hosts: ["in-code.com"], sampleRate: 30, traceControlInjection: .all))
        let trace = RemoteConfiguration.Trace(tracedHosts: [.init(host: "remote.com", propagatorTypes: [.b3])])

        let tracing = try XCTUnwrap(URLSessionInstrumentation.resolve(inCode, applying: trace)?.firstPartyHostsTracing)

        XCTAssertEqual(tracing.firstPartyHosts, FirstPartyHosts(["remote.com": [.b3]]))
        XCTAssertEqual(tracing.sampleRate, 30)
        XCTAssertEqual(tracing.traceControlInjection, .all)
    }

    func testResolve_whenRemoteTraceOmitsHosts_itUpdatesInCodeSampleRateOnly() throws {
        let inCode = URLSessionInstrumentation(firstPartyHostsTracing: .trace(hosts: ["in-code.com"], sampleRate: 20, traceControlInjection: .all))
        let trace = RemoteConfiguration.Trace(sampleRate: 0, tracedHosts: nil)

        let tracing = try XCTUnwrap(URLSessionInstrumentation.resolve(inCode, applying: trace)?.firstPartyHostsTracing)

        XCTAssertEqual(tracing.firstPartyHosts.hosts, ["in-code.com"])
        XCTAssertEqual(tracing.sampleRate, 0)
        XCTAssertEqual(tracing.traceControlInjection, .all)
    }

    func testResolve_whenRemoteTraceHasEmptyHosts_itClearsTracingButKeepsDetailedTimings() throws {
        let inCode = URLSessionInstrumentation(firstPartyHostsTracing: .trace(hosts: ["in-code.com"]), trackDetailedTimings: true)

        let resolved = try XCTUnwrap(URLSessionInstrumentation.resolve(inCode, applying: .init(tracedHosts: [])))

        XCTAssertNil(resolved.firstPartyHostsTracing)
        XCTAssertTrue(resolved.trackDetailedTimings)
    }

    func testResolve_whenRemoteTraceConfiguresNothingAndNoInCodeConfiguration_itReturnsNil() {
        XCTAssertNil(URLSessionInstrumentation.resolve(nil, applying: .init(tracedHosts: [])))
        XCTAssertNil(URLSessionInstrumentation.resolve(nil, applying: .init(sampleRate: 42, tracedHosts: nil)))
    }

    func testRegister_itAppliesTheCoreRemoteTraceOnTopOfInCodeConfiguration() throws {
        let core = SingleFeatureCoreMock<NetworkInstrumentationFeature>()
        core.remoteConfiguration = RemoteConfiguration(
            trace: .init(sampleRate: 55, tracedHosts: [.init(host: "remote.com", propagatorTypes: [.tracecontext])])
        )

        try core.register(urlSessionInstrumentation: .init(firstPartyHostsTracing: .trace(hosts: ["in-code.com"]), trackDetailedTimings: true))

        let tracing = try XCTUnwrap(core.urlSessionInstrumentation.firstPartyHostsTracing)
        XCTAssertEqual(tracing.firstPartyHosts, FirstPartyHosts(["remote.com": [.tracecontext]]))
        XCTAssertEqual(tracing.sampleRate, 55)
        XCTAssertTrue(core.urlSessionInstrumentation.trackDetailedTimings)
    }

    func testRegister_whenNeitherInCodeNorRemoteConfigurationSetsIt_itRegistersNothing() throws {
        let core = SingleFeatureCoreMock<NetworkInstrumentationFeature>()

        try core.register(urlSessionInstrumentation: nil)

        XCTAssertNil(core.get(feature: NetworkInstrumentationFeature.self))
    }

    // MARK: - One Injector Per Request

    func testWhenAddingHandlers_itKeepsThemOrderedByPrecedence() throws {
        let feature = try XCTUnwrap(core.get(feature: NetworkInstrumentationFeature.self))
        feature.handlers = []
        let trace1 = URLSessionHandlerMock(precedence: .trace)
        let rum = URLSessionHandlerMock(precedence: .rum)
        let trace2 = URLSessionHandlerMock(precedence: .trace)

        // When
        feature.add(handler: trace1)
        feature.add(handler: rum)
        feature.add(handler: trace2)

        // Then
        let handlers = feature.handlers.compactMap { $0 as? URLSessionHandlerMock }
        XCTAssertTrue(handlers[0] === rum)
        XCTAssertTrue(handlers[1] === trace1)
        XCTAssertTrue(handlers[2] === trace2)
    }

    func testGivenSeveralHandlersRecordingRequest_itOnlyAsksTheHighestPrecedenceOneToModifyIt() throws {
        // Given
        try configureFirstPartyHosts(["example.com": [.datadog]])
        let feature = try XCTUnwrap(core.get(feature: NetworkInstrumentationFeature.self))
        feature.handlers = []
        let trace = URLSessionHandlerMock(precedence: .trace)
        let rum = URLSessionHandlerMock(precedence: .rum)
        feature.add(handler: trace) // registered first, as when Trace is enabled before RUM
        feature.add(handler: rum)

        var traceMutations = 0
        var rumMutations = 0
        trace.onRequestMutation = { _, _, _ in traceMutations += 1 }
        rum.onRequestMutation = { _, _, _ in rumMutations += 1 }

        // When
        _ = feature.intercept(request: URLRequest(url: URL(string: "https://example.com/resource")!))

        // Then
        XCTAssertEqual(rumMutations, 1, "The handler with the highest precedence injects the trace context")
        XCTAssertEqual(traceMutations, 0, "Other handlers must not inject a second trace context")
    }

    func testGivenHighestPrecedenceHandlerDoesNotRecordRequest_itAsksTheNextOneToModifyIt() throws {
        // Given
        try configureFirstPartyHosts(["example.com": [.datadog]])
        let feature = try XCTUnwrap(core.get(feature: NetworkInstrumentationFeature.self))
        feature.handlers = []
        let trace = URLSessionHandlerMock(precedence: .trace)
        let rum = URLSessionHandlerMock(precedence: .rum)
        rum.recordsRequest = { _ in false } // e.g. a URL on RUM's disallow list
        feature.add(handler: rum)
        feature.add(handler: trace)

        var traceMutations = 0
        var rumMutations = 0
        trace.onRequestMutation = { _, _, _ in traceMutations += 1 }
        rum.onRequestMutation = { _, _, _ in rumMutations += 1 }

        // When
        _ = feature.intercept(request: URLRequest(url: URL(string: "https://example.com/resource")!))

        // Then
        XCTAssertEqual(rumMutations, 0)
        XCTAssertEqual(traceMutations, 1)
    }

    func testGivenThirdPartyRequest_itDoesNotAskAnyHandlerToModifyIt() throws {
        // Given
        try configureFirstPartyHosts(["example.com": [.datadog]])
        let feature = try XCTUnwrap(core.get(feature: NetworkInstrumentationFeature.self))
        var mutations = 0
        handler.onRequestMutation = { _, _, _ in mutations += 1 }

        // When
        let (_, context) = feature.intercept(request: URLRequest(url: URL(string: "https://third-party.com/resource")!))

        // Then
        XCTAssertEqual(mutations, 0)
        XCTAssertNil(context)
    }

    // MARK: - Content Validation

    func testAutomaticMode_whenTaskIsCancelled_itCapturesError() throws {
        let notifyInterceptionDidStart = expectation(description: "Notify interception did start")
        let notifyInterceptionDidComplete = expectation(description: "Notify interception did complete")

        handler.onInterceptionDidStart = { _ in notifyInterceptionDidStart.fulfill() }
        handler.onInterceptionDidComplete = { _ in notifyInterceptionDidComplete.fulfill() }

        // Given - Enable automatic mode
        try URLSessionInstrumentation.enableOrThrow(in: core)

        // Use real URLSession (not mock) to test actual cancellation behavior
        let session = URLSession(configuration: .ephemeral)

        // When - Create task to an unreachable IP address (TEST-NET-1, guaranteed to not respond quickly)
        // This ensures the task will still be running when we cancel it
        let url = URL(string: "https://192.0.2.0:9999")! // TEST-NET-1: Reserved for documentation, never responds
        let task = session.dataTask(with: url)
        task.resume()
        task.cancel() // Cancel the task while it's still running

        // Then
        wait(
            for: [
                notifyInterceptionDidStart,
                notifyInterceptionDidComplete
            ],
            timeout: 5,
            enforceOrder: true
        )

        let interception = try XCTUnwrap(handler.interceptions.first).value
        XCTAssertEqual(interception.trackingMode, .automatic, "Task should be in automatic mode")
        XCTAssertNil(interception.metrics, "Automatic mode should not capture URLSessionTaskMetrics")

        let completion = try XCTUnwrap(interception.completion, "Should capture completion")
        let error = try XCTUnwrap(completion.error, "Should capture cancellation error") as NSError
        XCTAssertEqual(error.domain, NSURLErrorDomain, "Error should be NSURLError")
        XCTAssertEqual(error.code, NSURLErrorCancelled, "Error should be NSURLErrorCancelled")
    }

    func testGivenDetailedTimings_whenTaskCompletesWithFailure_itCapturesError() throws {
        let expectedError = NSError(domain: "network", code: 999, userInfo: [NSLocalizedDescriptionKey: "some error"])
        let (server, _, _) = setupInterceptionTest(error: expectedError)

        let dateBeforeRequest = Date()

        // Given
        let delegate = SessionDataDelegateMock()
        try URLSessionInstrumentation.enableOrThrow(in: core)
        try enableDetailedTimings()
        let session = server.getInterceptedURLSession(delegate: delegate)

        // When
        let url = URL.mockRandom()
        session.dataTask(with: url).resume()

        // Then
        _ = server.waitAndReturnRequests(count: 1)

        waitForExpectations(timeout: 5, handler: nil)
        let dateAfterRequest = Date()

        let interception = try XCTUnwrap(handler.interception(for: url))

        // Detailed timings mode captures metrics and completion (even on failure)
        XCTAssertEqual(interception.trackingMode, .detailedTimings, "Task should use detailed timings mode")

        let metrics = try XCTUnwrap(interception.metrics, "Should capture metrics even on failure")
        XCTAssertGreaterThan(metrics.fetch.start, dateBeforeRequest)
        XCTAssertLessThan(metrics.fetch.end, dateAfterRequest)

        // Data is NOT captured without completion handler
        XCTAssertNil(interception.data, "Data not captured without completion handler")

        // Error is captured via setState
        let completion = try XCTUnwrap(interception.completion, "Should capture completion")
        XCTAssertEqual((completion.error as? NSError)?.localizedDescription, "some error")
    }

    func testGivenDetailedTimings_whenTaskCompletesWithSuccess_itCapturesAllValues() throws {
        let (server, _, _) = setupInterceptionTest()

        let dateBeforeRequest = Date()

        // Given
        let delegate = SessionDataDelegateMock()
        try URLSessionInstrumentation.enableOrThrow(in: core)
        try enableDetailedTimings()
        let session = server.getInterceptedURLSession(delegate: delegate)

        // When
        let url = URL.mockRandom()
        session.dataTask(with: url).resume()

        // Then
        _ = server.waitAndReturnRequests(count: 1)

        waitForExpectations(timeout: 5, handler: nil)
        let dateAfterRequest = Date()

        let interception = try XCTUnwrap(handler.interception(for: url))

        // Detailed timings mode captures metrics and completion
        XCTAssertEqual(interception.trackingMode, .detailedTimings, "Task should use detailed timings mode")

        let metrics = try XCTUnwrap(interception.metrics, "Should capture metrics")
        XCTAssertGreaterThan(metrics.fetch.start, dateBeforeRequest)
        XCTAssertLessThan(metrics.fetch.end, dateAfterRequest)

        // Data is captured through the SDK task delegate `didReceive` callback
        XCTAssertNotNil(interception.data, "Data should be captured through the SDK task delegate")
        XCTAssertNotNil(interception.responseSize, "Should capture response size")
        XCTAssertGreaterThan(interception.responseSize ?? 0, 0, "Response size should be greater than 0")

        // Completion is captured via setState
        let completion = try XCTUnwrap(interception.completion, "Should capture completion")
        XCTAssertNil(completion.error, "Should capture no error")
    }

    func testGivenAutomaticMode_whenTaskWithoutCompletionHandler_itCapturesBasicValues() throws {
        let (server, notifyInterceptionDidStart, notifyInterceptionDidComplete) = setupInterceptionTest()

        // Given - Enable only automatic mode
        try URLSessionInstrumentation.enableOrThrow(in: core)
        let session = server.getInterceptedURLSession(delegate: nil)

        // When - Task WITHOUT completion handler
        let url = URL.mockRandom()
        session.dataTask(with: url).resume()

        // Then
        wait(
            for: [
                notifyInterceptionDidStart,
                notifyInterceptionDidComplete
            ],
            timeout: 5,
            enforceOrder: true
        )
        _ = server.waitAndReturnRequests(count: 1)

        XCTAssertEqual(handler.interceptions.count, 1, "Should capture 1 interception")

        let interception = try XCTUnwrap(handler.interception(for: url))

        // Automatic mode captures basic values
        XCTAssertEqual(interception.trackingMode, .automatic, "Should be in automatic mode")
        XCTAssertNil(interception.metrics, "Automatic mode should not capture detailed metrics")

        // Duration: captured via setState
        XCTAssertNotNil(interception.completion, "Should capture completion for duration")

        // Status: captured via task.response in setState
        XCTAssertEqual(interception.completion?.httpResponse?.statusCode, 200, "Should capture status code")

        // Size: captured via task.countOfBytesReceived in setState
        XCTAssertNotNil(interception.responseSize, "Should capture response size for automatic mode")
        XCTAssertGreaterThan(interception.responseSize ?? 0, 0, "Response size should be greater than 0")
        // Data itself is NOT captured without completion handler or delegate
        XCTAssertNil(interception.data, "Data not captured without completion handler or delegate")

        // Errors: captured via task.error in setState
        XCTAssertNil(interception.completion?.error, "Should capture error status")

        // Request: captured
        XCTAssertEqual(interception.request.url, url, "Should capture request URL")
    }

    func testGivenAutomaticMode_whenTaskWithCompletionHandler_itCapturesAllBasicValues() throws {
        let notifyInterceptionDidStart = expectation(description: "Notify interception did start")
        let notifyInterceptionDidComplete = expectation(description: "Notify interception did complete")

        let randomData: Data = .mockRandom()
        let server = ServerMock(delivery: .success(response: .mockResponseWith(statusCode: 200), data: randomData), skipIsMainThreadCheck: true)

        handler.onInterceptionDidStart = { _ in notifyInterceptionDidStart.fulfill() }
        handler.onInterceptionDidComplete = { _ in notifyInterceptionDidComplete.fulfill() }
        scopeHandler(to: server)

        // Given - Enable only automatic mode
        try URLSessionInstrumentation.enableOrThrow(in: core)
        let session = server.getInterceptedURLSession(delegate: nil)

        // When - Task WITH completion handler
        let url = URL.mockRandom()
        session.dataTask(with: url) { _, _, _ in }.resume()

        // Then
        wait(
            for: [
                notifyInterceptionDidStart,
                notifyInterceptionDidComplete
            ],
            timeout: 5,
            enforceOrder: true
        )
        _ = server.waitAndReturnRequests(count: 1)

        XCTAssertEqual(handler.interceptions.count, 1, "Should capture 1 interception")

        let interception = try XCTUnwrap(handler.interception(for: url))

        // Automatic mode captures all basic values when completion handler is present
        XCTAssertEqual(interception.trackingMode, .automatic, "Should be in automatic mode")
        XCTAssertNil(interception.metrics, "Automatic mode should not capture detailed metrics")

        // Duration: captured
        let completion = try XCTUnwrap(interception.completion, "Should capture completion for duration")

        // Status: captured
        XCTAssertEqual(completion.httpResponse?.statusCode, 200, "Should capture status code")

        // Size: captured via completion handler data
        XCTAssertEqual(interception.data, randomData, "Should capture response data via completion handler")
        XCTAssertNotNil(interception.responseSize, "Should capture response size")

        // Errors: captured
        XCTAssertNil(completion.error, "Should capture error status")

        // Request: captured
        XCTAssertEqual(interception.request.url, url, "Should capture request URL")
    }

    func testGivenAutomaticMode_whenTaskCompletesWithFailure_itCapturesError() throws {
        let testError = NSError(domain: "test", code: 123, userInfo: nil)
        let (server, notifyInterceptionDidStart, notifyInterceptionDidComplete) = setupInterceptionTest(error: testError)

        // Given - Enable only automatic mode
        try URLSessionInstrumentation.enableOrThrow(in: core)
        let session = server.getInterceptedURLSession(delegate: nil)

        // When - Task that fails with error
        let url = URL.mockRandom()
        session.dataTask(with: url).resume()

        // Then
        wait(
            for: [
                notifyInterceptionDidStart,
                notifyInterceptionDidComplete
            ],
            timeout: 5,
            enforceOrder: true
        )
        _ = server.waitAndReturnRequests(count: 1)

        let interception = try XCTUnwrap(handler.interception(for: url))

        // Should capture error
        XCTAssertEqual(interception.trackingMode, .automatic, "Should be in automatic mode")
        XCTAssertNil(interception.metrics, "Automatic mode should not capture metrics")
        XCTAssertNil(interception.data, "Data not captured when task fails")
        XCTAssertEqual(interception.responseSize, 0, "Response size should be 0 for failed tasks")
        XCTAssertNotNil(interception.startDate, "Should capture approximate start date")
        XCTAssertNotNil(interception.endDate, "Should capture approximate end date")
        let completion = try XCTUnwrap(interception.completion, "Should capture completion")
        XCTAssertNotNil(completion.error, "Should capture error")
        XCTAssertEqual((completion.error as? NSError)?.code, 123, "Should capture correct error code")
    }

    @available(iOS 16, tvOS 16, watchOS 8, *)
    func testGivenDetailedTimings_whenUsingAsyncAPI_itCapturesAllValues() async throws {
        /// Testing only 16.0 or above because 15.0 has ThreadSanitizer issues with async APIs
        let expectedError = NSError(domain: "network", code: 999, userInfo: [NSLocalizedDescriptionKey: "some error"])
        let (server, notifyInterceptionDidStart, notifyInterceptionDidComplete) = setupInterceptionTest(error: expectedError, skipIsMainThreadCheck: true, expectedFulfillmentCount: 2)

        let dateBeforeAnyRequests = Date()

        // Given
        let delegate = SessionDataDelegateMock()
        try URLSessionInstrumentation.enableOrThrow(in: core)
        try enableDetailedTimings()
        let session = server.getInterceptedURLSession()

        // When
        _ = try? await session.data(from: .mockRandom(), delegate: delegate) // intercepted
        _ = try? await session.data(for: URLRequest(url: .mockRandom()), delegate: delegate) // intercepted

        // Then
        await dd_fulfillment(
            for: [
                notifyInterceptionDidStart,
                notifyInterceptionDidComplete
            ],
            timeout: 5,
            enforceOrder: true
        )

        _ = server.waitAndReturnRequests(count: 2)

        let dateAfterAllRequests = Date()

        XCTAssertEqual(handler.interceptions.count, 2, "Interceptor should record metrics for 2 tasks")

        handler.interceptions.forEach { id, interception in
            XCTAssertEqual(interception.trackingMode, .detailedTimings, "Task should use detailed timings mode")
            XCTAssertNotNil(interception.metrics, "Should capture metrics for \(id)")
            XCTAssertGreaterThan(interception.metrics?.fetch.start ?? .distantPast, dateBeforeAnyRequests)
            XCTAssertLessThan(interception.metrics?.fetch.end ?? .distantFuture, dateAfterAllRequests)
            XCTAssertNil(interception.data, "Data should not be recorded for \(id)")
            XCTAssertEqual(interception.responseSize, 0, "Response size should be 0 for failed tasks")
            XCTAssertNotNil(interception.completion, "Should capture completion for \(id)")
            XCTAssertEqual((interception.completion?.error as? NSError)?.localizedDescription, "some error")
        }
    }

    // MARK: - Usage

    func testAutomaticMode_enabledOnlyOnce() throws {
        // Given - Enable automatic mode
        try URLSessionInstrumentation.enableOrThrow(in: core)

        // When - Try to enable again
        try URLSessionInstrumentation.enableOrThrow(in: core)

        // Then - Should not crash or cause issues (idempotent)
        let feature = try XCTUnwrap(core.get(feature: NetworkInstrumentationFeature.self))
        XCTAssertNotNil(feature)
    }

    func testWhenEnableAutomaticModeTwice_thenItPrintsAWarning() throws {
        let dd = DD.mockWith(logger: CoreLoggerMock())
        defer { dd.reset() }

        try URLSessionInstrumentation.enableOrThrow(in: core)
        try URLSessionInstrumentation.enableOrThrow(in: core)

        // Then
        XCTAssertEqual(
            dd.logger.debugLog?.message,
            "Automatic network instrumentation is already enabled."
        )
    }

    // MARK: - Filtering Out Intake Requests

    func testAutomaticMode_doesNotTrackSDKRequests() throws {
        // Given - Enable automatic mode
        try URLSessionInstrumentation.enableOrThrow(in: core)

        // Create a real URLSession
        let session = URLSession(configuration: .ephemeral)

        // Track if any requests with DD-API-KEY are intercepted
        var interceptedSDKRequests: [URLSessionTaskInterception] = []
        handler.onInterceptionDidStart = { interception in
            interceptedSDKRequests.append(interception)
        }

        // When - Make a request to a custom endpoint with DD-API-KEY header (simulating SDK internal request)
        let customEndpointURL = URL(string: "http://custom-endpoint.example.com/api/v2/intake")!
        var request = URLRequest(url: customEndpointURL)
        request.setValue(.mockRandom(), forHTTPHeaderField: "DD-API-KEY")

        let taskCompleted = expectation(description: "Task completed")
        let task = session.dataTask(with: request) { _, _, _ in
            taskCompleted.fulfill()
        }
        task.resume()
        task.cancel()

        // Wait for the cancellation completion.
        wait(for: [taskCompleted], timeout: 1)

        // Then - Verify SDK request with DD-API-KEY was not intercepted
        XCTAssertEqual(interceptedSDKRequests.count, 0, "Should not intercept SDK requests with DD-API-KEY header, even to custom endpoints")
    }

    func testAutomaticMode_doesNotTrackSDKRequestsAuthenticatedWithClientToken() throws {
        // Given - Enable automatic mode
        try URLSessionInstrumentation.enableOrThrow(in: core)

        let session = URLSession(configuration: .ephemeral)

        var interceptedSDKRequests: [URLSessionTaskInterception] = []
        handler.onInterceptionDidStart = { interception in
            interceptedSDKRequests.append(interception)
        }

        // When - Make a request with DD-CLIENT-TOKEN (used by the profiling quota admission API)
        let quotaURL = URL(string: "http://custom-endpoint.example.com/api/v2/profiling/quota?session_id=test")!
        var request = URLRequest(url: quotaURL)
        request.setValue(.mockRandom(), forHTTPHeaderField: "DD-CLIENT-TOKEN")

        let taskCompleted = expectation(description: "Task completed")
        let task = session.dataTask(with: request) { _, _, _ in
            taskCompleted.fulfill()
        }
        task.resume()
        task.cancel()

        // Wait for the cancellation completion.
        wait(for: [taskCompleted], timeout: 1)

        // Then
        XCTAssertEqual(interceptedSDKRequests.count, 0, "Should not intercept SDK requests with DD-CLIENT-TOKEN header")
    }

    func testAutomaticMode_doesNotTrackSDKRequestsMarkedInternal() throws {
        // Given - Enable automatic mode
        try URLSessionInstrumentation.enableOrThrow(in: core)

        let session = URLSession(configuration: .ephemeral)

        var interceptedSDKRequests: [URLSessionTaskInterception] = []
        handler.onInterceptionDidStart = { interception in
            interceptedSDKRequests.append(interception)
        }

        // When - Make a request to a public CDN endpoint marked internal (e.g. Remote Configuration
        // fetch), which cannot carry DD-API-KEY/DD-CLIENT-TOKEN since those must not reach a public CDN.
        let cdnURL = URL(string: "http://custom-endpoint.example.com/v1/remote-configuration.json")!
        var request = URLRequest(url: cdnURL)
        URLRequestBuilder.markAsInternal(&request)

        let taskCompleted = expectation(description: "Task completed")
        let task = session.dataTask(with: request) { _, _, _ in
            taskCompleted.fulfill()
        }
        task.resume()
        task.cancel()

        // Wait for the cancellation completion.
        wait(for: [taskCompleted], timeout: 1)

        // Then - Verify SDK request marked internal was not intercepted
        XCTAssertEqual(interceptedSDKRequests.count, 0, "Should not intercept SDK requests marked internal via URLRequestBuilder.markAsInternal")
    }

    func testAutomaticMode_doesNotTrackDatadogSDKTestingRequests() throws {
        // Given - Enable automatic mode
        try URLSessionInstrumentation.enableOrThrow(in: core)

        let session = URLSession(configuration: .ephemeral)

        var intercepted: [URLSessionTaskInterception] = []
        handler.onInterceptionDidStart = { intercepted.append($0) }

        // When - Simulate `DatadogSDKTesting`'s CI Visibility upload: it hits citestcycle intake
        // authenticated with `DD-API-KEY` but without our SDK's internal `DD-REQUEST-ID` header.
        let citestcycleURL = URL(string: "https://citestcycle-intake.datadoghq.com/api/v2/citestcycle")!
        var request = URLRequest(url: citestcycleURL)
        request.setValue(.mockRandom(), forHTTPHeaderField: "DD-API-KEY")

        let taskCompleted = expectation(description: "Task completed")
        let task = session.dataTask(with: request) { _, _, _ in taskCompleted.fulfill() }
        task.resume()
        task.cancel()

        wait(for: [taskCompleted], timeout: 5)

        // Then
        XCTAssertEqual(intercepted.count, 0, "Should not intercept DatadogSDKTesting CI Visibility uploads (DD-API-KEY without DD-REQUEST-ID)")
    }

    /// Regression test: the resume swizzle is process-global, so foreign URLSession activity in
    /// the test process (e.g. `DatadogSDKTesting`) was reaching the test handler and over-fulfilling
    /// expectations with `NSInternalInconsistencyException: multiple calls made to -[XCTestExpectation fulfill]`.
    /// `setupInterceptionTest` defends against this via `shouldInterceptRequest`; this test verifies
    /// that a foreign request is not observed.
    func testAutomaticMode_handlerIgnoresForeignURLSessionTraffic() throws {
        let (server, notifyInterceptionDidStart, notifyInterceptionDidComplete) = setupInterceptionTest()

        try URLSessionInstrumentation.enableOrThrow(in: core)

        // Foreign URLSession not produced by `ServerMock` — simulates any other framework using
        // URLSession in the same process.
        let foreignSession = URLSession(configuration: .ephemeral)
        let foreignTask = foreignSession.dataTask(with: URL(string: "http://example.invalid/foreign")!)
        foreignTask.resume()
        foreignTask.cancel() // resume hook has already fired; short-circuit any real network IO

        // Real test traffic through the `ServerMock`-backed session.
        let session = server.getInterceptedURLSession()
        let task = session.dataTask(with: URL.mockAny())

        // The rest of this test depends on `httpAdditionalHeaders` having the UUID
        // on `task.currentRequest` so ServerMock can recognize its own session.
        let currentRequest = try XCTUnwrap(task.currentRequest)
        XCTAssertTrue(server.isMyRequest(currentRequest), "ServerMock should recognize its own session's task")

        task.resume()

        wait(
            for: [notifyInterceptionDidStart, notifyInterceptionDidComplete],
            timeout: 5,
            enforceOrder: true
        )
        _ = server.waitAndReturnRequests(count: 1)

        XCTAssertEqual(handler.interceptions.count, 1, "Only the `ServerMock`-backed request should be captured")
        let interception = try XCTUnwrap(handler.interceptions.first).value
        XCTAssertEqual(interception.request.url, URL.mockAny(), "Should be the `ServerMock` task, not the foreign one")
    }

    // MARK: - URLSessionTask Interception

    func testWhenInterceptingTaskWithTraceContext_itRegistersIt() throws {
        let traceContext = TraceContext(traceID: .mock(1, 1), spanID: .mock(2), parentSpanID: nil, sampleRate: .mockRandom(), samplingPriority: .mockRandom(), samplingDecisionMaker: .mockRandom(), rumSessionId: .mockAny())

        // When
        let feature = try XCTUnwrap(core.get(feature: NetworkInstrumentationFeature.self))

        feature.intercept(
            task: .mockAny(),
            with: NetworkInstrumentationFeature.RequestInstrumentationContext(traceContext: traceContext, capturedState: nil),
            trackingMode: .mockRandom()
        )

        feature.flush()

        // Then
        let interception = try XCTUnwrap(handler.interceptions.first?.value)
        XCTAssertEqual(interception.trace, traceContext, "It should register the injected Trace Context")
    }

    // MARK: - isSupportedForInstrumentation

    func testIsSupportedForInstrumentation_returnsTrueForDataTask() {
        let session = URLSession(configuration: .ephemeral)
        let task = session.dataTask(with: URL.mockAny())
        defer { task.cancel() }
        XCTAssertTrue(task.isSupportedForInstrumentation)
    }

    func testIsSupportedForInstrumentation_returnsTrueForUploadTask() {
        let session = URLSession(configuration: .ephemeral)
        let task = session.uploadTask(with: URLRequest(url: URL.mockAny()), from: Data())
        defer { task.cancel() }
        XCTAssertTrue(task.isSupportedForInstrumentation)
    }

    func testIsSupportedForInstrumentation_returnsTrueForDownloadTask() {
        let session = URLSession(configuration: .ephemeral)
        let task = session.downloadTask(with: URL.mockAny())
        defer { task.cancel() }
        XCTAssertTrue(task.isSupportedForInstrumentation)
    }

    func testIsSupportedForInstrumentation_returnsTrueForWebSocketTask() {
        let session = URLSession(configuration: .ephemeral)
        let task = session.webSocketTask(with: URL(string: "wss://example.com")!)
        defer { task.cancel() }
        XCTAssertTrue(task.isSupportedForInstrumentation)
    }

    func testIsSupportedForInstrumentation_returnsTrueForStreamTask() {
        let session = URLSession(configuration: .ephemeral)
        let task = session.streamTask(withHostName: "example.com", port: 80)
        defer { task.cancel() }
        XCTAssertTrue(task.isSupportedForInstrumentation)
    }

    func testIsSupportedForInstrumentation_returnsFalseForUnsupportedAVTaskTypes() {
        let unsupportedClassNames = [
            "AVAssetDownloadTask",
            "NSURLSessionAVAssetDownloadTask",
            "AVAggregateAssetDownloadTask",
            "NSURLSessionAVAggregateAssetDownloadTask",
            "__NSCFBackgroundAVAssetDownloadTask"
        ]
        for className in unsupportedClassNames {
            guard let task = NSClassFromString(className)?.alloc() as? URLSessionTask else {
                continue // class unavailable on this platform/OS version
            }
            XCTAssertFalse(task.isSupportedForInstrumentation, "\(className) should not be instrumented")
        }
    }

    // MARK: - Crash regression: resume() on various task types

    func testWebSocketTask_resumeDoesNotCrash() throws {
        // Regression: verify that resuming a WebSocketTask with the swizzle installed doesn't crash.
        // The crash in interceptResume is synchronous, so no real connection is needed — we cancel immediately.
        try URLSessionInstrumentation.enableOrThrow(in: core)
        let session = URLSession(configuration: .ephemeral)
        let task = session.webSocketTask(with: URL(string: "wss://example.com")!)
        task.resume()
        task.cancel()

        let feature = try XCTUnwrap(core.get(feature: NetworkInstrumentationFeature.self))
        feature.flush()
        // No crash = pass. WebSocketTask is a supported type and should be tracked.
        XCTAssertEqual(handler.interceptions.count, 1)
    }

    func testStreamTask_resumeDoesNotCrash() throws {
        // Regression: verify that resuming a StreamTask with the swizzle installed doesn't crash.
        try URLSessionInstrumentation.enableOrThrow(in: core)
        let session = URLSession(configuration: .ephemeral)
        let task = session.streamTask(withHostName: "example.com", port: 80)
        task.resume()
        task.cancel()

        let feature = try XCTUnwrap(core.get(feature: NetworkInstrumentationFeature.self))
        feature.flush()
        // No crash = pass. StreamTask is a supported type and should be tracked.
        XCTAssertEqual(handler.interceptions.count, 1)
    }

    // MARK: - First Party Hosts

    func testAutomaticMode_detectsFirstPartyHosts() throws {
        let notifyInterceptionDidStart = expectation(description: "Notify interception did start")
        let server = ServerMock(delivery: .success(response: .mockResponseWith(statusCode: 200), data: .mock(ofSize: 10)), skipIsMainThreadCheck: true)
        scopeHandler(to: server)

        // Given - Configure first-party hosts
        let url = URL(string: "https://api.example.com")!
        try configureFirstPartyHosts([url.host!: [.datadog]])

        handler.onInterceptionDidStart = { interception in
            // Then - First-party host is detected in automatic mode
            XCTAssertTrue(interception.isFirstPartyRequest, "First-party host should be detected in automatic mode")
            notifyInterceptionDidStart.fulfill()
        }

        // Enable automatic mode only
        try URLSessionInstrumentation.enableOrThrow(in: core)
        let session = server.getInterceptedURLSession(delegate: nil)

        // When
        let request = URLRequest(url: url)
        session.dataTask(with: request).resume()

        // Then
        waitForExpectations(timeout: 5, handler: nil)
        _ = server.waitAndReturnRequests(count: 1)
    }

    func testAutomaticMode_injectsTraceHeadersForFirstPartyHosts() throws {
        let notifyRequestMutation = expectation(description: "Notify request mutation")
        let notifyInterceptionDidStart = expectation(description: "Notify interception did start")
        let server = ServerMock(delivery: .success(response: .mockResponseWith(statusCode: 200), data: .mock(ofSize: 10)), skipIsMainThreadCheck: true)
        scopeHandler(to: server)

        // Given - Configure first-party hosts
        let url = URL(string: "https://api.example.com")!
        try configureFirstPartyHosts([url.host!: [.datadog, .tracecontext]])

        var capturedHeaderTypes: Set<TracingHeaderType>?
        handler.onRequestMutation = { _, headerTypes, _ in
            capturedHeaderTypes = headerTypes
            notifyRequestMutation.fulfill()
        }
        handler.onInterceptionDidStart = { interception in
            XCTAssertTrue(interception.isFirstPartyRequest, "Should be detected as first-party request")
            notifyInterceptionDidStart.fulfill()
        }

        // Enable automatic mode only
        try URLSessionInstrumentation.enableOrThrow(in: core)
        let session = server.getInterceptedURLSession(delegate: nil)

        // When
        let request = URLRequest(url: url)
        session.dataTask(with: request).resume()

        // Then - Verify request mutation (header injection) was called with correct header types
        waitForExpectations(timeout: 5, handler: nil)
        XCTAssertEqual(capturedHeaderTypes, [.datadog, .tracecontext], "Should pass configured header types for injection")
        _ = server.waitAndReturnRequests(count: 1)
    }

    func testAutomaticMode_doesNotInjectHeadersForThirdPartyHosts() throws {
        let notifyInterceptionDidStart = expectation(description: "Notify interception did start")
        let server = ServerMock(delivery: .success(response: .mockResponseWith(statusCode: 200), data: .mock(ofSize: 10)), skipIsMainThreadCheck: true)
        scopeHandler(to: server)

        // Given - Configure first-party hosts that don't match the request URL
        try configureFirstPartyHosts(["api.first-party.com": [.datadog]])

        var requestMutationCalled = false
        handler.onRequestMutation = { _, _, _ in
            requestMutationCalled = true
        }
        handler.onInterceptionDidStart = { interception in
            XCTAssertFalse(interception.isFirstPartyRequest, "Should NOT be detected as first-party request")
            notifyInterceptionDidStart.fulfill()
        }

        // Enable automatic mode
        try URLSessionInstrumentation.enableOrThrow(in: core)
        let session = server.getInterceptedURLSession(delegate: nil)

        // When - Request to third-party URL
        let thirdPartyURL = URL(string: "https://api.third-party.com/endpoint")!
        session.dataTask(with: URLRequest(url: thirdPartyURL)).resume()

        // Then - Verify request mutation was NOT called for third-party hosts
        waitForExpectations(timeout: 5, handler: nil)
        XCTAssertFalse(requestMutationCalled, "Should NOT inject headers for third-party hosts")
        _ = server.waitAndReturnRequests(count: 1)
    }

    func testDetailedTimings_detectsFirstPartyHosts() throws {
        let (server, notifyInterceptionDidStart, notifyInterceptionDidComplete) = setupInterceptionTest()

        // Given
        try configureFirstPartyHosts(["test.com": [.datadog]])
        try enableDetailedTimings()
        let delegate = SessionDataDelegateMock()

        let session = server.getInterceptedURLSession(delegate: delegate)
        let request: URLRequest = .mockWith(url: "https://test.com")

        handler.onInterceptionDidStart = {
            // Then
            XCTAssertTrue($0.isFirstPartyRequest)
            notifyInterceptionDidStart.fulfill()
        }

        // When
        session
            .dataTask(with: request)
            .resume()

        // Then
        wait(for: [notifyInterceptionDidStart, notifyInterceptionDidComplete], timeout: 5, enforceOrder: true)
        _ = server.waitAndReturnRequests(count: 1)
    }

    // MARK: - GraphQL Header Removal Tests

    func testGivenRequestWithGraphQLHeaders_whenInterceptingRequest_itRemovesGraphQLHeaders() throws {
        // Given
        try configureFirstPartyHosts(["api.example.com": [.datadog]])
        let feature = try XCTUnwrap(core.get(feature: NetworkInstrumentationFeature.self))

        let url = URL(string: "https://api.example.com/graphql")!

        var request = URLRequest(url: url)
        request.setValue("GetUser", forHTTPHeaderField: GraphQLHeaders.operationName)
        request.setValue("query", forHTTPHeaderField: GraphQLHeaders.operationType)
        request.setValue("{\"userId\":\"123\"}", forHTTPHeaderField: GraphQLHeaders.variables)
        request.setValue("query GetUser { user { name } }", forHTTPHeaderField: GraphQLHeaders.payload)

        // When
        let (modifiedRequest, _) = feature.intercept(request: request)

        // Then
        XCTAssertNil(modifiedRequest.value(forHTTPHeaderField: GraphQLHeaders.operationName), "GraphQL operation name header should be removed")
        XCTAssertNil(modifiedRequest.value(forHTTPHeaderField: GraphQLHeaders.operationType), "GraphQL operation type header should be removed")
        XCTAssertNil(modifiedRequest.value(forHTTPHeaderField: GraphQLHeaders.variables), "GraphQL variables header should be removed")
        XCTAssertNil(modifiedRequest.value(forHTTPHeaderField: GraphQLHeaders.payload), "GraphQL payload header should be removed")
    }

    // MARK: - Completion handler vs. metrics ordering

    private var completedInterceptions: [URLSessionTaskInterception] = []

    private func interceptTaskWithCompletionHandler(in feature: NetworkInstrumentationFeature) -> URLSessionTask {
        feature.handlers = [handler]
        handler.onInterceptionDidComplete = { [weak self] in self?.completedInterceptions.append($0) }
        let task = URLSessionTask.mockWith(request: .mockAny(), response: .mockAny())
        var tracking = task.dd
        tracking.hasCompletion = true
        feature.intercept(task: task, with: nil, trackingMode: .detailedTimings)
        return task
    }

    func testGivenTaskWithCompletionHandler_whenMetricsArriveAfterCompletion_itFinishesOnce() throws {
        let feature = try XCTUnwrap(core.get(feature: NetworkInstrumentationFeature.self))
        let task = interceptTaskWithCompletionHandler(in: feature)

        feature.task(task, didCompleteWithError: nil, fromCompletionHandler: true)
        feature.flush()
        XCTAssertEqual(completedInterceptions.count, 0, "Must wait for metrics in detailed timings mode")

        feature.task(task, didFinishCollecting: .mockAny())
        feature.flush()
        XCTAssertEqual(completedInterceptions.count, 1, "Delayed metrics must finish the interception once the completion ran")
        XCTAssertNotNil(completedInterceptions.first?.metrics)
    }

    func testGivenTaskWithCompletionHandler_whenMetricsArriveBeforeCompletion_itFinishesOnceAfterCompletion() throws {
        let feature = try XCTUnwrap(core.get(feature: NetworkInstrumentationFeature.self))
        let task = interceptTaskWithCompletionHandler(in: feature)

        feature.task(task, didFinishCollecting: .mockAny())
        feature.flush()
        XCTAssertEqual(completedInterceptions.count, 0, "Must wait for the completion handler to capture data")

        feature.task(task, didCompleteWithError: nil, fromCompletionHandler: true)
        feature.flush()
        XCTAssertEqual(completedInterceptions.count, 1)
        XCTAssertNotNil(completedInterceptions.first?.metrics)
    }

    // MARK: - Thread Safety

    func testRandomlyCallingDifferentAPIsConcurrentlyDoesNotCrash() throws {
        let feature = try XCTUnwrap(core.get(feature: NetworkInstrumentationFeature.self))

        let requests = [
            URLRequest(url: URL(string: "https://api.first-party.com/v1/endpoint")!),
            URLRequest(url: URL(string: "https://api.third-party.com/v1/endpoint")!),
            URLRequest(url: URL(string: "https://dd.internal.com/v1/endpoint")!)
        ]
        let tasks = (0..<10).map { _ in URLSessionTask.mockWith(request: .mockAny(), response: .mockAny()) }

        // swiftlint:disable opening_brace trailing_closure
        callConcurrently(
            closures: [
                { feature.handlers = [self.handler] },
                { _ = feature.intercept(request: requests.randomElement()!) },
                { feature.intercept(task: tasks.randomElement()!, with: nil, trackingMode: .automatic) },
                { feature.task(tasks.randomElement()!, didReceive: .mockRandom()) },
                { feature.task(tasks.randomElement()!, didFinishCollecting: .mockAny()) },
                { feature.task(tasks.randomElement()!, didCompleteWithError: nil) },
                { feature.taskWillNotCollectMetrics(tasks.randomElement()!) },
                { try? feature.bind() }
            ],
            iterations: 50
        )
        // swiftlint:enable opening_brace trailing_closure
    }

    // MARK: - NetworkContextCoreProvider Tests

    func testWhenReceivingContextMessage_itCreatesNetworkContextWithUserAndAccountInformation() throws {
        // Given
        let provider = NetworkContextCoreProvider()
        let userInfo = UserInfo(id: "user123", name: "TestUser", email: "test@example.com")
        let accountInfo = AccountInfo(id: "account456", name: "TestAccount")
        let rumContext: RUMCoreContext = .mockWith(applicationID: "app123", sessionID: .mockWith("E621E1F8-C36C-495A-93FC-0C247A3E6E5F"))

        let context = DatadogContext.mockWith(
            userInfo: userInfo,
            accountInfo: accountInfo,
            additionalContext: [rumContext]
        )

        // When
        let result = provider.receive(message: .context(context), from: core)

        // Then
        XCTAssertTrue(result)
        let networkContext = try XCTUnwrap(provider.currentNetworkContext)

        // Verify RUM context
        XCTAssertEqual(networkContext.rumContext?.applicationID, "app123")
        XCTAssertEqual(networkContext.rumContext?.sessionID, "e621e1f8-c36c-495a-93fc-0c247a3e6e5f")

        // Verify User configuration context
        XCTAssertEqual(networkContext.userConfigurationContext?.id, "user123")
        XCTAssertEqual(networkContext.userConfigurationContext?.name, "TestUser")
        XCTAssertEqual(networkContext.userConfigurationContext?.email, "test@example.com")

        // Verify Account configuration context
        XCTAssertEqual(networkContext.accountConfigurationContext?.id, "account456")
        XCTAssertEqual(networkContext.accountConfigurationContext?.name, "TestAccount")
    }

    func testWhenReceivingContextMessage_withoutUserAndAccountInfo_itCreatesNetworkContextWithNilValues() throws {
        // Given
        let provider = NetworkContextCoreProvider()
        let rumContext: RUMCoreContext = .mockWith(applicationID: "app123", sessionID: .mockWith("E621E1F8-C36C-495A-93FC-0C247A3E6E5F"))

        let context = DatadogContext.mockWith(
            userInfo: .mockEmpty(),
            accountInfo: nil,
            additionalContext: [rumContext]
        )

        // When
        let result = provider.receive(message: .context(context), from: core)

        // Then
        XCTAssertTrue(result)
        let networkContext = try XCTUnwrap(provider.currentNetworkContext)

        // Verify RUM context is still available
        XCTAssertEqual(networkContext.rumContext?.applicationID, "app123")
        XCTAssertEqual(networkContext.rumContext?.sessionID, "e621e1f8-c36c-495a-93fc-0c247a3e6e5f")

        // Verify User and Account configuration contexts are nil
        XCTAssertNil(networkContext.userConfigurationContext?.id)
        XCTAssertNil(networkContext.accountConfigurationContext)
    }

    func testWhenReceivingNonContextMessage_itReturnsFalse() {
        // Given
        let provider = NetworkContextCoreProvider()

        // When
        let result = provider.receive(message: .payload("some data"), from: core)

        // Then
        XCTAssertFalse(result)
        XCTAssertNil(provider.currentNetworkContext)
    }

    /// Counts the callbacks it receives.
    final class CountingDelegate: NSObject, URLSessionDataDelegate {
        @ReadWriteLock
        var metricsCount = 0
        @ReadWriteLock
        var receivedBytes = 0
        var onComplete: (() -> Void)?

        func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
            _metricsCount.mutate { $0 += 1 }
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            _receivedBytes.mutate { $0 += data.count }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            onComplete?()
        }
    }

    /// A task delegate implementing none of the callbacks.
    final class EmptyTaskDelegate: NSObject, URLSessionTaskDelegate {
    }

    /// A delegate implementing callbacks only through Objective-C message forwarding, like RxCocoa's delegate proxies.
    final class ForwardingDelegateProxy: NSObject, URLSessionDataDelegate {
        let target: NSObject

        init(target: NSObject) {
            self.target = target
        }

        // swiftlint:disable:next implicitly_unwrapped_optional
        override func responds(to aSelector: Selector!) -> Bool {
            super.responds(to: aSelector) || target.responds(to: aSelector)
        }

        // swiftlint:disable:next implicitly_unwrapped_optional
        override func forwardingTarget(for aSelector: Selector!) -> Any? {
            target.responds(to: aSelector) ? target : super.forwardingTarget(for: aSelector)
        }
    }

    /// A delegate asking another delegate whether it responds to a selector, forming a circular chain.
    final class CircularDelegateProxy: NSObject, URLSessionTaskDelegate {
        weak var forwardee: NSObject?

        // swiftlint:disable:next implicitly_unwrapped_optional
        override func responds(to aSelector: Selector!) -> Bool {
            super.responds(to: aSelector) || (forwardee?.responds(to: aSelector) ?? false)
        }
    }
}
