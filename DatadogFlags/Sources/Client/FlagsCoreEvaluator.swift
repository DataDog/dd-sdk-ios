/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import DatadogInternal

/// Evaluates a portable precomputed configuration that the app supplies. This is the evaluation core of the
/// browser's `DatadogCoreProvider`. It does no I/O, and it sends no exposures, evaluation events, or telemetry.
internal final class FlagsCoreEvaluator {
    enum Event: Equatable {
        case ready
        case configurationChanged
        case error(FlagEvaluationError)
    }

    private struct State {
        var configuration: PortableFlagsConfiguration?
        var context: FlagsEvaluationContext?
        /// Events of installs, in install order, that `onEvent` has not received yet.
        var pendingEvents: [Event] = []
        /// Whether a thread is delivering `pendingEvents`.
        var isDelivering = false
    }

    private let experimentationOptOutMode: FlagsClient.ExperimentationOptOutMode
    private let onEvent: (Event) -> Void

    @ReadWriteLock
    private var state = State()

    /// - Parameters:
    ///   - experimentationOptOutMode: How the context's `dd_experimentation_opt_out_at` applies, like the option of the
    ///     browser's `DatadogCoreProvider`. The default is `.disabled`.
    ///   - onEvent: Receives events in install order, without the lock, on a thread that installs a configuration. While
    ///     it runs, the events of other installs, also on other threads, wait for it and follow on its thread.
    init(experimentationOptOutMode: FlagsClient.ExperimentationOptOutMode = .disabled, onEvent: @escaping (Event) -> Void) {
        self.experimentationOptOutMode = experimentationOptOutMode
        self.onEvent = onEvent
    }

    /// Installs a portable configuration, like the browser's `setConfiguration`.
    ///
    /// A string that the codec cannot read is installed too, in place of the previous configuration, as in the browser,
    /// where `configurationFromString` never throws. Evaluations then return `.parseError`, and the core reports it
    /// like any other configuration error: with an `.error` event if a context is set, and from `setContext(_:)`.
    func setConfiguration(_ wire: String) {
        let configuration = PortableFlagsConfiguration.fromString(wire)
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

    /// Sets the evaluation context, like the browser's `initialize` and `onContextChange`. Sends no events.
    /// - Throws: The ``FlagEvaluationError`` that evaluations return for this context, if any.
    func setContext(_ context: FlagsEvaluationContext) throws {
        var error: FlagEvaluationError?
        _state.mutate { state in
            state.context = context
            error = configurationError(state.configuration, for: context)
        }
        if let error {
            throw error
        }
    }

    /// Evaluates a flag synchronously. An error result has the default value and no variant, as in `FlagsClient`.
    /// It has no reason either, except for a flag that the server could not evaluate: its reason is the server's `ERROR`.
    func details<T>(key: String, defaultValue: T) -> FlagDetails<T> where T: Equatable, T: FlagValue {
        let state = self.state
        guard let context = state.context else {
            return FlagDetails(key: key, value: defaultValue, error: .providerNotReady)
        }
        let precomputed: PortableFlagsConfiguration.Precomputed
        switch select(state.configuration, for: context) {
        case .success(let selected):
            precomputed = selected
        case .failure(let error):
            return FlagDetails(key: key, value: defaultValue, error: error)
        }

        let assignments = precomputed.assignments
        // An encoded configuration keys its flags by salted hashes, as in `FlagsRepository`.
        let lookupKey = assignments.obfuscation?.lookupKey(for: key) ?? key
        // Plaintext keys match byte for byte, as in the browser and `FlagsRepository`.
        if assignments.failureDescription(forExactKey: lookupKey) != nil {
            return FlagDetails(key: key, value: defaultValue, error: .parseError)
        }
        // A flag that the server could not evaluate returns the server's reason and error code, as in the browser.
        if let evaluationError = precomputed.evaluationError(for: lookupKey) {
            guard Self.dependenciesMatch(of: lookupKey, in: precomputed, allowingFailures: true) else {
                return FlagDetails(key: key, value: defaultValue, error: .parseError)
            }
            return FlagDetails(key: key, value: defaultValue, reason: "ERROR", error: Self.flagEvaluationError(evaluationError.errorCode))
        }
        guard let assignment = assignments.assignment(forExactKey: lookupKey) else {
            return FlagDetails(key: key, value: defaultValue, error: .flagNotFound)
        }
        guard Self.dependenciesMatch(of: lookupKey, in: precomputed, allowingFailures: false) else {
            return FlagDetails(key: key, value: defaultValue, error: .parseError)
        }
        return FlagDetails<T>(key: key, assignment: assignment) ?? FlagDetails(key: key, value: defaultValue, error: .typeMismatch)
    }

    /// The checks of the browser's `bindPrecomputedDependencyEvaluations`, without the telemetry. They return `false`
    /// when the dependency evaluations of a flag do not agree with the other flags, and the flag then reads as a parse error:
    /// - A served flag cannot have a failed dependency (`allowingFailures` is `true` only for a server error record).
    /// - A successful dependency must have its own top-level assignment.
    /// - A failed dependency must not have an invalid top-level error record.
    ///
    /// In an encoded configuration, a dependency key is encrypted with the key of its root flag. The core does not decrypt
    /// it (#3514 adds the decryption for `FlagsClient`), so it cannot find the top-level flag, and only the first rule applies.
    private static func dependenciesMatch(
        of key: String,
        in precomputed: PortableFlagsConfiguration.Precomputed,
        allowingFailures: Bool
    ) -> Bool {
        let assignments = precomputed.assignments
        let isEncoded = assignments.obfuscation != nil
        for dependency in precomputed.dependencyEvaluations(of: key) {
            switch dependency {
            case .failed(let flagKey, _, _):
                guard allowingFailures else {
                    return false
                }
                if !isEncoded && precomputed.hasInvalidEvaluationError(flagKey) {
                    return false
                }
            case .evaluated(let flagKey, _):
                if !isEncoded && assignments.assignment(forExactKey: flagKey) == nil {
                    return false
                }
            }
        }
        return true
    }

    /// The error of a server error record. The browser accepts only `GENERAL` in a valid record, and the codec
    /// rejects a record with another code as a parse error, so any other code is a parse error here too.
    private static func flagEvaluationError(_ errorCode: String) -> FlagEvaluationError {
        errorCode == "GENERAL" ? .general : .parseError
    }

    private func configurationError(_ configuration: PortableFlagsConfiguration?, for context: FlagsEvaluationContext) -> FlagEvaluationError? {
        guard case .failure(let error) = select(configuration, for: context) else {
            return nil
        }
        return error
    }

    /// The browser's `selectFlagsConfiguration`, without rules.
    private func select(
        _ configuration: PortableFlagsConfiguration?,
        for context: FlagsEvaluationContext
    ) -> Result<PortableFlagsConfiguration.Precomputed, FlagEvaluationError> {
        let policy: ExperimentationOptOut?
        do {
            policy = try context.experimentationOptOut(mode: experimentationOptOutMode)
        } catch {
            // An invalid `dd_experimentation_opt_out_at`. The browser checks it before anything else.
            return .failure(.invalidContext)
        }
        guard let configuration else {
            return .failure(.providerNotReady)
        }
        guard let precomputed = configuration.precomputed else {
            // The string or its precomputed entry could not be read, or the configuration has no precomputed entry.
            // This core does not evaluate a rules entry.
            return .failure(.parseError)
        }
        // An opted-out subject needs assignments computed for that subject, so a saved entry without a context cannot serve it.
        guard Self.matches(precomputed.context, context), policy == nil || precomputed.context != nil,
              Self.acknowledges(precomputed.assignments, policy) else {
            // As in the browser, an invalid rules entry is a parse error here, unless the subject is opted out.
            if policy == nil, configuration.rules == nil, configuration.rulesError != nil {
                return .failure(.parseError)
            }
            return .failure(.invalidContext)
        }
        return .success(precomputed)
    }

    /// The browser's `acknowledgesExperimentationOptOut`: the saved assignments must have been filtered with the
    /// requested policy. With opt-out disabled, an entry that acknowledges an opt-out is rejected too.
    ///
    /// These rules differ from the stricter check of `FlagsClient` (`ExperimentationOptOut.accepts`), which this
    /// does not change. For example, with opt-out disabled, the browser ignores `dd_experimentation_opt_out_at` and
    /// an unknown mode in the acknowledgement.
    private static func acknowledges(_ response: FlagAssignmentsResponse, _ policy: ExperimentationOptOut?) -> Bool {
        let immediate = ExperimentationOptOut.immediate.wireMode
        switch policy {
        case nil:
            return response.experimentationOptOut != true
                && response.experimentationOptOutMode != immediate
                && response.experimentationOptOutMode != Self.futureExperimentsOnlyWireMode
        case .immediate:
            return response.experimentationOptOut == true
                && (response.experimentationOptOutMode == nil || response.experimentationOptOutMode == immediate)
        case .futureExperimentsOnly(let cutoff):
            guard response.experimentationOptOutMode == Self.futureExperimentsOnlyWireMode,
                  let acknowledged = response.experimentationOptOutAt,
                  let instant = try? OptOutInstant(rfc3339: acknowledged) else {
                return false
            }
            return instant == cutoff
        }
    }

    private static let futureExperimentsOnlyWireMode = "future_experiments_only"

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
