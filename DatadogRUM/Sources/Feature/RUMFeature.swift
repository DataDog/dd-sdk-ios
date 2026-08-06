/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-2020 Datadog, Inc.
 */

import Foundation
import DatadogInternal
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

internal final class RUMFeature: DatadogRemoteFeature, SessionSampler {
    static var name: String { Feature.rum }

    let requestBuilder: FeatureRequestBuilder

    let messageReceiver: FeatureMessageReceiver

    let monitor: Monitor

    let instrumentation: RUMInstrumentation

    let configuration: RUM.Configuration

    let anonymousIdentifierManager: AnonymousIdentifierManaging

    /// Collects memory/CPU timeseries samples during the RUM session, if enabled. Retained here so it can be
    /// flushed alongside other instrumentation in `flush()`.
    let timeseriesCollector: TimeseriesCollecting?

    /// The synchronous source of truth for the RUM session identity and its sampling decisions.
    let sessionSamplingStore: RUMSessionSamplingStore

    /// Overrides the max file age.
    let performanceOverride: PerformancePresetOverride? = PerformancePresetOverride(
        maxFileAgeForRead: 24.hours // RUM intake can ingest events up to 24hrs old
    )

    init(
        in core: DatadogCoreProtocol,
        configuration: RUM.Configuration
    ) throws {
        self.configuration = configuration

        // Created first: the initial session identity is recorded into it further down, still inside
        // `RUM.enable()`, and `RUM.enableURLSessionTracking` wires the URLSession handler to it.
        let sessionSamplingStore = RUMSessionSamplingStore()
        self.sessionSamplingStore = sessionSamplingStore

        let eventsMapper = RUMEventsMapper(
            viewEventMapper: configuration.viewEventMapper,
            errorEventMapper: configuration.errorEventMapper,
            resourceEventMapper: configuration.resourceEventMapper,
            actionEventMapper: configuration.actionEventMapper,
            longTaskEventMapper: configuration.longTaskEventMapper,
            telemetry: core.telemetry
        )

        let featureScope = core.scope(for: RUMFeature.self)

        #if os(macOS)
        // macOS apps have no background state. Events with no active view are tracked there without this option,
        // see `RUMOffViewEventsHandlingRule`.
        let trackBackgroundEvents = false
        #else
        let trackBackgroundEvents = configuration.trackBackgroundEvents
        #endif

        let sessionEndedMetric = SessionEndedMetricController(
            telemetry: core.telemetry,
            sampleRate: configuration.debugSDK ? 100 : configuration.sessionEndedSampleRate,
            tracksBackgroundEvents: trackBackgroundEvents,
            isUsingSceneLifecycle: configuration.bundle.object(forInfoDictionaryKey: "UIApplicationSceneManifest") != nil
        )
        let tnsPredicateType = configuration.networkSettledResourcePredicate.metricPredicateType
        let invPredicateType = configuration.nextViewActionPredicate?.metricPredicateType ?? .disabled

        let appStateManager = AppStateManager(
            featureScope: featureScope,
            processId: configuration.processID,
            syntheticsEnvironment: configuration.syntheticsEnvironment
        )

        let bundleType = BundleType(bundle: configuration.bundle)
        var watchdogTermination: WatchdogTerminationMonitor?
        #if !os(macOS)
        // The heuristic relies on the iOS app lifecycle. On macOS it can label an abrupt termination,
        // like a force quit of a hung app, as a watchdog kill, so it never runs there.
        if bundleType == .iOSApp,
            configuration.trackWatchdogTerminations {
            let monitor = WatchdogTerminationMonitor(
                appStateManager: appStateManager,
                checker: .init(
                    appStateManager: appStateManager,
                    featureScope: featureScope
                ),
                storage: core.storage,
                feature: featureScope,
                reporter: WatchdogTerminationReporter(
                    featureScope: featureScope,
                    dateProvider: configuration.dateProvider,
                    uuidGenerator: configuration.uuidGenerator,
                    eventsMapper: eventsMapper
                )
            )
            watchdogTermination = monitor
        }
        #endif

        var renderLoopObserver: RenderLoopObserver? = nil
        var accessibilityReader: AccessibilityReading? = nil

        let firstFrameReader: (RenderLoopReader & RUMCommandPublisher)?
        #if os(macOS)
        // macOS has no render loop to read the first frame from: `RUMInstrumentation` reads the first window instead,
        // unless a cross-platform SDK reports the first frame itself.
        firstFrameReader = nil
        #else
        // A cross-platform SDK that reports the first frame itself replaces this reader.
        firstFrameReader = configuration.reportsAppDisplayInitializedManually
            ? nil
            : FirstFrameReader(dateProvider: configuration.dateProvider, mediaTimeProvider: configuration.mediaTimeProvider)
        #endif

        #if os(macOS)
        if configuration.collectAccessibility {
            accessibilityReader = AccessibilityReader(notificationCenter: configuration.notificationCenterProvider.workspaceCenter)
        }
        #endif

        #if !os(watchOS) && !os(macOS)
        if configuration.collectAccessibility {
            accessibilityReader = AccessibilityReader(notificationCenter: configuration.notificationCenterProvider.applicationCenter)
        }

        renderLoopObserver = DisplayLinker(
            notificationCenter: configuration.notificationCenterProvider.applicationCenter,
            frameInfoProviderFactory: configuration.frameInfoProviderFactory
        )
        #endif

        // Slow frames are measured on the render loop. Without an observer (macOS and watchOS for now),
        // tracking them would report an empty, perfectly smooth view instead of no data.
        #if os(macOS)
        let tracksSlowFrames = false
        #else
        let tracksSlowFrames = configuration.trackSlowFrames && renderLoopObserver != nil
        #endif

        let distributedTracing: (FirstPartyHosts, SampleRate)? = {
            switch configuration.urlSessionTracking?.firstPartyHostsTracing {
            case let .trace(hosts, sampleRate, _):
                return (FirstPartyHosts(hosts), sampleRate)
            case let .traceWithHeaders(hostsWithHeaders, sampleRate, _):
                return (FirstPartyHosts(hostsWithHeaders), sampleRate)
            case .none:
                return nil
            }
        }()

        let onSessionUpdate: RUM.SessionUpdater = { [onSessionStart = configuration.onSessionStart, sessionSamplingStore] sessionScope in
            if let sessionScope {
                let sessionID = sessionScope.sessionUUID.toRUMDataFormat
                sessionSamplingStore.setSession(id: sessionID, sampler: sessionScope.sampler)
                let isDiscarded = !sessionScope.sampler.isSampled
                onSessionStart?(sessionID, isDiscarded)
            } else {
                sessionSamplingStore.clearSession()
            }
        }

        let vitalsReaders = configuration.vitalsUpdateFrequency.map {
            VitalsReaders(
                frequency: $0.timeInterval,
                notificationCenterProvider: .default,
                telemetry: core.telemetry
            )
        }

        let ciTest = configuration.ciTestExecutionID.map { RUMCITest(testExecutionId: $0) }
        let syntheticsTest: RUMSyntheticsTest? = {
            if let testId = configuration.syntheticsTestId,
               let resultId = configuration.syntheticsResultId {
                return RUMSyntheticsTest(injected: nil, resultId: resultId, testId: testId, syntheticsInfo: [:])
            } else {
                return nil
            }
        }()

        let sessionSampleRate = configuration.debugSDK ? 100 : configuration.sessionSampleRate

        // Create the initial session identity here, synchronously, while still on the main thread inside
        // `RUM.enable()`. The session scope is created asynchronously further down the line and adopts this
        // ID, so recording the identity now makes it readable as soon as `RUM.enable()` returns rather than
        // once the initial session exists.
        //
        // Note this derives the sampler in a second place: `RUMSessionScope` derives its own for every other
        // session, from the same UUID and sampling rate, so the two always agree.
        let initialSessionUUID = configuration.uuidGenerator.generateUnique()
        sessionSamplingStore.setSession(
            id: initialSessionUUID.toRUMDataFormat,
            sampler: DeterministicSampler(uuid: initialSessionUUID.rawValue, samplingRate: sessionSampleRate)
        )

        var replayState: HasReplayMessageReceiver?
        let timeseriesCollector: TimeseriesCollecting? = configuration.timeseries.flatMap { timeseries -> TimeseriesCollecting? in
            // App extensions don't receive app lifecycle notifications, so the SDK can't tell foreground from
            // background there and the collector would never pause nor write its buffered samples.
            guard bundleType == .iOSApp else {
                return nil
            }
            let effectiveCollectTypes = timeseries.effectiveCollectTypes
            // An empty effective selection (explicit `[]`, or emptied by platform availability, e.g.
            // `collectTypes: [.cpu]` on watchOS) would run the sampling timer for the whole session
            // without ever producing events, so skip creating the collector entirely.
            guard !effectiveCollectTypes.isEmpty else {
                return nil
            }
            let collectorReplayState = HasReplayMessageReceiver()
            replayState = collectorReplayState
            return TimeseriesSessionCollector(
                memoryReader: TaskVMInfoMemoryReader(),
                featureScope: featureScope,
                collectTypes: effectiveCollectTypes,
                ciTest: ciTest,
                syntheticsTest: syntheticsTest,
                sessionSampleRate: Double(sessionSampleRate),
                now: { configuration.dateProvider.now },
                mediaTimeProvider: configuration.mediaTimeProvider,
                replayState: collectorReplayState
            )
        }

        let dependencies = RUMScopeDependencies(
            featureScope: featureScope,
            rumApplicationID: configuration.applicationID,
            samplingRate: sessionSampleRate,
            trackBackgroundEvents: trackBackgroundEvents,
            trackViewsAutomaticStopOnBackground: configuration.trackViewsAutomaticStopOnBackground,
            trackFrustrations: configuration.trackFrustrations,
            hasAppHangsEnabled: configuration.appHangThreshold != nil,
            firstPartyHosts: distributedTracing?.0,
            distributedTracingSampleRate: distributedTracing.map { configuration.debugSDK ? 100 : $0.1 },
            eventBuilder: RUMEventBuilder(
                eventsMapper: eventsMapper
            ),
            rumUUIDGenerator: configuration.uuidGenerator,
            backtraceReporter: core.backtraceReporter,
            ciTest: ciTest,
            syntheticsTest: syntheticsTest,
            renderLoopObserver: renderLoopObserver,
            firstFrameReader: firstFrameReader,
            viewHitchesReaderFactory: {
                tracksSlowFrames
                ? ViewHitchesReader(hangThreshold: configuration.appHangThreshold)
                : nil
            },
            vitalsReaders: vitalsReaders,
            accessibilityReader: accessibilityReader,
            onSessionUpdate: onSessionUpdate,
            viewCache: ViewCache(dateProvider: configuration.dateProvider),
            fatalErrorContext: FatalErrorContextNotifier(messageBus: featureScope),
            sessionEndedMetric: sessionEndedMetric,
            viewEndedMetricFactory: {
                let viewEndedController = ViewEndedController(
                    telemetry: featureScope.telemetry,
                    sampleRate: configuration.debugSDK ? 100 : configuration.viewEndedSampleRate
                )
                viewEndedController.add(metric: ViewEndedMetric(tnsConfigPredicate: tnsPredicateType, invConfigPredicate: invPredicateType))

                if tracksSlowFrames {
                    viewEndedController.add(
                        metric: ViewHitchesMetric(
                            maxCount: ViewHitchesReader.Constants.maxCollectedHitches,
                            slowFrameThreshold: Int64(ViewHitchesReader.Constants.hitchesMultiplier),
                            maxDuration: (configuration.appHangThreshold ?? ViewHitchesReader.Constants.frozenFrameThreshold).dd.toInt64Nanoseconds,
                            viewMinDuration: RUMViewScope.Constants.minimumTimeSpentForRates.dd.toInt64Nanoseconds
                        )
                    )
                }

                return viewEndedController
            },
            appStateManager: appStateManager,
            watchdogTermination: watchdogTermination,
            featureFlags: configuration.featureFlags,
            networkSettledMetricFactory: { viewStartDate, viewName in
                return TNSMetric(
                    viewName: viewName,
                    viewStartDate: viewStartDate,
                    resourcePredicate: configuration.networkSettledResourcePredicate
                )
            },
            interactionToNextViewMetricFactory: {
                guard let nextViewActionPredicate = configuration.nextViewActionPredicate else {
                    return nil
                }
                return INVMetric(
                    predicate: nextViewActionPredicate
                )
            },
            sessionType: configuration.sessionTypeOverride.flatMap { RUMSessionType(rawValue: $0) },
            monotonicClock: configuration.monotonicClock,
            initialSessionUUID: initialSessionUUID,
            timeseriesCollector: timeseriesCollector
        )

        self.monitor = Monitor(
            dependencies: dependencies,
            dateProvider: configuration.dateProvider,
            replayState: replayState
        )

        timeseriesCollector?.activeContextReader = monitor
        self.timeseriesCollector = timeseriesCollector

        if let refreshRateVital = dependencies.vitalsReaders?.refreshRate as? RenderLoopReader {
            dependencies.renderLoopObserver?.register(refreshRateVital)
        }

        if let firstFrameReader {
            firstFrameReader.publish(to: monitor)
            dependencies.renderLoopObserver?.register(firstFrameReader)
        }

        // Resolved on each hang rather than captured here, as Crash Reporting - which owns this setting - can be
        // enabled after RUM. A missing Crash Reporting Feature means backtrace generation is *unavailable* rather
        // than *disabled*, which the App Hangs monitor reports differently, hence the `true` default.
        let isAppHangBacktraceEnabled: @Sendable () -> Bool = { [weak core] in
            core?.feature(named: Feature.crashReporting, type: CrashReportingConfiguration.self)?
                .appHangBacktraceEnabled ?? true
        }

        #if os(macOS)
        let heatmapIdentifierStore = HeatmapIdentifierStore()
        //try core.register(heatmapIdentifierRegistry: heatmapIdentifierStore)

        self.instrumentation = RUMInstrumentation(
            featureScope: featureScope,
            predicates: .init(
                rumViewsPredicate: configuration.appKitViewsPredicate,
                rumActionsPredicate: configuration.macOSActionsPredicate,
                swiftUIRUMViewsPredicate: configuration.swiftUIViewsPredicate
            ),
            trackScrollAndSwipeActions: configuration.featureFlags[.trackScrollAndSwipeActions],
            longTaskThreshold: configuration.longTaskThreshold,
            appHangThreshold: configuration.appHangThreshold,
            mainQueue: configuration.mainQueue,
            dateProvider: configuration.dateProvider,
            backtraceReporter: core.backtraceReporter,
            fatalErrorContext: dependencies.fatalErrorContext,
            processID: configuration.processID,
            notificationCenterProvider: configuration.notificationCenterProvider,
            bundleType: bundleType,
            watchdogTermination: watchdogTermination,
            memoryWarningMonitor: nil,
            uuidGenerator: configuration.uuidGenerator,
            eventsMapper: eventsMapper,
            heatmapIdentifierRegistry: heatmapIdentifierStore,
            reportsAppDisplayInitializedManually: configuration.reportsAppDisplayInitializedManually,
            isAppHangBacktraceEnabled: isAppHangBacktraceEnabled
        )
        #elseif os(watchOS)
        self.instrumentation = RUMInstrumentation(
            featureScope: featureScope,
            longTaskThreshold: configuration.longTaskThreshold,
            appHangThreshold: configuration.appHangThreshold,
            mainQueue: configuration.mainQueue,
            dateProvider: configuration.dateProvider,
            backtraceReporter: core.backtraceReporter,
            fatalErrorContext: dependencies.fatalErrorContext,
            processID: configuration.processID,
            notificationCenterProvider: configuration.notificationCenterProvider,
            bundleType: bundleType,
            watchdogTermination: watchdogTermination,
            memoryWarningMonitor: nil,
            uuidGenerator: configuration.uuidGenerator,
            eventsMapper: eventsMapper,
            isAppHangBacktraceEnabled: isAppHangBacktraceEnabled
        )
        #else
        var memoryWarningMonitor: MemoryWarningMonitor?
        if configuration.trackMemoryWarnings {
            let memoryWarningReporter = MemoryWarningReporter()
            memoryWarningMonitor = MemoryWarningMonitor(
                memoryWarningReporter: memoryWarningReporter,
                notificationCenter: configuration.notificationCenterProvider.applicationCenter
            )
        }

        let heatmapIdentifierStore = HeatmapIdentifierStore()
        try core.register(heatmapIdentifierRegistry: heatmapIdentifierStore)

        self.instrumentation = RUMInstrumentation(
            featureScope: featureScope,
            predicates: .init(
                rumViewsPredicate: configuration.uiKitViewsPredicate,
                rumActionsPredicate: configuration.uiKitActionsPredicate,
                swiftUIRUMViewsPredicate: configuration.swiftUIViewsPredicate,
                swiftUIRUMActionsPredicate: configuration.swiftUIActionsPredicate
            ),
            trackScrollAndSwipeActions: configuration.featureFlags[.trackScrollAndSwipeActions],
            longTaskThreshold: configuration.longTaskThreshold,
            appHangThreshold: configuration.appHangThreshold,
            mainQueue: configuration.mainQueue,
            dateProvider: configuration.dateProvider,
            backtraceReporter: core.backtraceReporter,
            fatalErrorContext: dependencies.fatalErrorContext,
            processID: configuration.processID,
            notificationCenterProvider: configuration.notificationCenterProvider,
            bundleType: bundleType,
            watchdogTermination: watchdogTermination,
            memoryWarningMonitor: memoryWarningMonitor,
            uuidGenerator: configuration.uuidGenerator,
            eventsMapper: eventsMapper,
            heatmapIdentifierRegistry: heatmapIdentifierStore,
            isAppHangBacktraceEnabled: isAppHangBacktraceEnabled
        )
        #endif
        self.requestBuilder = RequestBuilder(
            customIntakeURL: configuration.customEndpoint,
            eventsFilter: RUMViewEventsFilter(telemetry: core.telemetry),
            telemetry: core.telemetry
        )

        var messageReceivers: [FeatureMessageReceiver] = [
            TelemetryInterceptor(sessionEndedMetric: sessionEndedMetric),
            TelemetryReceiver(
                featureScope: featureScope,
                applicationID: configuration.applicationID,
                dateProvider: configuration.dateProvider,
                sampler: Sampler(samplingRate: configuration.telemetrySampleRate),
                configurationExtraSampler: Sampler(samplingRate: configuration.configurationTelemetrySampleRate)
            ),
            ErrorMessageReceiver(
                featureScope: featureScope,
                monitor: monitor
            ),
            FlagEvaluationReceiver(monitor: monitor),
            WebViewEventReceiver(
                featureScope: featureScope,
                dateProvider: configuration.dateProvider,
                commandSubscriber: monitor,
                viewCache: dependencies.viewCache,
                timeseriesCollector: timeseriesCollector
            ),
            CrashReportReceiver(
                featureScope: featureScope,
                applicationID: configuration.applicationID,
                dateProvider: configuration.dateProvider,
                sessionSampler: Sampler(samplingRate: configuration.debugSDK ? 100 : configuration.sessionSampleRate),
                trackBackgroundEvents: trackBackgroundEvents,
                uuidGenerator: configuration.uuidGenerator,
                ciTest: configuration.ciTestExecutionID.map { RUMCITest(testExecutionId: $0) },
                syntheticsTest: {
                    if let testId = configuration.syntheticsTestId, let resultId = configuration.syntheticsResultId {
                        return RUMSyntheticsTest(injected: nil, resultId: resultId, testId: testId, syntheticsInfo: [:])
                    } else {
                        return nil
                    }
                }(),
                eventsMapper: eventsMapper
            )
        ]

        if let watchdogTermination = watchdogTermination {
            messageReceivers.append(watchdogTermination)
        }

        if let appHangs = instrumentation.appHangs {
            messageReceivers.append(appHangs)
        }

        if let replayState = replayState {
            messageReceivers.append(replayState)
        }

        self.messageReceiver = CombinedFeatureMessageReceiver(messageReceivers)

        // Forward instrumentation calls to monitor:
        instrumentation.publish(to: monitor)

        // Initialize anonymous identifier manager
        self.anonymousIdentifierManager = AnonymousIdentifierManager(
            featureScope: dependencies.featureScope,
            uuidGenerator: dependencies.rumUUIDGenerator
        )

        // Send configuration telemetry:
        #if !os(watchOS)
        let swiftUIViewTrackingEnabled = configuration.swiftUIViewsPredicate != nil
        #if os(macOS)
        let swiftUIActionTrackingEnabled = configuration.ddKitActionsPredicate != nil
        #else
        let swiftUIActionTrackingEnabled = configuration.swiftUIActionsPredicate != nil
        #endif
        let trackNativeViews = configuration.ddKitViewsPredicate != nil
        let trackUserInteractions = configuration.ddKitActionsPredicate != nil
        #else
        let swiftUIViewTrackingEnabled = false
        let swiftUIActionTrackingEnabled = false
        let trackNativeViews = false
        let trackUserInteractions = false
        #endif

        let trackResourceHeaders: String? = {
            switch configuration.urlSessionTracking?.trackResourceHeaders {
            case .none, .disabled: return nil
            case .defaults: return "default_headers"
            case .custom: return "custom"
            }
        }()

        core.telemetry.configuration(
            appHangThreshold: configuration.appHangThreshold?.dd.toInt64Milliseconds,
            experimentalFeatures: configuration.featureFlags.telemetryValues,
            invTimeThresholdMs: configuration.nextViewActionPredicate?.invTimeThresholdMs,
            mobileVitalsUpdatePeriod: configuration.vitalsUpdateFrequency?.timeInterval.dd.toInt64Milliseconds,
            sessionSampleRate: Int64.ddWithNoOverflow(configuration.debugSDK ? 100 : configuration.sessionSampleRate),
            telemetrySampleRate: Int64.ddWithNoOverflow(configuration.debugSDK ? 100 : configuration.telemetrySampleRate),
            tnsTimeThresholdMs: configuration.networkSettledResourcePredicate.tnsTimeThresholdMs,
            traceSampleRate: configuration.urlSessionTracking?.firstPartyHostsTracing.map { Int64.ddWithNoOverflow($0.sampleRate) },
            swiftUIViewTrackingEnabled: swiftUIViewTrackingEnabled,
            swiftUIActionTrackingEnabled: swiftUIActionTrackingEnabled,
            trackBackgroundEvents: trackBackgroundEvents,
            trackFrustrations: configuration.trackFrustrations,
            trackLongTask: configuration.longTaskThreshold != nil,
            trackNativeLongTasks: configuration.longTaskThreshold != nil,
            trackNativeViews: trackNativeViews,
            trackNetworkRequests: configuration.urlSessionTracking != nil,
            trackResourceHeaders: trackResourceHeaders,
            trackUserInteractions: trackUserInteractions,
            useFirstPartyHosts: configuration.urlSessionTracking?.firstPartyHostsTracing != nil
        )

        // Manage anonymous identifier depending on the configuration.
        anonymousIdentifierManager.manageAnonymousIdentifier(shouldTrack: configuration.trackAnonymousUser)
    }
}

private extension NetworkSettledResourcePredicate {
    var tnsTimeThresholdMs: Int64? {
        switch self {
        case let timeBased as TimeBasedTNSResourcePredicate:
            return timeBased.threshold.dd.toInt64Milliseconds
        case let objcBridge as NetworkSettledResourcePredicateBridge:
            return (objcBridge.objcPredicate as? objc_TimeBasedTNSResourcePredicate)?
                .swiftPredicate.tnsTimeThresholdMs
        default:
            return nil
        }
    }
}

private extension NextViewActionPredicate {
    var invTimeThresholdMs: Int64? {
        switch self {
        case let timeBased as TimeBasedINVActionPredicate:
            return timeBased.maxTimeToNextView.dd.toInt64Milliseconds
        case let objcBridge as NextViewActionPredicateBridge:
            return (objcBridge.objcPredicate as? objc_TimeBasedINVActionPredicate)?
                .swiftPredicate.invTimeThresholdMs
        default:
            return nil
        }
    }
}

extension RUMFeature {
    // MARK: - SessionSampler

    func decision(for policy: SamplingRatePolicy, rate: SampleRate) -> SessionSamplingDecision? {
        sessionSamplingStore.decision(for: policy, rate: rate)
    }
}

extension RUMFeature: BufferedDataWritable {
    func writeBufferedDataSynchronously() {
        timeseriesCollector?.stopForTermination()
    }
}

extension RUMFeature: Flushable {
    /// Awaits completion of all asynchronous operations.
    ///
    /// **blocks the caller thread**
    func flush() {
        instrumentation.appHangs?.flush()
        timeseriesCollector?.flush()
    }
}

private extension RUM.Configuration.URLSessionTracking.FirstPartyHostsTracing {
    var sampleRate: SampleRate {
        switch self {
        case .trace(_, let sampleRate, _): return sampleRate
        case .traceWithHeaders(_, let sampleRate, _): return sampleRate
        }
    }
}

private extension RUM.Configuration.VitalsFrequency {
    var timeInterval: TimeInterval {
        switch self {
        case .frequent: return 0.1
        case .average:  return 0.5
        case .rare:     return 1
        }
    }
}
