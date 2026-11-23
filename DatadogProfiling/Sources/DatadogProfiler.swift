/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
@preconcurrency import DatadogInternal

#if !os(watchOS) && !os(macOS)

// Keep this implementation-only. Otherwise, Swift 6 records DatadogMachProfiler as a
// transitive module dependency, but it is not distributed as an XCFramework.
@_implementationOnly import DatadogMachProfiler

internal final class DatadogProfiler: ProfileSnapshotProvider, @unchecked Sendable {
    enum Constants {
        /// Default profile duration during continuous profiling.
        static let maxProfileDuration = ProfilingScheduler.Constants.profilingInterval
        /// Minimum profile duration during continuous profiling.
        static let minProfileDuration: TimeInterval = 5 // 5 seconds profiles
        /// Maximum time to keep profiling alive while waiting for RUM events.
        static let cutOffTime: TimeInterval = 60 // 1 minute cutoff
    }

    static let defaultQueue = DispatchQueue(
        label: "com.datadoghq.datadog-profiler",
        qos: .utility
    )

    /// The queue used to synchronize the profiling data and the writes.
    private let queue: DispatchQueue
    private let profilingSamplerProvider: ProfilingSamplerProvider
    private let quotaChecker: ProfilingQuotaChecking
    private let profilingConditions: ProfilingConditions
    private let profilingInterval: TimeInterval
    private let minProfileDuration: TimeInterval
    private let writer: ProfileWriter
    private let scheduler: ProfilingScheduler
    private var isCaptureScheduled = false
    private var captureScheduleStart = DispatchTime.now()
    private var captureDeadline: DispatchWorkItem?

    let featureScope: FeatureScope
    let telemetryController: ProfilingTelemetryController
    let dateProvider: DateProvider

    private var lastProfilingContext: ProfilingContext?

    @ReadWriteLock
    private(set) var attributes: [String: AttributeValue] = [:]
    /// Whether TTID has been received.
    @ReadWriteLock
    private var hasReceivedAppLaunchVital = false
    /// Whether TTID has reached the profiler queue.
    private var hasProcessedAppLaunchVital = false
    // Interval between device and server time.
    @ReadWriteLock
    private(set) var currentServerTimeOffset: TimeInterval = .zero
    // Ongoing RUM Operations to attach to profiles.
    private var currentRUMVitals: [String: Vital] = [:]
    // App hangs to attach to profiles.
    private var hangs: [DurationEvent] = []
    // Long tasks to attach to profiles.
    private var longTasks: [DurationEvent] = []
    /// Start of the current native profile cycle.
    private var profileStartDate: Date
    private var hasConditionsToProfile = true
    /// Whether this profiler instance may collect RUM-linked profiling data.
    /// Consent remains fail-open while `.pending`; only `.notGranted` disables collection.
    private var isTrackingConsentAllowed = true
    private var previousAppState: AppState?
    /// Current RUM session.
    private var currentRUMSessionID: String?
    private var currentRUMContext: RUMCoreContext?
    // Current profiling mode
    private(set) var operation: ProfilingOperation
    /// Allows continuous profiling to temporarily run while waiting for the first
    /// RUM-linked sampling decision. The grace is consumed when a definitive decision
    /// arrives, on the first timer cycle, or when the app backgrounds before a decision
    /// is received.
    private var isContinuousProfilingGraceAvailable: Bool
    /// Tracks profiler stops caused by quota rejection so a later session quota reset can
    /// restart profiling without waiting for an unrelated app-state or condition change.
    private var isStoppedByQuota = false

    init(
        core: DatadogCoreProtocol,
        profilingSamplerProvider: ProfilingSamplerProvider,
        quotaChecker: ProfilingQuotaChecking,
        writer: ProfileWriter,
        scheduler: ProfilingScheduler,
        queue: DispatchQueue = DatadogProfiler.defaultQueue,
        telemetryController: ProfilingTelemetryController = .init(),
        profilingConditions: ProfilingConditions = .init(),
        profilingInterval: TimeInterval = Constants.maxProfileDuration,
        minProfileDuration: TimeInterval = Constants.minProfileDuration,
        dateProvider: DateProvider = SystemDateProvider()
    ) {
        self.featureScope = core.scope(for: ProfilerFeature.self)
        self.queue = queue
        self.profilingSamplerProvider = profilingSamplerProvider
        self.quotaChecker = quotaChecker
        self.telemetryController = telemetryController
        self.profilingConditions = profilingConditions
        self.writer = writer
        self.scheduler = scheduler
        self.profilingInterval = profilingInterval
        self.minProfileDuration = minProfileDuration
        self.dateProvider = dateProvider
        self.profileStartDate = dateProvider.now
        self.operation = profilingSamplerProvider.isContinuousProfilingConfigured ? .continuousProfiling : .appLaunch
        self.isContinuousProfilingGraceAvailable = profilingSamplerProvider.isContinuousProfilingConfigured
            && profilingSamplerProvider.continuousProfilingSampled == nil

        quotaChecker.onQuotaResultUpdate = { [weak self] result in
            self?.handle(quotaResult: result)
        }

        if profilingSamplerProvider.isContinuousProfilingConfigured {
            startScheduling()
        }

        dd_profiler_set_allocation_failure_callback(Unmanaged.passUnretained(self).toOpaque()) { [weak self] in
            queue.async(execute: DispatchWorkItem {
                self?.stopAfterAllocationFailure()
            })
        }
    }

    deinit {
        dd_profiler_set_allocation_failure_callback(Unmanaged.passUnretained(self).toOpaque(), nil)
        stopTimer()
        dd_profiler_stop()
        discardCurrentProfile()
        stopScheduling()
    }
}

// MARK: - FeatureMessageReceiver

extension DatadogProfiler: FeatureMessageReceiver {
    func receive(message: FeatureMessage, from core: DatadogCoreProtocol) -> Bool {
        switch message {
        case .context(let context):
            handle(context: context)
            return false
        case .payload(let message):
            switch message {
            case let message as TTIDMessage:
                handleAppLaunch(message: message)
                return true
            case let message as OperationMessage:
                handleOperation(message: message)
                // Every OperationMessage is consumed by the active profiler after app launch vital.
                return hasReceivedAppLaunchVital
            case let message as AppHangMessage:
                handleAppHang(message: message)
                return true
            case let message as LongTaskMessage:
                handleLongTask(message: message)
                return true
            default:
                return false
            }
        default:
            return false
        }
    }
}

// MARK: - Scheduling

extension DatadogProfiler {
    /// Captures the CPU window for composition with the other periodic profiles.
    func captureSnapshot(scheduledFor time: DispatchTime, completion: @escaping @Sendable (ProfileSnapshot?) -> Void) {
        queue.async { [weak self] in
            guard let self,
                  lastProfilingContext?.status != .error(reason: .memoryAllocationFailed),
                  isCaptureScheduled,
                  !isCustomProfiling,
                  time >= captureScheduleStart else {
                completion(nil)
                return
            }
            isContinuousProfilingGraceAvailable = false
            let canProfile = shouldKeepProfilerRunning()
            // An early shared tick must preserve an eligible recording window and its RUM events.
            let elapsed = Double(DispatchTime.now().uptimeNanoseconds - captureScheduleStart.uptimeNanoseconds) / 1_000_000_000
            guard !canProfile || elapsed >= minProfileDuration else {
                completion(nil)
                return
            }
            captureDeadline?.cancel()
            captureDeadline = nil
            var snapshot: ProfileSnapshot?
            updateProfilerState(canProfile: canProfile, shouldSendProfile: true) {
                snapshot = $0
            }
            completion(snapshot)
        }
    }

    /// Closes an independently scheduled CPU window.
    func captureWindow(scheduledFor deadline: DispatchTime) {
        enqueue { [weak self] in
            guard let self, isCaptureScheduled, deadline >= captureScheduleStart else {
                return
            }
            captureDeadline?.cancel()
            captureDeadline = nil
            if isCustomProfiling {
                // Ongoing operations may arm the next CPU-specific deadline.
                isCaptureScheduled = false
            }
            updateProfilerAndSendProfile()
        }
    }
}

private extension DatadogProfiler {
    func scheduleDeadline(after interval: TimeInterval) {
        captureDeadline?.cancel()
        captureDeadline = nil
        guard interval.isFinite else {
            return
        }
        let deadline = DispatchTime.now() + max(0, interval)
        let work = DispatchWorkItem { [weak self] in
            self?.captureWindow(scheduledFor: deadline)
        }
        captureDeadline = work
        queue.asyncAfter(deadline: deadline, execute: work)
    }

    func startScheduling() {
        guard !isCaptureScheduled else {
            return
        }
        isCaptureScheduled = true
        captureScheduleStart = .now()
        if isCustomProfiling {
            scheduleDeadline(after: profilingInterval)
        } else {
            scheduler.startPeriodic(for: self)
        }
    }

    func scheduleCustomProfileDeadline() {
        captureScheduleStart = .now()
        let elapsed = dateProvider.now.timeIntervalSince(profileStartDate)
        scheduleDeadline(after: max(0, profilingInterval - elapsed))
    }

    func stopScheduling() {
        isCaptureScheduled = false
        captureDeadline?.cancel()
        captureDeadline = nil
        scheduler.stopPeriodic(for: self)
    }

    func scheduleCapture(after interval: TimeInterval) {
        guard isCaptureScheduled else {
            return
        }
        captureScheduleStart = .now()
        let delay = dateProvider.now.addingTimeInterval(interval).timeIntervalSinceNow
        scheduler.stopPeriodic(for: self)
        scheduleDeadline(after: max(0, delay))
    }
}

// MARK: - Handle Messages and context

private extension DatadogProfiler {
    func handle(context: DatadogContext) {
        telemetryController.register(context: context)
        currentServerTimeOffset = context.serverTimeOffset
        dd_profiler_set_server_time_offset_ns(context.serverTimeOffset.dd.toInt64Nanoseconds)

        enqueue { [weak self] in
            guard let self else {
                return
            }

            currentRUMContext = context.additionalContext(ofType: RUMCoreContext.self)
            var didChangeRUMSession = false
            if let sessionID = context.additionalContext(ofType: RUMCoreContext.self)?.sessionID,
               sessionID != currentRUMSessionID {
                currentRUMSessionID = sessionID
                didChangeRUMSession = true
                telemetryController.resetContinuousCycleIndex()
            }

            let wasTrackingConsentAllowed = isTrackingConsentAllowed
            isTrackingConsentAllowed = context.trackingConsent != .notGranted
            if !isTrackingConsentAllowed {
                cleanUpState(preservingOngoingOperations: false)
                updateProfilerState(canProfile: false)
                return
            }

            if context.additionalContext(ofType: RUMCoreContext.self)?.sessionSampler.isSampled == false {
                isContinuousProfilingGraceAvailable = false
                cleanUpState(preservingOngoingOperations: false)
                updateProfilerState(canProfile: false)
                return
            }

            let previousConditions = hasConditionsToProfile
            hasConditionsToProfile = profilingConditions.canProfileApplication(with: context)
            let currentAppState = context.applicationStateHistory.currentState
            defer { previousAppState = currentAppState }

            switch profilingSamplerProvider.continuousProfilingSampled {
            case true?:
                if operation != .continuousProfiling {
                    operation = .continuousProfiling
                    if isCaptureScheduled {
                        // Keep the current window's maximum duration while joining the shared phase.
                        scheduler.startPeriodic(for: self)
                    }
                }
            case false?:
                if operation != .customProfiling {
                    operation = .customProfiling
                    if isCaptureScheduled {
                        // Sampling changes do not extend the current native window or the TTID wait.
                        scheduler.stopPeriodic(for: self)
                        scheduleCustomProfileDeadline()
                    }
                }

                if currentRUMVitals.isEmpty == false, shouldHarvestAppLaunchProfileOnTTID {
                    stopAndWriteAppLaunchProfile()
                    return
                }

                if isContinuousProfilingGraceAvailable {
                    // The profiler was running optimistically while waiting for the RUM
                    // sampling decision. If that decision samples out continuous profiling,
                    // stop the optimistic profiler unless app-launch profiling still needs
                    // the native profiler to harvest TTID.
                    isContinuousProfilingGraceAvailable = false
                    let canProfile = shouldKeepProfilerRunning()
                    if canProfile || !shouldWaitForAppLaunchVital {
                        updateProfilerState(canProfile: canProfile)
                    }
                    return
                }
            case .none: break
            }

            if currentAppState == .background {
                // Updates the profiler state if the app was or is about to have foreground time
                guard context.applicationStateHistory
                    .containsState(during: context.launchInfo.processLaunchDate...dateProvider.now, where: { $0 == .active }) else {
                    return
                }

                if profilingSamplerProvider.continuousProfilingSampled == nil {
                    isContinuousProfilingGraceAvailable = false
                }

                updateProfilerState(canProfile: shouldKeepProfilerRunning(), shouldSendProfile: true)
            }
            // If the conditions are the same, ignore the update profiler state
            else if didChangeRUMSession
                        || currentAppState != previousAppState
                        || hasConditionsToProfile != previousConditions
                        || isTrackingConsentAllowed != wasTrackingConsentAllowed {
                switch ProfilingContext.Status.current {
                case .running, .stopped, .unknown:
                    updateProfilerState(canProfile: shouldKeepProfilerRunning())
                default:
                    break
                }
            }
        }
    }

    func handleOperation(message: OperationMessage) {
        enqueue { [weak self] in
            guard let self, isTrackingConsentAllowed, !quotaChecker.isRejectedByQuota else {
                return
            }
            attributes = message.attributes

            // Capture vitals like TTFD that are not operation steps.
            if message.operation.stepType == nil {
                currentRUMVitals[message.operation.key] = message.operation
            } else if message.operation.stepType == .start {
                currentRUMVitals[message.operation.key] = message.operation
                updateProfilerState(canProfile: shouldKeepProfilerRunning())
            } else if message.operation.stepType == .end {
                if var startVital = currentRUMVitals[message.operation.key] {
                    // Add duration to vital to help Profiling backend label correctly the samples of this vital
                    let duration = message.operation.date.timeIntervalSince(startVital.date)
                    startVital.duration = duration.dd.toInt64Nanoseconds
                    currentRUMVitals[message.operation.key] = startVital

                    if currentRUMVitals.hasCompletedAllOperations(),
                       isCustomProfiling,
                       hasProcessedAppLaunchVital || !shouldWaitForAppLaunchVital {
                        let customProfilingDuration = dateProvider.now.timeIntervalSince(profileStartDate)
                        let fireInterval = customProfilingDuration < minProfileDuration ? minProfileDuration - customProfilingDuration : 0
                        scheduleCapture(after: fireInterval)
                    }
                }
            }
        }
    }

    func handleAppHang(message: AppHangMessage) {
        enqueue { [weak self] in
            guard let self, isTrackingConsentAllowed, !quotaChecker.isRejectedByQuota else {
                return
            }
            attributes = message.attributes
            hangs.append(message.hang)
        }
    }

    func handleLongTask(message: LongTaskMessage) {
        enqueue { [weak self] in
            guard let self, isTrackingConsentAllowed, !quotaChecker.isRejectedByQuota else {
                return
            }
            attributes = message.attributes
            longTasks.append(message.longTask)
        }
    }

    func updateProfilerAndSendProfile() {
        isContinuousProfilingGraceAvailable = false
        updateProfilerState(canProfile: shouldKeepProfilerRunning(), shouldSendProfile: true)
    }

    /// Updates the native profiler lifecycle.
    /// `canProfile` must already account for tracking consent, quota, and runtime conditions.
    /// Profiles stopped without being sent are discarded.
    func updateProfilerState(
        canProfile: Bool,
        shouldSendProfile: Bool = false,
        consumeSnapshot: ((ProfileSnapshot) -> Void)? = nil
    ) {
        if !canProfile {
            stopScheduling()
        }

        var currentStatus = ProfilingContext.Status.current
        if currentStatus == .running && !canProfile {
            dd_profiler_stop()
            currentStatus = ProfilingContext.Status.current
        }

        let hasTimedOut = currentStatus == .stopped(reason: .timeout)
        let shouldSendCurrentProfile = shouldSendProfile || (hasTimedOut && canProfile && !isCustomProfiling)
        if shouldSendCurrentProfile {
            if let snapshot = captureProfileSnapshot() {
                if let consumeSnapshot {
                    consumeSnapshot(snapshot)
                } else {
                    writer.write([snapshot], operation: operation)
                }
            }
        } else if !canProfile && !shouldWaitForAppLaunchVital {
            discardCurrentProfile()
            cleanUpState()
        }

        if hasTimedOut && shouldSendCurrentProfile {
            // Join the finished native threads after harvesting the timed-out profile.
            dd_profiler_stop()
            currentStatus = ProfilingContext.Status.current
        }

        switch currentStatus {
        case .stopped, .unknown: // When `.unknown` status, mostly profiler NOT_CREATED, it will try to start the profiler
            if isCustomProfiling {
                cleanUpState(preservingOngoingOperations: false)
            } else if canProfile, dd_profiler_start() == 1 {
                captureScheduleStart = .now()
                profileStartDate = dateProvider.now
                startScheduling()
            }
        case .running:
            if canProfile, !isCaptureScheduled {
                startScheduling()
            }
        default: break
        }

        updateProfilingContext(quotaReason: quotaChecker.isRejectedByQuota ? quotaChecker.quotaResult?.reason : nil)
    }

    func captureProfileSnapshot() -> ProfileSnapshot? {
        captureScheduleStart = .now()
        profileStartDate = dateProvider.now
        guard let profile = dd_profiler_flush_and_get_profile() else {
            if shouldReportProfileAbsence {
                telemetryController.sendNoProfile(for: operation)
            }
            cleanUpState()
            return nil
        }
        defer {
            cleanUpState()
            dd_pprof_destroy(profile)
        }

        prepareProfileForWriting(profile)

        if canWriteProfile {
            return makeSnapshot(from: profile, operation: operation)
        } else if quotaChecker.isRejectedByQuota || shouldReportProfileAbsence {
            telemetryController.sendProfileDropped(for: operation, reason: profileDropReason)
        }

        return nil
    }

    func cleanUpState(preservingOngoingOperations: Bool = true) {
        if preservingOngoingOperations, canExtendCustomProfiling() {
            currentRUMVitals = currentRUMVitals.ongoingOperations()
        } else {
            currentRUMVitals.removeAll()
        }
        hangs.removeAll()
        longTasks.removeAll()
    }

    func discardCurrentProfile() {
        guard let profile = dd_profiler_flush_and_get_profile() else {
            return
        }
        dd_pprof_destroy(profile)
    }
}

// MARK: - App launch

private extension DatadogProfiler {
    func handleAppLaunch(message: TTIDMessage) {
        guard hasReceivedAppLaunchVital == false else {
            return
        }
        hasReceivedAppLaunchVital = true
        currentServerTimeOffset = message.ttid.serverTimeOffset
        dd_profiler_set_server_time_offset_ns(message.ttid.serverTimeOffset.dd.toInt64Nanoseconds)

        enqueue { [weak self] in
            guard let self else {
                return
            }
            hasProcessedAppLaunchVital = true

            guard isTrackingConsentAllowed else {
                return
            }
            if profilingSamplerProvider.isAppLaunchProfilingAvailable,
               profilingSamplerProvider.appLaunchProfilingSampled == false {
                updateProfilerState(canProfile: false)
                return
            }
            let shouldHarvestAppLaunchProfile = shouldHarvestAppLaunchProfileOnTTID
            attributes = message.attributes
            currentRUMVitals[message.ttid.key] = message.ttid

            guard !quotaChecker.isRejectedByQuota else {
                cleanUpState(preservingOngoingOperations: false)
                telemetryController.sendProfileDropped(for: .appLaunch, reason: .quotaRejected(quotaChecker.quotaResult?.reason))
                updateProfilerState(canProfile: false)
                return
            }

            if shouldHarvestAppLaunchProfile {
                stopAndWriteAppLaunchProfile()
            } else {
                if shouldKeepProfilerRunning() {
                    updateProfilerState(canProfile: true)
                } else if currentRUMVitals.hasCompletedAllOperations(), isCustomProfiling {
                    let customProfilingDuration = dateProvider.now.timeIntervalSince(profileStartDate)
                    let fireInterval = customProfilingDuration < minProfileDuration ? minProfileDuration - customProfilingDuration : 0
                    scheduleCapture(after: fireInterval)
                }
            }
        }
    }

    func stopAndWriteAppLaunchProfile() {
        stopScheduling()
        dd_profiler_stop()
        updateProfilingContext()

        guard let profile = dd_profiler_flush_and_get_profile() else {
            telemetryController.sendNoProfile(for: .appLaunch)
            cleanUpState()
            return
        }

        if profilingSamplerProvider.appLaunchProfilingSampled == true {
            writeAppLaunchProfile(profile)
        }
        cleanUpState()
        dd_pprof_destroy(profile)
    }

    func writeAppLaunchProfile(_ profile: OpaquePointer) {
        guard profilingSamplerProvider.appLaunchProfilingSampled == true else {
            return
        }
        // Preserve the existing fail-open behavior while quota is pending.
        guard !quotaChecker.isRejectedByQuota else {
            telemetryController.sendProfileDropped(for: .appLaunch, reason: .quotaRejected(quotaChecker.quotaResult?.reason))
            return
        }

        prepareProfileForWriting(profile)

        if let snapshot = makeSnapshot(from: profile, operation: .appLaunch) {
            writer.write([snapshot], operation: .appLaunch)
        }
    }
}

// MARK: - Quota

private extension DatadogProfiler {
    func handle(quotaResult: ProfilingQuotaResult?) {
        enqueue { [weak self] in
            guard let self else {
                return
            }

            if quotaResult?.decision == .quotaKO {
                // Quota is evaluated per RUM session. Once rejected, disable profiling for
                // continuous, custom and app-launch profiles in that session.
                cleanUpState(preservingOngoingOperations: false)
                isStoppedByQuota = true
                updateProfilerState(canProfile: shouldKeepProfilerRunning())
            } else if isStoppedByQuota {
                // A new session clears the previous quota result before the next check completes.
                isStoppedByQuota = false
                // Restart immediately when profiling is otherwise allowed, matching quota fail-open.
                let canProfile = shouldKeepProfilerRunning()
                updateProfilerState(canProfile: canProfile)
                if canProfile && !isCaptureScheduled {
                    startScheduling()
                }
            }
        }
    }
}

// MARK: - Helpers

private extension DatadogProfiler {
    func enqueue(_ work: @escaping @Sendable () -> Void) {
        queue.async { [weak self] in
            guard let self, lastProfilingContext?.status != .error(reason: .memoryAllocationFailed) else {
                return
            }
            work()
        }
    }

    func stopAfterAllocationFailure() {
        stopScheduling()
        dd_profiler_stop()
        cleanUpState(preservingOngoingOperations: false)
        attributes = [:]
        telemetryController.sendAllocationFailure(for: operation)
        updateProfilingContext()
    }

    func makeSnapshot(from profile: OpaquePointer, operation: ProfilingOperation) -> ProfileSnapshot? {
        let start = dd_pprof_get_start_timestamp_s(profile)
        let end = dd_pprof_get_end_timestamp_s(profile)
        var bytes: UnsafeMutablePointer<UInt8>?
        let size = dd_pprof_serialize(profile, &bytes)
        guard let bytes else {
            telemetryController.sendNoData(durationMs: (end - start).dd.toInt64Milliseconds, for: operation)
            return nil
        }
        defer { dd_pprof_free_serialized_data(bytes) }
        let count = Int(clamping: size)
        guard count <= Int(ProfilerFeature.Constants.maxObjectSize) else {
            telemetryController.sendProfileDropped(for: operation, reason: .profileTooLarge)
            return nil
        }

        return ProfileSnapshot(
            start: Date(timeIntervalSince1970: start),
            end: Date(timeIntervalSince1970: end),
            attachment: PprofAttachment(
                filename: ProfileAttachments.Constants.pprofFilename,
                data: Data(bytes: bytes, count: count)
            ),
            rumEvents: currentRUMVitals.values.map(RUMEvent.vital) + hangs.map(RUMEvent.hang) + longTasks.map(RUMEvent.longTask),
            attributes: attributes,
            rumContext: currentRUMContext
        )
    }

    /// Applies server-time correction and retains events that could have been sampled by the profile.
    func prepareProfileForWriting(_ profile: OpaquePointer) {
        dd_pprof_set_server_time_offset_ns(profile, currentServerTimeOffset.dd.toInt64Nanoseconds)
        let firstSample = dd_pprof_get_start_timestamp_s(profile).dd.toInt64Nanoseconds
        let lastSample = dd_pprof_get_end_timestamp_s(profile).dd.toInt64Nanoseconds

        // Events buffered while sampling was stopped may fall outside this profile's sampled range.
        hangs.removeAll { !$0.couldBeSampled(byProfileStartingAt: firstSample, endingAt: lastSample) }
        longTasks.removeAll { !$0.couldBeSampled(byProfileStartingAt: firstSample, endingAt: lastSample) }
    }

    func updateProfilingContext(quotaReason: DDProfiling.QuotaReason? = nil) {
        let context = ProfilingContext(status: .current, quotaReason: quotaReason)
        guard lastProfilingContext?.status != context.status || lastProfilingContext?.quotaReason != context.quotaReason else {
            return
        }

        lastProfilingContext = context
        featureScope.set(context: context)
    }

    var profileDropReason: ProfilingSessionMetric.ProfileDropReason {
        quotaChecker.isRejectedByQuota ? .quotaRejected(quotaChecker.quotaResult?.reason) : .noProfiledEvents
    }

    // Report only when continuous profiling is actually running.
    var shouldReportProfileAbsence: Bool {
        profilingSamplerProvider.isContinuousProfilingConfigured
            && profilingSamplerProvider.continuousProfilingSampled != false
    }

    var canWriteProfile: Bool {
        // Custom profiling is only handled by operation steps
        let hasCustomProfilingData = currentRUMVitals.contains { $0.value.stepType == .start }
        let hasContinuousProfilingVitals = operation == .continuousProfiling && currentRUMVitals.isEmpty == false
        let hasContinuousProfilingEvents = profilingSamplerProvider.continuousProfilingSampled == true
            && (hangs.isEmpty == false || longTasks.isEmpty == false)

        // Keep quota fail-open while the check is pending. Only explicit rejection prevents writing.
        return (hasCustomProfilingData || hasContinuousProfilingVitals || hasContinuousProfilingEvents)
            && !quotaChecker.isRejectedByQuota
    }

    /// Evaluates every condition required to keep or restart the native profiler.
    func shouldKeepProfilerRunning() -> Bool {
        guard isTrackingConsentAllowed, !quotaChecker.isRejectedByQuota else {
            return false
        }

        if profilingSamplerProvider.isContinuousProfilingConfigured {
            switch profilingSamplerProvider.continuousProfilingSampled {
            case .some(true): // It is Continuous Profiling running
                return hasConditionsToProfile
            case .some(false): // It is Custom Profiling running
                return hasConditionsToProfile && currentRUMVitals.ongoingOperations().isEmpty == false
            case .none: // Waiting for RUM context info
                return hasConditionsToProfile && isContinuousProfilingGraceAvailable
            }
        } else { // It is Custom Profiling running
            return hasConditionsToProfile && canExtendCustomProfiling()
        }
    }

    var shouldWaitForAppLaunchVital: Bool {
        // If continuous profiling samples out before TTID, keep the native profiler
        // briefly so it can harvest the launch profile.
        profilingSamplerProvider.isAppLaunchProfilingAvailable
            && profilingSamplerProvider.appLaunchProfilingSampled != false
            && isTrackingConsentAllowed
            && !quotaChecker.isRejectedByQuota
            && hasConditionsToProfile
            && hasProcessedAppLaunchVital == false
            && dateProvider.now.timeIntervalSince(profileStartDate) < Constants.cutOffTime
    }

    var isCustomProfiling: Bool {
        profilingSamplerProvider.isContinuousProfilingConfigured == false
            || profilingSamplerProvider.continuousProfilingSampled == false
    }

    func canExtendCustomProfiling() -> Bool {
        guard !quotaChecker.isRejectedByQuota else {
            return false
        }

        return currentRUMVitals.ongoingOperations().contains {
            dateProvider.now.timeIntervalSince($1.date) < Constants.cutOffTime
        }
    }

    var shouldHarvestAppLaunchProfileOnTTID: Bool {
        // TTID may still be attached to continuous/custom profiles when standalone
        // app-launch upload is disabled; this gate only decides standalone launch harvesting.
        guard profilingSamplerProvider.appLaunchProfilingSampled == true
                && hasProcessedAppLaunchVital
                && !quotaChecker.isRejectedByQuota else {
            return false
        }

        if profilingSamplerProvider.isContinuousProfilingConfigured,
           profilingSamplerProvider.continuousProfilingSampled != false {
            return false
        }

        return currentRUMVitals.hasCompletedOperations() == false
            && canExtendCustomProfiling() == false
    }
}

// MARK: - ProfilingContext.Status

extension ProfilingContext.Status {
    static var current: Self { .init(dd_profiler_get_status()) }

    init(_ status: dd_profiler_status_t) {
        switch status {
        case DD_PROFILER_STATUS_NOT_STARTED:
            self = .stopped(reason: .notStarted)
        case DD_PROFILER_STATUS_RUNNING:
            self = .running
        case DD_PROFILER_STATUS_STOPPED:
            self = .stopped(reason: .manual)
        case DD_PROFILER_STATUS_TIMEOUT:
            self = .stopped(reason: .timeout)
        case DD_PROFILER_STATUS_PREWARMED:
            self = .stopped(reason: .prewarmed)
        case DD_PROFILER_STATUS_ALLOCATION_FAILED:
            self = .error(reason: .memoryAllocationFailed)
        default:
            self = .unknown
        }
    }
}

// MARK: - DurationEvent

internal extension DurationEvent {
    /// Whether this event overlaps the profile's sampled range, expressed in epoch nanoseconds.
    ///
    /// An event may start before the first sample as long as it ends at or after that sample.
    func couldBeSampled(byProfileStartingAt profileStart: Int64, endingAt profileEnd: Int64) -> Bool {
        let (end, overflow) = start.addingReportingOverflow(duration)
        let endsAtOrAfterProfileStart = overflow ? duration > 0 : end >= profileStart
        return start <= profileEnd && endsAtOrAfterProfileStart
    }
}

// MARK: - Dictionary Helpers

private extension Dictionary where Key == String, Value == Vital {
    func ongoingOperations() -> [String: Vital] {
        filter { $0.value.stepType == .start && $0.value.duration == nil }
    }

    func hasCompletedOperations() -> Bool {
        contains { $0.value.stepType == .start && $0.value.duration != nil }
    }

    func hasCompletedAllOperations() -> Bool {
        hasCompletedOperations()
            && contains { $0.value.stepType == .start && $0.value.duration == nil } == false
    }
}

#endif
