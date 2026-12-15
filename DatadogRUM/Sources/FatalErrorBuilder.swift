/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import DatadogInternal

/// Builder for constructing fatal errors (such as Crashes or Fatal App Hangs) that can be sent to the last RUM session in previous process.
internal struct FatalErrorBuilder {
    struct Constants {
        /// Maximum time since the occurrence of fatal error enabling us to send the RUM view event to associate it with the interrupted RUM session:
        /// * if the app is restarted earlier than the date of fatal error + this interval, then we send both the `RUMErrorEvent` and `RUMViewEvent`,
        /// * if the app is restarted later than the date of fatal error + this interval, then we only send `RUMErrorEvent`.
        ///
        /// This condition originates from RUM backend constraints on processing `RUMViewEvents` in stale sessions. If the session does not
        /// receive any updates for a long time, then sending some significantly later may lead to inconsistency.
        static let viewEventAvailabilityThreshold: TimeInterval = 14_400 // 4 hours
    }

    /// Fatal error types.
    enum FatalError {
        /// A crash with given metadata information.
        case crash
        /// A fatal App Hang.
        case hang
        /// A crash caused by operating system watchdog.
        case watchdogTermination
    }

    /// Current SDK context.
    let context: DatadogContext

    let error: FatalError

    let errorUUID: RUMUUID

    let errorDate: Date
    let errorType: String
    let errorMessage: String
    let errorStack: String?

    let errorThreads: [RUMErrorEvent.Error.Threads]?
    let errorBinaryImages: [RUMErrorEvent.Error.BinaryImages]?
    let errorWasTruncated: Bool?
    let errorMeta: RUMErrorEvent.Error.Meta?

    let additionalAttributes: [String: Encodable]?

    var timeSinceAppStart: TimeInterval?

    /// Creates RUM error linked to given view.
    func createRUMError(with lastRUMView: RUMViewEvent) -> RUMErrorEvent {
        let msSinceAppStart = timeSinceAppStart.map { max(0, $0.dd.toInt64Milliseconds) }

        // Merge last view attributes with crash report attributes
        let lastViewContextAttributes = lastRUMView.context?.contextInfo ?? [:]
        let additionalAttributes = self.additionalAttributes ?? [:]
        let contextInfo = lastViewContextAttributes.merging(additionalAttributes) { _, new in new }

        let event = RUMErrorEvent(
            dd: .init(
                browserSdkVersion: nil,
                configuration: lastRUMView.dd.configuration.map {
                    .init(
                        sessionReplaySampleRate: $0.sessionReplaySampleRate,
                        sessionSampleRate: $0.sessionSampleRate
                    )
                },
                profiling: {
                    switch error {
                    case .watchdogTermination: return lastRUMView.dd.profiling
                    default: return nil
                    }
                }(),
                session: .init(
                    plan: .plan1,
                    sessionPrecondition: lastRUMView.dd.session?.sessionPrecondition
                )
            ),
            account: lastRUMView.account,
            action: nil,
            application: .init(id: lastRUMView.application.id),
            buildId: lastRUMView.buildId,
            buildVersion: lastRUMView.buildVersion,
            ciTest: lastRUMView.ciTest,
            connectivity: lastRUMView.connectivity,
            container: nil,
            context: RUMEventAttributes(
                contextInfo: contextInfo
            ),
            date: errorDate.timeIntervalSince1970.dd.toInt64Milliseconds,
            ddtags: context.ddTags,
            device: lastRUMView.device,
            display: nil,
            error: .init(
                binaryImages: errorBinaryImages,
                category: {
                    switch error {
                    case .crash: return .exception
                    case .hang: return .appHang
                    case .watchdogTermination: return .watchdogTermination
                    }
                }(),
                csp: nil,
                handling: nil,
                handlingStack: nil,
                id: errorUUID.toRUMDataFormat,
                isCrash: {
                    switch error {
                    case .crash: return true
                    case .hang: return true // fatal hangs are considered `@error.is_crash: true`
                    case .watchdogTermination: return true
                    }
                }(),
                message: errorMessage,
                meta: errorMeta,
                resource: nil,
                source: .source,
                sourceType: context.nativeSourceOverride.map { RUMErrorSourceType(rawValue: $0) } ?? .ios,
                stack: errorStack,
                threads: errorThreads,
                timeSinceAppStart: msSinceAppStart,
                type: errorType,
                wasTruncated: errorWasTruncated
            ),
            featureFlags: lastRUMView.featureFlags.map { .init(featureFlagsInfo: $0.featureFlagsInfo) },
            freeze: nil, // `@error.freeze.duration` is not yet supported for fatal App Hangs
            os: lastRUMView.os,
            service: lastRUMView.service,
            session: .init(
                hasReplay: lastRUMView.session.hasReplay,
                hasTimeseries: lastRUMView.session.hasTimeseries,
                id: lastRUMView.session.id,
                isMainProcess: lastRUMView.session.isMainProcess,
                type: lastRUMView.session.type
            ),
            source: lastRUMView.source?.toErrorEventSource ?? .ios,
            synthetics: lastRUMView.synthetics,
            usr: lastRUMView.usr,
            version: lastRUMView.version,
            view: .init(
                id: lastRUMView.view.id,
                inForeground: nil,
                name: lastRUMView.view.name,
                referrer: lastRUMView.view.referrer,
                url: lastRUMView.view.url
            )
        )

        return event
    }

    /// Updates given RUM view with fatal error information.
    func updateRUMViewWithError(_ original: RUMViewEvent) -> RUMViewEvent {
        return RUMViewEvent(
            dd: .init(
                browserSdkVersion: original.dd.browserSdkVersion,
                cls: original.dd.cls,
                configuration: original.dd.configuration,
                documentVersion: original.dd.documentVersion + 1,
                pageStates: original.dd.pageStates,
                profiling: original.dd.profiling,
                replayStats: original.dd.replayStats,
                sdkName: original.dd.sdkName,
                session: original.dd.session
            ),
            account: original.account,
            application: original.application,
            buildId: original.buildId,
            buildVersion: original.buildVersion,
            ciTest: original.ciTest,
            connectivity: original.connectivity,
            container: original.container,
            context: original.context,
            date: errorDate.timeIntervalSince1970.dd.toInt64Milliseconds - 1, // -1ms to put the fatal error after view in RUM session
            ddtags: context.ddTags,
            device: original.device,
            display: original.display,
            executionContext: original.executionContext,
            featureFlags: original.featureFlags,
            os: original.os,
            privacy: original.privacy,
            service: original.service,
            session: original.session,
            source: original.source ?? .ios,
            synthetics: original.synthetics,
            usr: original.usr,
            version: original.version,
            view: .init(
                accessibility: original.view.accessibility,
                action: original.view.action,
                cpuTicksCount: original.view.cpuTicksCount,
                cpuTicksPerSecond: original.view.cpuTicksPerSecond,
                crash: .init(
                    count: {
                        switch error {
                        case .crash: return 1
                        case .hang: return 1 // fatal hangs are considered in `@view.crash.count`
                        case .watchdogTermination: return 1
                        }
                    }()
                ),
                cumulativeLayoutShift: original.view.cumulativeLayoutShift,
                cumulativeLayoutShiftTargetSelector: original.view.cumulativeLayoutShiftTargetSelector,
                cumulativeLayoutShiftTime: original.view.cumulativeLayoutShiftTime,
                customTimings: original.view.customTimings,
                domComplete: original.view.domComplete,
                domContentLoaded: original.view.domContentLoaded,
                domInteractive: original.view.domInteractive,
                error: .init(
                    count: original.view.error.count + 1 // count the new error
                ),
                firstByte: original.view.firstByte,
                firstContentfulPaint: original.view.firstContentfulPaint,
                firstInputDelay: original.view.firstInputDelay,
                firstInputTargetSelector: original.view.firstInputTargetSelector,
                firstInputTime: original.view.firstInputTime,
                flutterBuildTime: original.view.flutterBuildTime,
                flutterRasterTime: original.view.flutterRasterTime,
                freezeRate: original.view.freezeRate,
                frozenFrame: original.view.frozenFrame,
                frustration: original.view.frustration,
                id: original.view.id,
                inForegroundPeriods: original.view.inForegroundPeriods,
                interactionToNextPaint: original.view.interactionToNextPaint,
                interactionToNextPaintTargetSelector: original.view.interactionToNextPaintTargetSelector,
                interactionToNextPaintTime: original.view.interactionToNextPaintTime,
                interactionToNextViewTime: original.view.interactionToNextViewTime,
                isActive: false, // after fatal error, this is no longer active view
                isSlowRendered: original.view.isSlowRendered,
                jsRefreshRate: original.view.jsRefreshRate,
                largestContentfulPaint: original.view.largestContentfulPaint,
                largestContentfulPaintTargetSelector: original.view.largestContentfulPaintTargetSelector,
                loadEvent: original.view.loadEvent,
                loadingTime: original.view.loadingTime,
                loadingType: original.view.loadingType,
                longTask: original.view.longTask,
                memoryAverage: original.view.memoryAverage,
                memoryMax: original.view.memoryMax,
                name: original.view.name,
                networkSettledTime: original.view.networkSettledTime,
                performance: original.view.performance,
                referrer: original.view.referrer,
                refreshRateAverage: original.view.refreshRateAverage,
                refreshRateMin: original.view.refreshRateMin,
                resource: original.view.resource,
                slowFrames: original.view.slowFrames,
                slowFramesRate: original.view.slowFramesRate,
                timeSpent: original.view.timeSpent,
                url: original.view.url
            )
        )
    }
}
