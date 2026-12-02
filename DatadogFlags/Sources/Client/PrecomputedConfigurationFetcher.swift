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
        var diagnostics: FlagsRequestDiagnostics.Snapshot?
        _requestDiagnostics.mutate { diagnostics = $0.accept() }
        // Taken before the request, like the browser SDK, so the value never overstates freshness.
        let fetchedAt = dateProvider.now.timeIntervalSince1970 * 1_000

        fetcher.fetchedFlagAssignments(
            for: targetingContext,
            experimentationOptOut: policy,
            diagnostics: diagnostics,
            assignmentToken: authorization.token,
            // As the browser's fetch does, send every context value as a string.
            attributeValues: .strings
        ) { [fetcher] result in
            // A caller can release this object before the SDK context arrives. `FlagAssignmentsFetcher` holds itself
            // weakly while it waits for the context, so this completion keeps it alive until the fetch completes.
            withExtendedLifetime(fetcher) {
                completion(result.flatMap { fetched in
                    // The codec decodes the body again with the rules of a saved string, as the browser does, so a fetched
                    // entry and the same entry loaded from a string behave the same.
                    guard let body = String(data: fetched.body, encoding: .utf8),
                          let precomputed = try? PortableFlagsConfiguration.Precomputed(
                              response: body,
                              context: targetingContext.portableContext,
                              fetchedAt: fetchedAt,
                              etag: fetched.etag
                          ) else {
                        return .failure(.invalidResponse)
                    }
                    return .success(precomputed)
                })
            }
        }
    }
}
