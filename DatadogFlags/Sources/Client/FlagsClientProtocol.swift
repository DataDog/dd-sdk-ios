/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import DatadogInternal

/// Protocol defining the interface for evaluating feature flags.
///
/// This protocol provides methods for setting the evaluation context and retrieving flag values
/// with detailed evaluation information. The protocol is extended with convenience methods for
/// common flag types.
public protocol FlagsClientProtocol: AnyObject {
    /// An observable for tracking client state changes.
    ///
    /// Use this property to observe state transitions such as ``FlagsClientState/ready``,
    /// ``FlagsClientState/stale``, or ``FlagsClientState/error``.
    var state: FlagsStateObservable { get }

    /// Calls the handler once per registration with the complete keys of the first accepted disk or network configuration.
    ///
    /// Conformers that do not implement this method use a compatibility default that never invokes
    /// or retains the listener and returns an inert subscription.
    ///
    /// Exception: a no-op fallback client immediately calls each registration on the registering thread
    /// with a configuration-changed event and an empty key list. This completes the notification only:
    /// the fallback remains in the error state, evaluations return defaults with providerNotReady,
    /// and setting context still fails. It does not indicate an accepted configuration or initialization.
    ///
    /// This is one configuration notification, not one notification per flag or an inventory of all server flags.
    /// Valid empty configurations complete it; missing, malformed or failed loads do not consume the signal.
    /// Key ordering is unspecified. The first event is retained across subsequent updates and resets. Its keys do not pin a snapshot:
    /// evaluations in the handler read current assignments, which may differ. This is not readiness.
    /// A failed fetch retains matching-context assignments as stale; a mismatched-context failure clears
    /// in-memory assignments unless a newer request has already succeeded. The first event remains retained.
    ///
    /// Once the first event is published, replay is synchronous before this method returns and performs
    /// no SDK I/O itself. Work performed by the handler, including evaluation, has its usual behaviour.
    /// Pending disk and network delivery run on a background queue, away from shared SDK storage
    /// and network completion queues, outside SDK locks, after assignments and internal state are committed.
    /// Delivery proceeds independently of customer context completions and state listeners; there is
    /// no relative ordering guarantee between those callbacks and firstFlags.
    /// Delivery order across registrations is not guaranteed: a later registration may be notified before
    /// an earlier pending one. Handlers are nonthrowing. Dispatch UI work as needed.
    ///
    /// The returned subscription supports thread-safe, idempotent cancellation of only this registration.
    /// It releases a pending handler and suppresses delivery until that handler is atomically claimed.
    /// It neither interrupts nor waits for claimed delivery, clears the first event, nor cancels loading.
    /// Discarding the subscription does not cancel. Pending captures are released on delivery, cancellation,
    /// or destruction of the client repository. If no configuration is accepted, any captured object may
    /// be retained indefinitely. Cancel when no longer needed and consider weak captures, especially
    /// for the client, to avoid a retain cycle.
    /// Synchronous replay may finish before the subscription is returned.
    @discardableResult
    func onFirstFlags(_ listener: @escaping FlagsClientEventListener) -> any FlagsSubscription

    /// Sets the evaluation context for flag targeting.
    ///
    /// The evaluation context includes user or session information used to determine which flag
    /// variations are returned. Call this method before evaluating flags to ensure proper targeting.
    ///
    /// This method fetches flag assignments from the server asynchronously. The completion handler
    /// is called when the operation completes or fails.
    /// When ``Flags/Configuration/refetchAfter`` is set, the call can reuse stored flags for the same
    /// context instead and send no request.
    /// In an environment that requires subject authorization, include a current opaque JWT in the
    /// reserved `dd_assignment_token` string attribute. The SDK sends it only in the
    /// `DD-Assignment-Token` assignment-request header.
    /// For the first context, the configured initialization timeout bounds this wait. If it elapses,
    /// the completion handler receives ``FlagsError/initializationTimedOut`` while the operation
    /// continues and can update the client to ``FlagsClientState/ready`` later.
    ///
    /// ```swift
    /// client.setEvaluationContext(
    ///     FlagsEvaluationContext(
    ///         targetingKey: "user-123",
    ///         attributes: [
    ///             "email": .string("user@example.com"),
    ///             "plan": .string("premium")
    ///         ]
    ///     )
    /// ) { result in
    ///     switch result {
    ///     case .success:
    ///         print("Context set successfully")
    ///     case .failure(let error):
    ///         print("Failed to set context: \(error)")
    ///     }
    /// }
    /// ```
    ///
    /// - Parameters:
    ///   - context: The evaluation context containing targeting key and custom attributes.
    ///   - completion: A closure called when the operation completes, receiving a `Result` indicating success or failure.
    ///     An exact subject-authorization rejection returns ``FlagsError/assignmentAuthorizationFailed``.
    ///     A response already over ``Flags/Configuration/expireAfter``, or a failure after that limit retired the
    ///     flags, returns ``FlagsError/flagsExpired``.
    func setEvaluationContext(
        _ context: FlagsEvaluationContext,
        completion: @escaping (Result<Void, FlagsError>) -> Void
    )

    /// Evaluates a feature flag and returns detailed information about the evaluation.
    ///
    /// Use this method when you need access to evaluation metadata such as variant keys, reasons,
    /// or error information. For simple value access, use the convenience methods like
    /// ``getBooleanValue(key:defaultValue:)`` instead.
    ///
    /// ```swift
    /// let details = client.getDetails(key: "button-color", defaultValue: "blue")
    /// print("Value: \(details.value)")
    /// print("Variant: \(details.variant ?? "default")")
    /// if let error = details.error {
    ///     print("Evaluation error: \(error)")
    /// }
    /// ```
    ///
    /// - Parameters:
    ///   - key: The feature flag key to evaluate.
    ///   - defaultValue: The value to return if the flag is not found or evaluation fails.
    ///
    /// - Returns: A ``FlagDetails`` struct containing the evaluated value and metadata.
    func getDetails<T>(key: String, defaultValue: T) -> FlagDetails<T> where T: Equatable, T: FlagValue
}

extension FlagsClientProtocol {
    /// Compatibility default for conformers without first-flags notifications.
    ///
    /// Never invokes or retains the listener. Returns an inert, thread-safe subscription.
    /// SDK-owned clients implement their own delivery behaviour.
    @discardableResult
    public func onFirstFlags(_ listener: @escaping FlagsClientEventListener) -> any FlagsSubscription {
        NOPFlagsSubscription()
    }

    /// Default state observable for backward compatibility with external conformers.
    ///
    /// External implementations of ``FlagsClientProtocol`` that don't provide their own
    /// state management will receive this default implementation, which returns a shared
    /// no-op observable in the ``FlagsClientState/notReady`` state.
    public var state: FlagsStateObservable {
        NOPStateObservable.notReady
    }
}

extension FlagsClientProtocol {
    /// Sets the evaluation context without waiting for completion.
    ///
    /// This is a convenience method that calls ``setEvaluationContext(_:completion:)`` without
    /// a completion handler. Use this when you don't need to be notified of success or failure.
    ///
    /// ```swift
    /// client.setEvaluationContext(
    ///     FlagsEvaluationContext(targetingKey: "user-123")
    /// )
    /// ```
    ///
    /// - Parameter context: The evaluation context containing targeting key and custom attributes.
    @inlinable
    public func setEvaluationContext(_ context: FlagsEvaluationContext) {
        setEvaluationContext(context, completion: { _ in })
    }

    /// Sets the evaluation context for flag targeting asynchronously.
    ///
    /// This method fetches flag assignments from the server and suspends until the operation completes.
    /// When ``Flags/Configuration/refetchAfter`` is set, the call can reuse stored flags for the same
    /// context instead and send no request.
    /// Use this async/await version when working in an async context.
    ///
    /// ```swift
    /// do {
    ///     try await client.setEvaluationContext(
    ///         FlagsEvaluationContext(
    ///             targetingKey: "user-123",
    ///             attributes: [
    ///                 "email": .string("user@example.com"),
    ///                 "plan": .string("premium")
    ///             ]
    ///         )
    ///     )
    ///     // Context set successfully
    /// } catch {
    ///     print("Failed to set context: \(error)")
    /// }
    /// ```
    ///
    /// - Parameter context: The evaluation context containing targeting key and custom attributes.
    ///
    /// - Throws: ``FlagsError`` if the operation fails. The first call throws
    ///   ``FlagsError/initializationTimedOut`` if the configured initialization timeout elapses;
    ///   the underlying operation continues and can make the client ready later. An exact
    ///   subject-authorization rejection throws ``FlagsError/assignmentAuthorizationFailed``. A response already
    ///   over ``Flags/Configuration/expireAfter``, or a failure after that limit retired the flags, throws
    ///   ``FlagsError/flagsExpired``.
    public func setEvaluationContext(_ context: FlagsEvaluationContext) async throws {
        try await withCheckedThrowingContinuation { continuation in
            setEvaluationContext(context) { result in
                continuation.resume(with: result)
            }
        }
    }
}

// MARK: - Convenience flag evaluation methods

extension FlagsClientProtocol {
    /// Returns a snapshot of cached precomputed feature flag assignments.
    ///
    /// Taking a snapshot applies ``Flags/Configuration/staleAfter`` and ``Flags/Configuration/expireAfter``, so it can
    /// change the client state and write a log message.
    ///
    /// Use this method for diagnostics and export use cases, such as attaching the cached
    /// assignment set to support logs. Unrepresentable numeric assignments are omitted.
    /// The snapshot may include assignments that have not
    /// been evaluated through ``getValue(key:defaultValue:)`` or ``getDetails(key:defaultValue:)``.
    /// Calling this method does not record evaluations,
    /// exposures, or RUM feature flag evaluations. Use ``getValue(key:defaultValue:)`` or
    /// ``getDetails(key:defaultValue:)`` for application logic that should be tracked.
    ///
    /// - Returns: A ``FlagsSnapshot`` if precomputed assignments are cached for the client,
    ///   or `nil` if the client does not have cached assignments or the cached keys are obfuscated.
    @available(*, message: "This API is in preview and may change in future releases")
    public func snapshot() -> FlagsSnapshot? {
        guard let assignments = (self as? FlagsClientInternal)?.getFlagAssignments() else {
            return nil
        }

        return FlagsSnapshot(assignments: assignments.compactMapValues(FlagSnapshot.init))
    }

    /// Evaluates a feature flag and returns only its value.
    ///
    /// This is a convenience method that evaluates a flag and returns only the value,
    /// discarding evaluation metadata. Use ``getDetails(key:defaultValue:)`` if you need
    /// access to variant, reason, or error information.
    ///
    /// - Parameters:
    ///   - key: The feature flag key to evaluate.
    ///   - defaultValue: The value to return if the flag is not found or evaluation fails.
    ///
    /// - Returns: The evaluated flag value, or `defaultValue` if evaluation fails.
    @inlinable
    public func getValue<T>(key: String, defaultValue: T) -> T where T: Equatable, T: FlagValue {
        getDetails(key: key, defaultValue: defaultValue).value
    }

    /// Evaluates a boolean feature flag.
    ///
    /// ```swift
    /// let isEnabled = client.getBooleanValue(key: "new-feature-enabled", defaultValue: false)
    /// ```
    ///
    /// - Parameters:
    ///   - key: The feature flag key to evaluate.
    ///   - defaultValue: The value to return if the flag is not found or evaluation fails.
    ///
    /// - Returns: The evaluated boolean value.
    @inlinable
    public func getBooleanValue(key: String, defaultValue: Bool) -> Bool {
        getValue(key: key, defaultValue: defaultValue)
    }

    /// Evaluates a string feature flag.
    ///
    /// ```swift
    /// let theme = client.getStringValue(key: "app-theme", defaultValue: "light")
    /// ```
    ///
    /// - Parameters:
    ///   - key: The feature flag key to evaluate.
    ///   - defaultValue: The value to return if the flag is not found or evaluation fails.
    ///
    /// - Returns: The evaluated string value.
    @inlinable
    public func getStringValue(key: String, defaultValue: String) -> String {
        getValue(key: key, defaultValue: defaultValue)
    }

    /// Evaluates an integer feature flag.
    ///
    /// ```swift
    /// let maxRetries = client.getIntegerValue(key: "max-retries", defaultValue: 3)
    /// ```
    ///
    /// - Parameters:
    ///   - key: The feature flag key to evaluate.
    ///   - defaultValue: The value to return if the flag is not found or evaluation fails.
    ///
    /// - Returns: The evaluated integer value.
    @inlinable
    public func getIntegerValue(key: String, defaultValue: Int) -> Int {
        getValue(key: key, defaultValue: defaultValue)
    }

    /// Evaluates a double feature flag.
    ///
    /// ```swift
    /// let timeout = client.getDoubleValue(key: "request-timeout", defaultValue: 30.0)
    /// ```
    ///
    /// - Parameters:
    ///   - key: The feature flag key to evaluate.
    ///   - defaultValue: The value to return if the flag is not found or evaluation fails.
    ///
    /// - Returns: The evaluated double value.
    @inlinable
    public func getDoubleValue(key: String, defaultValue: Double) -> Double {
        getValue(key: key, defaultValue: defaultValue)
    }

    /// Evaluates a JSON object feature flag.
    ///
    /// Use this method for complex configuration values that contain structured data.
    ///
    /// ```swift
    /// let config = client.getObjectValue(
    ///     key: "api-config",
    ///     defaultValue: .dictionary(["endpoint": .string("https://api.example.com")])
    /// )
    /// ```
    ///
    /// - Parameters:
    ///   - key: The feature flag key to evaluate.
    ///   - defaultValue: The value to return if the flag is not found or evaluation fails.
    ///
    /// - Returns: The evaluated ``AnyValue`` object.
    @inlinable
    public func getObjectValue(key: String, defaultValue: AnyValue) -> AnyValue {
        getValue(key: key, defaultValue: defaultValue)
    }
}

// MARK: - Convenience flag details methods

extension FlagsClientProtocol {
    /// Evaluates a boolean feature flag with detailed evaluation information.
    ///
    /// - Parameters:
    ///   - key: The feature flag key to evaluate.
    ///   - defaultValue: The value to return if the flag is not found or evaluation fails.
    ///
    /// - Returns: A ``FlagDetails`` value containing the boolean value and metadata.
    @inlinable
    public func getBooleanDetails(key: String, defaultValue: Bool) -> FlagDetails<Bool> {
        getDetails(key: key, defaultValue: defaultValue)
    }

    /// Evaluates a string feature flag with detailed evaluation information.
    ///
    /// - Parameters:
    ///   - key: The feature flag key to evaluate.
    ///   - defaultValue: The value to return if the flag is not found or evaluation fails.
    ///
    /// - Returns: A ``FlagDetails`` value containing the string value and metadata.
    @inlinable
    public func getStringDetails(key: String, defaultValue: String) -> FlagDetails<String> {
        getDetails(key: key, defaultValue: defaultValue)
    }

    /// Evaluates an integer feature flag with detailed evaluation information.
    ///
    /// - Parameters:
    ///   - key: The feature flag key to evaluate.
    ///   - defaultValue: The value to return if the flag is not found or evaluation fails.
    ///
    /// - Returns: A ``FlagDetails`` value containing the integer value and metadata.
    @inlinable
    public func getIntegerDetails(key: String, defaultValue: Int) -> FlagDetails<Int> {
        getDetails(key: key, defaultValue: defaultValue)
    }

    /// Evaluates a double feature flag with detailed evaluation information.
    ///
    /// - Parameters:
    ///   - key: The feature flag key to evaluate.
    ///   - defaultValue: The value to return if the flag is not found or evaluation fails.
    ///
    /// - Returns: A ``FlagDetails`` value containing the double value and metadata.
    @inlinable
    public func getDoubleDetails(key: String, defaultValue: Double) -> FlagDetails<Double> {
        getDetails(key: key, defaultValue: defaultValue)
    }

    /// Evaluates a JSON object feature flag with detailed evaluation information.
    ///
    /// - Parameters:
    ///   - key: The feature flag key to evaluate.
    ///   - defaultValue: The value to return if the flag is not found or evaluation fails.
    ///
    /// - Returns: A ``FlagDetails`` value containing the ``AnyValue`` object and metadata.
    @inlinable
    public func getObjectDetails(key: String, defaultValue: AnyValue) -> FlagDetails<AnyValue> {
        getDetails(key: key, defaultValue: defaultValue)
    }
}
