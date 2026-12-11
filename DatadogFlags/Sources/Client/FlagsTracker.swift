/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import DatadogInternal

/// Sends exposures, evaluation events and RUM flag evaluations for flags evaluated without a `FlagsClient`.
///
/// The Datadog OpenFeature provider uses it for `DatadogCoreProvider`, which evaluates a configuration that the app
/// supplies. Each call takes one evaluation with its context and date. The tracker follows `Flags.Configuration`:
/// `trackExposures`, `trackEvaluations` and `rumIntegrationEnabled`. It applies no evaluation telemetry opt-out:
/// for an opted-out subject, call `sendFlagExposure(_:)` only.
///
/// Repeat exposures follow the browser SDK's rule, not the `FlagsClient` rule. An exposure is new unless the cache holds
/// the same flag, targeting key and attributes with the same allocation, variant, serial ID and configuration ID.
/// The cache keeps up to 50,000 entries across restarts. It is separate from the `FlagsClient` exposure caches.
///
/// > Warning: This is an internal type and can break in the future.
@_spi(Internal)
public final class FlagsTracker {
    /// One flag evaluation, as the caller made it.
    public struct Evaluation {
        /// The flag key.
        public var key: String
        /// The assignment that the configuration serves for the flag, or `nil` when it serves none.
        public var assignment: FlagAssignment?
        /// The evaluation context, or `nil` for an evaluation made before any context was set.
        /// The tracker removes `dd_assignment_token` before it uses the context.
        public var context: FlagsEvaluationContext?
        /// The identity of the configuration that served the assignment. Another ID makes each exposure new.
        ///
        /// Compute it once for each installed configuration. The browser SDK uses the MD5 digest of the configuration's
        /// string form without `fetchedAt`, `etag` and the rules' `createdAt`, so a refetch of the same configuration
        /// keeps its ID.
        public var configurationID: String?
        /// The `observeFullEvaluationData` consent of the configuration. It selects the evaluation event mode,
        /// with or without an assignment, and replaces the assignment's own value.
        public var observeFullEvaluationData: Bool
        /// The OpenFeature error code of a failed evaluation, or `nil` for a successful one.
        /// A failed evaluation is not an exposure and does not reach RUM. Its evaluation event reports the code;
        /// codes other than OpenFeature codes are sent as `GENERAL`.
        public var errorCode: String?
        /// When the caller evaluated the flag. The exposure and evaluation events take this date.
        public var evaluatedAt: Date

        public init(
            key: String,
            assignment: FlagAssignment?,
            context: FlagsEvaluationContext?,
            configurationID: String?,
            observeFullEvaluationData: Bool,
            errorCode: String?,
            evaluatedAt: Date
        ) {
            self.key = key
            self.assignment = assignment
            self.context = context
            self.configurationID = configurationID
            self.observeFullEvaluationData = observeFullEvaluationData
            self.errorCode = errorCode
            self.evaluatedAt = evaluatedAt
        }
    }

    /// The runtime default of an evaluation without an assignment, as in `FlagsClient`.
    private static let runtimeDefaultAssignment = FlagAssignment(
        allocationKey: "",
        variationKey: "",
        variation: .unknown(""),
        reason: "DEFAULT",
        doLog: false
    )

    private let featureScope: any FeatureScope
    private let exposureCache: PersistentExposureCache
    private let sendsExposures: Bool
    private let evaluationAggregator: EvaluationAggregator?
    private let rumFlagEvaluationReporter: any RUMFlagEvaluationReporting

    /// - Parameters:
    ///   - sendsExposures: `Flags.Configuration.trackExposures`. With `false`, exposures are recorded in the cache only.
    ///   - evaluationAggregator: The feature's aggregator, or `nil` when `trackEvaluations` is `false`.
    init(
        featureScope: any FeatureScope,
        exposureCache: PersistentExposureCache,
        sendsExposures: Bool,
        evaluationAggregator: EvaluationAggregator?,
        rumFlagEvaluationReporter: any RUMFlagEvaluationReporting
    ) {
        self.featureScope = featureScope
        self.exposureCache = exposureCache
        self.sendsExposures = sendsExposures
        self.evaluationAggregator = evaluationAggregator
        self.rumFlagEvaluationReporter = rumFlagEvaluationReporter
    }

    /// Loads the saved exposure cache, then calls `completion` on a background queue.
    ///
    /// Call it before the first evaluation, as the browser's provider awaits its cache in `initialize`.
    /// Until the cache loads, an exposure decision waits for it, up to 100 ms. After one wait times out, decisions do not wait.
    public func loadExposureCache(completion: @escaping () -> Void) {
        exposureCache.load(completion: completion)
    }

    /// Sends the exposure, the evaluation event and the RUM flag evaluation of one evaluation, as the configuration enables
    /// them. Returns the exposure decision.
    @discardableResult
    public func sendFlagEvaluation(_ evaluation: Evaluation) -> FlagExposureDecision {
        let decision = sendFlagExposure(evaluation)
        sendFlagEvaluationEvent(evaluation)
        sendFlagRUMEvaluation(evaluation)
        return decision
    }

    /// Records the exposure in the cache and sends it when it is new and `trackExposures` is on.
    /// Returns the exposure decision for the provider's flag metadata and exposure hook.
    ///
    /// An exposure is a successful evaluation with a context, of an assignment with `doLog`
    /// and a non-blank allocation key and variant.
    @discardableResult
    public func sendFlagExposure(_ evaluation: Evaluation) -> FlagExposureDecision {
        let subject = evaluation.subject
        guard let assignment = evaluation.servedAssignment else {
            return FlagExposureDecision(isExposure: false, isCacheHit: false, targetingKey: subject?.targetingKey, features: [:])
        }
        let features = assignment.features.values(for: .hook)
        guard let subject, assignment.doLog, assignment.hasExposureKeys else {
            return FlagExposureDecision(isExposure: false, isCacheHit: false, targetingKey: subject?.targetingKey, features: features)
        }

        let entry = ExposureCacheEntry(
            flagKey: evaluation.key,
            subject: subject,
            assignment: assignment,
            configurationID: evaluation.configurationID
        )
        let isNew = exposureCache.admit(entry)
        if isNew, sendsExposures {
            write(exposureOf: assignment, flagKey: evaluation.key, subject: subject, evaluatedAt: evaluation.evaluatedAt)
        }
        return FlagExposureDecision(isExposure: true, isCacheHit: !isNew, targetingKey: subject.targetingKey, features: features)
    }

    /// Records the evaluation in the evaluation events when `trackEvaluations` is on, failed evaluations included.
    /// The event's first and last evaluation times come from `evaluatedAt`.
    public func sendFlagEvaluationEvent(_ evaluation: Evaluation) {
        guard let evaluationAggregator else {
            return
        }
        var assignment = evaluation.assignment ?? Self.runtimeDefaultAssignment
        assignment.observeFullEvaluationData = evaluation.observeFullEvaluationData
        evaluationAggregator.recordEvaluation(
            for: evaluation.key,
            assignment: assignment,
            evaluationContext: evaluation.subject ?? .empty,
            flagError: EvaluationErrorCode.sanitized(evaluation.errorCode),
            evaluationDate: evaluation.evaluatedAt
        )
    }

    /// Adds the variant of a successful evaluation to the active RUM view when `rumIntegrationEnabled` is on.
    /// RUM applies it at the time it receives it, as the browser SDK's RUM integration does.
    public func sendFlagRUMEvaluation(_ evaluation: Evaluation) {
        guard let assignment = evaluation.servedAssignment else {
            return
        }
        rumFlagEvaluationReporter.sendFlagEvaluation(flagKey: evaluation.key, value: assignment.variationKey)
    }

    func startLoadingExposureCache() {
        exposureCache.load()
    }

    func flush() {
        exposureCache.flush()
    }

    func clearAllData() {
        exposureCache.clearAllData()
    }

    private func write(exposureOf assignment: FlagAssignment, flagKey: String, subject: FlagsEvaluationContext, evaluatedAt: Date) {
        let features = assignment.features.values(for: .exposure)
        featureScope.eventWriteContext { context, writer in
            let date = evaluatedAt.addingTimeInterval(context.serverTimeOffset)
            let exposureEvent = ExposureEvent(
                timestamp: date.timeIntervalSince1970.dd.toInt64Milliseconds,
                allocation: .init(key: assignment.allocationKey),
                flag: .init(key: flagKey),
                variant: .init(key: assignment.variationKey),
                serialID: assignment.serialID,
                subject: .init(id: subject.targetingKey, attributes: subject.attributes),
                features: features.isEmpty ? nil : features
            )
            writer.write(value: exposureEvent)
        }
    }
}

extension Flags {
    /// Returns the tracker of the Flags feature, or `nil` before `Flags.enable()`. Starts loading its exposure cache.
    /// > Warning: This is an internal method and can break in the future.
    @_spi(Internal)
    public static func tracker(in core: DatadogCoreProtocol = CoreRegistry.default) -> FlagsTracker? {
        guard let tracker = core.get(feature: FlagsFeature.self)?.tracker else {
            return nil
        }
        tracker.startLoadingExposureCache()
        return tracker
    }
}

private extension FlagsTracker.Evaluation {
    /// The context without the reserved assignment token, which never enters telemetry.
    var subject: FlagsEvaluationContext? {
        context?.extractingAssignmentAuthorization().context
    }

    /// The assignment of a successful evaluation.
    var servedAssignment: FlagAssignment? {
        guard errorCode == nil, let assignment, assignment.reason != FlagsClient.errorReason else {
            return nil
        }
        return assignment
    }
}

private extension FlagAssignment {
    /// The exposure hook rule of `FlagsClient`, which this path also uses for the Datadog send.
    var hasExposureKeys: Bool {
        !allocationKey.allSatisfy(\.isWhitespace) && !variationKey.allSatisfy(\.isWhitespace)
    }
}
