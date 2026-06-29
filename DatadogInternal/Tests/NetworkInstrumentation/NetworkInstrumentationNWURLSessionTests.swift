/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
import TestUtilities
import Darwin
@_spi(Internal)
@testable import DatadogInternal

/// Tests for URLSession network instrumentation when `URLSessionConfiguration.usesClassicLoadingMode = false`.
///
/// On iOS 18.4+, this flag switches the session to the Network.framework-backed stack.
/// The session class becomes `NWURLSession`, tasks become `NWURLSessionTask` subclasses,
/// and classic swizzle targets (`__NSCFLocalSessionTask.setState:`, `URLSession.dataTask(with:completionHandler:)`)
/// are bypassed. These tests verify that the SDK's NW-specific swizzles cover the same use cases
/// as the classic-stack tests in `NetworkInstrumentationFeatureTests`.
///
/// Delegate-less NW tasks with HTTP success are tracked via `NWDelegatelessURLCompletion`/
/// `NWDelegatelessRequestCompletion` in `URLSessionTaskStateSwizzler`, which inject a synthetic
/// session delegate to receive `URLSession:task:didCompleteWithError:` at HTTP success.
@available(iOS 18.4, tvOS 18.4, macOS 15.4, watchOS 11.4, visionOS 2.4, *)
class NetworkInstrumentationNWURLSessionTests: XCTestCase {
    // swiftlint:disable implicitly_unwrapped_optional
    private var core: SingleFeatureCoreMock<NetworkInstrumentationFeature>!
    private var handler: URLSessionHandlerMock!
    // swiftlint:enable implicitly_unwrapped_optional

    override func setUpWithError() throws {
        try super.setUpWithError()
        guard URLSessionTaskSwizzler.NWTaskResume.build() != nil else {
            throw XCTSkip("NW task tracking not supported on this platform/version")
        }
        core = SingleFeatureCoreMock()
        handler = URLSessionHandlerMock()
        try core.register(urlSessionHandler: handler)
    }

    override func tearDown() {
        core?.get(feature: NetworkInstrumentationFeature.self)?.flush()
        core = nil
        handler = nil
        super.tearDown()
    }

    // MARK: - Helpers

    /// Creates a URLSession backed by the NW stack.
    /// The caller must be guarded by the iOS 18.4+ availability check in `setUpWithError`.
    private func makeNWURLSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.usesClassicLoadingMode = false
        return URLSession(configuration: configuration)
    }

    /// Starts a minimal POSIX HTTP/1.1 server on `127.0.0.1:port` that returns HTTP 200 for every
    /// request. Returns the server file descriptor; the caller is responsible for `close(fd)`.
    /// Uses IPv4 (`127.0.0.1`) to avoid NW stack preferring IPv6 for "localhost".
    private func makeHTTP200Server(port: UInt16) -> Int32 {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        var reuse: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout.size(ofValue: reuse)))
        var addr = sockaddr_in()
        memset(&addr, 0, MemoryLayout.size(ofValue: addr))
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = INADDR_ANY
        let addrSize = socklen_t(MemoryLayout.size(ofValue: addr))
        withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, addrSize) }
        }
        listen(fd, 5)
        let capturedFD = fd
        DispatchQueue.global().async {
            while true {
                let client = accept(capturedFD, nil, nil)
                if client < 0 { break }
                var buf = [UInt8](repeating: 0, count: 4_096)
                _ = recv(client, &buf, buf.count, 0)
                let response = "HTTP/1.1 200 OK\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                let bytes = Array(response.utf8)
                _ = send(client, bytes, bytes.count, 0)
                close(client)
            }
        }
        return fd
    }

    /// Throws `XCTSkip` if the task is not an NW-backed task.
    /// Needed because `usesClassicLoadingMode = false` may be a no-op on some platform/simulator combinations.
    private func requireNWTask(_ task: URLSessionTask, file: StaticString = #file, line: UInt = #line) throws {
        guard String(describing: type(of: task)).hasPrefix("NWURLSession") else {
            throw XCTSkip("usesClassicLoadingMode = false does not produce NWURLSessionTask on this platform")
        }
    }

    // MARK: - Data tasks with completion handler

    func testTracksDataTaskWithURL() throws {
        // localhost:1 gives an immediate connection refusal — fast, network-independent,
        // and exercises the full NW instrumentation lifecycle (resume → completion handler).
        let taskCompleted = expectation(description: "Task completed")
        let url = URL(string: "https://localhost:1")!
        handler.shouldInterceptRequest = { $0.url == url }

        try URLSessionInstrumentation.enableOrThrow(with: nil, in: core)
        let feature = try XCTUnwrap(core.get(feature: NetworkInstrumentationFeature.self))

        let session = makeNWURLSession()
        defer { session.invalidateAndCancel() }

        let task = session.dataTask(with: url) { _, _, _ in taskCompleted.fulfill() }
        try requireNWTask(task)
        task.resume()

        wait(for: [taskCompleted], timeout: 5)
        feature.flush()

        let interception = try XCTUnwrap(
            handler.interception(for: url),
            "Should track NW data task created with URL"
        )
        XCTAssertEqual(interception.trackingMode, .automatic)
        XCTAssertNotNil(interception.completion)
        XCTAssertNotNil(interception.startDate)
        XCTAssertNotNil(interception.endDate)
    }

    func testTracksDataTaskWithURLRequest() throws {
        let taskCompleted = expectation(description: "Task completed")
        let url = URL(string: "https://localhost:1")!
        handler.shouldInterceptRequest = { $0.url == url }

        try URLSessionInstrumentation.enableOrThrow(with: nil, in: core)
        let feature = try XCTUnwrap(core.get(feature: NetworkInstrumentationFeature.self))

        let session = makeNWURLSession()
        defer { session.invalidateAndCancel() }

        let task = session.dataTask(with: URLRequest(url: url)) { _, _, _ in taskCompleted.fulfill() }
        try requireNWTask(task)
        task.resume()

        wait(for: [taskCompleted], timeout: 5)
        feature.flush()

        let interception = try XCTUnwrap(
            handler.interception(for: url),
            "Should track NW data task created with URLRequest"
        )
        XCTAssertEqual(interception.trackingMode, .automatic)
        XCTAssertNotNil(interception.completion)
        XCTAssertNotNil(interception.startDate)
        XCTAssertNotNil(interception.endDate)
    }

    func testCapturesConnectionError() throws {
        // Verifies that the error from a connection failure is correctly captured.
        // This exercises the ordering fix in NWTaskComplete: previousImplementation must
        // run before intercept so that task.error is populated when interceptSetState reads it.
        let taskCompleted = expectation(description: "Task completed")
        let url = URL(string: "https://localhost:1")!
        handler.shouldInterceptRequest = { $0.url == url }

        try URLSessionInstrumentation.enableOrThrow(with: nil, in: core)
        let feature = try XCTUnwrap(core.get(feature: NetworkInstrumentationFeature.self))

        let session = makeNWURLSession()
        defer { session.invalidateAndCancel() }

        let task = session.dataTask(with: url) { _, _, _ in taskCompleted.fulfill() }
        try requireNWTask(task)
        task.resume()

        wait(for: [taskCompleted], timeout: 5)
        feature.flush()

        let interception = try XCTUnwrap(handler.interception(for: url))
        let completion = try XCTUnwrap(interception.completion, "Should capture completion")
        XCTAssertNotNil(completion.error, "Should capture connection error")
    }

    func testCancellationCapturesError() throws {
        let interceptionCompleted = expectation(description: "Interception completed")
        // TEST-NET-1 (192.0.2.0): reserved address that never responds; gives the task time to be cancelled.
        let url = URL(string: "https://192.0.2.0:9999")!
        handler.shouldInterceptRequest = { $0.url == url }
        handler.onInterceptionDidComplete = { _ in interceptionCompleted.fulfill() }

        try URLSessionInstrumentation.enableOrThrow(with: nil, in: core)

        let session = makeNWURLSession()
        defer { session.invalidateAndCancel() }

        let task = session.dataTask(with: url) { _, _, _ in }
        try requireNWTask(task)
        task.resume()
        task.cancel()

        wait(for: [interceptionCompleted], timeout: 5)

        let interception = try XCTUnwrap(handler.interception(for: url))
        let completion = try XCTUnwrap(interception.completion, "Should capture completion after cancellation")
        let error = try XCTUnwrap(completion.error as? NSError, "Should capture cancellation error")
        XCTAssertEqual(error.domain, NSURLErrorDomain)
        XCTAssertEqual(error.code, NSURLErrorCancelled)
    }

    // MARK: - Delegate-less tasks

    func testTracksCompletionForDelegatelessTaskOnConnectionError() throws {
        let interceptionCompleted = expectation(description: "Interception completed")
        let url = URL(string: "https://localhost:1")!
        handler.shouldInterceptRequest = { $0.url == url }
        handler.onInterceptionDidComplete = { _ in interceptionCompleted.fulfill() }

        try URLSessionInstrumentation.enableOrThrow(with: nil, in: core)

        let session = makeNWURLSession()
        defer { session.invalidateAndCancel() }

        let task = session.dataTask(with: url)
        try requireNWTask(task)
        task.resume()

        wait(for: [interceptionCompleted], timeout: 5)

        let interception = try XCTUnwrap(handler.interception(for: url))
        XCTAssertEqual(interception.trackingMode, .automatic)
        XCTAssertNotNil(interception.completion)
        XCTAssertNotNil(interception.startDate)
        XCTAssertNotNil(interception.endDate)
    }

    func testTracksCompletionForDelegatelessTaskOnHTTPSuccess() throws {
        let interceptionCompleted = expectation(description: "Interception completed")
        let serverPort: UInt16 = 18_771
        let serverFD = makeHTTP200Server(port: serverPort)
        defer { close(serverFD) }

        let url = URL(string: "http://127.0.0.1:\(serverPort)/test")!
        handler.shouldInterceptRequest = { $0.url == url }
        handler.onInterceptionDidComplete = { _ in interceptionCompleted.fulfill() }

        try URLSessionInstrumentation.enableOrThrow(with: nil, in: core)

        let session = makeNWURLSession()
        defer { session.invalidateAndCancel() }

        let task = session.dataTask(with: url)
        try requireNWTask(task)
        task.resume()

        wait(for: [interceptionCompleted], timeout: 10)

        let interception = try XCTUnwrap(handler.interception(for: url))
        XCTAssertEqual(interception.trackingMode, .automatic)
        XCTAssertNotNil(interception.completion)
        XCTAssertNotNil(interception.startDate)
        XCTAssertNotNil(interception.endDate)
    }

    func testTracksCompletionForDelegatelessURLRequestTaskOnHTTPSuccess() throws {
        let interceptionCompleted = expectation(description: "Interception completed")
        let serverPort: UInt16 = 18_772
        let serverFD = makeHTTP200Server(port: serverPort)
        defer { close(serverFD) }

        let url = URL(string: "http://127.0.0.1:\(serverPort)/test")!
        handler.shouldInterceptRequest = { $0.url == url }
        handler.onInterceptionDidComplete = { _ in interceptionCompleted.fulfill() }

        try URLSessionInstrumentation.enableOrThrow(with: nil, in: core)

        let session = makeNWURLSession()
        defer { session.invalidateAndCancel() }

        let task = session.dataTask(with: URLRequest(url: url))
        try requireNWTask(task)
        task.resume()

        wait(for: [interceptionCompleted], timeout: 10)

        let interception = try XCTUnwrap(handler.interception(for: url))
        XCTAssertEqual(interception.trackingMode, .automatic)
        XCTAssertNotNil(interception.completion)
        XCTAssertNotNil(interception.startDate)
        XCTAssertNotNil(interception.endDate)
    }

    // MARK: - First-party hosts

    func testInjectsTraceHeadersForFirstPartyHosts() throws {
        let requestMutated = expectation(description: "Request mutated")
        let interceptionStarted = expectation(description: "Interception started")

        let url = URL(string: "https://localhost:1")!
        handler.firstPartyHosts = .init(hostsWithTracingHeaderTypes: [url.host!: [.datadog, .tracecontext]])
        handler.onRequestMutation = { _, _, _ in requestMutated.fulfill() }
        handler.onInterceptionDidStart = { interception in
            XCTAssertTrue(interception.isFirstPartyRequest)
            interceptionStarted.fulfill()
        }

        try URLSessionInstrumentation.enableOrThrow(with: nil, in: core)

        let session = makeNWURLSession()
        defer { session.invalidateAndCancel() }

        let task = session.dataTask(with: url) { _, _, _ in }
        try requireNWTask(task)
        task.resume()

        waitForExpectations(timeout: 5)
    }

    func testDoesNotInjectHeadersForThirdPartyHosts() throws {
        let interceptionStarted = expectation(description: "Interception started")
        var requestMutationCalled = false

        let url = URL(string: "https://localhost:1")!
        handler.firstPartyHosts = .init(hostsWithTracingHeaderTypes: ["first-party.com": [.datadog]])
        handler.shouldInterceptRequest = { $0.url == url }
        handler.onRequestMutation = { _, _, _ in requestMutationCalled = true }
        handler.onInterceptionDidStart = { _ in interceptionStarted.fulfill() }

        try URLSessionInstrumentation.enableOrThrow(with: nil, in: core)

        let session = makeNWURLSession()
        defer { session.invalidateAndCancel() }

        let task = session.dataTask(with: url) { _, _, _ in }
        try requireNWTask(task)
        task.resume()

        waitForExpectations(timeout: 5)
        XCTAssertFalse(requestMutationCalled, "Should not inject trace headers for third-party hosts")
    }
}
