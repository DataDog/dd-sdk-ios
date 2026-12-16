/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import DatadogFlags
import DatadogLogs

/// Feature Flags setup for the Example app.
///
/// Set `DD_FLAG_KEY` in the scheme's environment variables to enable Flags and log the evaluation of that flag.
internal final class ExampleFlags {
    private var client: (any FlagsClientProtocol)?

    func start(logger: LoggerProtocol) {
        guard let flagKey = ExampleFlags.readFlagKey() else {
            return
        }

        Flags.enable()
        let client = FlagsClient.create()
        self.client = client
        // App-lifetime registration; weak actor-owned capture avoids retaining this object.
        client.onFirstFlags { [weak self] event in
            Task { @MainActor in
                guard let client = self?.client else { return }
                logger.info("First flag keys: \(event.flagsChanged)")
                let details = client.getBooleanDetails(key: flagKey, defaultValue: false)
                logger.info("Flag \(flagKey): \(details.value), reason: \(details.reason ?? "unavailable"), error: \(String(describing: details.error))")
            }
        }
        client.setEvaluationContext(FlagsEvaluationContext(targetingKey: "abcd-1234"))
    }

    private static func readFlagKey() -> String? {
        let key = ProcessInfo.processInfo.environment["DD_FLAG_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        return key?.isEmpty == false ? key : nil
    }
}
