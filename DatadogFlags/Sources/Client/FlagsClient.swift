/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import DatadogInternal

/// A client for evaluating feature flags in your application.
///
/// `FlagsClient` provides methods to evaluate feature flags with type-safe access to flag values.
/// Each client maintains its own evaluation context and can be used independently throughout your application.
///
/// ## Overview
///
/// Create a client after enabling the Flags feature:
///
/// ```swift
/// // Create the default client
/// let client = FlagsClient.create()
///
/// // Set evaluation context (user/session information)
/// client.setEvaluationContext(
///     FlagsEvaluationContext(
///         targetingKey: "user-123",
///         attributes: [
///             "email": .string("user@example.com"),
///             "tier": .string("premium")
///         ]
///     )
/// )
///
/// // Evaluate flags
/// let showNewFeature = client.getBooleanValue(key: "show-new-feature", defaultValue: false)
/// let themeColor = client.getStringValue(key: "theme-color", defaultValue: "blue")
/// ```
public final class FlagsClient {
    /// Controls how the client applies each subject's `dd_experimentation_opt_out_at` timestamp.
    public enum ExperimentationOptOutMode {
        /// Ignore the `dd_experimentation_opt_out_at` context attribute.
        case disabled
        /// Exclude subjects with a valid opt-out timestamp from experiment allocations immediately.
        /// This includes future timestamps. Ordinary feature allocations remain available.
        case immediate
        /// Exclude experiment allocations activated at or after the subject's opt-out timestamp.
        /// Experiment allocations with unknown activation times are also excluded.
        /// Ordinary allocations and older experiments remain available.
        case futureExperimentsOnly
    }

    /// Configuration for an individual Flags client.
    public struct Configuration {
        /// Controls how the client applies the subject's `dd_experimentation_opt_out_at` timestamp.
        /// The default is `.disabled`. This does not change evaluation telemetry settings.
        public var experimentationOptOutMode: ExperimentationOptOutMode

        /// Enables per-subject opt-out from customer-facing feature flag evaluation reporting.
        ///
        /// This controls flag evaluation reporting, not Datadog SDK internal telemetry.
        /// Do not use it to disable SDK diagnostics.
        ///
        /// When enabled, setting `dd_evaluation_telemetry_opt_out` to boolean `true` suppresses new evaluation events,
        /// evaluation counts, and automatic RUM flag annotations.
        /// Before the first context update, evaluation telemetry is also suppressed until the cached policy is loaded.
        /// Flag evaluation and experiment exposure logging remain unchanged.
        /// Previously recorded telemetry is not removed.
        /// The attribute remains available for targeting and exposure reporting.
        ///
        /// Default: `false`.
        public var enableEvaluationTelemetryOptOutParameter: Bool

        /// Creates configuration for an individual Flags client.
        /// - Parameters:
        ///   - enableEvaluationTelemetryOptOutParameter: Enables per-subject opt-out from flag evaluation data,
        ///   not SDK internal telemetry. Suppresses while the initial cached policy is unknown, then requires
        ///   `dd_evaluation_telemetry_opt_out` to be boolean `true`.
        ///   Default: `false`.
        ///   - experimentationOptOutMode: How to apply the subject's `dd_experimentation_opt_out_at` timestamp. Default: `.disabled`.
        public init(
            enableEvaluationTelemetryOptOutParameter: Bool = false,
            experimentationOptOutMode: ExperimentationOptOutMode = .disabled
        ) {
            self.enableEvaluationTelemetryOptOutParameter = enableEvaluationTelemetryOptOutParameter
            self.experimentationOptOutMode = experimentationOptOutMode
        }

        /// Creates configuration for an individual Flags client.
        ///
        /// Preserves the initializer exported by earlier releases for binary compatibility.
        public init(enableEvaluationTelemetryOptOutParameter: Bool) {
            self.init(
                enableEvaluationTelemetryOptOutParameter: enableEvaluationTelemetryOptOutParameter,
                experimentationOptOutMode: .disabled
            )
        }
    }

    /// The default client name used when no name is specified.
    ///
    /// Use this constant when you need to reference the default client by name.
    public static let defaultName = "default"

    private enum EvaluationError {
        static let providerNotReady = "PROVIDER_NOT_READY"
        static let flagNotFound = "FLAG_NOT_FOUND"
        static let typeMismatch = "TYPE_MISMATCH"
        static let invalidContext = "INVALID_CONTEXT"
        static let parseError = "PARSE_ERROR"
        static let general = "GENERAL"
    }

    /// The OpenFeature reason of an evaluation that returns the default value because of an error.
    static let errorReason = "ERROR"

    private let repository: any FlagsRepositoryProtocol
    private let exposureLogger: any ExposureLogging
    private let evaluationLogger: any EvaluationLogging
    private let rumFlagEvaluationReporter: any RUMFlagEvaluationReporting
    private let configuration: Configuration
    private let trackingConsent: () -> TrackingConsent?

    private static let telemetryOptOutAttribute = "dd_evaluation_telemetry_opt_out"
    private static let defaultAssignment = FlagAssignment(
        allocationKey: "",
        variationKey: "",
        variation: .unknown(""),
        reason: "DEFAULT",
        doLog: false
    )

    internal init(
        repository: any FlagsRepositoryProtocol,
        exposureLogger: any ExposureLogging,
        evaluationLogger: any EvaluationLogging,
        rumFlagEvaluationReporter: any RUMFlagEvaluationReporting,
        configuration: Configuration = .init(),
        trackingConsent: @escaping () -> TrackingConsent? = { nil }
    ) {
        self.repository = repository
        self.exposureLogger = exposureLogger
        self.evaluationLogger = evaluationLogger
        self.rumFlagEvaluationReporter = rumFlagEvaluationReporter
        self.configuration = configuration
        self.trackingConsent = trackingConsent
    }

    /// Creates a new `FlagsClient` instance.
    ///
    /// Use this method to create a client for evaluating feature flags. The client is registered internally
    /// by name, so you don't need to keep a reference to it. Access the same client from anywhere in your
    /// app using ``shared(named:in:)``.
    ///
    /// If a client with the same name already exists, the existing client is returned and a warning is logged.
    ///
    /// ```swift
    /// // Create the default client (typically in app initialization)
    /// FlagsClient.create()
    ///
    /// // Later, access it from anywhere without keeping a reference
    /// let client = FlagsClient.shared()
    /// let isEnabled = client.getBooleanValue(key: "new-feature", defaultValue: false)
    ///
    /// // Create named clients for different modules
    /// FlagsClient.create(name: "checkout")
    /// FlagsClient.create(name: "recommendations")
    ///
    /// // Access them from different parts of your app
    /// let checkoutClient = FlagsClient.shared(named: "checkout")
    /// let recsClient = FlagsClient.shared(named: "recommendations")
    /// ```
    ///
    /// - Parameters:
    ///   - name: A unique name for this client. Defaults to ``defaultName``.
    ///   - core: The Datadog SDK core instance. Defaults to the global shared instance.
    ///
    /// - Returns: A `FlagsClientProtocol` instance for evaluating flags.
    ///
    /// - Important: ``Flags/enable(with:in:)`` must be called before creating clients.
    ///
    /// - Note: Clients are retained internally, so you don't need to keep references to them.
    @discardableResult
    public static func create(
        name: String = FlagsClient.defaultName,
        in core: DatadogCoreProtocol = CoreRegistry.default
    ) -> FlagsClientProtocol {
        create(configuration: .init(), name: name, in: core)
    }

    /// Creates a client with its own configuration.
    ///
    /// Clients are retained by name. If the name already exists, its original configuration remains in effect.
    /// Enable the Flags feature before creating clients.
    ///
    /// - Parameters:
    ///   - configuration: Configuration for this client.
    ///   - name: A unique client name. Defaults to ``defaultName``.
    ///   - core: The Datadog SDK core instance. Defaults to the global shared instance.
    /// - Returns: A client for evaluating flags.
    @discardableResult
    public static func create(
        configuration: Configuration,
        name: String = FlagsClient.defaultName,
        in core: DatadogCoreProtocol = CoreRegistry.default
    ) -> FlagsClientProtocol {
        // To ensure the correct registration order between Core and Features,
        // the entire initialization flow is synchronized on the main thread.
        runOnMainThreadSync {
            doCreate(name: name, configuration: configuration, in: core)
        }
    }

    /// Returns an existing `FlagsClient` instance by name.
    ///
    /// Use this method to retrieve a client that was previously created with ``create(name:in:)``.
    /// If no client with the specified name exists, a no-op client is returned and a warning is logged.
    ///
    /// ```swift
    /// // Get the default client
    /// let client = FlagsClient.shared()
    ///
    /// // Get a named client
    /// let checkoutClient = FlagsClient.shared(named: "checkout")
    /// ```
    ///
    /// - Parameters:
    ///   - name: The name of the client to retrieve. Defaults to ``defaultName``.
    ///   - core: The Datadog SDK core instance. Defaults to the global shared instance.
    ///
    /// - Returns: A `FlagsClientProtocol` instance. Returns a no-op client if the requested client doesn't exist.
    ///
    /// - Important: The client must first be created with ``create(name:in:)``.
    public static func shared(
        named name: String = FlagsClient.defaultName,
        in core: DatadogCoreProtocol = CoreRegistry.default
    ) -> FlagsClientProtocol {
        guard
            let clientRegistry = core.get(feature: FlagsFeature.self)?.clientRegistry,
            let client = clientRegistry.client(named: name)
        else {
            reportIssue(
                """
                Attempted to use a `FlagsClient` named '\(name)', but no such client exists. \
                Create the client with `FlagsClient.create(name:in:)` before using it. \
                Operating in no-op mode.
                """,
                in: core
            )
            return FallbackFlagsClient(name: name, core: core)
        }

        return client
    }

    internal static func doCreate(
        name: String,
        configuration: Configuration,
        in core: DatadogCoreProtocol
    ) -> FlagsClientProtocol {
        guard let feature = core.get(feature: FlagsFeature.self) else {
            reportIssue(
                """
                Failed to create `FlagsClient` named '\(name)': Flags feature must be enabled first. \
                Call `Flags.enable()` before creating clients. \
                Operating in no-op mode.
                """,
                in: core
            )
            return FallbackFlagsClient(name: name, core: core)
        }

        if let client = feature.clientRegistry.client(named: name) {
            if let existing = client as? FlagsClient,
               existing.configuration.experimentationOptOutMode != configuration.experimentationOptOutMode {
                reportIssue(
                    """
                    Attempted to create a `FlagsClient` named '\(name)' with experimentation opt-out mode \
                    `.\(configuration.experimentationOptOutMode)`, but one already exists with mode \
                    `.\(existing.configuration.experimentationOptOutMode)`. \
                    The existing client will be used, and new configuration will be ignored.
                    """,
                    in: core
                )
                return client
            }
            reportIssue(
                """
                Attempted to create a `FlagsClient` named '\(name)', but one already exists. \
                The existing client will be used, and new configuration will be ignored.
                """,
                in: core
            )
            return client
        }

        let featureScope = core.scope(for: FlagsFeature.self)
        let client = FlagsClient(
            repository: FlagsRepository(
                clientName: name,
                flagAssignmentsFetcher: feature.flagAssignmentsFetcher,
                dateProvider: SystemDateProvider(),
                featureScope: featureScope,
                flagSelection: feature.flagSelection,
                initializationTimeout: feature.initializationTimeout,
                experimentationOptOutMode: configuration.experimentationOptOutMode
            ),
            exposureLogger: feature.makeExposureLogger(featureScope),
            evaluationLogger: feature.makeEvaluationLogger(featureScope),
            rumFlagEvaluationReporter: feature.makeRUMFlagEvaluationReporter(featureScope),
            configuration: configuration,
            trackingConsent: { [observer = feature.trackingConsentObserver] in observer.trackingConsent }
        )

        feature.clientRegistry.register(client, named: name)
        return client
    }
}

extension FlagsClient: FlagsClientProtocol {
    @discardableResult
    public func onFirstFlags(_ listener: @escaping FlagsClientEventListener) -> any FlagsSubscription {
        repository.onFirstFlags(listener)
    }

    public var state: FlagsStateObservable {
        repository.state
    }

    public func setEvaluationContext(
        _ context: FlagsEvaluationContext,
        completion: @escaping (Result<Void, FlagsError>) -> Void
    ) {
        repository.setEvaluationContext(context, completion: completion)
    }

    public func getDetails<T>(key: String, defaultValue: T) -> FlagDetails<T> where T: Equatable, T: FlagValue {
        evaluate(key: key, defaultValue: defaultValue).details
    }

    fileprivate func evaluate<T>(
        key: String,
        defaultValue: T,
        emitTelemetry: Bool = true
    ) -> FlagDetailsWithExposure<T> where T: Equatable, T: FlagValue {
        let evaluatedAtMs = Date().timeIntervalSince1970.dd.toInt64Milliseconds
        let snapshot = repository.evaluationSnapshot(for: key)
        let context = snapshot.context
        let trackEvaluationTelemetry = !configuration.enableEvaluationTelemetryOptOutParameter || !snapshot.telemetryOptedOut
        var defaultAssignment = Self.defaultAssignment
        defaultAssignment.observeFullEvaluationData = snapshot.observeFullEvaluationData

        if snapshot.error == .general {
            logEvaluation(
                enabled: emitTelemetry && trackEvaluationTelemetry,
                for: key,
                assignment: Self.defaultAssignment,
                evaluationContext: snapshot.requestedContext ?? .empty,
                flagError: EvaluationError.general
            )
            return withExposure(
                FlagDetails(key: key, value: defaultValue, reason: Self.errorReason, error: .general),
                context: snapshot.requestedContext ?? .empty,
                evaluatedAtMs: evaluatedAtMs,
                observeFullEvaluationData: snapshot.observeFullEvaluationData,
                evaluationTelemetryOptedOut: !trackEvaluationTelemetry
            )
        }

        if snapshot.error == .invalidContext {
            let evaluationContext = snapshot.requestedContext ?? .empty
            logEvaluation(
                enabled: emitTelemetry && trackEvaluationTelemetry,
                for: key,
                assignment: defaultAssignment,
                evaluationContext: evaluationContext,
                flagError: EvaluationError.invalidContext
            )
            return withExposure(
                FlagDetails(key: key, value: defaultValue, reason: Self.errorReason, error: .invalidContext),
                context: evaluationContext,
                evaluatedAtMs: evaluatedAtMs,
                observeFullEvaluationData: snapshot.observeFullEvaluationData,
                evaluationTelemetryOptedOut: !trackEvaluationTelemetry
            )
        }
        guard let context else {
            let evaluationContext = snapshot.requestedContext ?? .empty
            logEvaluation(
                enabled: emitTelemetry && trackEvaluationTelemetry,
                for: key,
                assignment: defaultAssignment,
                evaluationContext: evaluationContext,
                flagError: EvaluationError.providerNotReady
            )
            return withExposure(
                FlagDetails(key: key, value: defaultValue, reason: Self.errorReason, error: .providerNotReady),
                context: evaluationContext,
                evaluatedAtMs: evaluatedAtMs,
                observeFullEvaluationData: snapshot.observeFullEvaluationData,
                evaluationTelemetryOptedOut: !trackEvaluationTelemetry
            )
        }

        if snapshot.error == .parseError {
            logEvaluation(
                enabled: emitTelemetry && trackEvaluationTelemetry,
                for: key,
                assignment: defaultAssignment,
                evaluationContext: context,
                flagError: EvaluationError.parseError
            )
            var details = FlagDetails(key: key, value: defaultValue, reason: Self.errorReason, error: .parseError)
            details.observeFullEvaluationData = snapshot.observeFullEvaluationData
            return withExposure(
                details,
                context: context,
                evaluatedAtMs: evaluatedAtMs,
                observeFullEvaluationData: snapshot.observeFullEvaluationData,
                evaluationTelemetryOptedOut: !trackEvaluationTelemetry
            )
        }

        if snapshot.hasInvalidDependencyGraph {
            logEvaluation(
                enabled: emitTelemetry && trackEvaluationTelemetry,
                for: key,
                assignment: defaultAssignment,
                evaluationContext: context,
                flagError: EvaluationError.parseError
            )
            var details = FlagDetails(key: key, value: defaultValue, error: .general)
            details.observeFullEvaluationData = snapshot.observeFullEvaluationData
            return withExposure(
                details,
                context: context,
                evaluatedAtMs: evaluatedAtMs,
                observeFullEvaluationData: snapshot.observeFullEvaluationData,
                evaluationTelemetryOptedOut: !trackEvaluationTelemetry
            )
        }

        if let failure = snapshot.evaluationFailure {
            let parents = trackDependencyEvaluations(
                snapshot.dependencyEvaluations,
                context: context,
                trackEvaluationTelemetry: trackEvaluationTelemetry,
                observeFullEvaluationData: snapshot.observeFullEvaluationData,
                rootSucceeded: false,
                emitTelemetry: emitTelemetry
            )
            logEvaluation(
                enabled: emitTelemetry && trackEvaluationTelemetry,
                for: key,
                assignment: defaultAssignment,
                evaluationContext: context,
                flagError: failure.errorCode
            )
            var details = FlagDetails(key: key, value: defaultValue, error: .general)
            details.observeFullEvaluationData = snapshot.observeFullEvaluationData
            return withExposure(
                details,
                context: context,
                parentEvaluations: parents,
                evaluatedAtMs: evaluatedAtMs,
                observeFullEvaluationData: snapshot.observeFullEvaluationData,
                evaluationTelemetryOptedOut: !trackEvaluationTelemetry
            )
        }

        guard let flagAssignment = snapshot.assignment else {
            logEvaluation(
                enabled: emitTelemetry && trackEvaluationTelemetry,
                for: key,
                assignment: defaultAssignment,
                evaluationContext: context,
                flagError: EvaluationError.flagNotFound
            )
            var details = FlagDetails(key: key, value: defaultValue, reason: Self.errorReason, error: .flagNotFound)
            details.observeFullEvaluationData = snapshot.observeFullEvaluationData
            return withExposure(
                details,
                context: context,
                evaluatedAtMs: evaluatedAtMs,
                observeFullEvaluationData: snapshot.observeFullEvaluationData,
                evaluationTelemetryOptedOut: !trackEvaluationTelemetry
            )
        }

        guard let value = flagAssignment.variation(as: T.self) else {
            let parents = trackDependencyEvaluations(
                snapshot.dependencyEvaluations,
                context: context,
                trackEvaluationTelemetry: trackEvaluationTelemetry,
                observeFullEvaluationData: snapshot.observeFullEvaluationData,
                rootSucceeded: false,
                emitTelemetry: emitTelemetry
            )
            logEvaluation(
                enabled: emitTelemetry && trackEvaluationTelemetry,
                for: key,
                assignment: flagAssignment,
                evaluationContext: context,
                flagError: EvaluationError.typeMismatch
            )
            var details = FlagDetails(key: key, value: defaultValue, reason: Self.errorReason, error: .typeMismatch)
            details.observeFullEvaluationData = snapshot.observeFullEvaluationData
            return withExposure(
                details,
                context: context,
                parentEvaluations: parents,
                evaluatedAtMs: evaluatedAtMs,
                observeFullEvaluationData: snapshot.observeFullEvaluationData,
                evaluationTelemetryOptedOut: !trackEvaluationTelemetry
            )
        }

        var details = FlagDetails(
            key: key,
            value: value,
            variant: flagAssignment.variationKey,
            reason: flagAssignment.reason,
            allocationKey: flagAssignment.allocationKey.isEmpty ? nil : flagAssignment.allocationKey
        )
        details.flagMetadata = flagAssignment.features.hookMetadata()

        details.observeFullEvaluationData = snapshot.observeFullEvaluationData
        let parents = trackDependencyEvaluations(
            snapshot.dependencyEvaluations,
            context: context,
            trackEvaluationTelemetry: trackEvaluationTelemetry,
            observeFullEvaluationData: snapshot.observeFullEvaluationData,
            rootSucceeded: true,
            emitTelemetry: emitTelemetry
        )
        let decision = emitTelemetry
            ? trackEvaluation(key: key, assignment: flagAssignment, context: context, trackEvaluationTelemetry: trackEvaluationTelemetry)
            : exposureLogger.decision(for: key, assignment: flagAssignment, evaluationContext: context)
        // The provider's hook counts an exposure only with an allocation and a variant, as the Android SDK does.
        // The Datadog send keeps its doLog-only rule.
        let hookDecision = flagAssignment.hasExposureKeys ? decision : .notAnExposure
        return withExposure(
            details,
            context: context,
            features: flagAssignment.features,
            decision: hookDecision,
            rootAssignment: flagAssignment,
            parentEvaluations: parents,
            evaluatedAtMs: evaluatedAtMs,
            observeFullEvaluationData: snapshot.observeFullEvaluationData,
            evaluationTelemetryOptedOut: !trackEvaluationTelemetry
        )
    }

    private func trackDependencyEvaluations(
        _ dependencies: [ResolvedDependencyEvaluation],
        context: FlagsEvaluationContext,
        trackEvaluationTelemetry: Bool,
        observeFullEvaluationData: Bool,
        rootSucceeded: Bool,
        emitTelemetry: Bool
    ) -> [ParentEvaluationDetailsWire] {
        var parents: [ParentEvaluationDetailsWire] = []
        for dependency in dependencies {
            switch dependency {
            case .success(let flagKey, let assignment, let isPresentInAssignment):
                if emitTelemetry, trackEvaluationTelemetry {
                    evaluationLogger.logEvaluation(
                        for: flagKey,
                        assignment: assignment,
                        evaluationContext: context,
                        flagError: nil
                    )
                }
                if emitTelemetry, trackEvaluationTelemetry {
                    rumFlagEvaluationReporter.sendFlagEvaluation(flagKey: flagKey, value: assignment.variationKey)
                }
                var exposureCacheHit: Bool?
                if rootSucceeded, isPresentInAssignment {
                    let decision = emitTelemetry
                        ? exposureLogger.logExposure(for: flagKey, assignment: assignment, evaluationContext: context)
                        : exposureLogger.decision(for: flagKey, assignment: assignment, evaluationContext: context)
                    exposureCacheHit = decision.isExposure ? decision.isCacheHit : nil
                }
                parents.append(parentEvaluationDetails(
                    flagKey: flagKey,
                    assignment: assignment,
                    isPresentInAssignment: isPresentInAssignment,
                    exposureCacheHit: exposureCacheHit
                ))
            case .failure(let flagKey, let errorCode, let errorMessage):
                if emitTelemetry, trackEvaluationTelemetry {
                    var dependencyAssignment = Self.defaultAssignment
                    dependencyAssignment.reason = "ERROR"
                    dependencyAssignment.observeFullEvaluationData = observeFullEvaluationData
                    evaluationLogger.logEvaluation(
                        for: flagKey,
                        assignment: dependencyAssignment,
                        evaluationContext: context,
                        flagError: errorCode
                    )
                }
                parents.append(ParentEvaluationDetailsWire(
                    flagKey: flagKey,
                    value: nil,
                    valueType: nil,
                    variant: nil,
                    reason: "ERROR",
                    errorCode: OpenFeatureErrorCode(
                        rawValue: EvaluationErrorCode.sanitized(errorCode) ?? EvaluationErrorCode.general
                    ),
                    sanitizedErrorMessage: errorMessage,
                    allocationKey: nil,
                    targetingRuleKey: nil,
                    serialId: nil,
                    doLog: false,
                    isPresentInAssignment: false,
                    exposureCacheHit: nil,
                    features: nil
                ))
            }
        }
        return parents
    }

    private func encodeExtendedEvaluationDetails(
        parents: [ParentEvaluationDetailsWire]
    ) -> String? {
        guard !parents.isEmpty else {
            return nil
        }
        return ExtendedEvaluationDetailsCodec.encode(ExtendedEvaluationDetailsWire(parentEvaluations: parents))
    }

    private func parentEvaluationDetails(
        flagKey: String,
        assignment: FlagAssignment,
        isPresentInAssignment: Bool,
        exposureCacheHit: Bool?
    ) -> ParentEvaluationDetailsWire {
        let value: AnyValue?
        let valueType: EvaluationValueType?
        switch assignment.variation {
        case .boolean(let variation):
            value = .bool(variation)
            valueType = .boolean
        case .string(let variation):
            value = .string(variation)
            valueType = .string
        case .integer(let variation):
            value = .int(variation)
            valueType = .integer
        case .double(let variation):
            value = .double(variation)
            valueType = .double
        case .object(let variation):
            value = variation
            valueType = .object
        case .unknown:
            value = nil
            valueType = nil
        }
        return ParentEvaluationDetailsWire(
            flagKey: flagKey,
            value: value,
            valueType: valueType,
            variant: assignment.variationKey,
            reason: assignment.reason,
            errorCode: nil,
            sanitizedErrorMessage: nil,
            allocationKey: assignment.allocationKey.isEmpty ? nil : assignment.allocationKey,
            targetingRuleKey: assignment.targetingRuleKey,
            serialId: assignment.serialID.map(Double.init),
            doLog: assignment.doLog,
            isPresentInAssignment: isPresentInAssignment,
            exposureCacheHit: exposureCacheHit,
            features: routedFeatures(assignment.features)
        )
    }

    private func routedFeatures(_ features: [SplitFeature]) -> RoutedFeaturesWire? {
        guard !features.isEmpty else {
            return nil
        }
        func route(_ destination: SplitFeature.Destination) -> [Int]? {
            let indices = features.indices.filter { features[$0].routes(to: destination) }
            return indices.isEmpty ? nil : indices
        }
        return RoutedFeaturesWire(
            values: features.map { FeatureEntry($0.key, $0.value) },
            publicHook: route(.hook),
            exposureEvent: route(.exposure),
            evaluationEvent: route(.evaluation)
        )
    }

    @discardableResult
    private func trackEvaluation(key: String, assignment: FlagAssignment, context: FlagsEvaluationContext, trackEvaluationTelemetry: Bool) -> ExposureDecision {
        let decision = exposureLogger.logExposure(for: key, assignment: assignment, evaluationContext: context)

        guard trackEvaluationTelemetry else {
            return decision
        }

        // Log directly instead of calling sendFlagEvaluationEvent, which would check context again.
        // During a refresh, that context can be stale; use the snapshot's opt-out policy above.
        evaluationLogger.logEvaluation(
            for: key,
            assignment: assignment,
            evaluationContext: context,
            flagError: nil
        )

        rumFlagEvaluationReporter.sendFlagEvaluation(
            flagKey: key,
            value: assignment.variationKey
        )
        return decision
    }

    private func withExposure<T>(
        _ details: FlagDetails<T>,
        context: FlagsEvaluationContext,
        features: [SplitFeature] = [],
        decision: ExposureDecision = .notAnExposure,
        rootAssignment: FlagAssignment? = nil,
        parentEvaluations: [ParentEvaluationDetailsWire] = [],
        evaluatedAtMs: Int64 = 0,
        observeFullEvaluationData: Bool = false,
        evaluationTelemetryOptedOut: Bool = false
    ) -> FlagDetailsWithExposure<T> {
        FlagDetailsWithExposure(
            details: details,
            exposure: FlagExposureDecision(
                isExposure: decision.isExposure,
                isCacheHit: decision.isCacheHit,
                targetingKey: context.hasTargetingKey ? context.targetingKey : nil,
                features: features.values(for: .hook)
            ),
            extendedEvaluationDetails: encodeExtendedEvaluationDetails(
                parents: parentEvaluations
            ),
            telemetry: FlagEvaluationTelemetry(
                evaluatedAtMs: evaluatedAtMs,
                observeFullEvaluationData: observeFullEvaluationData,
                evaluationTelemetryOptedOut: evaluationTelemetryOptedOut,
                valueType: evaluationValueType(T.self),
                doLog: rootAssignment?.doLog ?? false,
                serialID: rootAssignment?.serialID.map(Double.init),
                targetingRuleKey: rootAssignment?.targetingRuleKey,
                exposureFeatures: features.values(for: .exposure),
                evaluationFeatures: features.values(for: .evaluation)
            )
        )
    }

    private func evaluationValueType<T>(_ type: T.Type) -> String {
        if type == Bool.self {
            return "boolean"
        }
        if type == String.self {
            return "string"
        }
        if type == Int.self {
            return "integer"
        }
        if type == Double.self {
            return "double"
        }
        return "object"
    }

    private func logEvaluation(
        enabled: Bool,
        for key: String,
        assignment: FlagAssignment,
        evaluationContext: FlagsEvaluationContext,
        flagError: String
    ) {
        guard enabled else {
            return
        }
        evaluationLogger.logEvaluation(for: key, assignment: assignment, evaluationContext: evaluationContext, flagError: flagError)
    }

    private func isEvaluationTelemetryOptedOut(in context: FlagsEvaluationContext?) -> Bool {
        configuration.enableEvaluationTelemetryOptOutParameter && context?.attributes[Self.telemetryOptOutAttribute] == .bool(true)
    }
}

// MARK: - Internal methods consumed by the React Native SDK

extension FlagsClient: FlagsClientInternal {
    @_spi(Internal)
    public func resolveDetails<T>(key: String, defaultValue: T) -> FlagDetailsWithExposure<T>? where T: Equatable, T: FlagValue {
        evaluate(key: key, defaultValue: defaultValue, emitTelemetry: false)
    }

    @_spi(Internal)
    public func observeEvaluation(_ evaluation: FlagEvaluationObservation, context: FlagsEvaluationContext) {
        let extended = evaluation.rehydrated()
        let root = extended.root
        let records = extended.parentEvaluations + [root]
        let rootSucceeded = root.errorCode == nil && root.reason != "ERROR"

        for (index, record) in records.enumerated() {
            let isRoot = index == records.count - 1
            let succeeded = record.errorCode == nil && record.reason != "ERROR"
            let assignment = observedAssignment(record)

            if !evaluation.evaluationTelemetryOptedOut {
                evaluationLogger.logEvaluation(
                    for: record.flagKey,
                    assignment: assignment,
                    evaluationContext: context,
                    flagError: record.errorCode?.rawValue,
                    evaluatedAtMs: record.evaluatedAtMs
                )
                if succeeded, !isRoot || rootSucceeded, let variant = record.variant {
                    rumFlagEvaluationReporter.sendFlagEvaluation(flagKey: record.flagKey, value: variant)
                }
            }

            guard rootSucceeded, succeeded, record.isPresentInAssignment, record.doLog,
                  context.hasTargetingKey, !assignment.allocationKey.isEmpty, !assignment.variationKey.isEmpty
            else { continue }
            exposureLogger.logExposure(for: record.flagKey, assignment: assignment, evaluationContext: context)
        }
    }

    private func observedAssignment(_ details: DatadogEvaluationDetails) -> FlagAssignment {
        var assignment = FlagAssignment(
            allocationKey: details.allocationKey ?? "",
            variationKey: details.variant ?? "",
            variation: observedVariation(details),
            reason: details.reason,
            doLog: details.doLog,
            serialID: details.serialId.flatMap { value in
                guard value.isFinite, value.rounded() == value else {
                    return nil
                }
                return Int(exactly: value)
            }
        )
        assignment.observeFullEvaluationData = details.observeFullEvaluationData
        var features: [SplitFeature] = []
        let routes: [(SplitFeature.Destination, [String: AnyValue]?)] = [
            (.hook, details.features?.publicHook),
            (.exposure, details.features?.exposureEvent),
            (.evaluation, details.features?.evaluationEvent),
        ]
        var destinationsByKey: [String: (AnyValue, [String])] = [:]
        for (destination, values) in routes {
            for (key, value) in values ?? [:] {
                var entry = destinationsByKey[key] ?? (value, [])
                entry.1.append(destination.rawValue)
                destinationsByKey[key] = entry
            }
        }
        assignment.features = destinationsByKey.keys.sorted().compactMap { key in
            destinationsByKey[key].map {
                SplitFeature(key: key, value: $0.0, destinations: $0.1)
            }
        }
        return assignment
    }

    private func observedVariation(_ details: DatadogEvaluationDetails) -> FlagAssignment.Variation {
        switch (details.valueType, details.value) {
        case (.boolean, .bool(let value)): return .boolean(value)
        case (.string, .string(let value)): return .string(value)
        case (.integer, .int(let value)): return .integer(value)
        case (.double, .double(let value)): return .double(value)
        case (.object, let value?): return .object(value)
        default: return .unknown(details.valueType?.rawValue ?? "unknown")
        }
    }

    @_spi(Internal)
    public func getFlagAssignments() -> [String: FlagAssignment]? {
        return repository.flagAssignments()?.filter { $0.value.hasRepresentableValue }
    }

    @_spi(Internal)
    public func sendFlagEvaluation(key: String, assignment: FlagAssignment, context: FlagsEvaluationContext) {
        let context = context.extractingAssignmentAuthorization().context
        trackEvaluation(
            key: key,
            assignment: assignment,
            context: context,
            trackEvaluationTelemetry: !isEvaluationTelemetryOptedOut(in: context)
        )
    }

    @_spi(Internal)
    public func sendFlagExposure(key: String, assignment: FlagAssignment, context: FlagsEvaluationContext) {
        let context = context.extractingAssignmentAuthorization().context
        exposureLogger.logExposure(for: key, assignment: assignment, evaluationContext: context)
    }

    @_spi(Internal)
    public func admitSnapshotExposure(
        key: String,
        assignment: FlagAssignment,
        context: FlagsEvaluationContext?,
        sendToDatadog: Bool
    ) -> FlagSnapshotExposureDecision {
        guard let context, context.hasTargetingKey, assignment.doLog, assignment.hasExposureKeys else {
            return .ineligible
        }
        let subject = context.extractingAssignmentAuthorization().context
        // The caller evaluated this assignment, so only granted consent and the native context policy permit a record.
        guard trackingConsent() == .granted, repository.acceptsCapturedExposure(for: subject) else {
            return .unavailable
        }
        let decision = exposureLogger.logExposure(
            for: key,
            assignment: assignment,
            evaluationContext: subject,
            sendsToDatadog: sendToDatadog
        )
        return decision.isCacheHit ? .duplicate : .admitted
    }

    @_spi(Internal)
    public func sendFlagEvaluationEvent(key: String, assignment: FlagAssignment?, context: FlagsEvaluationContext, errorCode: String?) {
        sendFlagEvaluationEvent(
            key: key,
            assignment: assignment,
            context: context,
            telemetryTargetingKey: context.hasTargetingKey ? context.targetingKey : nil,
            observeFullEvaluationData: assignment?.observeFullEvaluationData ?? false,
            errorCode: errorCode
        )
    }

    @_spi(Internal)
    public func sendFlagEvaluationEvent(
        key: String,
        assignment: FlagAssignment?,
        context: FlagsEvaluationContext,
        telemetryTargetingKey: String?,
        observeFullEvaluationData: Bool,
        errorCode: String?
    ) {
        let context = context.extractingAssignmentAuthorization().context
        guard !isEvaluationTelemetryOptedOut(in: context) else {
            return
        }

        var assignment = assignment ?? Self.defaultAssignment
        assignment.observeFullEvaluationData = observeFullEvaluationData
        var telemetryContext = FlagsEvaluationContext(targetingKey: telemetryTargetingKey ?? "", attributes: context.attributes)
        telemetryContext.hasTargetingKey = telemetryTargetingKey != nil

        evaluationLogger.logEvaluation(
            for: key,
            assignment: assignment,
            evaluationContext: telemetryContext,
            flagError: EvaluationErrorCode.sanitized(errorCode)
        )
    }

    @_spi(Internal)
    public func sendFlagRUMEvaluation(key: String, variant: String, context: FlagsEvaluationContext) {
        let context = context.extractingAssignmentAuthorization().context
        guard !isEvaluationTelemetryOptedOut(in: context) else {
            return
        }
        rumFlagEvaluationReporter.sendFlagEvaluation(flagKey: key, value: variant)
    }
}

extension FlagsClient: FlagsClientFlushable {
    func flush() {
        repository.flush()
    }
}

extension FlagsClient {
    @_spi(Internal)
    public func getFlagAssignmentsWithConsent() -> (assignments: [String: FlagAssignment], observeFullEvaluationData: Bool)? {
        guard let snapshot = repository.assignmentsSnapshot() else {
            return nil
        }
        return (snapshot.flags.filter { $0.value.hasRepresentableValue }, snapshot.observeFullEvaluationData)
    }
}

private extension FlagAssignment {
    var hasExposureKeys: Bool {
        !allocationKey.allSatisfy(\.isWhitespace) && !variationKey.allSatisfy(\.isWhitespace)
    }
}
