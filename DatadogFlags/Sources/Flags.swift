/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import DatadogInternal

/// Datadog Feature Flags SDK.
///
/// The Flags SDK enables feature flag evaluation and management in your iOS application,
/// integrating with Datadog's feature flag service for dynamic configuration and experimentation.
///
/// To use feature flags in your application:
///
/// 1. Enable the Flags feature after initializing the Datadog SDK
/// 2. Create a `FlagsClient` to evaluate flags
/// 3. Set the evaluation context with user/session information
/// 4. Evaluate flags throughout your application
public enum Flags {
    /// Configuration options for the Datadog Flags feature.
    ///
    /// Use this type to customize the behavior of feature flag evaluation, including custom endpoints,
    /// exposure tracking, and error handling modes.
    public struct Configuration {
        internal static let defaultInitializationTimeout: TimeInterval? = 5

        /// Controls error handling behavior for `FlagsClient` API misuse.
        ///
        /// This setting determines how the SDK responds to incorrect usage, such as:
        /// - Creating a `FlagsClient` that already exists
        /// - Retrieving a `FlagsClient` that was never created
        /// - Creating a `FlagsClient` before calling `Flags.enable()`
        ///
        /// Error handling is selected based on the build configuration and this setting:
        /// - Release builds use safe defaults with SDK level-based logging
        /// - Debug builds with `gracefulModeEnabled = true` log warnings to console instead of crashing
        /// - Debug builds with `gracefulModeEnabled = false` crashes with fatal errors for fail-fast development
        ///
        /// Recommended usage:
        /// - Set to `false` in development, test, and QA builds for immediate error detection
        /// - Set to `true` (default) in dogfooding and staging environments for visible warnings without crashes
        /// - Production builds always handle errors gracefully regardless of this setting
        ///
        /// Default: `true`.
        public var gracefulModeEnabled: Bool

        /// Custom server URL for retrieving flag assignments.
        ///
        /// If not set, the SDK uses the default Datadog Flags endpoint for the configured site.
        ///
        /// With ``flagSelection``, a proxy at this URL must forward the `DD-Flag-Selection-Ignored` response header.
        /// Without it, a selection the server ignores still loads the full configuration, but the SDK logs nothing.
        ///
        /// Default: `nil`.
        public var customFlagsEndpoint: URL?

        /// Additional HTTP headers to attach to requests made to `customFlagsEndpoint`.
        ///
        /// Useful for authentication or routing when using your own Flags service. Ignored when using the default Datadog endpoint.
        ///
        /// Default: `nil`.
        public var customFlagsHeaders: [String: String]?

        /// Experimental. The API can change or be removed in a minor release, based on customer feedback.
        ///
        /// Optional assignment response verification. Default: off.
        /// It works on the Datadog flags endpoint of each site, the default when `customFlagsEndpoint` is not set.
        /// On a custom or proxy endpoint, `observe` is ignored with a warning, and `required` fails closed with an error.
        /// Required mode keeps verified flags in memory only and returns defaults after a restart and after proof expiry.
        public var experimentalResponseSigning: ResponseSigningConfiguration

        /// The maximum time to wait for the first evaluation context to become ready.
        ///
        /// This timeout covers the complete initialization operation. It includes loading cached data,
        /// fetching assignments, reading the response body, decoding JSON, and publishing the ready state.
        /// It does not change the HTTP client's timeout. The assignment operation continues after this timeout
        /// and can update the client to ``FlagsClientState/ready`` when it completes.
        ///
        /// The timeout applies to the first ``FlagsClientProtocol/setEvaluationContext(_:completion:)`` call only.
        /// That call consumes the timeout even if the operation fails or never starts. Later calls have no timer.
        ///
        /// The value is in seconds. A positive finite value enables the timeout. `nil`, zero, negative, and
        /// non-finite values disable it.
        ///
        /// Default: `5` seconds.
        public var initializationTimeout: TimeInterval?

        /// The age after which a client serves its flags with reason `STALE`, in seconds (`TimeInterval`).
        ///
        /// The age counts from the start of the request that fetched the flags, with the same clock rules as
        /// ``expireAfter``. Past this age, the client still serves the flags. Evaluations return the flag value and
        /// variant with reason `STALE` and no error, and a ``FlagsClientState/ready`` client changes to
        /// ``FlagsClientState/stale``. While a context update is in progress, the state stays
        /// ``FlagsClientState/reconciling``. A new response that is younger than this age returns the client to
        /// ``FlagsClientState/ready``.
        ///
        /// If this value is not less than ``expireAfter``, the SDK logs a warning, and the flags expire without a stale
        /// period.
        ///
        /// `nil` or `.infinity` is no limit. A negative value or NaN is 0: every served value has reason `STALE`.
        ///
        /// Default: `nil`.
        public var staleAfter: TimeInterval?

        /// The maximum age of the flags that a client serves, in seconds (`TimeInterval`).
        ///
        /// The age counts from the start of the request that fetched the flags. The limit applies to flags in memory and
        /// to flags loaded from the local cache, on every fetch path. When the age reaches the limit, the client state
        /// changes to ``FlagsClientState/error`` and evaluations return defaults. This limits how long a network failure,
        /// or an attacker that blocks refreshes, keeps old flags in use.
        ///
        /// The client fetches flags only when the app calls ``FlagsClientProtocol/setEvaluationContext(_:completion:)``.
        /// Past the limit, every flag returns its default until the app calls it again and the fetch succeeds. Call it
        /// more often than the limit.
        ///
        /// For flags fetched in this process, a timer on the monotonic clock retires them, so a step back of the device
        /// clock cannot extend the age. For flags loaded from the local cache, the age uses the stored request time on
        /// the device clock. A stored time after now counts as age 0. Cached flags with no valid stored time do not
        /// load.
        ///
        /// A context update completes with ``FlagsError/flagsExpired`` when its response is already over the
        /// limit, or when it fails after the limit retired the flags of the same context. A failure for another context
        /// reports its own error. A ``FlagsError/assignmentAuthorizationFailed`` or
        /// ``FlagsError/responseSigningFailed(reason:)`` failure keeps its own error. Before the
        /// first context update, the client state stays ``FlagsClientState/notReady``.
        ///
        /// `nil` or `.infinity` is no limit. A negative value or NaN is 0: the client serves no flags.
        ///
        /// Default: `nil`.
        public var expireAfter: TimeInterval?

        /// Custom server url for sending Flags exposure data.
        ///
        /// Default: `nil`.
        public var customExposureEndpoint: URL?

        /// Enables exposure logging via the dedicated exposures intake endpoint.
        ///
        /// When enabled, flag evaluation events are sent to the exposures endpoint for analytics and monitoring.
        /// When disabled, the SDK stops sending exposures to Datadog and keeps deduplicating them,
        /// so the exposure hook of the Datadog OpenFeature provider keeps receiving correct verdicts.
        ///
        /// Default: `true`.
        public var trackExposures: Bool

        /// Custom server url for sending Flags evaluation data.
        ///
        /// Default: `nil`.
        public var customEvaluationEndpoint: URL?

        /// Enables evaluation logging via the dedicated evaluations intake endpoint.
        ///
        /// When enabled, all flag evaluations are aggregated and sent to the evaluations endpoint for operational monitoring.
        ///
        /// Default: `true`.
        public var trackEvaluations: Bool

        /// The interval at which aggregated evaluation data is flushed to the server.
        ///
        /// Values are clamped to a minimum of 1 second and maximum of 60 seconds.
        ///
        /// Default: `10.0` seconds.
        public var evaluationFlushInterval: TimeInterval

        /// Enables the RUM integration.
        ///
        /// When enabled, flag evaluation events are sent to RUM for correlation with user sessions.
        ///
        /// Default: `true`.
        public var rumIntegrationEnabled: Bool

        /// Loads only the flags that match these tags or key patterns.
        ///
        /// The selection is fixed when the feature is enabled and applies to every ``FlagsClient``. Flags cached under
        /// a different selection are not loaded at startup; until the next successful fetch, a client starts without
        /// cached flags. A selection over a limit is not sent: the SDK logs an error and loads every flag. If the
        /// server ignores the selection, the full configuration loads. See ``Flags/FlagSelection`` for the matching
        /// rules, limits and fallbacks.
        ///
        /// Default: `nil` (every flag is loaded).
        public var flagSelection: FlagSelection?

        /// Creates a configuration for the Datadog Flags feature.
        ///
        /// - Parameters:
        ///   - gracefulModeEnabled: Controls error handling behavior for API misuse. Default: `true`.
        ///   - customFlagsEndpoint: Custom server URL for retrieving flag assignments. Default: `nil`.
        ///   - customFlagsHeaders: Additional HTTP headers for requests to `customFlagsEndpoint`. Default: `nil`.
        ///   - initializationTimeout: Maximum time to wait for the first evaluation context. Default: `5` seconds.
        ///   - customExposureEndpoint: Custom server URL for sending exposure data. Default: `nil`.
        ///   - trackExposures: Enables exposure logging to the exposures intake endpoint. Default: `true`.
        ///   - customEvaluationEndpoint: Custom server URL for sending evaluation data. Default: `nil`.
        ///   - trackEvaluations: Enables evaluation logging to the evaluations intake endpoint. Default: `true`.
        ///   - evaluationFlushInterval: The interval for flushing aggregated evaluation data. Default: `10.0` seconds.
        ///   - rumIntegrationEnabled: Enables the RUM integration for flag evaluations. Default: `true`.
        ///   - flagSelection: Loads only the flags that match these tags or key patterns. Default: `nil`.
        ///   - staleAfter: The age after which served flags have reason `STALE`, in seconds. Default: `nil` (no limit).
        ///   - expireAfter: The maximum age of served flags from the start of their request, in seconds. Default: `nil` (no limit).
        ///   - experimentalResponseSigning: Experimental. Optional verification on the Datadog flags endpoints. Default: off.
        public init(
            gracefulModeEnabled: Bool = true,
            customFlagsEndpoint: URL? = nil,
            customFlagsHeaders: [String: String]? = nil,
            initializationTimeout: TimeInterval? = 5,
            customExposureEndpoint: URL? = nil,
            trackExposures: Bool = true,
            customEvaluationEndpoint: URL? = nil,
            trackEvaluations: Bool = true,
            evaluationFlushInterval: TimeInterval = 10.0,
            rumIntegrationEnabled: Bool = true,
            flagSelection: FlagSelection? = nil,
            staleAfter: TimeInterval? = nil,
            expireAfter: TimeInterval? = nil,
            experimentalResponseSigning: ResponseSigningConfiguration = .init()
        ) {
            self.gracefulModeEnabled = gracefulModeEnabled
            self.customFlagsEndpoint = customFlagsEndpoint
            self.customFlagsHeaders = customFlagsHeaders
            self.initializationTimeout = initializationTimeout
            self.customExposureEndpoint = customExposureEndpoint
            self.trackExposures = trackExposures
            self.customEvaluationEndpoint = customEvaluationEndpoint
            self.trackEvaluations = trackEvaluations
            self.evaluationFlushInterval = evaluationFlushInterval
            self.rumIntegrationEnabled = rumIntegrationEnabled
            self.experimentalResponseSigning = experimentalResponseSigning
            self.flagSelection = flagSelection
            self.staleAfter = staleAfter
            self.expireAfter = expireAfter
        }

        // Kept so binaries built against earlier releases still link.
        /// Creates a configuration for the Datadog Flags feature without response signing.
        public init(
            gracefulModeEnabled: Bool,
            customFlagsEndpoint: URL?,
            customFlagsHeaders: [String: String]?,
            initializationTimeout: TimeInterval?,
            customExposureEndpoint: URL?,
            trackExposures: Bool,
            customEvaluationEndpoint: URL?,
            trackEvaluations: Bool,
            evaluationFlushInterval: TimeInterval,
            rumIntegrationEnabled: Bool,
            flagSelection: FlagSelection?,
            staleAfter: TimeInterval?,
            expireAfter: TimeInterval?
        ) {
            self.init(
                gracefulModeEnabled: gracefulModeEnabled,
                customFlagsEndpoint: customFlagsEndpoint,
                customFlagsHeaders: customFlagsHeaders,
                initializationTimeout: initializationTimeout,
                customExposureEndpoint: customExposureEndpoint,
                trackExposures: trackExposures,
                customEvaluationEndpoint: customEvaluationEndpoint,
                trackEvaluations: trackEvaluations,
                evaluationFlushInterval: evaluationFlushInterval,
                rumIntegrationEnabled: rumIntegrationEnabled,
                flagSelection: flagSelection,
                staleAfter: staleAfter,
                expireAfter: expireAfter,
                experimentalResponseSigning: .init()
            )
        }

        // Kept so binaries built against earlier releases still link.
        /// Creates a configuration for the Datadog Flags feature without age limits.
        public init(
            gracefulModeEnabled: Bool,
            customFlagsEndpoint: URL?,
            customFlagsHeaders: [String: String]?,
            initializationTimeout: TimeInterval?,
            customExposureEndpoint: URL?,
            trackExposures: Bool,
            customEvaluationEndpoint: URL?,
            trackEvaluations: Bool,
            evaluationFlushInterval: TimeInterval,
            rumIntegrationEnabled: Bool,
            flagSelection: FlagSelection?
        ) {
            self.init(
                gracefulModeEnabled: gracefulModeEnabled,
                customFlagsEndpoint: customFlagsEndpoint,
                customFlagsHeaders: customFlagsHeaders,
                initializationTimeout: initializationTimeout,
                customExposureEndpoint: customExposureEndpoint,
                trackExposures: trackExposures,
                customEvaluationEndpoint: customEvaluationEndpoint,
                trackEvaluations: trackEvaluations,
                evaluationFlushInterval: evaluationFlushInterval,
                rumIntegrationEnabled: rumIntegrationEnabled,
                flagSelection: flagSelection,
                staleAfter: nil,
                expireAfter: nil
            )
        }

        // Kept so binaries built against earlier releases still link.
        /// Creates a configuration for the Datadog Flags feature without a flag selection.
        public init(
            gracefulModeEnabled: Bool,
            customFlagsEndpoint: URL?,
            customFlagsHeaders: [String: String]?,
            initializationTimeout: TimeInterval?,
            customExposureEndpoint: URL?,
            trackExposures: Bool,
            customEvaluationEndpoint: URL?,
            trackEvaluations: Bool,
            evaluationFlushInterval: TimeInterval,
            rumIntegrationEnabled: Bool
        ) {
            self.init(
                gracefulModeEnabled: gracefulModeEnabled,
                customFlagsEndpoint: customFlagsEndpoint,
                customFlagsHeaders: customFlagsHeaders,
                initializationTimeout: initializationTimeout,
                customExposureEndpoint: customExposureEndpoint,
                trackExposures: trackExposures,
                customEvaluationEndpoint: customEvaluationEndpoint,
                trackEvaluations: trackEvaluations,
                evaluationFlushInterval: evaluationFlushInterval,
                rumIntegrationEnabled: rumIntegrationEnabled,
                flagSelection: nil
            )
        }
    }

    /// Selects the flags a client loads, by tag or by key pattern.
    ///
    /// A flag is loaded if it has any of the `tags` or its key matches any of the `keyPatterns`.
    /// Tags match exactly and are case-sensitive. Key patterns are case-sensitive and must match the whole key;
    /// only `*` is special, and it matches any run of characters, including none.
    ///
    /// Leading and trailing Unicode whitespace is trimmed from every value, empty values are dropped,
    /// and duplicates are removed. Limits apply after this: each list accepts at most 31 values after dedupe,
    /// and each tag and key pattern is at most 200 UTF-8 bytes after trimming. A selection over a limit is not sent;
    /// the SDK logs an error and loads the full configuration.
    ///
    /// The server may ignore a very large selection (`too_many_values`). In that case the full configuration loads
    /// and the SDK logs an error with the reason. The reason is reported only if it is one the server sends:
    /// `malformed_selection`, `too_many_values`, `invalid_key_pattern`, `invalid_tag` or `tag_load_failed`.
    /// Any other value, for example from a proxy behind `customFlagsEndpoint`, is reported as `unknown`.
    /// Older servers, or servers with selection disabled, may return the full configuration without a warning.
    ///
    /// When the server applies the selection, flags outside it are not loaded, and evaluating one returns the default value
    /// with ``FlagEvaluationError/flagNotFound``.
    public struct FlagSelection: Sendable {
        /// Tags to select. A flag is selected if it has any of these tags.
        public var tags: [String]

        /// Whole-key patterns to select, where `*` matches any run of characters.
        public var keyPatterns: [String]

        /// Creates a flag selection.
        ///
        /// - Parameters:
        ///   - tags: Tags to select. Default: `[]`.
        ///   - keyPatterns: Whole-key patterns to select, where `*` matches any run of characters. Default: `[]`.
        public init(
            tags: [String] = [],
            keyPatterns: [String] = []
        ) {
            self.tags = tags
            self.keyPatterns = keyPatterns
        }
    }

    /// Enables the Datadog Flags feature in your application.
    ///
    /// Call this method after initializing the Datadog SDK to enable feature flag evaluation.
    /// This method must be called before creating any `FlagsClient` instances.
    ///
    /// ```swift
    /// import DatadogCore
    /// import DatadogFlags
    ///
    /// // Initialize Datadog SDK
    /// Datadog.initialize(
    ///     with: Datadog.Configuration(
    ///         clientToken: "<client_token>",
    ///         env: "<environment>"
    ///     ),
    ///     trackingConsent: .granted
    /// )
    ///
    /// // Enable Flags feature
    /// Flags.enable()
    /// ```
    ///
    /// - Parameters:
    ///   - configuration: Configuration options for the Flags feature. Defaults to standard configuration.
    ///   - core: The Datadog SDK core instance. Defaults to the global shared instance.
    public static func enable(
        with configuration: Flags.Configuration = .init(),
        in core: DatadogCoreProtocol = CoreRegistry.default
    ) {
        do {
            // To ensure the correct registration order between Core and Features,
            // the entire initialization flow is synchronized on the main thread.
            try runOnMainThreadSync {
                try enableOrThrow(with: configuration, in: core)
            }
        } catch let error {
            consolePrint("\(error)", .error)
        }
    }

    internal static func enableOrThrow(
        with configuration: Flags.Configuration,
        in core: DatadogCoreProtocol,
        flagAssignmentsFetcher: (any FlagAssignmentsFetching)? = nil
    ) throws {
        guard !(core is NOPDatadogCore) else {
            throw ProgrammerError(
                description: "Datadog SDK must be initialized before calling `Flags.enable(with:)`."
            )
        }

        if configuration.trackEvaluations {
            let evaluationFeature = FlagsEvaluationFeature(
                customIntakeURL: configuration.customEvaluationEndpoint,
                telemetry: core.telemetry
            )
            try core.register(feature: evaluationFeature)
        }

        let featureScope = core.scope(for: FlagsFeature.self) // safe to obtain scope before feature registration; scope is lazily evaluated
        let feature = FlagsFeature(
            configuration: configuration,
            featureScope: featureScope,
            core: core,
            flagAssignmentsFetcher: flagAssignmentsFetcher
        )
        try core.register(feature: feature)
    }
}
