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
        // Remove `_dd.timestamp`, so that it can't replace `time`.
        var attributes = attributes
        attributes.removeValue(forKey: CrossPlatformAttributes.timestampInMilliseconds)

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
        monitor.process(command: addErrorCommand)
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
