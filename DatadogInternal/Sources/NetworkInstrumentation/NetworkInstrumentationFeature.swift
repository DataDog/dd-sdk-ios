/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-2020 Datadog, Inc.
 */

import Foundation

/// The Network Instrumentation Feature that can be registered into a core if
/// any handler is provided.
///
/// Usage:
///
///     let core: DatadogCoreProtocol
///
///     let handler: DatadogURLSessionHandler = CustomURLSessionHandler()
///     core.register(urlSessionHandler: handler)
///
/// Registering multiple handlers will aggregate instrumentation.
internal final class NetworkInstrumentationFeature: DatadogFeature {
    /// The Feature name: "network-instrumentation".
    static var name: String { Feature.networkInstrumentation }

    /// Maximum response body bytes buffered per task when collecting detailed timings.
    static let maxBufferedBodySize = 512 * 1_024 // 512 KB

    /// Identifies this instance for task preparation.
    private let preparationID = UUID()

    /// Network Instrumentation serial queue for safe and serialized access to the
    /// `URLSessionTask` interceptions.
    private let queue = DispatchQueue(
        label: "com.datadoghq.network-instrumentation",
        target: .global(qos: .utility)
    )

    /// A no-op message bus receiver.
    let messageReceiver: FeatureMessageReceiver

    let networkContextProvider: NetworkContextProvider

    /// The media uptime provider to calculate the deltas between request start and completion.
    /// Captured alongside `Date()` at start and end; the delta is used to build `endDate` so
    /// that `endDate >= startDate` always holds.
    let mediaTimeProvider: CACurrentMediaTimeProvider

    /// The configuration shared by all handlers.
    let configuration: URLSessionInstrumentation

    /// The first-party hosts from `configuration`.
    let firstPartyHosts: FirstPartyHosts

    /// The list of registered handlers, ordered by decreasing precedence.
    ///
    /// Accessing this list will acquire a read-write lock for fast read operation when mutating
    /// a `URLRequest`
    @ReadWriteLock
    internal var handlers: [DatadogURLSessionHandler] = []

    /// The swizzler installed by `bind()`, or `nil` if the instrumentation is not started.
    @ReadWriteLock
    private var swizzler: NetworkInstrumentationSwizzler?

    /// Tasks whose response body was discarded after exceeding `maxBufferedBodySize` when collecting detailed timings.
    private var truncatedInterceptions: Set<URLSessionTask> = []

    /// Maps `URLSessionTask` to its `TaskInterception` object.
    ///
    /// The interceptions **must** be accessed using the `queue`.
    private var interceptions: [URLSessionTask: URLSessionTaskInterception] = [:]

    convenience init(configuration: URLSessionInstrumentation) {
        let contextProvider = NetworkContextCoreProvider()
        self.init(
            networkContextProvider: contextProvider,
            messageReceiver: contextProvider,
            configuration: configuration
        )
    }

    init(
        networkContextProvider: NetworkContextProvider,
        messageReceiver: FeatureMessageReceiver,
        mediaTimeProvider: CACurrentMediaTimeProvider = MediaTimeProvider(),
        configuration: URLSessionInstrumentation = .init()
    ) {
        self.configuration = configuration
        self.firstPartyHosts = configuration.firstPartyHostsTracing?.firstPartyHosts ?? .init()
        self.networkContextProvider = networkContextProvider
        self.messageReceiver = messageReceiver
        self.mediaTimeProvider = mediaTimeProvider
    }

    /// Adds a handler, keeping `handlers` ordered by decreasing precedence.
    ///
    /// - Parameter handler: The handler to add.
    func add(handler: DatadogURLSessionHandler) {
        _handlers.mutate { handlers in
            let index = handlers.firstIndex { $0.precedence < handler.precedence } ?? handlers.endIndex
            handlers.insert(handler, at: index)
        }
    }

    /// Starts intercepting `URLSession` tasks.
    ///
    /// Every task is tracked without requiring delegate registration, using `resume`, `setState:` and
    /// completion handler swizzling. When `configuration.trackDetailedTimings` is enabled, an SDK task delegate
    /// is also attached to each task before it resumes, to capture `URLSessionTaskMetrics` and response data.
    ///
    /// Calling this method more than once has no effect.
    internal func bind() throws {
        // Install the swizzler atomically, so concurrent calls don't swizzle twice.
        var newSwizzler: NetworkInstrumentationSwizzler?
        _swizzler.mutate { swizzler in
            if swizzler == nil {
                swizzler = NetworkInstrumentationSwizzler()
                newSwizzler = swizzler
            }
        }
        guard let swizzler = newSwizzler else {
            DD.logger.debug("Automatic network instrumentation is already enabled.")
            return
        }

        // Intercept when the task is started
        try swizzler.swizzle(
            interceptResume: { [weak self] task in
                guard let self = self else {
                    return
                }

                // Skip task types that declare standard URLSessionTask properties as
                // NS_UNAVAILABLE and throw NSGenericException at runtime when accessed
                // (e.g. AVAssetDownloadTask, AVAggregateAssetDownloadTask).
                guard task.isSupportedForInstrumentation else {
                    return
                }

                guard let currentRequest = task.currentRequest else {
                    return
                }

                // Skip Datadog's own internal requests to prevent infinite recursion
                if self.isDatadogInternalRequest(request: currentRequest) {
                    return
                }

                #if os(watchOS)
                // Skip internal OS task wrappers. On watchOS, a single user-created task results
                // in multiple internal URLSessionTask wrapper objects sharing the same taskIdentifier.
                // Internal wrappers have `_internalDelegateWrapper` set; the user-facing task does not.
                if task.dd.isInternalTask {
                    return
                }
                #endif

                task.dd.prepareOnce(for: self.preparationID) {
                    let (request, instrumentationContext) = self.intercept(request: currentRequest)
                    task.dd.override(currentRequest: request)
                    let trackingMode: TrackingMode = self.configuration.trackDetailedTimings && self.attachTaskDelegate(to: task) ? .detailedTimings : .automatic
                    self.intercept(task: task, with: instrumentationContext, trackingMode: trackingMode)
                }
            }
        )

        // Swizzle completion handlers for `URLSession.dataTask(with:completionHandler:)` methods and for the private
        // selectors behind async `URLSession.data(for:delegate:)` / `data(from:delegate:)`
        try swizzler.swizzle(
            interceptCompletionHandler: { [weak self] task, _, error in
                self?.task(task, didCompleteWithError: error, fromCompletionHandler: true)
            },
            didReceive: { [weak self] task, data in
                self?.task(task, didReceive: data)
            }
        )

        // Swizzle `setState:` to detect completion for tasks without completion handlers
        // This is necessary because:
        // - Async upload/download/bytes APIs have no hooked completion handler
        // - Tasks without completion handlers and without delegates won't trigger any other callback
        try swizzler.swizzle(
            interceptSetState: { [weak self] task, state in
                self?.task(task, didChangeToState: state)
            }
        )
    }

    /// Whether `bind()` started intercepting `URLSession` tasks.
    var isBound: Bool {
        swizzler != nil
    }

    /// Attaches the SDK task delegate to the given task, to capture its `URLSessionTaskMetrics` and response data.
    ///
    /// A task delegate can only be set before the task first resumes, and it is not supported on background sessions:
    /// `URLSessionTask` raises an exception otherwise. Both cases are checked upfront, and the exception is caught as a
    /// last resort (e.g. for a task resumed before the SDK started, then suspended and resumed again).
    ///
    /// - Parameter task: The task about to resume.
    /// - Returns: `true` if the delegate was attached, `false` if the task can only be tracked in automatic mode.
    private func attachTaskDelegate(to task: URLSessionTask) -> Bool {
        guard task.state == .suspended, !task.dd.isInBackgroundSession else {
            return false
        }

        let delegate = DatadogURLSessionTaskDelegate(previousDelegate: task.delegate, task: task, feature: self)
        do {
            try objc_rethrow { task.delegate = delegate }
            return true
        } catch {
            DD.logger.debug("Detailed timings are not collected for a task that cannot accept a task delegate.")
            return false
        }
    }

    private func removeGraphQLHeadersFromRequest(_ request: URLRequest) -> URLRequest {
        var modifiedRequest = request

        // Remove all GraphQL information
        modifiedRequest.setValue(nil, forHTTPHeaderField: GraphQLHeaders.operationName)
        modifiedRequest.setValue(nil, forHTTPHeaderField: GraphQLHeaders.operationType)
        modifiedRequest.setValue(nil, forHTTPHeaderField: GraphQLHeaders.variables)
        modifiedRequest.setValue(nil, forHTTPHeaderField: GraphQLHeaders.payload)

        return modifiedRequest
    }
}

extension NetworkInstrumentationFeature {
    /// Checks if a URLRequest is an SDK internal request that should not be tracked
    ///
    /// - Parameter request: The URLRequest to check.
    /// - Returns: `true` if the request is an SDK internal request, `false` otherwise.
    private func isDatadogInternalRequest(request: URLRequest?) -> Bool {
        // Datadog internal requests authenticate with either `DD-API-KEY` or `DD-CLIENT-TOKEN`.
        // This catches both this SDK's own uploads (preventing recursion) and other Datadog
        // tooling that may run in the same process (e.g. `DatadogSDKTesting`'s CI Visibility
        // uploader, which would otherwise pollute interception expectations via the global
        // `__NSCFLocalSessionTask.resume` swizzle in tests).
        //
        // Some internal requests (e.g. Remote Configuration fetches, which may target a public CDN
        // or a customer-supplied endpoint) must not carry those intake credentials over the wire, so
        // they are marked instead with a local-only `URLProtocol` property that is never transmitted.
        guard let request else {
            return false
        }
        return request.value(forHTTPHeaderField: URLRequestBuilder.HTTPHeader.ddAPIKeyHeaderField) != nil
            || request.value(forHTTPHeaderField: URLRequestBuilder.HTTPHeader.ddClientTokenHeaderField) != nil
            || URLRequestBuilder.isMarkedInternal(request)
    }

    /// Helper structure that optionally contains a trace context and captured state, used to pass this
    /// information between calls.
    struct RequestInstrumentationContext {
        let traceContext: TraceContext?
        let capturedState: URLSessionHandlerCapturedState?
    }

    /// Intercepts the provided request by injecting trace headers based on first-party hosts configuration.
    ///
    /// Only requests with URLs that match the first-party hosts have tracing headers injected. A request carries a
    /// single trace context: of the handlers recording the request, only the one with the highest precedence is
    /// asked to modify it.
    ///
    /// - Parameter request: The request to intercept.
    /// - Returns: A tuple containing the modified request and the instrumentation context of the handler that modified
    ///            it, or `nil` if no handler modified it.
    func intercept(request: URLRequest) -> (URLRequest, RequestInstrumentationContext?) {
        let headerTypes = firstPartyHosts.tracingHeaderTypes(for: request.url)

        guard !headerTypes.isEmpty else {
            return (request, nil)
        }

        var request = request
        var instrumentationContext: RequestInstrumentationContext?

        if let handler = handlers.first(where: { $0.records(request: request) }) {
            let networkContext = self.networkContextProvider.currentNetworkContext
            let (modifiedRequest, traceContext, capturedState) = handler.modify(request: request, headerTypes: headerTypes, networkContext: networkContext)
            request = modifiedRequest
            instrumentationContext = .init(traceContext: traceContext, capturedState: capturedState)
        }

        // Remove GraphQL headers before returning the modified request
        request = removeGraphQLHeadersFromRequest(request)

        return (request, instrumentationContext)
    }

    /// Intercepts the provided URLSession task by creating an interception object and notifying all handlers that the interception has started.
    ///
    /// - Parameters:
    ///   - task: The URLSession task to intercept.
    ///   - instrumentationContext: The instrumentation context of the handler that modified the task's request, if any.
    ///   - trackingMode: The tracking mode to use for this interception.
    func intercept(task: URLSessionTask, with instrumentationContext: RequestInstrumentationContext?, trackingMode: TrackingMode) {
        // In response to https://github.com/DataDog/dd-sdk-ios/issues/1638 capture the current request object on the
        // caller thread and freeze its attributes through `ImmutableRequest`. This is to avoid changing the request
        // object from multiple threads:
        guard let currentRequest = task.currentRequest else {
            return
        }
        let request = ImmutableRequest(request: currentRequest)

        // Capture start time before entering the queue for more accurate timing.
        // `startMediaTime` is captured from a monotonic clock so the duration computed at
        // completion is immune to wall-clock corrections that
        // could otherwise produce `endDate < startDate` and crash range-based consumers.
        let startTime = Date()
        let startMediaTime = mediaTimeProvider.current

        queue.async { [weak self] in
            guard let self = self else {
                return
            }

            // A task is prepared once per instance, so it is intercepted once.
            guard self.interceptions[task] == nil else {
                return
            }

            let interception = URLSessionTaskInterception(
                request: request,
                isFirstParty: self.firstPartyHosts.isFirstParty(url: request.url),
                trackingMode: trackingMode
            )

            // Capture approximate start time for all modes
            // This enables Trace to work in automatic mode (where `URLSessionTaskMetrics` are unavailable)
            interception.register(startDate: startTime, mediaTime: startMediaTime)

            if let traceContext = instrumentationContext?.traceContext {
                interception.register(trace: traceContext)
            }

            if let origin = request.ddOriginHeaderValue {
                interception.register(origin: origin)
            }

            self.interceptions[task] = interception

            let capturedStates = instrumentationContext?.capturedState.map { [$0] } ?? []
            self.handlers.forEach {
                $0.interceptionDidStart(interception: interception, capturedStates: capturedStates)
            }
        }
    }

    /// Tells the interceptors that metrics were collected for the given task.
    ///
    /// - Parameters:
    ///   - task: The task whose metrics have been collected.
    ///   - metrics: The collected metrics.
    func task(_ task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        queue.async { [weak self] in
            guard let self = self, let interception = self.interceptions[task] else {
                return
            }

            let resourceMetrics = ResourceMetrics(taskMetrics: metrics)
            interception.register(metrics: resourceMetrics)

            // Populate interception.responseSize from the collected metrics
            self.captureResponseSize(for: interception, from: task, metrics: resourceMetrics)

            // Don't finish yet if task has a completion handler that hasn't run - it finishes after capturing data.
            // If the completion already ran (e.g. metrics forwarding was delayed), finish here.
            if interception.isDone && self.isCompletionHandlerSettled(for: task, interception: interception) {
                // `endDate` is `nil` because `URLSessionTaskMetrics` provides accurate timing
                self.finish(task: task, interception: interception, endDate: nil)
            }
        }
    }

    /// Tells the interceptors that the SDK task delegate of the given task was released without receiving metrics.
    ///
    /// This happens when the delegate was replaced by a delegate that does not forward the metrics to it. The
    /// interception then completes without detailed timings, instead of waiting for metrics that will never arrive.
    ///
    /// - Parameter task: The task whose metrics will not be collected.
    func taskWillNotCollectMetrics(_ task: URLSessionTask) {
        let endTime = Date()
        let endMediaTime = mediaTimeProvider.current

        queue.async { [weak self] in
            guard let self = self, let interception = self.interceptions[task] else {
                return
            }

            interception.registerMetricsUnavailable()

            if interception.isDone && self.isCompletionHandlerSettled(for: task, interception: interception) {
                self.finish(task: task, interception: interception, endDate: endTime, endMediaTime: endMediaTime)
            }
        }
    }

    /// Tells the interceptors that the task has received some of the expected data.
    ///
    /// - Parameters:
    ///   - task: The task that provided data.
    ///   - data: A data object containing the transferred data.
    func task(_ task: URLSessionTask, didReceive data: Data) {
        queue.async { [weak self] in
            guard let self = self, let interception = self.interceptions[task] else {
                return
            }
            // When collecting detailed timings, data arrives as incremental chunks — buffering a full
            // response duplicates it in memory (RUM-16927). In automatic mode, URLSession already
            // holds the complete Data object, so no duplication occurs.
            if interception.trackingMode == .detailedTimings {
                guard !truncatedInterceptions.contains(task) else {
                    return
                }

                let mimeType = (task.response as? HTTPURLResponse)?.mimeType?.lowercased() ?? ""
                guard !isMediaMimeType(mimeType) else {
                    return
                }

                // When exceeded, discard all accumulated data — partial data is worse than nil
                // since customers have no way to detect it's incomplete.
                let buffered = interception.data?.count ?? 0
                if buffered + data.count > NetworkInstrumentationFeature.maxBufferedBodySize {
                    interception.resetData()
                    truncatedInterceptions.insert(task)
                    return
                }
            }
            interception.register(nextData: data)
        }
    }

    /// Tells the interceptors that the task did complete.
    ///
    /// - Parameters:
    ///   - task: The task that has finished transferring data.
    ///   - error: If an error occurred, an error object indicating how the transfer failed, otherwise NULL.
    ///   - fromCompletionHandler: `true` when called from a swizzled completion handler.
    func task(_ task: URLSessionTask, didCompleteWithError error: Error?, fromCompletionHandler: Bool = false) {
        // Capture end time before entering the queue for more accurate timing.
        // `endMediaTime` is from the same monotonic clock as `startMediaTime` so the derived
        // duration is guaranteed `>= 0` regardless of wall-clock corrections.
        let endTime = Date()
        let endMediaTime = mediaTimeProvider.current

        queue.async { [weak self] in
            guard let self = self, let interception = self.interceptions[task] else {
                return
            }

            if fromCompletionHandler {
                interception.hasExecutedCompletionHandler = true
            }

            interception.register(
                response: task.response,
                error: error
            )

            // Capture responseSize here in case `didChangeToState(.completed)` fires after this callback.
            // The ordering of these two callbacks is not guaranteed by URLSession, so we capture it in
            // both places with a nil-check to avoid overwriting.
            if interception.responseSize == nil {
                interception.register(responseSize: task.countOfBytesReceived)
            }

            if interception.isDone {
                self.finish(task: task, interception: interception, endDate: endTime, endMediaTime: endMediaTime)
            }
        }
    }

    /// `true` when the task has no swizzled completion handler, or when it has already executed.
    private func isCompletionHandlerSettled(for task: URLSessionTask, interception: URLSessionTaskInterception) -> Bool {
        return !task.dd.hasCompletion || interception.hasExecutedCompletionHandler
    }

    /// Returns `true` for MIME types whose body carries no useful data for the SDK.
    private func isMediaMimeType(_ mimeType: String) -> Bool {
        mimeType.hasPrefix("image/") ||
        mimeType.hasPrefix("video/") ||
        mimeType.hasPrefix("audio/") ||
        mimeType == "application/octet-stream"
    }

    private func finish(task: URLSessionTask, interception: URLSessionTaskInterception, endDate: Date?, endMediaTime: CFTimeInterval? = nil) {
        // Register `endDate` if provided.
        // Note: `endDate` is `nil` when `URLSessionTaskMetrics` provide accurate timing.
        if let endDate {
            interception.register(endDate: endDate, mediaTime: endMediaTime)
        }

        if truncatedInterceptions.remove(task) != nil {
            // Log host+path only — query parameters may contain sensitive tokens.
            let url = interception.request.url.map { "\($0.host ?? "")\($0.path)" } ?? "(unknown)"
            DD.logger.warn(
                "resourceAttributesProvider: response body for \(url) exceeded \(NetworkInstrumentationFeature.maxBufferedBodySize / 1_024) KB and was not captured."
            )
        }

        handlers.forEach { $0.interceptionDidComplete(interception: interception) }
        interceptions[task] = nil
    }

    /// Tells the interceptors that the task's state has changed.
    ///
    /// - Parameters:
    ///   - task: The task whose state has changed.
    ///   - state: The new state of the task (maps to URLSessionTask.State: 0=running, 1=suspended, 2=canceling, 3=completed).
    func task(_ task: URLSessionTask, didChangeToState state: Int) {
        // Capture end time before entering the queue for more accurate timing.
        // `endMediaTime` is from the same monotonic clock as `startMediaTime` so the derived
        // duration is guaranteed `>= 0` regardless of wall-clock corrections.
        let endTime = Date()
        let endMediaTime = mediaTimeProvider.current

        queue.async { [weak self] in
            guard let self = self, let interception = self.interceptions[task] else {
                return
            }

            // Register the state change
            interception.register(state: state)

            // When task completes, also register the response/error if not already done
            // This ensures completion is recorded even for async/await or delegate-less tasks without completion handlers
            // Note: We wait for .completed rather than .canceling because task.error is only populated
            // after the task fully transitions to .completed state
            if state == URLSessionTask.State.completed.rawValue && interception.completion == nil {
                interception.register(
                    response: task.response,
                    error: task.error
                )

                // Also capture response size for automatic mode (when data is not available)
                // This provides the "size" component of "duration, status, size, errors" tracking
                if interception.responseSize == nil {
                    interception.register(responseSize: task.countOfBytesReceived)
                }
            }

            // Check if the interception is now complete and finish if needed.
            // However, if the task has a completion handler, wait for it to fire instead of finishing here.
            // This ensures we capture the response data through completion handler swizzling before finishing.
            // The completion handler will call finish() after capturing the data.
            if interception.isDone && self.isCompletionHandlerSettled(for: task, interception: interception) {
                self.finish(task: task, interception: interception, endDate: endTime, endMediaTime: endMediaTime)
            }
        }
    }

    /// Captures response size for an interception.
    ///
    /// Prefers the response size from URLSessionTaskMetrics.
    /// Falls back to task.countOfBytesReceived when metrics don't have the size
    /// (e.g., upload tasks where URLSessionTaskMetrics reports 0).
    ///
    /// - Parameters:
    ///   - interception: The interception to populate.
    ///   - task: The task to get countOfBytesReceived from.
    ///   - metrics: The metrics containing responseSize from URLSessionTaskMetrics.
    private func captureResponseSize(
        for interception: URLSessionTaskInterception,
        from task: URLSessionTask,
        metrics: ResourceMetrics
    ) {
        guard interception.responseSize == nil else {
            return
        }

        let metricsSize = metrics.responseBodySize?.decoded ?? 0
        let responseSize = metricsSize > 0 ? metricsSize : task.countOfBytesReceived

        if responseSize > 0 {
            interception.register(responseSize: responseSize)
        }
    }
}

extension NetworkInstrumentationFeature: Flushable {
    /// Awaits completion of all asynchronous operations.
    ///
    /// **blocks the caller thread**
    func flush() {
        queue.sync { }
    }
}
