/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import DatadogInternal

/// Extends `RUMMonitorProtocol` with additional methods designed for Datadog cross-platform SDKs.
public extension RUMMonitorProtocol {
    /// Grants access to an internal interface utilized only by Datadog cross-platform SDKs.
    /// **It is not meant for public use** and it might change without prior notice.
    var _internal: DatadogInternalInterface? {
        guard let monitor = self as? RUMCommandSubscriber else {
            return nil
        }
        return DatadogInternalInterface(monitor: monitor)
    }
}

/// An interface granting access to internal methods exclusively utilized by Datadog cross-platform SDKs.
/// **It is not meant for public use.**
///
/// Methods, members, and functionality of this interface is subject to change without prior notice,
/// as they are not considered part of the public interface of the Datadog SDK.
public struct DatadogInternalInterface {
    let monitor: RUMCommandSubscriber

    /// Adds a RUM error to the current view, allowing the addition of BinaryImages
    /// which can be used to symbolicate stack traces that are not provided by native Crash Reporting.
    internal func addError(
        at time: Date,
        message: String,
        type: String?,
        stack: String?,
        source: RUMInternalErrorSource,
        globalAttributes: [AttributeKey: AttributeValue],
        attributes: [AttributeKey: AttributeValue],
        binaryImages: [BinaryImage]?
    ) {
        let addErrorCommand = RUMAddCurrentViewErrorCommand(
            time: time,
            message: message,
            type: type,
            stack: stack,
            source: source,
            isCrash: false,
            threads: nil,
            binaryImages: binaryImages,
            isStackTraceTruncated: nil,
            globalAttributes: globalAttributes,
            attributes: attributes,
            completionHandler: NOPCompletionHandler
        )
        monitor.process(command: addErrorCommand)
    }

    /// Processes a command and keeps its time, by removing the `_dd.timestamp` attribute that would replace it.
    ///
    /// Methods that existed before typed attributes don't use it, because React Native passes the time of `addAction`
    /// in that attribute.
    private func process(command: RUMCommand) {
        var command = command
        command.attributes.removeValue(forKey: CrossPlatformAttributes.timestampInMilliseconds)
        monitor.process(command: command)
    }

    /// Starts a RUM view.
    /// - Parameters:
    ///   - time: the time the view started
    ///   - key: the key identifying the view
    ///   - name: the name of the view. It defaults to `key` if `nil`.
    ///   - instrumentationType: the cross-platform framework that started the view, such as `flutter`.
    ///     When `nil`, the `_dd.instrumentation_type` attribute is read.
    ///   - attributes: custom attributes to attach to the view
    public func startView(
        at time: Date,
        key: String,
        name: String?,
        instrumentationType: String?,
        attributes: [AttributeKey: AttributeValue] = [:]
    ) {
        var attributes = attributes
        if let instrumentationType {
            attributes[CrossPlatformAttributes.instrumentationType] = instrumentationType
        }
        process(
            command: RUMStartViewCommand(
                time: time,
                identity: ViewIdentifier(key),
                name: name ?? key,
                path: key,
                globalAttributes: [:],
                attributes: attributes,
                instrumentationType: .manual
            )
        )
    }

    /// Stops a RUM view.
    /// - Parameters:
    ///   - time: the time the view stopped
    ///   - key: the key identifying the view. It must match the one used to start the view.
    ///   - attributes: custom attributes to attach to the view
    public func stopView(
        at time: Date,
        key: String,
        attributes: [AttributeKey: AttributeValue] = [:]
    ) {
        process(
            command: RUMStopViewCommand(
                time: time,
                attributes: attributes,
                identity: ViewIdentifier(key)
            )
        )
    }

    /// Sets the Interaction to Next View time of the current view.
    /// It is only used when the SDK is not configured to track this metric.
    /// - Parameters:
    ///   - time: the time of this command in cross-platform SDK
    ///   - value: the Interaction to Next View time measured by the cross-platform SDK, in seconds
    public func setInteractionToNextViewTime(at time: Date, value: TimeInterval) {
        setInternalViewAttribute(
            at: time,
            key: CrossPlatformAttributes.customINVValue,
            value: value.dd.toInt64Nanoseconds
        )
    }

    /// Starts a continuous RUM action.
    /// - Parameters:
    ///   - time: the time the action started
    ///   - type: the type of the action
    ///   - name: the name of the action
    ///   - attributes: custom attributes to attach to the action
    public func startAction(
        at time: Date,
        type: RUMActionType,
        name: String,
        attributes: [AttributeKey: AttributeValue] = [:]
    ) {
        process(
            command: RUMStartUserActionCommand(
                time: time,
                globalAttributes: [:],
                attributes: attributes,
                instrumentation: .manual,
                actionType: type,
                name: name
            )
        )
    }

    /// Stops a continuous RUM action.
    /// - Parameters:
    ///   - time: the time the action stopped
    ///   - type: the type of the action. It should match the one used to start the action.
    ///   - name: the name of the action. If `nil`, the name used to start the action is kept.
    ///   - attributes: custom attributes to attach to the action
    public func stopAction(
        at time: Date,
        type: RUMActionType,
        name: String?,
        attributes: [AttributeKey: AttributeValue] = [:]
    ) {
        process(
            command: RUMStopUserActionCommand(
                time: time,
                globalAttributes: [:],
                attributes: attributes,
                actionType: type,
                name: name
            )
        )
    }

    /// Adds a RUM error to the current view, with error information from a cross-platform SDK.
    /// Values in `internalAttributes` take precedence over the matching keys in `attributes`.
    /// - Parameters:
    ///   - time: the time of this command in cross-platform SDK
    ///   - message: the message of the error
    ///   - type: the type of the error
    ///   - stack: the stack trace of the error
    ///   - source: the origin of the error
    ///   - attributes: custom attributes to attach to the error
    ///   - internalAttributes: error information from the cross-platform SDK, such as the error source type
    public func addError(
        at time: Date,
        message: String,
        type: String?,
        stack: String?,
        source: RUMErrorSource,
        attributes: [AttributeKey: AttributeValue],
        internalAttributes: InternalErrorAttributes
    ) {
        let addErrorCommand = RUMAddCurrentViewErrorCommand(
            time: time,
            message: message,
            type: type,
            stack: stack,
            source: RUMInternalErrorSource(source),
            isCrash: nil,
            threads: nil,
            binaryImages: nil,
            isStackTraceTruncated: nil,
            globalAttributes: [:],
            attributes: attributes,
            completionHandler: NOPCompletionHandler,
            internalAttributes: internalAttributes
        )
        process(command: addErrorCommand)
    }

    /// Adds RUM long task to current view.
    /// - Parameters:
    ///   - time: the time of this command in cross-platform SDK
    ///   - duration: duration of the long task
    ///   - attributes: attributes to process along with this call
    public func addLongTask(
        at time: Date,
        duration: TimeInterval,
        attributes: [AttributeKey: AttributeValue] = [:]
    ) {
        let longTaskCommand = RUMAddLongTaskCommand(
            time: time,
            attributes: attributes,
            duration: duration
        )
        monitor.process(command: longTaskCommand)
    }

    /// Updates cross-platform performance metrics in current view.
    /// - Parameters:
    ///   - time: the time of this command in cross-platform SDK
    ///   - metric: the metric to update
    ///   - value: new value of the metric
    ///   - attributes: attributes to process along with this call
    public func updatePerformanceMetric(
        at time: Date,
        metric: PerformanceMetric,
        value: Double,
        attributes: [AttributeKey: AttributeValue] = [:]
    ) {
        let performanceMetric = RUMUpdatePerformanceMetric(
            metric: metric,
            value: value,
            time: time,
            attributes: attributes
        )
        monitor.process(command: performanceMetric)
    }

    /// Add an internal view attribute. Internal view attributes are used by cross platform frameworks to determine the values
    /// of certain internal metrics, including Flutter's First Build Complete metric. They are not propagated to other events
    /// - Parameters:
    ///   - time: the time of this command
    ///   - key: the key for this attribute
    ///   - value: the value of the attribute
    public func setInternalViewAttribute(
        at time: Date,
        key: AttributeKey,
        value: AttributeValue
    ) {
        let attributeCommand = RUMAddViewAttributesCommand(
            time: time,
            attributes: [key: value],
            areInternalAttributes: true
        )
        monitor.process(command: attributeCommand)
    }

    /// Reports the time the app's first frame was displayed, used to compute Time to Initial Display (TTID).
    ///
    /// Cross-platform SDKs call this when `reportsAppDisplayInitializedManually` is enabled in `RUM.Configuration._internal`.
    /// TTID is computed from the process launch to `time`, with the same rules as the TTID detected by the SDK.
    /// - Parameter time: the time the first frame was displayed
    public func reportAppDisplayInitialized(at time: Date) {
        monitor.process(command: RUMTimeToInitialDisplayCommand(time: time))
    }

    /// Starts a RUM resource.
    /// - Parameters:
    ///   - time: the time the resource started
    ///   - resourceKey: the key representing the resource. It must be unique among all resources being currently loaded.
    ///   - httpMethod: the HTTP method used to load the resource
    ///   - urlString: the URL of the resource
    ///   - attributes: custom attributes to attach to the resource
    ///   - internalAttributes: resource information from the cross-platform SDK. Its values take precedence over
    ///     the matching keys in `attributes`.
    public func startResource(
        at time: Date,
        resourceKey: String,
        httpMethod: RUMMethod,
        urlString: String,
        attributes: [AttributeKey: AttributeValue],
        internalAttributes: InternalResourceAttributes
    ) {
        process(
            command: RUMStartResourceCommand(
                resourceKey: resourceKey,
                time: time,
                attributes: internalAttributes.merged(into: attributes),
                url: urlString,
                httpMethod: httpMethod,
                kind: nil,
                spanContext: nil
            )
        )
    }

    /// Stops a RUM resource that was loaded successfully.
    /// - Parameters:
    ///   - time: the time the resource stopped
    ///   - resourceKey: the key representing the resource. It must match the one used to start the resource.
    ///   - statusCode: the HTTP status code of the response
    ///   - kind: the type of the resource
    ///   - size: the size of the resource, in bytes
    ///   - attributes: custom attributes to attach to the resource
    ///   - internalAttributes: resource information from the cross-platform SDK. Its values take precedence over
    ///     the values passed when starting the resource and over the matching keys in `attributes`.
    public func stopResource(
        at time: Date,
        resourceKey: String,
        statusCode: Int?,
        kind: RUMResourceType,
        size: Int64?,
        attributes: [AttributeKey: AttributeValue],
        internalAttributes: InternalResourceAttributes
    ) {
        process(
            command: RUMStopResourceCommand(
                resourceKey: resourceKey,
                time: time,
                attributes: internalAttributes.merged(into: attributes),
                kind: kind,
                httpStatusCode: statusCode,
                size: size
            )
        )
    }

    /// Stops a RUM resource that failed to load.
    /// - Parameters:
    ///   - time: the time the resource stopped
    ///   - resourceKey: the key representing the resource. It must match the one used to start the resource.
    ///   - message: the message of the error
    ///   - type: the type of the error
    ///   - stack: the stack trace of the error
    ///   - statusCode: the HTTP status code of the response, if any
    ///   - attributes: custom attributes to attach to the error
    ///   - internalAttributes: resource information from the cross-platform SDK. Its values take precedence over
    ///     the values passed when starting the resource and over the matching keys in `attributes`.
    public func stopResourceWithError(
        at time: Date,
        resourceKey: String,
        message: String,
        type: String?,
        stack: String?,
        statusCode: Int?,
        attributes: [AttributeKey: AttributeValue],
        internalAttributes: InternalResourceAttributes
    ) {
        process(
            command: RUMStopResourceWithErrorCommand(
                resourceKey: resourceKey,
                time: time,
                message: message,
                type: type,
                stack: stack,
                source: .network,
                httpStatusCode: statusCode,
                globalAttributes: [:],
                attributes: internalAttributes.merged(into: attributes)
            )
        )
    }

    /// Adds temporal metrics to given RUM resource.
    ///
    /// It must be called before the resource is stopped.
    /// - Parameters:
    ///   - time: the time of this command in cross-platform SDK
    ///   - resourceKey: the key representing the resource. It must match the one used to start the resource.
    ///   - fetch: properties of the fetch phase for the resource (the earliest and latest timing).
    ///   - redirection: properties of the redirection phase for the resource.
    ///   - dns: properties of the name lookup phase for the resource.
    ///   - connect: properties of the connect phase for the resource.
    ///   - ssl: properties of the secure connect phase for the resource.
    ///   - firstByte: properties of the TTFB phase for the resource.
    ///   - download: properties of the download phase for the resource.
    ///   - responseBodySize: the response body sizes (encoded: received bytes, decoded: decompressed bytes).
    ///   - requestBodySize: the request body sizes (encoded: sent bytes, decoded: original bytes before encoding).
    ///   - attributes: attributes to process along with this call
    public func addResourceMetrics(
        at time: Date,
        resourceKey: String,
        fetch: (start: Date, end: Date),
        redirection: (start: Date, end: Date)?,
        dns: (start: Date, end: Date)?,
        connect: (start: Date, end: Date)?,
        ssl: (start: Date, end: Date)?,
        firstByte: (start: Date, end: Date)?,
        download: (start: Date, end: Date)?,
        responseBodySize: (encoded: Int64, decoded: Int64)? = nil,
        requestBodySize: (encoded: Int64, decoded: Int64)? = nil,
        attributes: [AttributeKey: AttributeValue] = [:]
    ) {
        monitor.process(
            command: RUMAddResourceMetricsCommand(
                resourceKey: resourceKey,
                time: time,
                attributes: attributes,
                metrics: ResourceMetrics(
                    fetch: ResourceMetrics.DateInterval(start: fetch.start, end: fetch.end),
                    redirection: ResourceMetrics.DateInterval.create(start: redirection?.start, end: redirection?.end),
                    dns: ResourceMetrics.DateInterval.create(start: dns?.start, end: dns?.end),
                    connect: ResourceMetrics.DateInterval.create(start: connect?.start, end: connect?.end),
                    ssl: ResourceMetrics.DateInterval.create(start: ssl?.start, end: ssl?.end),
                    firstByte: ResourceMetrics.DateInterval.create(start: firstByte?.start, end: firstByte?.end),
                    download: ResourceMetrics.DateInterval.create(start: download?.start, end: download?.end),
                    responseBodySize: responseBodySize,
                    requestBodySize: requestBodySize
                )
            )
        )
    }

    public func addAction(
        at time: Date,
        type: RUMActionType,
        name: String,
        heatmapAttributes: HeatmapAttributes?,
        attributes: [AttributeKey: AttributeValue] = [:]
    ) {
        monitor.process(
            command: RUMAddUserActionCommand(
                time: time,
                attributes: attributes,
                instrumentation: .manual,
                actionType: type,
                name: name,
                heatmapAttributes: heatmapAttributes
            )
        )
    }
}

/// Resource information that Datadog cross-platform SDKs pass when starting or stopping a resource.
/// Values passed when starting a resource are kept until it stops. Each value set when stopping it replaces only
/// the matching one, so pass all values of `trace` in the same call.
///
/// **For Datadog internal use only. Subject to changes.**
public struct InternalResourceAttributes {
    /// The trace context injected in the request headers.
    public struct Trace {
        /// The trace ID, as a hexadecimal string.
        public let traceID: String
        /// The span ID, as a decimal string.
        public let spanID: String
        /// The parent span ID, as a decimal string.
        public let parentSpanID: String?

        public init(traceID: String, spanID: String, parentSpanID: String? = nil) {
            self.traceID = traceID
            self.spanID = spanID
            self.parentSpanID = parentSpanID
        }
    }

    /// The GraphQL information of the request and its response.
    public struct GraphQL {
        /// The type of the operation: `query`, `mutation` or `subscription`.
        /// GraphQL information is only sent if this value is set to one of these, when starting or stopping the resource.
        public let operationType: String?
        /// The name of the operation.
        public let operationName: String?
        /// The payload of the operation.
        public let payload: String?
        /// The variables of the operation, as a JSON string.
        public let variables: String?
        /// The errors of the response, as a JSON array string.
        public let errors: String?

        public init(
            operationType: String? = nil,
            operationName: String? = nil,
            payload: String? = nil,
            variables: String? = nil,
            errors: String? = nil
        ) {
            self.operationType = operationType
            self.operationName = operationName
            self.payload = payload
            self.variables = variables
            self.errors = errors
        }
    }

    /// The trace context of the resource.
    public let trace: Trace?
    /// The sample rate of the trace, between `0.0` and `1.0`. It can be set without `trace`.
    public let traceSampleRate: Double?
    /// The GraphQL information of the resource.
    public let graphQL: GraphQL?
    /// The captured headers of the request.
    public let requestHeaders: [String: String]?
    /// The captured headers of the response.
    public let responseHeaders: [String: String]?

    public init(
        trace: Trace? = nil,
        traceSampleRate: Double? = nil,
        graphQL: GraphQL? = nil,
        requestHeaders: [String: String]? = nil,
        responseHeaders: [String: String]? = nil
    ) {
        self.trace = trace
        self.traceSampleRate = traceSampleRate
        self.graphQL = graphQL
        self.requestHeaders = requestHeaders
        self.responseHeaders = responseHeaders
    }

    /// Adds the values to `attributes`, where the resource scope reads them. The scope merges the values passed
    /// when starting and stopping the resource.
    internal func merged(into attributes: [AttributeKey: AttributeValue]) -> [AttributeKey: AttributeValue] {
        let values: [AttributeKey: AttributeValue?] = [
            CrossPlatformAttributes.traceID: trace?.traceID,
            CrossPlatformAttributes.spanID: trace?.spanID,
            CrossPlatformAttributes.parentSpanID: trace?.parentSpanID,
            CrossPlatformAttributes.rulePSR: traceSampleRate,
            CrossPlatformAttributes.graphqlOperationType: graphQL?.operationType,
            CrossPlatformAttributes.graphqlOperationName: graphQL?.operationName,
            CrossPlatformAttributes.graphqlPayload: graphQL?.payload,
            CrossPlatformAttributes.graphqlVariables: graphQL?.variables,
            CrossPlatformAttributes.graphqlErrors: graphQL?.errors,
            CrossPlatformAttributes.requestHeaders: requestHeaders,
            CrossPlatformAttributes.responseHeaders: responseHeaders
        ]
        return attributes.merging(values.compactMapValues { $0 }) { $1 }
    }
}
