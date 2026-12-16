/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import DatadogInternal

internal final class FatalAppHangsHandler {
    /// RUM feature scope.
    private let featureScope: FeatureScope
    /// RUM context for fatal App Hangs monitoring.
    private let fatalErrorContext: FatalErrorContextNotifying
    /// An ID of the current process.
    private let processID: UUID
    /// Device date provider.
    private let dateProvider: DateProvider
    private let uuidGenerator: RUMUUIDGenerator
    /// Applies the view and error event mappers to the fatal App Hang events.
    private let eventsMapper: RUMEventsMapper
    private let sanitizer = RUMEventSanitizer()
    /// The App Hang saved in the data store while the main thread hangs.
    /// It is only accessed on the context queue.
    private var pendingHang: FatalAppHang?

    init(
        featureScope: FeatureScope,
        fatalErrorContext: FatalErrorContextNotifying,
        processID: UUID,
        dateProvider: DateProvider,
        uuidGenerator: RUMUUIDGenerator,
        eventsMapper: RUMEventsMapper
    ) {
        self.featureScope = featureScope
        self.fatalErrorContext = fatalErrorContext
        self.processID = processID
        self.dateProvider = dateProvider
        self.uuidGenerator = uuidGenerator
        self.eventsMapper = eventsMapper
    }

    func startHang(hang: AppHang) {
        guard let lastRUMView = fatalErrorContext.view else {
            DD.logger.debug("App Hang is being detected, but won't be considered fatal as there is no active RUM view")
            return // TODO: RUM-3840 Track fatal App Hangs if there is no active RUM view
        }

        featureScope.rumDataStoreContext { [weak self, processID] context, dataStore in
            guard let self = self else {
                return
            }
            // `update(view:)` skips view updates that reach the context queue before this block,
            // so the view is read again here in case it was updated since the hang started.
            let latestRUMView = self.fatalErrorContext.view.flatMap { Self.isLaterUpdate($0, of: lastRUMView) ? $0 : nil }
            let fatalHang = FatalAppHang(
                processID: processID,
                hang: hang,
                serverTimeOffset: context.serverTimeOffset,
                lastRUMView: latestRUMView ?? lastRUMView,
                trackingConsent: context.trackingConsent,
                appLaunchDate: context.launchInfo.processLaunchDate
            )
            self.pendingHang = fatalHang
            dataStore.setValue(fatalHang, forKey: .fatalAppHangKey)
            dataStore.removeValue(forKey: .fatalAppHangViewKey)
        }
    }

    /// Updates the pending App Hang with the latest state of its view.
    ///
    /// Commands processed off the main thread keep updating the view while the main thread hangs, which increases
    /// its document version. Saving the latest view lets the next process build the view update from the last version
    /// that was sent, so intake doesn't discard it as outdated. The view is saved under its own key, so the backtrace
    /// of the hang is not written again on each update.
    ///
    /// - Parameter view: The active view, as sent to the fatal error context.
    func update(view: RUMViewEvent) {
        featureScope.rumDataStoreContext { [weak self] context, dataStore in // on context queue to avoid race condition with `startHang(hang:)`
            guard let self = self,
                  var fatalHang = self.pendingHang,
                  // Don't save view updates once the consent is no longer granted. The consent is checked when the update
                  // is processed, not when it was built. An update built while consent was revoked holds the same view state
                  // as the next update sent after consent is granted again, so it doesn't report more data.
                  context.trackingConsent == .granted,
                  Self.isLaterUpdate(view, of: fatalHang.lastRUMView) else {
                return
            }
            fatalHang.lastRUMView = view
            self.pendingHang = fatalHang
            dataStore.setValue(view, forKey: .fatalAppHangViewKey)
        }
    }

    func cancelHang() {
        featureScope.rumDataStoreContext { [weak self] _, dataStore in // on context queue to avoid race condition with `startHang(hang:)`
            self?.pendingHang = nil
            dataStore.removeValue(forKey: .fatalAppHangKey)
            dataStore.removeValue(forKey: .fatalAppHangViewKey)
        }
    }

    func endHang() {
        featureScope.rumDataStoreContext { [weak self] _, dataStore in // on context queue to avoid race condition with `startHang(hang:)`
            self?.pendingHang = nil
            dataStore.removeValue(forKey: .fatalAppHangKey)
            dataStore.removeValue(forKey: .fatalAppHangViewKey)
        }
    }

    func reportFatalAppHangIfFound() {
        // Data store callbacks are called in order, so the latest view is read before the pending app hang.
        let latestView = LatestRUMView()
        featureScope.rumDataStore.value(forKey: .fatalAppHangViewKey) { (view: RUMViewEvent?) in
            latestView.value = view
        }

        // Report pending app hang
        featureScope.rumDataStore.value(forKey: .fatalAppHangKey) { [weak self] (fatalHang: FatalAppHang?) in
            guard var fatalHang = fatalHang else {
                DD.logger.debug("No pending App Hang found")
                return // previous process didn't end up with a hang
            }
            guard fatalHang.processID != self?.processID else {
                return // skip as possible false-positive
            }
            if let view = latestView.value, Self.isLaterUpdate(view, of: fatalHang.lastRUMView) {
                fatalHang.lastRUMView = view
            }
            self?.send(fatalHang: fatalHang)
        }

        // Remove pending app hang
        featureScope.rumDataStore.removeValue(forKey: .fatalAppHangKey)
        featureScope.rumDataStore.removeValue(forKey: .fatalAppHangViewKey)
    }

    /// Returns `true` if `view` is a later update of the same view as `pendingView`.
    ///
    /// Updates sent after the view becomes inactive aren't received, because `RUMViewScope` only updates the fatal error
    /// context for the active view. If the view is stopped during the hang (only possible off the main thread), the saved
    /// view can still be older than the last uploaded one. Crash Reporting has the same limitation.
    private static func isLaterUpdate(_ view: RUMViewEvent, of pendingView: RUMViewEvent) -> Bool {
        return view.view.id == pendingView.view.id && view.dd.documentVersion > pendingView.dd.documentVersion
    }

    private func send(fatalHang: FatalAppHang) {
        guard fatalHang.trackingConsent == .granted else { // consider the user consent from previous session
            DD.logger.debug("Skipped sending fatal App Hang as it was recorded with \(fatalHang.trackingConsent) consent")
            return
        }

        featureScope.eventWriteContext(bypassConsent: true) { [dateProvider] context, writer in // bypass the current consent
            // Below we only consider the "happy path" scenario, when fatal App Hang has occurred within an active RUM session
            // with an existing active view and the app was restarted in less than `viewEventAvailabilityThreshold` after
            // termination. This is only subset of logic implemented for RUM crashes in `RUM.CrashReportReceiver`.
            //
            // Remaining edge cases include:
            // - sending fatal App Hang if there was no active view in previous RUM session (vs BET enabled or not)
            // - sending fatal App Hang before RUM session has started (vs "in foreground" or "in background" vs BET enabled or not)
            //
            // There is an oportunity for covering these cases through massive code reuse between fatal hangs and crashes through `FatalErrorBuilder`.
            // TODO: RUM-3840 Track fatal App Hangs if there is no active RUM view

            let realErrorDate = fatalHang.hang.startDate.addingTimeInterval(fatalHang.serverTimeOffset)
            let realDateNow = dateProvider.now.addingTimeInterval(context.serverTimeOffset)
            let timeSinceAppStart = fatalHang.appLaunchDate.map { realErrorDate.timeIntervalSince($0) }

            let builder = FatalErrorBuilder(
                context: context,
                error: .hang,
                errorUUID: self.uuidGenerator.generateUnique(),
                errorDate: realErrorDate,
                errorType: AppHangsMonitor.Constants.appHangErrorType,
                errorMessage: AppHangsMonitor.Constants.appHangErrorMessage,
                errorStack: fatalHang.hang.backtraceResult.stack,
                errorThreads: fatalHang.hang.backtraceResult.threads?.toRUMDataFormat,
                errorBinaryImages: fatalHang.hang.backtraceResult.binaryImages?.toRUMDataFormat,
                errorWasTruncated: fatalHang.hang.backtraceResult.wasTruncated,
                errorMeta: nil,
                additionalAttributes: nil,
                timeSinceAppStart: timeSinceAppStart
            )
            let rumError = builder.createRUMError(with: fatalHang.lastRUMView)
            let error: RUMErrorEvent
            if let mappedError = self.eventsMapper.map(event: rumError) {
                error = self.sanitizer.sanitize(event: mappedError)
            } else {
                DD.logger.warn("errorEventMapper returned 'nil' for a fatal App Hang. Discarding fatal App Hangs is not supported. The unmodified event will be sent.")
                error = self.sanitizer.sanitize(event: rumError)
            }

            if realDateNow.timeIntervalSince(realErrorDate) < FatalErrorBuilder.Constants.viewEventAvailabilityThreshold {
                DD.logger.debug("Sending fatal App hang as RUM error with issuing RUM view update")
                // It is still OK to send RUM view to previous RUM session.
                writer.write(value: error)
                // `viewEventMapper` is not applied again, because the saved view was already mapped when it was built.
                writer.write(value: self.sanitizer.sanitize(event: builder.updateRUMViewWithError(fatalHang.lastRUMView)))
            } else {
                // We know it is too late for sending RUM view to previous RUM session as it is now stale on backend.
                // To avoid inconsistency, we only send the RUM error.
                DD.logger.debug("Sending fatal App hang as RUM error without updating RUM view")
                writer.write(value: error)
            }
        }
    }
}

/// Holds the latest view of the pending App Hang between two data store reads.
private final class LatestRUMView {
    var value: RUMViewEvent?
}
