/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation

/// An error that can occur during Flags SDK operations.
public enum FlagsError: Error {
    /// A network error occurred while communicating with the flags service.
    ///
    /// The associated value contains the underlying network error.
    ///
    /// - Parameter Error: The underlying network error that occurred.
    case networkError(Error)

    /// The flags service returned an invalid or unexpected response.
    ///
    /// This may indicate a service error or an incompatible API version.
    /// With experimentation opt-out enabled, this also reports a response that does not
    /// acknowledge the requested opt-out policy, or a superseded context request whose
    /// context and policy have no readable assignments.
    case invalidResponse

    /// The flags client was not properly initialized.
    ///
    /// This error occurs when attempting to use a client that has been deallocated
    /// or hasn't completed initialization.
    case clientNotInitialized

    /// The flags configuration is invalid.
    ///
    /// This may occur if required configuration parameters are missing or malformed.
    case invalidConfiguration

    /// The evaluation context is invalid.
    /// For example, experimentation opt-out is enabled and `dd_experimentation_opt_out_at`
    /// is not a string in the supported RFC3339 subset.
    /// The client sends no assignment request, and evaluations return application defaults.
    case invalidContext

    /// The first evaluation context did not become ready before the configured initialization timeout.
    case initializationTimedOut

    /// The flags service rejected subject authorization for the assignment download.
    ///
    /// This is returned only for an HTTP 401 response containing the JSON:API error code
    /// `ASSIGNMENT_AUTHORIZATION_FAILED`. The assignment token and response body are never exposed.
    case assignmentAuthorizationFailed

    /// The flags reached ``Flags/Configuration/expireAfter`` from the start of their request, so the client does not serve them.
    ///
    /// A context update completes with this error when its response is already over the limit (for example, when
    /// `expireAfter` is 0), or when it fails after the limit retired the flags. Evaluations return defaults until a
    /// new response arrives.
    case flagsExpired
}

extension FlagsError {
    /// The error of a response signing failure. Response signing is internal in this SDK version and has no public
    /// error case, so the reason is the underlying error of `networkError`.
    static func responseSigningFailed(_ reason: FlagsSigningError) -> FlagsError {
        .networkError(reason)
    }
}
