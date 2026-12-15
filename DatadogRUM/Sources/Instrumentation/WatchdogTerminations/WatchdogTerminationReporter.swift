/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-2020 Datadog, Inc.
 */

import Foundation
import DatadogInternal

/// Reports Watchdog Termination events to Datadog.
internal protocol WatchdogTerminationReporting {
    /// Sends the Watchdog Termination event to Datadog.
    func send(date: Date?, state: AppStateInfo, viewEvent: RUMViewEvent)
}

/// Default implementation of `WatchdogTerminationReporting`.
internal final class WatchdogTerminationReporter: WatchdogTerminationReporting {
    enum Constants {
        /// The standardized `error.message` for RUM errors describing a Watchdog Termination.
        static let errorMessage = "The operating system watchdog terminated the application."
        /// The standardized `error.type` for RUM errors describing a Watchdog Termination.
        static let errorType = "WatchdogTermination"
        /// The standardized `error.stack` when stack trace is not available for Watchdog Termination.
        static let stackNotAvailableErrorMessage = "Stack trace is not available for Watchdog Termination."
    }

    /// RUM feature scope.
    private let featureScope: FeatureScope

    private let dateProvider: DateProvider
    private let uuidGenerator: RUMUUIDGenerator
    /// Applies the error event mapper to the Watchdog Termination error.
    private let eventsMapper: RUMEventsMapper
    private let sanitizer = RUMEventSanitizer()

    init(
        featureScope: FeatureScope,
        dateProvider: DateProvider,
        uuidGenerator: RUMUUIDGenerator,
        eventsMapper: RUMEventsMapper
    ) {
        self.featureScope = featureScope
        self.dateProvider = dateProvider
        self.uuidGenerator = uuidGenerator
        self.eventsMapper = eventsMapper
    }

    /// Sends the Watchdog Termination event to Datadog.
    func send(date: Date?, state: AppStateInfo, viewEvent: RUMViewEvent) {
        guard state.trackingConsent == .granted else { // consider the user consent from previous session
            featureScope.set(context: { WatchdogTerminationContext.notDetected })
            DD.logger.debug("Skipped sending Watchdog Termination as it was recorded with \(state.trackingConsent) consent")
            return
        }

        let errorDate = date ?? Date(timeIntervalSinceReferenceDate: TimeInterval(viewEvent.date))

        DD.logger.debug("Sending Watchdog Termination event")
        featureScope.eventWriteContext(bypassConsent: true) { [dateProvider] context, writer in
            let realDateNow = dateProvider.now.addingTimeInterval(context.serverTimeOffset)

            let builder = FatalErrorBuilder(
                context: context,
                error: .watchdogTermination,
                errorUUID: self.uuidGenerator.generateUnique(),
                errorDate: errorDate,
                errorType: Constants.errorType,
                errorMessage: Constants.errorMessage,
                errorStack: Constants.stackNotAvailableErrorMessage,
                errorThreads: nil,
                errorBinaryImages: nil,
                errorWasTruncated: nil,
                errorMeta: nil,
                additionalAttributes: nil
            )
            let rumError = builder.createRUMError(with: viewEvent)
            let error: RUMErrorEvent
            if let mappedError = self.eventsMapper.map(event: rumError) {
                error = self.sanitizer.sanitize(event: mappedError)
            } else {
                DD.logger.warn("errorEventMapper returned 'nil' for a Watchdog Termination. Discarding Watchdog Terminations is not supported. The unmodified event will be sent.")
                error = self.sanitizer.sanitize(event: rumError)
            }

            let (errorStart, didOverflow) = error.date.multipliedReportingOverflow(by: 1_000_000)
            if let errorID = error.error.id, !didOverflow {
                self.featureScope.set(context: {
                    WatchdogTerminationContext.detected(
                        error: DurationEvent(
                            id: errorID,
                            type: .error,
                            start: errorStart,
                            duration: 0
                        ),
                        applicationID: error.application.id,
                        sessionID: error.session.id,
                        processLaunchDate: Date(timeIntervalSince1970: state.appLaunchTime)
                    )
                })
            } else {
                self.featureScope.set(context: { WatchdogTerminationContext.notDetected })
            }

            if realDateNow.timeIntervalSince(errorDate) < FatalErrorBuilder.Constants.viewEventAvailabilityThreshold {
                DD.logger.debug("Sending Watchdog Termination as RUM error with issuing RUM view update")
                // It is still OK to send RUM view to previous RUM session.
                writer.write(value: error)
                // `viewEventMapper` is not applied again, because the saved view was already mapped when it was built.
                writer.write(value: self.sanitizer.sanitize(event: builder.updateRUMViewWithError(viewEvent)))
            } else {
                // We know it is too late for sending RUM view to previous RUM session as it is now stale on backend.
                // To avoid inconsistency, we only send the RUM error.
                DD.logger.debug("Sending Watchdog Termination as RUM error without updating RUM view")
                writer.write(value: error)
            }
        }
    }
}
