/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
@_spi(Internal)
import DatadogInternal

internal struct DistributedTracing {
    /// The sampling rate for tracing. Value between `0.0` and `100.0`, where `0.0` means NO trace will be sent and `100.0` means ALL traces will be sent.
    let samplingRate: SampleRate
    /// The distributed tracing ID generator.
    let traceIDGenerator: TraceIDGenerator
    let spanIDGenerator: SpanIDGenerator
    /// First party hosts defined by the user.
    let firstPartyHosts: FirstPartyHosts
    /// Trace context injection configuration to determine whether the trace context should be injected or not.
    let traceContextInjection: TraceContextInjection
    /// Synchronous access to the RUM session, used to sample the request and to attach the session ID.
    ///
    /// This holds RUM's sampling store, which is a leaf object owned by `RUMFeature`, so the strong
    /// reference does not create a cycle back to this handler.
    let sessionSampling: SessionSampler?

    init(
        samplingRate: SampleRate,
        firstPartyHosts: FirstPartyHosts,
        traceIDGenerator: TraceIDGenerator,
        spanIDGenerator: SpanIDGenerator,
        traceContextInjection: TraceContextInjection,
        sessionSampling: SessionSampler? = nil
    ) {
        self.samplingRate = samplingRate
        self.traceIDGenerator = traceIDGenerator
        self.spanIDGenerator = spanIDGenerator
        self.firstPartyHosts = firstPartyHosts
        self.traceContextInjection = traceContextInjection
        self.sessionSampling = sessionSampling
    }
}

internal final class URLSessionRUMResourcesHandler: DatadogURLSessionHandlerSupportingDistributedTracing, RUMCommandPublisher {
    /// Captured state for RUM URL session handler
    struct RUMURLSessionHandlerCapturedState: URLSessionHandlerCapturedState {
        /// Whether GraphQL headers were detected in the request
        let hasGraphQLHeaders: Bool
    }

    /// The date provider
    let dateProvider: DateProvider
    /// Distributed Tracing
    let distributedTracing: DistributedTracing?
    /// Attributes-providing callback.
    /// It is configured by the user and should be used to associate additional RUM attributes with intercepted RUM Resource.
    let rumAttributesProvider: RUM.ResourceAttributesProvider?
    /// Telemetry interface for tracking SDK usage
    let telemetry: Telemetry
    /// Header processor for capturing HTTP headers.
    let headerProcessor: HeaderProcessor?
    /// The disallow-list of URLs excluded from RUM resource tracking.
    let disallowList: DisallowList?

    /// First party hosts defined by the user.
    var firstPartyHosts: FirstPartyHosts {
        distributedTracing?.firstPartyHosts ?? .init()
    }

    // MARK: - Initialization

    init(
        dateProvider: DateProvider,
        rumAttributesProvider: RUM.ResourceAttributesProvider?,
        distributedTracing: DistributedTracing?,
        headerProcessor: HeaderProcessor?,
        disallowList: DisallowList?,
        telemetry: Telemetry
    ) {
        self.dateProvider = dateProvider
        self.rumAttributesProvider = rumAttributesProvider
        self.distributedTracing = distributedTracing
        self.headerProcessor = headerProcessor
        self.disallowList = disallowList
        self.telemetry = telemetry
    }

    // MARK: - Internal

    weak var subscriber: RUMCommandSubscriber?

    func publish(to subscriber: RUMCommandSubscriber) {
        self.subscriber = subscriber
    }

    // MARK: - DatadogURLSessionHandler

    func modify(request: URLRequest, headerTypes: Set<DatadogInternal.TracingHeaderType>, networkContext: NetworkContext?) -> (URLRequest, TraceContext?, URLSessionHandlerCapturedState?) {
        guard !isDisallowed(url: request.url) else {
            return (request, nil, nil)
        }

        let (modifiedRequest, traceContext, _) = distributedTracing?.modify(
            request: request,
            headerTypes: headerTypes,
            networkContext: networkContext
        ) ?? (request, nil, nil)

        // Note: DistributedTracing.modify() currently returns nil for captured state.
        // If this changes, we'll need to merge captured states instead of replacing.
        let capturedState: URLSessionHandlerCapturedState? = modifiedRequest.hasGraphQLHeaders ? RUMURLSessionHandlerCapturedState(hasGraphQLHeaders: true) : nil

        return (modifiedRequest, traceContext, capturedState)
    }

    func interceptionDidStart(interception: DatadogInternal.URLSessionTaskInterception, capturedStates: [any URLSessionHandlerCapturedState]) {
        guard !isDisallowed(url: interception.request.url) else {
            return
        }

        let url = interception.request.url?.absoluteString ?? "unknown_url"
        interception.register(origin: "rum")

        // Check if GraphQL was detected in the captured states
        if let capturedState = capturedStates.compactMap({ $0 as? RUMURLSessionHandlerCapturedState }).first,
           capturedState.hasGraphQLHeaders {
            telemetry.usage(event: .addGraphQLRequest)
        }

        subscriber?.process(
            command: RUMStartResourceCommand(
                resourceKey: interception.identifier.uuidString,
                time: dateProvider.now,
                attributes: [:],
                url: url,
                httpMethod: RUMMethod(httpMethod: interception.request.httpMethod),
                kind: RUMResourceType(request: interception.request.unsafeOriginal),
                spanContext: distributedTracing?.trace(from: interception)
            )
        )
    }

    func interceptionDidComplete(interception: DatadogInternal.URLSessionTaskInterception) {
        guard !isDisallowed(url: interception.request.url) else {
            return
        }

        guard let subscriber = subscriber else {
            return DD.logger.warn(
                """
                RUM Resource was completed, but no `RUMMonitor` is initialized in the core. RUM auto instrumentation will not work.
                Make sure `RUMMonitor.initialize()` is called before any network request is send.
                """
            )
        }

        // Get RUM Resource attributes from the user.
        let userAttributes = rumAttributesProvider?(
            interception.request.unsafeOriginal,
            interception.completion?.httpResponse,
            interception.data,
            interception.completion?.error
        ) ?? [:]

        // Extract GraphQL attributes from trace context
        var combinedAttributes = userAttributes
        if let graphqlAttributes = interception.trace?.graphql {
            if let operationName = graphqlAttributes.operationName {
                combinedAttributes[CrossPlatformAttributes.graphqlOperationName] = operationName
            }
            if let operationType = graphqlAttributes.operationType {
                combinedAttributes[CrossPlatformAttributes.graphqlOperationType] = operationType
            }
            if let variables = graphqlAttributes.variables {
                combinedAttributes[CrossPlatformAttributes.graphqlVariables] = variables
            }
            if let payload = graphqlAttributes.payload {
                combinedAttributes[CrossPlatformAttributes.graphqlPayload] = payload
            }
        }

        // Extract GraphQL errors from response if present
        if let errorsString = extractGraphQLErrorsIfPresent(from: interception) {
            combinedAttributes[CrossPlatformAttributes.graphqlErrors] = errorsString
        }

        // Extract LLM attributes if the request was sent to an LLM provider. User attributes win on conflicts.
        for (key, value) in extractLLMAttributesIfPresent(from: interception) where userAttributes[key] == nil {
            combinedAttributes[key] = value
        }

        // Capture HTTP headers if configured
        if let headerProcessor {
            // RUM-14563: Accessing allHTTPHeaderFields is safe here because the interception
            // is complete and the request is no longer being mutated.
            // swiftlint:disable:next unsafe_all_http_header_fields
            let requestHeaders = interception.request.unsafeOriginal.allHTTPHeaderFields
            let headers = headerProcessor.process(
                requestHeaders: requestHeaders,
                responseHeaders: interception.completion?.httpResponse?.allHeaderFields
            )
            if !headers.request.isEmpty {
                combinedAttributes[CrossPlatformAttributes.requestHeaders] = headers.request
            }
            if !headers.response.isEmpty {
                combinedAttributes[CrossPlatformAttributes.responseHeaders] = headers.response
            }
        }

        if let resourceMetrics = interception.metrics {
            subscriber.process(
                command: RUMAddResourceMetricsCommand(
                    resourceKey: interception.identifier.uuidString,
                    time: dateProvider.now,
                    attributes: [:],
                    metrics: resourceMetrics
                )
            )
        }

        if let httpResponse = interception.completion?.httpResponse, interception.completion?.error == nil {
            var command = RUMStopResourceCommand(
                resourceKey: interception.identifier.uuidString,
                time: dateProvider.now,
                attributes: combinedAttributes,
                kind: RUMResourceType(response: httpResponse),
                httpStatusCode: httpResponse.statusCode,
                size: interception.mostAccurateResponseSize
            )
            command.isAutomatic = true
            subscriber.process(command: command)
        }

        if let error = interception.completion?.error {
            let errorAttributes = combinedAttributes
            var command = RUMStopResourceWithErrorCommand(
                resourceKey: interception.identifier.uuidString,
                time: dateProvider.now,
                error: error,
                source: .network,
                httpStatusCode: interception.completion?.httpResponse?.statusCode,
                globalAttributes: [:],
                attributes: errorAttributes
            )
            command.isAutomatic = true
            subscriber.process(command: command)
        }
    }

    private func isDisallowed(url: URL?) -> Bool {
        disallowList?.isDisallowed(url: url) == true
    }

    /// Extracts the LLM provider, model, token usage and time to first token for requests sent to an LLM provider.
    /// Prompt and completion text are never read.
    private func extractLLMAttributesIfPresent(from interception: URLSessionTaskInterception) -> [AttributeKey: AttributeValue] {
        guard LLMTracking.isEnabled, let provider = LLMProvider(url: interception.request.url) else {
            return [:]
        }

        var attributes: [AttributeKey: AttributeValue] = [
            LLMAttributes.modelProvider: provider.rawValue,
            LLMAttributes.clientSideKey: LLMProvider.hasClientSideKey(in: interception.request.unsafeOriginal)
        ]
        attributes[LLMAttributes.requestedModel] = provider.requestedModel(url: interception.request.url, body: interception.request.httpBody)

        let httpResponse = interception.completion?.httpResponse
        let mimeType = httpResponse?.mimeType?.lowercased()
        attributes[LLMAttributes.providerProcessingTime] = httpResponse.flatMap(LLMProvider.providerProcessingTime(in:))

        let usage = interception.data.flatMap { LLMResponseParser.parse(data: $0, mimeType: mimeType, provider: provider) }
        if let usage {
            attributes[LLMAttributes.modelName] = usage.modelName
            attributes[LLMAttributes.inputTokens] = usage.inputTokens
            attributes[LLMAttributes.outputTokens] = usage.outputTokens
            attributes[LLMAttributes.totalTokens] = usage.totalTokens
            attributes[LLMAttributes.finishReason] = usage.finishReason
            attributes[LLMAttributes.estimatedCost] = LLMPricing.estimatedCost(
                modelName: usage.modelName,
                inputTokens: usage.inputTokens,
                outputTokens: usage.outputTokens
            )
        }

        // Time to first token only makes sense for successful streamed responses. Some providers (Gemini) send
        // errors as `text/event-stream` when streaming was requested, and an error has no first token.
        let isSuccess = (200..<300).contains(interception.completion?.httpResponse?.statusCode ?? 0)
        if isSuccess,
           mimeType?.contains("text/event-stream") == true,
           let firstChunkDate = interception.firstChunkDate,
           let requestStart = interception.fetchStartDate {
            let timeToFirstToken = firstChunkDate.timeIntervalSince(requestStart)
            if timeToFirstToken >= 0 {
                attributes[LLMAttributes.timeToFirstToken] = timeToFirstToken
            }
        }

        // Streaming speed and stalls, also only for successful streamed responses.
        if isSuccess, mimeType?.contains("text/event-stream") == true {
            attributes[LLMAttributes.longestNetworkGap] = interception.longestChunkGap
            if let first = interception.firstChunkDate,
               let last = interception.lastChunkDate,
               let outputTokens = usage?.outputTokens, outputTokens > 0,
               last > first {
                attributes[LLMAttributes.timePerOutputToken] = last.timeIntervalSince(first) / Double(outputTokens)
            }
        }
        return attributes
    }

    /// Extracts GraphQL errors from JSON response if present and returns them as a JSON string.
    /// Only the errors array is extracted to avoid storing potentially large response data fields.
    private func extractGraphQLErrorsIfPresent(from interception: URLSessionTaskInterception) -> String? {
        guard let data = interception.data,
              let httpResponse = interception.completion?.httpResponse,
              let mimeType = httpResponse.mimeType,
              mimeType.lowercased().contains("json") else {
            return nil
        }

        guard let response = try? JSONDecoder().decode(GraphQLResponse.self, from: data),
              let errors = response.errors,
              !errors.isEmpty else {
            return nil
        }

        do {
            let errorsData = try JSONEncoder().encode(errors)
            return String(data: errorsData, encoding: .utf8)
        } catch {
            DD.logger.debug("Failed to encode GraphQL errors array: \(error)")
            return nil
        }
    }

    var distributedTracingSampleRate: SampleRate? {
        distributedTracing?.samplingRate
    }
}

extension DistributedTracing {
    func modify(request: URLRequest, headerTypes: Set<DatadogInternal.TracingHeaderType>, networkContext: NetworkContext?) -> (URLRequest, TraceContext?, URLSessionHandlerCapturedState?) {
        // Per RUM-15310: If there is an active span, and that span is sampled, we use it as the parent span,
        // and set everything in the RUM resource span to be consistent with it.
        // If we don't have an active span, or if we do have one, but it's not sampled, we ignore it. The
        // latter case is important, as it provides RUM the opportunity to sample this request even if the
        // trace that would be related to it is not. In that case, the RUM Resource span will be the root.
        let activeSpanContext: ActiveSpanContext?
        if let possibleActiveSpanContext = networkContext?.activeSpanProvider?.activeSpanContext(),
           possibleActiveSpanContext.samplingPriority.isKept {
            activeSpanContext = possibleActiveSpanContext
        } else {
            activeSpanContext = nil
        }

        // Read the RUM session from its store rather than from `networkContext`, which is delivered
        // through the message bus and can still be empty at this point. A request modified inside that
        // window used to fall through to the random `Sampler` below and to be injected without a RUM
        // session ID, which is exactly the early-request gap this handler needs to close.
        //
        // The tracing `samplingRate` is a share of the sessions RUM already keeps, so the effective
        // rate is the product of the two: `.combinedWithSessionRate`. The snapshot carries the ID and
        // the session-derived decision together. A sampled active span still takes precedence below,
        // as required to preserve the parent trace's decision.
        let sessionDecision = sessionSampling?.decision(for: .combinedWithSessionRate, rate: samplingRate)
        // When no RUM session is active, fall back to a random decision at the tracing rate.
        let isSampled: () -> Bool = {
            sessionDecision?.isSampled ?? Sampler(samplingRate: samplingRate).sample()
        }
        // In case there is, we use the same traceID so the backend can link the span generated from the RUM resource
        // with the trace.
        let traceID = activeSpanContext?.traceID ?? traceIDGenerator.generate()
        let spanID = spanIDGenerator.generate()
        let samplingPriority = activeSpanContext?.samplingPriority ?? (isSampled() ? .autoKeep : .autoDrop)
        let samplingDecisionMaker = activeSpanContext?.samplingMechanismType ?? .agentRate

        // Extract GraphQL attributes from request before they are removed
        let graphql = GraphQLRequestAttributes(
            operationName: request.value(forHTTPHeaderField: GraphQLHeaders.operationName),
            operationType: request.value(forHTTPHeaderField: GraphQLHeaders.operationType),
            variables: request.value(forHTTPHeaderField: GraphQLHeaders.variables),
            payload: request.value(forHTTPHeaderField: GraphQLHeaders.payload)
        )

        let injectedSpanContext = TraceContext(
            traceID: traceID,
            spanID: spanID,
            // If there is an active span, use it as parent span for the span
            // the backend creates out of the RUM resource:
            parentSpanID: activeSpanContext?.activeSpanID,
            sampleRate: activeSpanContext?.samplingRate ?? samplingRate,
            samplingPriority: samplingPriority,
            samplingDecisionMaker: samplingDecisionMaker,
            rumSessionId: sessionDecision?.sessionID,
            userId: networkContext?.userConfigurationContext?.id,
            accountId: networkContext?.accountConfigurationContext?.id,
            graphql: graphql
        )

        var request = request
        var hasSetAnyHeader = false
        headerTypes.forEach {
            let writer: TracePropagationHeadersWriter
            switch $0 {
            case .datadog:
                writer = HTTPHeadersWriter(traceContextInjection: traceContextInjection)
                // To make sure the generated traces from RUM don’t affect APM Index Spans counts.
                request.setValue("rum", forHTTPHeaderField: TracingHTTPHeaders.originField)
            case .b3:
                writer = B3HTTPHeadersWriter(
                    injectEncoding: .single,
                    traceContextInjection: traceContextInjection
                )
            case .b3multi:
                writer = B3HTTPHeadersWriter(
                    injectEncoding: .multiple,
                    traceContextInjection: traceContextInjection
                )
            case .tracecontext:
                writer = W3CHTTPHeadersWriter(
                    tracestate: [
                        W3CHTTPHeaders.Constants.origin: W3CHTTPHeaders.Constants.originRUM
                    ],
                    traceContextInjection: traceContextInjection
                )
            }

            writer.write(traceContext: injectedSpanContext)

            writer.traceHeaderFields.forEach { field, value in
                if field.lowercased() == W3CHTTPHeaders.baggage.lowercased() {
                    // Handle baggage header merging
                    if let existingValue = request.value(forHTTPHeaderField: field) {
                        let mergedValue = BaggageHeaderMerger.merge(previousHeader: existingValue, with: value)
                        request.setValue(mergedValue, forHTTPHeaderField: field)
                    } else {
                        request.setValue(value, forHTTPHeaderField: field)
                    }
                    hasSetAnyHeader = true
                } else {
                    // do not overwrite existing header
                    if request.value(forHTTPHeaderField: field) == nil {
                        hasSetAnyHeader = true
                        request.setValue(value, forHTTPHeaderField: field)
                    }
                }
            }
        }

        return (request, (hasSetAnyHeader && injectedSpanContext.samplingPriority.isKept) ? injectedSpanContext : nil, nil)
    }

    fileprivate func trace(from interception: DatadogInternal.URLSessionTaskInterception) -> RUMSpanContext? {
        return interception.trace.map {
            .init(
                traceID: $0.traceID,
                spanID: $0.spanID,
                parentSpanID: $0.parentSpanID,
                samplingRate: Double($0.sampleRate.percentageProportion)
            )
        }
    }

    /// Creates a sampler that makes consistent sampling decisions per session.
    ///
    /// This method implements deterministic sampling based on the RUM session ID.
    /// When a session ID is available, it uses the last 48 bits of the session UUID as a `seed`
    /// to create a `DeterministicSampler`, ensuring all resources within the same session
    /// have the same sampling decision.
    ///
    /// Fallback chain:
    /// 1. Session ID (preferred) → session-consistent sampling
    /// 2. Trace ID → trace-consistent sampling
    /// 3. Random sampler → fallback if neither is available
    ///
    /// - Parameters:
    ///   - sessionID: The RUM session ID
    /// - Returns: A `Sampling` instance that will consistently sample based on the provided seed
    private func sampler(sessionID: String?) -> Sampling {
        if let sessionID,
           // For a UUID with value aaaaaaaa-bbbb-Mccc-Nddd-1234567890ab
           // we use as the base id the last part: 0x1234567890ab
            let seed = sessionID
            .split(separator: "-")
            .last
            .flatMap({ UInt64($0, radix: 16) }) {
            return DeterministicSampler(seed: seed, samplingRate: samplingRate)
        }

        return Sampler(samplingRate: samplingRate)
    }
}

private extension HTTPURLResponse {
    func asClientError() -> Error? {
        // 4xx Client Errors
        guard statusCode >= 400 && statusCode < 500 else {
            return nil
        }
        let message = "\(statusCode) " + HTTPURLResponse.localizedString(forStatusCode: statusCode)
        return NSError(domain: "HTTPURLResponse", code: statusCode, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
