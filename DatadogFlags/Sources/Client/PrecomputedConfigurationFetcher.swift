/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import DatadogInternal

/// Fetches precomputed assignments for one context and returns them as a detached configuration.
///
/// The result is the `precomputed` entry of the portable configuration string, the same type that the codec reads:
/// the raw `response` body, the `context` it was computed for (without the assignment token, so it is safe to store),
/// `fetchedAt` in milliseconds since epoch, and the optional `etag`.
///
/// It reuses the request and response code of `FlagsClient`, but it does not read or change any client state,
/// repository, cache or listener. The caller decides what to do with the result.
internal final class PrecomputedConfigurationFetcher {
    private let fetcher: FlagAssignmentsFetcher
    private let experimentationOptOutMode: FlagsClient.ExperimentationOptOutMode
    private let dateProvider: any DateProvider
    /// `FlagsRequestDiagnostics` is not thread-safe, and callers may fetch from several threads.
    @ReadWriteLock
    private var requestDiagnostics: FlagsRequestDiagnostics

    init(
        fetcher: FlagAssignmentsFetcher,
        experimentationOptOutMode: FlagsClient.ExperimentationOptOutMode = .disabled,
        dateProvider: any DateProvider = SystemDateProvider()
    ) {
        self.fetcher = fetcher
        self.experimentationOptOutMode = experimentationOptOutMode
        self.dateProvider = dateProvider
        self.requestDiagnostics = FlagsRequestDiagnostics(now: dateProvider.now)
    }

    /// Fetches the configuration for `context`. The completion runs on a background queue.
    func fetch(
        for context: FlagsEvaluationContext,
        completion: @escaping (Result<PortableFlagsConfiguration.Precomputed, FlagsError>) -> Void
    ) {
        let authorization = context.extractingAssignmentAuthorization()
        let targetingContext = authorization.context
        if authorization.shouldWarn {
            DD.logger.warn(AssignmentAuthorization.unusableTokenWarning)
        }
        let policy: ExperimentationOptOut?
        do {
            policy = try targetingContext.experimentationOptOut(mode: experimentationOptOutMode)
        } catch {
            // Keep validation completions off the caller's stack, consistent with fetch completions.
            DispatchQueue.global(qos: .utility).async { completion(.failure(.invalidContext)) }
            return
        }
        let savedContext = targetingContext.portableContext
        // The entry could not hold this context, so no response could be saved and read again. Fail before the request.
        // A NaN or an infinite number never equals itself, and the saved context replaces a custom `targetingKey`
        // attribute with the targeting key, so an entry fetched for either context would never match it.
        guard PortableFlagsConfiguration.Precomputed.fitsInString(savedContext),
              targetingContext.attributes["targetingKey"] == nil,
              !targetingContext.attributes.values.contains(where: Self.hasNonFiniteNumber) else {
            DispatchQueue.global(qos: .utility).async { completion(.failure(.invalidContext)) }
            return
        }
        var diagnostics: FlagsRequestDiagnostics.Snapshot?
        _requestDiagnostics.mutate { diagnostics = $0.accept() }
        // Taken before the request, like the browser SDK, so the value never overstates freshness.
        let fetchedAt = dateProvider.now.timeIntervalSince1970 * 1_000

        fetcher.fetchedFlagAssignments(
            for: targetingContext,
            experimentationOptOut: policy,
            diagnostics: diagnostics,
            assignmentToken: authorization.token,
            reader: Self.portableReader(context: savedContext, fetchedAt: fetchedAt)
        ) { [fetcher] result in
            // A caller can release this object before the SDK context arrives. `FlagAssignmentsFetcher` holds itself
            // weakly while it waits for the context, so this completion keeps it alive until the fetch completes.
            withExtendedLifetime(fetcher) {
                completion(result)
            }
        }
    }

    /// Reads the body with the codec only, as the browser's fetch reads it with the parser of a saved string. So a fetched
    /// entry and the same entry loaded from a string behave the same, and a malformed flag fails only that flag.
    private static func hasNonFiniteNumber(_ value: AnyValue) -> Bool {
        switch value {
        case .double(let number): return !number.isFinite
        case .array(let values): return values.contains(where: hasNonFiniteNumber)
        case .dictionary(let values): return values.values.contains(where: hasNonFiniteNumber)
        case .string, .int, .bool, .null: return false
        }
    }

    private static func portableReader(
        context: [String: AnyValue],
        fetchedAt: Double
    ) -> FlagAssignmentsReader<PortableFlagsConfiguration.Precomputed> {
        FlagAssignmentsReader(
            read: { body, etag in
                guard let response = String(data: body, encoding: .utf8) else {
                    throw FlagsError.invalidResponse
                }
                return try PortableFlagsConfiguration.Precomputed(response: response, context: context, fetchedAt: fetchedAt, etag: etag)
            },
            assignments: { $0.assignments },
            // The browser's fetch checks the acknowledgement with `acknowledgesExperimentationOptOut`, as the core does.
            acknowledgesOptOut: ExperimentationOptOut.browserAccepts,
            // A failed flag stays in the entry, and reads as a parse error.
            logsFailedFlags: false
        )
    }
}

extension Flags {
    /// Fetches the precomputed assignments of `context` as a detached configuration with a precomputed entry, like the
    /// browser's `fetchPrecomputedConfiguration`. The completion runs on a background queue.
    ///
    /// The request uses the site, environment and client token of the core, and the custom endpoint, custom headers and
    /// flag selection of `Flags.Configuration`. It fails with `.clientNotInitialized` before `Flags.enable()`.
    ///
    /// - Parameter experimentationOptOutMode: The mode of the core that evaluates the result, so that an opted-out context
    ///   is sent with its opt-out policy and the response must acknowledge it.
    /// > Warning: This is an internal method and can break in the future.
    @_spi(Internal)
    public static func fetchPrecomputedConfiguration(
        for context: FlagsEvaluationContext,
        experimentationOptOutMode: FlagsClient.ExperimentationOptOutMode = .disabled,
        in core: DatadogCoreProtocol = CoreRegistry.default,
        completion: @escaping (Result<PortableFlagsConfiguration, FlagsError>) -> Void
    ) {
        guard let fetcher = configurationFetcher(in: core) else {
            DispatchQueue.global(qos: .utility).async { completion(.failure(.clientNotInitialized)) }
            return
        }
        PrecomputedConfigurationFetcher(fetcher: fetcher, experimentationOptOutMode: experimentationOptOutMode).fetch(for: context) { result in
            completion(result.map { PortableFlagsConfiguration(precomputed: $0) })
        }
    }

    /// The fetcher of the Flags feature, or `nil` before `Flags.enable()`. Without the feature, the core has no scope that
    /// gives the SDK context, so a fetch would never complete.
    static func configurationFetcher(in core: DatadogCoreProtocol) -> FlagAssignmentsFetcher? {
        core.get(feature: FlagsFeature.self)?.flagAssignmentsFetcher as? FlagAssignmentsFetcher
    }
}
