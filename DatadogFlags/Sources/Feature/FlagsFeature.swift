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
    let maxStaleAge: TimeInterval?
    let requestBuilder: any FeatureRequestBuilder
    let messageReceiver: any FeatureMessageReceiver
    let trackingConsentObserver: TrackingConsentObserver
    let clientRegistry: FlagsClientRegistry
    let makeExposureLogger: (any FeatureScope) -> any ExposureLogging
    let makeEvaluationLogger: (any FeatureScope) -> any EvaluationLogging
    let makeRUMFlagEvaluationReporter: (any FeatureScope) -> any RUMFlagEvaluationReporting
    let performanceOverride: PerformancePresetOverride?
    let issueReporter: IssueReporter
    private let evaluationAggregator: EvaluationAggregator?
    private let signingLifetime: FlagsSigningLifetime?

    init(
        configuration: Flags.Configuration,
        featureScope: FeatureScope,
        core: DatadogCoreProtocol,
        flagAssignmentsFetcher: (any FlagAssignmentsFetching)? = nil
    ) {
        flagSelection = CanonicalFlagSelection.resolve(configuration.flagSelection, telemetry: featureScope.telemetry)
        // Outside staging, opt-in is a no-op and every signing component stays off.
        let responseSigning = configuration.experimentalResponseSigning.effective(customFlagsEndpoint: configuration.customFlagsEndpoint)
        let fetcher = FlagAssignmentsFetcher(
            customEndpoint: configuration.customFlagsEndpoint,
            customHeaders: configuration.customFlagsHeaders,
            flagSelection: flagSelection,
            featureScope: featureScope,
            responseSigning: responseSigning
        )
        signingLifetime = responseSigning.mode == .off ? nil : FlagsSigningLifetime(fetcher: fetcher)
        self.flagAssignmentsFetcher = flagAssignmentsFetcher ?? fetcher
        initializationTimeout = configuration.initializationTimeout
        if let value = configuration.maxStaleAge, !(value.isFinite && value > 0) {
            DD.logger.warn("`Flags.Configuration.maxStaleAge` must be a finite value greater than 0. The SDK ignores \(value), and flags have no maximum stale age.")
            maxStaleAge = nil
        } else {
            maxStaleAge = configuration.maxStaleAge
        }
        requestBuilder = ExposureRequestBuilder(
            customIntakeURL: configuration.customExposureEndpoint,
            telemetry: featureScope.telemetry
        )
        trackingConsentObserver = TrackingConsentObserver()
        if responseSigning.mode == .off {
            messageReceiver = trackingConsentObserver
        } else {
            messageReceiver = FlagsContextReceivers(trackingConsentObserver, FlagsSigningScopeReceiver(fetcher: fetcher))
        }
        clientRegistry = FlagsClientRegistry()
        makeExposureLogger = { featureScope in
            ExposureLogger(
                dateProvider: SystemDateProvider(),
                featureScope: featureScope,
                sendsExposures: configuration.trackExposures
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
    }
}

extension FlagsFeature: Flushable {
    func flush() {
        evaluationAggregator?.sendEvaluations()
        clientRegistry.flushClients()
    }
}

/// Gives each message to every receiver. `CombinedFeatureMessageReceiver` stops at the first receiver that consumes a
/// message, and the tracking consent observer and the signing scope receiver both consume the context message.
internal struct FlagsContextReceivers: FeatureMessageReceiver {
    let receivers: [any FeatureMessageReceiver]

    init(_ receivers: any FeatureMessageReceiver...) {
        self.receivers = receivers
    }

    func receive(message: FeatureMessage, from core: DatadogCoreProtocol) -> Bool {
        receivers.reduce(false) { consumed, receiver in receiver.receive(message: message, from: core) || consumed }
    }
}

/// Keeps the tracking consent of the latest core context, so a bridge call reads it without waiting on the core.
internal final class TrackingConsentObserver: FeatureMessageReceiver {
    /// `nil` until the core publishes a context.
    @ReadWriteLock
    private(set) var trackingConsent: TrackingConsent?

    func receive(message: FeatureMessage, from core: DatadogCoreProtocol) -> Bool {
        guard case .context(let context) = message else {
            return false
        }
        trackingConsent = context.trackingConsent
        return true
    }
}
