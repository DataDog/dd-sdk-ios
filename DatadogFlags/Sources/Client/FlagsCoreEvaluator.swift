/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import CryptoKit
import Foundation
import DatadogInternal

/// Evaluates a portable configuration that the app supplies. This is the evaluation core of the browser's
/// `DatadogCoreProvider`. It does no I/O, and it sends no exposures, evaluation events, or telemetry.
///
/// As in the browser, the precomputed entry serves a context that it was computed for, and the rules entry serves
/// every other context. The rules are evaluated on the device.
///
/// The Datadog OpenFeature provider uses it for `DatadogCoreProvider`.
///
/// > Warning: This is an internal type and can break in the future.
@_spi(Internal)
public final class FlagsCoreEvaluator {
    public enum Event: Equatable {
        case ready
        case configurationChanged
        case error(ConfigurationError)
    }

    /// The browser's `FlagsConfigurationError`: why no entry of the installed configuration can serve a context.
    public struct ConfigurationError: Error, Equatable {
        /// `.parseError`, `.invalidContext` or `.providerNotReady`.
        public let error: FlagEvaluationError
        /// The browser's error message.
        public let message: String

        /// The OpenFeature error code: `PARSE_ERROR`, `INVALID_CONTEXT` or `PROVIDER_NOT_READY`.
        public var errorCode: String { error.openFeatureCode }

        init(_ error: FlagEvaluationError, _ message: String) {
            self.error = error
            self.message = message
        }
    }

    /// One evaluation, with what the provider needs to track it.
    public struct Evaluation<T: Equatable> {
        /// The result. A served value has the `__dd_feature.` metadata of its split's hook features. When its allocation
        /// logs exposures, it also has the configuration ID, under `configurationIDKey`, as in the browser.
        /// An error result has the default value, no variant and the `ERROR` reason, as in the browser.
        public let details: FlagDetails<T>
        /// The assignment that served the value, or `nil` when the result is the default value.
        public let assignment: FlagAssignment?
        /// The OpenFeature error code of a failed evaluation, or `nil`. `FlagEvaluationError` has no case for
        /// `TARGETING_KEY_MISSING`, so for that code `details.error` is `.invalidContext`, the closest case.
        public let errorCode: String?
        /// The error message of a failed evaluation, as the browser gives it, or `nil`. Like the browser, a missing flag
        /// and a type mismatch have no message.
        public let errorMessage: String?
        /// The prerequisite flags that the evaluation evaluated, in evaluation order. The provider sends an evaluation event
        /// for each one, and an exposure for each one on the served path, as the browser does.
        public let dependencies: [Dependency]
        /// The ID of the configuration that the evaluation read, or `nil` when no entry of the configuration serves the
        /// context. Prerequisite exposures use it, also when the flag itself does not log exposures.
        public let configurationID: String?
        /// The `observeFullEvaluationData` consent of the configuration that the evaluation read, with or without an
        /// assignment, as in the browser. It is `false` when no entry of the configuration serves the context.
        public let observeFullEvaluationData: Bool

        init(
            details: FlagDetails<T>,
            assignment: FlagAssignment?,
            errorCode: String?,
            errorMessage: String?,
            dependencies: [Dependency] = [],
            configurationID: String? = nil,
            observeFullEvaluationData: Bool = false
        ) {
            self.details = details
            self.assignment = assignment
            self.errorCode = errorCode
            self.errorMessage = errorMessage
            self.dependencies = dependencies
            self.configurationID = configurationID
            self.observeFullEvaluationData = observeFullEvaluationData
        }
    }

    /// A prerequisite flag that an evaluation evaluated: an entry of the server's `dependencyEvaluations` for the
    /// precomputed entry, or of the rules evaluator's trace for the rules entry.
    public struct Dependency: Equatable {
        /// The flag key of the prerequisite.
        public let key: String
        /// The assignment that the prerequisite served, or `nil` when it failed.
        public let assignment: FlagAssignment?
        /// The OpenFeature error code of a failed prerequisite, or `nil`.
        public let errorCode: String?
        /// Whether the prerequisite is on the path of the served value. Only these prerequisites can log exposures.
        /// Always `false` when the evaluation serves no value.
        public let isPresentInAssignment: Bool
    }

    /// The flag metadata key of the configuration ID, as in the browser's `DatadogCoreProvider`.
    public static let configurationIDKey = "__dd_core_configuration_id"

    /// The browser's `INVALID_EXPERIMENTATION_OPT_OUT` message.
    static let invalidExperimentationOptOutMessage = "Set dd_experimentation_opt_out_at to YYYY-MM-DDTHH:mm:ss[.fraction] with Z or +/-HH:mm, or omit the attribute"

    private struct State {
        var configuration: PortableFlagsConfiguration?
        var configurationID: String?
        var context: FlagsEvaluationContext?
        /// How many installed configurations had no identity, for the browser's fallback ID.
        var fallbackIDCount = 0
        /// Events of installs, in install order, that `onEvent` has not received yet.
        var pendingEvents: [Event] = []
        /// Whether a thread is delivering `pendingEvents`.
        var isDelivering = false
    }

    /// What `select` chose to serve a context.
    private enum Selection {
        case precomputed(PortableFlagsConfiguration.Precomputed)
        case rules(PortableFlagsConfiguration.Rules, ExperimentationOptOut?)

        /// The configuration's consent for full evaluation data. Every result of the entry has it, as in the browser.
        var observeFullEvaluationData: Bool {
            switch self {
            case .precomputed(let precomputed): return precomputed.assignments.observeFullEvaluationData
            case .rules(let rules, _): return rules.evaluator.observeFullEvaluationData
            }
        }
    }

    private let experimentationOptOutMode: FlagsClient.ExperimentationOptOutMode
    private let dateProvider: any DateProvider
    private let onEvent: (Event) -> Void

    @ReadWriteLock
    private var state = State()

    /// - Parameters:
    ///   - experimentationOptOutMode: How the context's `dd_experimentation_opt_out_at` applies, like the option of the
    ///     browser's `DatadogCoreProvider`. The default is `.disabled`.
    ///   - dateProvider: The clock of rules evaluations.
    ///   - onEvent: Receives events in install order, without the lock, on a thread that installs a configuration. While
    ///     it runs, the events of other installs, also on other threads, wait for it and follow on its thread.
    public init(
        experimentationOptOutMode: FlagsClient.ExperimentationOptOutMode = .disabled,
        dateProvider: any DateProvider = SystemDateProvider(),
        onEvent: @escaping (Event) -> Void
    ) {
        self.experimentationOptOutMode = experimentationOptOutMode
        self.dateProvider = dateProvider
        self.onEvent = onEvent
    }

    /// Installs a portable configuration, like the browser's `setConfiguration`.
    ///
    /// A string that the codec cannot read is installed too, in place of the previous configuration, as in the browser,
    /// where `configurationFromString` never throws. Evaluations then return `.parseError`, and the core reports it
    /// like any other configuration error: with an `.error` event if a context is set, and from `setContext(_:)`.
    ///
    /// The configuration gets its ID here, as in the browser: see `configurationID(identity:)`.
    func setConfiguration(_ wire: String) {
        setConfiguration(PortableFlagsConfiguration.fromString(wire))
    }

    /// Installs a configuration, like the browser's `setConfiguration`. The configuration of a string that the codec
    /// cannot read carries the error, and it is installed too: see `setConfiguration(_:)` for a string.
    public func setConfiguration(_ configuration: PortableFlagsConfiguration) {
        let configurationID = Self.configurationID(identity: try? configuration.identityString())
        var delivers = false
        _state.mutate { state in
            var events: [Event] = []
            defer {
                // Queued with the install, so that events reach `onEvent` in install order. One thread delivers at a
                // time, without the lock: the events of an install during delivery, on any thread, follow.
                state.pendingEvents += events
                if !state.isDelivering && !state.pendingEvents.isEmpty {
                    state.isDelivering = true
                    delivers = true
                }
            }
            let couldEvaluate = state.context.map { configurationError(state.configuration, for: $0) == nil } ?? false
            state.configuration = configuration
            if let configurationID {
                state.configurationID = configurationID
            } else {
                // The browser's fallback: a new ID for each configuration without one.
                state.fallbackIDCount += 1
                state.configurationID = "core-configuration-\(state.fallbackIDCount)"
            }
            guard let context = state.context else {
                return
            }
            if let error = configurationError(configuration, for: context) {
                events = [.error(error)]
            } else {
                events = couldEvaluate ? [.configurationChanged] : [.ready, .configurationChanged]
            }
        }
        if delivers {
            deliverPendingEvents()
        }
    }

    private func deliverPendingEvents() {
        while true {
            var batch: [Event] = []
            _state.mutate { state in
                batch = state.pendingEvents
                state.pendingEvents = []
                state.isDelivering = !batch.isEmpty
            }
            guard !batch.isEmpty else {
                return
            }
            batch.forEach(onEvent)
        }
    }

    /// The installed configuration, like the browser's `getConfiguration`.
    public var configuration: PortableFlagsConfiguration? {
        state.configuration
    }

    /// Sets the evaluation context, like the browser's `initialize` and `onContextChange`. Sends no events.
    /// - Throws: The ``ConfigurationError`` that evaluations return for this context, if any.
    public func setContext(_ context: FlagsEvaluationContext) throws {
        var error: ConfigurationError?
        _state.mutate { state in
            state.context = context
            error = configurationError(state.configuration, for: context)
        }
        if let error {
            throw error
        }
    }

    /// Evaluates a flag for the context of `setContext(_:)`. Before any context, the result is `PROVIDER_NOT_READY`.
    func evaluate<T>(key: String, defaultValue: T) -> Evaluation<T> where T: Equatable, T: FlagValue {
        guard let context = state.context else {
            return Self.failure(key: key, defaultValue: defaultValue, error: .providerNotReady, message: "No evaluation context has been set")
        }
        return evaluate(key: key, defaultValue: defaultValue, context: context)
    }

    /// Evaluates a flag synchronously for `context`, like the browser's `resolve`, which evaluates the context that
    /// OpenFeature passes. An error result has the default value, no variant and the `ERROR` reason.
    public func evaluate<T>(key: String, defaultValue: T, context: FlagsEvaluationContext) -> Evaluation<T> where T: Equatable, T: FlagValue {
        let state = self.state
        let selection: Selection
        switch select(state.configuration, for: context) {
        case .failure(let error):
            // No entry serves the context, so no configuration gives the consent: as in the browser, it is `false`.
            return Self.failure(key: key, defaultValue: defaultValue, error: error.error, message: error.message)
        case .success(let selected):
            selection = selected
        }
        let evaluation: Evaluation<T>
        switch selection {
        case .precomputed(let precomputed):
            evaluation = Self.evaluate(key: key, defaultValue: defaultValue, in: precomputed)
        case let .rules(rules, policy):
            evaluation = evaluate(key: key, defaultValue: defaultValue, in: rules, context: context, policy: policy)
        }
        // The consent comes from the same snapshot as the result, not from the configuration installed now.
        return Self.adding(state.configurationID, observeFullEvaluationData: selection.observeFullEvaluationData, to: evaluation)
    }

    /// The details of `evaluate(key:defaultValue:)`.
    func details<T>(key: String, defaultValue: T) -> FlagDetails<T> where T: Equatable, T: FlagValue {
        evaluate(key: key, defaultValue: defaultValue).details
    }

    // MARK: - Precomputed entry

    private static func evaluate<T>(
        key: String,
        defaultValue: T,
        in precomputed: PortableFlagsConfiguration.Precomputed
    ) -> Evaluation<T> where T: Equatable, T: FlagValue {
        let assignments = precomputed.assignments
        // An encoded configuration keys its flags by salted hashes, as in `FlagsRepository`.
        let lookupKey = assignments.obfuscation?.lookupKey(for: key) ?? key
        // Plaintext keys match byte for byte, as in the browser and `FlagsRepository`.
        if let message = assignments.failureDescription(forExactKey: lookupKey) {
            return failure(key: key, defaultValue: defaultValue, error: .parseError, message: message)
        }
        // A flag that the server could not evaluate returns the server's reason and error code, as in the browser.
        if let evaluationError = precomputed.evaluationError(for: lookupKey) {
            let dependencies: [Dependency]
            switch Self.dependencies(of: lookupKey, in: precomputed, allowingFailures: true) {
            case .success(let bound): dependencies = bound
            case .failure(let error): return failure(key: key, defaultValue: defaultValue, error: .parseError, message: error.message)
            }
            return failure(
                key: key,
                defaultValue: defaultValue,
                error: flagEvaluationError(evaluationError.errorCode),
                message: evaluationError.errorMessage,
                dependencies: dependencies
            )
        }
        guard let assignment = assignments.assignment(forExactKey: lookupKey) else {
            return failure(key: key, defaultValue: defaultValue, error: .flagNotFound, message: nil)
        }
        let dependencies: [Dependency]
        switch Self.dependencies(of: lookupKey, in: precomputed, allowingFailures: false) {
        case .success(let bound): dependencies = bound
        case .failure(let error): return failure(key: key, defaultValue: defaultValue, error: .parseError, message: error.message)
        }
        guard let details = FlagDetails<T>(key: key, assignment: assignment) else {
            // A type mismatch serves no value, so no prerequisite is on the served path.
            return failure(key: key, defaultValue: defaultValue, error: .typeMismatch, message: nil, dependencies: dependencies.map(\.offPath))
        }
        return served(details, by: assignment, dependencies: dependencies)
    }

    /// Why the dependency evaluations of a flag do not agree with the other flags, with the browser's message.
    private struct DependencyBindingError: Error {
        let message: String

        static let failedDependency = DependencyBindingError(message: "Successful root assignment contains a failed dependency evaluation")
        static let missingAssignment = DependencyBindingError(message: "Successful dependency evaluation is missing its top-level assignment")
        static let invalidEvaluationError = DependencyBindingError(message: PortableFlagsConfiguration.invalidEvaluationErrorMessage)
    }

    /// The browser's `bindPrecomputedDependencyEvaluations`, without the telemetry: the prerequisites of a flag, in the
    /// server's order, each with its top-level assignment or its error code. It fails with the browser's message when the
    /// dependency evaluations of a flag do not agree with the other flags, and the flag then reads as a parse error:
    /// - A served flag cannot have a failed dependency (`allowingFailures` is `true` only for a server error record).
    /// - A successful dependency must have its own top-level assignment.
    /// - A failed dependency must not have an invalid top-level error record.
    ///
    /// A server error record serves no value, so none of its prerequisites is on the served path.
    ///
    /// In an encoded configuration, a dependency key is encrypted with the key of its root flag. The core does not decrypt
    /// it (#3514 adds the decryption for `FlagsClient`), so it cannot name the prerequisite or find its top-level flag.
    /// Only the first rule applies, and the flag has no prerequisites to track.
    private static func dependencies(
        of key: String,
        in precomputed: PortableFlagsConfiguration.Precomputed,
        allowingFailures: Bool
    ) -> Result<[Dependency], DependencyBindingError> {
        let assignments = precomputed.assignments
        let isEncoded = assignments.obfuscation != nil
        var dependencies: [Dependency] = []
        for dependency in precomputed.dependencyEvaluations(of: key) {
            switch dependency {
            case let .failed(flagKey, errorCode, _):
                // As in the browser, an invalid top-level error record gives its own message first.
                guard isEncoded || !precomputed.hasInvalidEvaluationError(flagKey) else {
                    return .failure(.invalidEvaluationError)
                }
                guard allowingFailures else {
                    return .failure(.failedDependency)
                }
                guard !isEncoded else {
                    continue
                }
                dependencies.append(Dependency(key: flagKey, assignment: nil, errorCode: errorCode, isPresentInAssignment: false))
            case let .evaluated(flagKey, isPresentInAssignment):
                guard !isEncoded else {
                    continue
                }
                guard let assignment = assignments.assignment(forExactKey: flagKey) else {
                    // As in the browser, an invalid top-level error record, then a top-level flag that the codec
                    // rejected, gives its own message.
                    if precomputed.hasInvalidEvaluationError(flagKey) {
                        return .failure(.invalidEvaluationError)
                    }
                    return .failure(assignments.failureDescription(forExactKey: flagKey).map { DependencyBindingError(message: $0) } ?? .missingAssignment)
                }
                let dependency = Dependency(
                    key: flagKey,
                    assignment: assignment,
                    errorCode: nil,
                    isPresentInAssignment: isPresentInAssignment && !allowingFailures
                )
                dependencies.append(dependency)
            }
        }
        return .success(dependencies)
    }

    /// The error of a server error record. The browser accepts only `GENERAL` in a valid record, and the codec
    /// rejects a record with another code as a parse error, so any other code is a parse error here too.
    private static func flagEvaluationError(_ errorCode: String) -> FlagEvaluationError {
        errorCode == "GENERAL" ? .general : .parseError
    }

    // MARK: - Rules entry

    /// Evaluates the flag with the evaluator that the rules entry prepared, as the browser's `evaluateRulesBasedConfiguration`.
    /// The subject's opt-out policy goes to the evaluator as it is: the evaluator takes the same `ExperimentationOptOut`.
    private func evaluate<T>(
        key: String,
        defaultValue: T,
        in rules: PortableFlagsConfiguration.Rules,
        context: FlagsEvaluationContext,
        policy: ExperimentationOptOut?
    ) -> Evaluation<T> where T: Equatable, T: FlagValue {
        // As in the browser, the assignment token is a credential for the precomputed fetch, not a targeting attribute.
        var attributes = context.attributes
        attributes.removeValue(forKey: AssignmentAuthorization.contextAttribute)
        let subject = RulesEvaluationContext(targetingKey: context.hasTargetingKey ? context.targetingKey : nil, attributes: attributes)
        let result = rules.evaluator.evaluate(
            flagKey: key,
            defaultValue: defaultValue,
            context: subject,
            now: dateProvider.now,
            experimentationOptOut: policy
        )
        // The evaluator's trace. It marks no prerequisite on the served path when it serves no value.
        let dependencies = result.dependencies.map(Dependency.init)
        if let error = result.error {
            return Self.failure(
                key: key,
                defaultValue: defaultValue,
                error: Self.flagEvaluationError(error.code),
                message: error.message,
                errorCode: error.code.rawValue,
                dependencies: dependencies
            )
        }
        // The evaluator serves the assignment in the form that `FlagsTracker` reads, with the configuration's consent.
        guard let assignment = result.assignment, let variant = result.variant else {
            // No allocation serves the subject: the default value with the `DEFAULT` reason, as in the browser.
            let details = FlagDetails(key: key, value: defaultValue, reason: result.reason.rawValue)
            return Evaluation(details: details, assignment: nil, errorCode: nil, errorMessage: nil, dependencies: dependencies)
        }
        let details = FlagDetails(
            key: key,
            value: result.value,
            variant: variant,
            reason: result.reason.rawValue,
            allocationKey: assignment.allocationKey.isEmpty ? nil : assignment.allocationKey
        )
        return Self.served(details, by: assignment, dependencies: dependencies)
    }

    private static func flagEvaluationError(_ code: RulesEvaluationErrorCode) -> FlagEvaluationError {
        switch code {
        case .flagNotFound: return .flagNotFound
        case .parseError: return .parseError
        case .typeMismatch: return .typeMismatch
        case .targetingKeyMissing, .invalidContext: return .invalidContext
        case .general: return .general
        }
    }

    // MARK: - Results

    /// An error result: the default value with the `ERROR` reason, as the browser's results and `FlagsClient` return.
    private static func failure<T: Equatable>(
        key: String,
        defaultValue: T,
        error: FlagEvaluationError,
        message: String?,
        errorCode: String? = nil,
        dependencies: [Dependency] = []
    ) -> Evaluation<T> {
        Evaluation(
            details: FlagDetails(key: key, value: defaultValue, reason: FlagsClient.errorReason, error: error),
            assignment: nil,
            errorCode: errorCode ?? error.openFeatureCode,
            errorMessage: message,
            dependencies: dependencies
        )
    }

    /// A served value, with the `__dd_feature.` metadata of the split's hook features, as `FlagsClient` and the browser return.
    private static func served<T: Equatable>(_ details: FlagDetails<T>, by assignment: FlagAssignment, dependencies: [Dependency]) -> Evaluation<T> {
        var details = details
        details.flagMetadata = assignment.features.hookMetadata()
        return Evaluation(details: details, assignment: assignment, errorCode: nil, errorMessage: nil, dependencies: dependencies)
    }

    /// Adds what a result of the selected entry takes from the configuration:
    /// - its ID, which the prerequisites of the result share, as in the browser;
    /// - its consent for full evaluation data, with or without an assignment;
    /// - its ID in the metadata, as the browser's `withCoreConfigurationId` adds it: only a served value of an allocation
    ///   that logs exposures carries the ID there. The exposure cache keys an exposure with it, so the same assignment from
    ///   a new configuration is a new exposure.
    private static func adding<T: Equatable>(
        _ configurationID: String?,
        observeFullEvaluationData: Bool,
        to evaluation: Evaluation<T>
    ) -> Evaluation<T> {
        var details = evaluation.details
        if let configurationID, let assignment = evaluation.assignment, assignment.doLog, details.variant != nil {
            details.flagMetadata[configurationIDKey] = .string(configurationID)
        }
        return Evaluation(
            details: details,
            assignment: evaluation.assignment,
            errorCode: evaluation.errorCode,
            errorMessage: evaluation.errorMessage,
            dependencies: evaluation.dependencies,
            configurationID: configurationID,
            observeFullEvaluationData: observeFullEvaluationData
        )
    }

    // MARK: - Configuration ID

    /// The browser's `computeConfigurationId`: the MD5 digest of the configuration's identity string, in lowercase hex,
    /// or `nil` without an identity, for the fallback ID. The identity leaves out what changes from one fetch of the same
    /// configuration to the next (see `PortableFlagsConfiguration.identityString()`), so an unchanged configuration
    /// keeps its ID. The ID does not equal the browser's, which hashes a configuration that it encodes again.
    static func configurationID(identity: String?) -> String? {
        identity.map { identity in
            Insecure.MD5.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
        }
    }

    // MARK: - Selection

    private func configurationError(_ configuration: PortableFlagsConfiguration?, for context: FlagsEvaluationContext) -> ConfigurationError? {
        guard case .failure(let error) = select(configuration, for: context) else {
            return nil
        }
        return error
    }

    /// The browser's `selectFlagsConfiguration`, in its order, with its error messages.
    private func select(_ configuration: PortableFlagsConfiguration?, for context: FlagsEvaluationContext) -> Result<Selection, ConfigurationError> {
        // 1. The opt-out policy. An invalid `dd_experimentation_opt_out_at` is INVALID_CONTEXT before anything else.
        let policy: ExperimentationOptOut?
        do {
            policy = try context.experimentationOptOut(mode: experimentationOptOutMode)
        } catch {
            return .failure(.init(.invalidContext, Self.invalidExperimentationOptOutMessage))
        }
        // 2. No configuration.
        guard let configuration else {
            return .failure(.init(.providerNotReady, "No flags configuration has been set"))
        }
        // 3. The precomputed entry, when it was computed for this context. An opted-out subject needs assignments computed
        //    for that subject, so an entry without a context cannot serve it, and the entry must acknowledge the opt-out.
        if let precomputed = configuration.precomputed, Self.matches(precomputed.context, context),
           policy == nil || precomputed.context != nil,
           ExperimentationOptOut.browserAccepts(precomputed.assignments, for: policy) {
            return .success(.precomputed(precomputed))
        }
        // 4. The rules, which serve every context.
        if let rules = configuration.rules {
            return .success(.rules(rules, policy))
        }
        // 5. An opted-out subject with a precomputed entry that cannot serve it.
        if policy != nil, configuration.precomputed != nil {
            return .failure(.init(.invalidContext, "Precomputed configuration must match the opted-out subject and acknowledge experimentation opt-out"))
        }
        // 6. The first error of `configurationError`, `rulesError` and `precomputedError`.
        if let failure = configuration.configurationError ?? configuration.rulesError ?? configuration.precomputedError {
            return .failure(.init(.parseError, failure.message))
        }
        // 7. A precomputed entry for another context.
        if configuration.precomputed != nil {
            return .failure(.init(.invalidContext, "Precomputed flags configuration does not match the current context"))
        }
        // 8. No entry.
        return .failure(.init(.parseError, "Flags configuration contains no usable capability"))
    }

    /// The browser's `configMatchesContext`: a configuration saved without a context matches any context.
    /// Otherwise the saved context must equal the current one, with the equality of the browser (see `contextValuesEqual`).
    private static func matches(_ saved: [String: AnyValue]?, _ context: FlagsEvaluationContext) -> Bool {
        guard let saved else {
            return true
        }
        // The saved shape: the targeting key replaces an attribute with the same name. Like the browser, leave out the
        // `dd_assignment_token` credential, so that a context with a new token still matches.
        var requested = context.portableContext
        // OpenFeature Swift has no unset targeting key, only an empty one. As on Android, a context saved without
        // `targetingKey` (the browser's anonymous context) matches an empty one. A saved empty key still needs one.
        if saved["targetingKey"] == nil, case .string("")? = requested["targetingKey"] {
            requested.removeValue(forKey: "targetingKey")
        }
        return contextValuesEqual(.dictionary(saved), .dictionary(requested))
    }

    /// The deep equality of the browser's `valuesEqual`, for JSON values:
    /// - Numbers compare by value, so `.int(30)` equals `.double(30.0)`, and NaN equals nothing. Unlike JavaScript,
    ///   integers are not rounded to doubles, so two different integers above 2^53 stay different.
    /// - Strings and object keys compare exactly, like `===` in JavaScript. Swift `String` equality treats canonically
    ///   equivalent spellings, such as `"caf\u{00E9}"` and `"cafe\u{0301}"`, as equal, so this compares their UTF-8 bytes.
    /// - Lists compare element by element, and objects key by key.
    /// - `AnyValue` has no date: a date is the ISO 8601 string that the browser writes (`toISOString()`, with
    ///   milliseconds), and it compares as a string.
    static func contextValuesEqual(_ lhs: AnyValue, _ rhs: AnyValue) -> Bool {
        switch (lhs, rhs) {
        case let (.int(lhs), .int(rhs)): return lhs == rhs
        case let (.double(lhs), .double(rhs)): return lhs == rhs
        case let (.int(integer), .double(number)), let (.double(number), .int(integer)): return Int(exactly: number) == integer
        case let (.string(lhs), .string(rhs)): return lhs.utf8.elementsEqual(rhs.utf8)
        case let (.bool(lhs), .bool(rhs)): return lhs == rhs
        case (.null, .null): return true
        case let (.array(lhs), .array(rhs)):
            return lhs.count == rhs.count && zip(lhs, rhs).allSatisfy { contextValuesEqual($0, $1) }
        case let (.dictionary(lhs), .dictionary(rhs)):
            return lhs.count == rhs.count && lhs.allSatisfy { key, value in
                // The lookup also finds a key with another spelling, so check the spelling of the key that it found.
                guard let index = rhs.index(forKey: key), rhs[index].key.utf8.elementsEqual(key.utf8) else {
                    return false
                }
                return contextValuesEqual(value, rhs[index].value)
            }
        default: return false
        }
    }
}

extension FlagEvaluationError {
    /// The OpenFeature error code, as the browser returns it.
    var openFeatureCode: String {
        switch self {
        case .providerNotReady: return "PROVIDER_NOT_READY"
        case .flagNotFound: return "FLAG_NOT_FOUND"
        case .typeMismatch: return "TYPE_MISMATCH"
        case .invalidContext: return "INVALID_CONTEXT"
        case .general: return "GENERAL"
        case .parseError: return "PARSE_ERROR"
        }
    }
}

extension FlagsCoreEvaluator.Dependency {
    /// A prerequisite of a rules evaluation. The evaluator serves its assignment in the form that `FlagsTracker` reads.
    init(_ dependency: RulesDependencyEvaluation) {
        switch dependency.outcome {
        case .assigned(let assignment):
            self.init(key: dependency.flagKey, assignment: assignment, errorCode: nil, isPresentInAssignment: dependency.isPresentInAssignment)
        case .failed(let error):
            self.init(key: dependency.flagKey, assignment: nil, errorCode: error.code.rawValue, isPresentInAssignment: false)
        }
    }

    /// The same prerequisite, off the served path.
    var offPath: Self {
        Self(key: key, assignment: assignment, errorCode: errorCode, isPresentInAssignment: false)
    }
}
