/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation

/// Represents the current state of a ``FlagsClient``.
///
/// The state transitions follow this lifecycle:
/// - Initial: ``notReady``
/// - On `setEvaluationContext()`: ``notReady`` → ``reconciling`` → ``ready`` / ``stale`` / ``error``
/// - On context change: ``ready`` or ``stale`` → ``reconciling`` → ``ready`` / ``stale`` / ``error``
/// - On `reset()`: any → ``notReady``
public enum FlagsClientState: Sendable {
    /// The client has not been initialized.
    ///
    /// This state occurs before `setEvaluationContext()` is called or after `reset()`.
    case notReady

    /// The client has successfully loaded flags and they are available for evaluation.
    case ready

    /// The client is currently fetching flags for a context change.
    /// Previously cached flags, if any, may still be available for evaluation during this state.
    case reconciling

    /// Flags are still available for evaluation, but they may be outdated.
    ///
    /// The client enters this state when a network request to fetch flags fails and cached flags are still available,
    /// when a response arrives past ``Flags/Configuration/staleAfter``, or when the served flags reach
    /// ``Flags/Configuration/staleAfter``. Past ``Flags/Configuration/staleAfter``, evaluations report reason `STALE`.
    case stale

    /// An unrecoverable error occurred and no flags are available for evaluation.
    case error
}
