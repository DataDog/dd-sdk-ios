/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import DatadogInternal

internal struct FlagsFeature: DatadogRemoteFeature {
    static let name = "flags"

    private enum Constants {
        static let minEvaluationFlushInterval: TimeInterval = 1.0
        static let maxEvaluationFlushInterval: TimeInterval = 60.0
    }

    let flagAssignmentsFetcher: any FlagAssignmentsFetching
    let flagSelection: CanonicalFlagSelection?
    let initializationTimeout: TimeInterval?
    let staleAfter: TimeInterval?
    let expireAfter: TimeInterval?
    let requestBuilder: any FeatureRequestBuilder
    let messageReceiver: any FeatureMessageReceiver
    let clientRegistry: FlagsClientRegistry
    let makeExposureLogger: (any FeatureScope) -> any ExposureLogging
    let makeEvaluationLogger: (any FeatureScope) -> any EvaluationLogging
    let makeRUMFlagEvaluationReporter: (any FeatureScope) -> any RUMFlagEvaluationReporting
    let performanceOverride: PerformancePresetOverride?
    let issueReporter: IssueReporter
    /// Sends events for evaluations made without a `FlagsClient`. Its exposure cache loads on first use.
    let tracker: FlagsTracker
    private let evaluationAggregator: EvaluationAggregator?

    init(
        configuration: Flags.Configuration,
        featureScope: FeatureScope,
        core: DatadogCoreProtocol,
        flagAssignmentsFetcher: (any FlagAssignmentsFetching)? = nil
    ) {
        flagSelection = CanonicalFlagSelection.resolve(configuration.flagSelection, telemetry: featureScope.telemetry)
        self.flagAssignmentsFetcher = flagAssignmentsFetcher ?? FlagAssignmentsFetcher(
            customEndpoint: configuration.customFlagsEndpoint,
            customHeaders: configuration.customFlagsHeaders,
            flagSelection: flagSelection,
            featureScope: featureScope
        )
        initializationTimeout = configuration.initializationTimeout
        let ageLimits = FlagsAgeLimits(staleAfter: configuration.staleAfter, expireAfter: configuration.expireAfter)
        if ageLimits.staleAfterIsIgnored {
            DD.logger.warn(FlagsAgeLimits.staleAfterNotLessThanExpireAfterWarning)
        }
        staleAfter = ageLimits.staleAfter
        expireAfter = ageLimits.expireAfter
        requestBuilder = ExposureRequestBuilder(
            customIntakeURL: configuration.customExposureEndpoint,
            telemetry: featureScope.telemetry
        )
        let consent = ExposureTrackingConsent()
        messageReceiver = consent
        clientRegistry = FlagsClientRegistry()
        makeExposureLogger = { featureScope in
            let tracker = ExposureTracker()
            consent.register(tracker)
            return ExposureLogger(
                dateProvider: SystemDateProvider(),
                featureScope: featureScope,
                sendsExposures: configuration.trackExposures,
                loggedExposures: tracker
            )
        }

        evaluationAggregator = configuration.trackEvaluations ? {
            var flushInterval = configuration.evaluationFlushInterval
            if flushInterval < Constants.minEvaluationFlushInterval {
                DD.logger.warn("`Flags.Configuration.evaluationFlushInterval` cannot be less than \(Constants.minEvaluationFlushInterval)s. A value of \(Constants.minEvaluationFlushInterval)s will be used.")
                flushInterval = Constants.minEvaluationFlushInterval
            } else if flushInterval > Constants.maxEvaluationFlushInterval {
                DD.logger.warn("`Flags.Configuration.evaluationFlushInterval` cannot exceed \(Constants.maxEvaluationFlushInterval)s. A value of \(Constants.maxEvaluationFlushInterval)s will be used.")
                flushInterval = Constants.maxEvaluationFlushInterval
            }

            return EvaluationAggregator(
                dateProvider: SystemDateProvider(),
                featureScope: core.scope(for: FlagsEvaluationFeature.self),
                flushInterval: flushInterval
            )
        }() : nil

        makeEvaluationLogger = { [aggregator = evaluationAggregator] _ in
            guard let aggregator = aggregator else {
                return NOPEvaluationLogger()
            }
            return EvaluationLogger(aggregator: aggregator)
        }

        makeRUMFlagEvaluationReporter = { featureScope in
            guard configuration.rumIntegrationEnabled else {
                return NOPRUMFlagEvaluationReporter()
            }
            return RUMFlagEvaluationReporter(featureScope: featureScope)
        }
        performanceOverride = PerformancePresetOverride(maxObjectsInFile: 50)

        issueReporter = IssueReporter.default(isGracefulModeEnabled: configuration.gracefulModeEnabled)

        let exposureCache = PersistentExposureCache(
            featureScope: core.scope(for: FlagsExposureCacheFeature.self),
            exposureEndpoint: configuration.customExposureEndpoint
        )
        consent.register(exposureCache)
        tracker = FlagsTracker(
            featureScope: featureScope,
            exposureCache: exposureCache,
            sendsExposures: configuration.trackExposures,
            evaluationAggregator: evaluationAggregator,
            rumFlagEvaluationReporter: makeRUMFlagEvaluationReporter(featureScope)
        )
    }
}

internal final class ExposureTrackingConsent: FeatureMessageReceiver {
    private struct State {
        let trackers = NSHashTable<ExposureTracker>.weakObjects()
        let exposureCaches = NSHashTable<PersistentExposureCache>.weakObjects()
        // Evaluations can briefly use the previous cache while the core consent update is in transit.
        var consent: TrackingConsent = .pending
    }

    @ReadWriteLock
    private var state = State()

    func register(_ tracker: ExposureTracker) {
        _state.mutate { $0.trackers.add(tracker) }
    }

    /// The `FlagsTracker` cache receives every consent change. Register it before the core delivers a context.
    func register(_ exposureCache: PersistentExposureCache) {
        _state.mutate { $0.exposureCaches.add(exposureCache) }
    }

    func receive(message: FeatureMessage, from core: DatadogCoreProtocol) -> Bool {
        guard case .context(let context) = message else {
            return false
        }
        var trackers: [ExposureTracker] = []
        var exposureCaches: [PersistentExposureCache] = []
        _state.mutate { state in
            if state.consent == .notGranted, context.trackingConsent != .notGranted {
                trackers = state.trackers.allObjects
            }
            if state.consent != context.trackingConsent {
                exposureCaches = state.exposureCaches.allObjects
            }
            state.consent = context.trackingConsent
        }
        trackers.forEach { $0.clear() }
        exposureCaches.forEach { $0.update(trackingConsent: context.trackingConsent) }
        return true
    }
}

extension FlagsFeature: Flushable {
    func flush() {
        evaluationAggregator?.sendEvaluations()
        clientRegistry.flushClients()
        tracker.flush()
    }
}

extension FlagsFeature: DataClearable {
    func clearAllData() {
        // Otherwise the exposure cache saves its entries again after the core clears the data store, and the next
        // flush writes the pending evaluations, with their targeting keys and attributes.
        tracker.clearAllData()
        evaluationAggregator?.clearAllData()
    }
}
