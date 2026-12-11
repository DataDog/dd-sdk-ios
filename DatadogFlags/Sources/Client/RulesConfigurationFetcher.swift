/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import DatadogInternal

/// Fetches the rules-based configuration and returns it as a detached configuration, like the browser's
/// `fetchRulesConfiguration`.
///
/// The result has the `rules` entry of the portable configuration string, the same type that the codec reads: the
/// protobuf body as `response`, `fetchedAt` in milliseconds since epoch, taken before the request, and the optional `etag`.
/// The entry's evaluator evaluates any flag for any context, with no other request.
///
/// It reuses the request and response code of the precomputed fetch, but it does not read or change any client state,
/// repository, cache or listener, and it needs no `FlagsClient` and no `Flags.enable()`. The caller decides what to do
/// with the result.
internal final class RulesConfigurationFetcher {
    private let fetcher: FlagAssignmentsFetcher
    private let dateProvider: any DateProvider

    /// - Parameters:
    ///   - fetcher: Sends the request. Its feature scope gives the site, the environment and the client token. Its
    ///     `customEndpoint`, when set, replaces the rules URL, and only that endpoint receives its `customHeaders`.
    ///   - dateProvider: Gives `fetchedAt`.
    init(fetcher: FlagAssignmentsFetcher, dateProvider: any DateProvider = SystemDateProvider()) {
        self.fetcher = fetcher
        self.dateProvider = dateProvider
    }

    /// Fetches the configuration. The completion runs on a background queue.
    ///
    /// - Parameters:
    ///   - flagSelection: Loads only the flags that match these tags or key patterns, as the browser's option does. The
    ///     selection is sent in the URL. A selection over a limit, or one that makes the URL longer than 8,192 bytes, is
    ///     not sent: the fetch logs an error with each call and loads the full configuration.
    ///   - completion: The configuration. Or `.networkError` when the request fails or the status is not OK, with the
    ///     browser's message in a `FlagsConfigurationRequestError`. Or `.invalidResponse` when the body does not decode.
    func fetch(
        flagSelection: Flags.FlagSelection? = nil,
        completion: @escaping (Result<PortableFlagsConfiguration, FlagsError>) -> Void
    ) {
        // Taken before the request, like the browser SDK, so the value never overstates freshness.
        let fetchedAt = dateProvider.now.timeIntervalSince1970 * 1_000
        fetcher.fetchedRulesConfiguration(
            flagSelection: flagSelection,
            // The codec's binary entry point, as the browser's `configurationFromRulesBinary`. Like it, it throws for a body
            // that does not decode, so the fetch fails, where a saved string that does not decode gives a `rulesError`.
            read: { body, etag in
                try PortableFlagsConfiguration.fromRulesBinary(body, fetchedAt: fetchedAt, etag: etag)
            }
        ) { [fetcher] result in
            // A caller can release this object before the SDK context arrives. `FlagAssignmentsFetcher` holds itself
            // weakly while it waits for the context, so this completion keeps it alive until the fetch completes.
            withExtendedLifetime(fetcher) {
                completion(result)
            }
        }
    }
}

extension Flags {
    /// Fetches the rules-based configuration as a detached configuration with a rules entry, like the browser's
    /// `fetchRulesConfiguration`. The completion runs on a background queue.
    ///
    /// The request uses the site, environment and client token of the core, and the custom endpoint and custom headers of
    /// `Flags.Configuration`. It fails with `.clientNotInitialized` before `Flags.enable()`. See
    /// `RulesConfigurationFetcher.fetch(flagSelection:completion:)` for `flagSelection` and the errors.
    /// > Warning: This is an internal method and can break in the future.
    @_spi(Internal)
    public static func fetchRulesConfiguration(
        flagSelection: Flags.FlagSelection? = nil,
        in core: DatadogCoreProtocol = CoreRegistry.default,
        completion: @escaping (Result<PortableFlagsConfiguration, FlagsError>) -> Void
    ) {
        guard let fetcher = configurationFetcher(in: core) else {
            DispatchQueue.global(qos: .utility).async { completion(.failure(.clientNotInitialized)) }
            return
        }
        RulesConfigurationFetcher(fetcher: fetcher).fetch(flagSelection: flagSelection, completion: completion)
    }
}
