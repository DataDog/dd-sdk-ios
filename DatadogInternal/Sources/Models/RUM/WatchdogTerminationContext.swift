/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation

/// The previous-process termination check, retained for features enabled after RUM.
public enum WatchdogTerminationContext: AdditionalContext {
    public static let key = "watchdog-termination"

    /// Watchdog tracking is enabled and no reportable termination was found.
    case notDetected

    /// A termination reported with the previous run's granted consent.
    case detected(error: DurationEvent, applicationID: String, sessionID: String, processLaunchDate: Date)
}
