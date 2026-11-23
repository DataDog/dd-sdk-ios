/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

#if !os(watchOS) && !os(macOS)

import XCTest
import DatadogInternal
import TestUtilities
@testable import DatadogProfiling
//swiftlint:disable duplicate_imports
import DatadogMachProfiler
import DatadogMachProfiler.Pprof
import DatadogMachProfiler.Testing
//swiftlint:enable duplicate_imports

final class DatadogProfilerTests: XCTestCase {
    private var core: PassthroughCoreMock!  // swiftlint:disable:this implicitly_unwrapped_optional
    private let profilerQueue = DispatchQueue(label: "test.profiler")

    override func setUp() {
        super.setUp()
        core = PassthroughCoreMock(context: .mockWith(applicationStateHistory: .mockAppInForeground()))
        dd_profiler_stop()
        dd_profiler_destroy()
    }

    override func tearDown() {
        profilerQueue.sync {}
        core.messageReceiver = NOPFeatureMessageReceiver()
        dd_profiler_stop()
        dd_profiler_destroy()
        dd_delete_profiling_defaults()
        core = nil
        super.tearDown()
    }

    // MARK: - Teardown

    func testDeinit_stopsNativeProfilerAndDiscardsItsProfile() throws {
        for isInitiallyRunning in [true, false] {
            try profilerQueue.sync {
                // Given
                var profiler: DatadogProfiler? = continuousProfiler()
                weak var weakProfiler = profiler
                XCTAssertEqual(dd_profiler_start(), 1)
                addSampleToCurrentProfile()
                if !isInitiallyRunning {
                    dd_profiler_stop()
                }

                // When - releasing on the profiler queue must also complete without deadlocking.
                profiler = nil

                // Then
                XCTAssertNil(weakProfiler)
                XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_STOPPED)
                XCTAssertEqual(dd_pprof_sample_count(try XCTUnwrap(dd_profiler_get_profile())), 0)
                XCTAssertTrue(core.events.isEmpty)
                XCTAssertTrue(core.metadata.isEmpty)
            }
        }

        // A replacement owner must not inherit samples from the previous instance.
        let replacement = continuousProfiler()
        XCTAssertEqual(dd_profiler_start(), 1)
        withExtendedLifetime(replacement) {}
    }

    func testDeinit_whenNativeProfilerWasNotCreated_itDoesNotStartIt() {
        // Given
        var profiler: DatadogProfiler? = continuousProfiler()
        weak var weakProfiler = profiler
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_NOT_CREATED)

        // When
        profiler = nil

        // Then
        XCTAssertNil(weakProfiler)
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_NOT_CREATED)
    }

    func testDeinit_withQueuedContext_itDoesNotRestartProfiler() {
        // Given
        var profiler: DatadogProfiler? = continuousProfiler(continuousProfilingSampled: true)
        weak var weakProfiler = profiler
        XCTAssertEqual(dd_profiler_start(), 1)
        profilerQueue.suspend()
        _ = profiler?.receive(message: .context(core.context), from: core)

        // When
        profiler = nil
        profilerQueue.resume()
        flushQueue()

        // Then
        XCTAssertNil(weakProfiler)
        XCTAssertFalse(dd_profiler_is_running())
    }

    // MARK: - receive(message:from:)

    func testReceiveRUMEvents() {
        // Given
        let profiler = continuousProfiler()
        let startOperation: Vital = .mockWith(name: "operation")
        let endOperation: Vital = .mockWith(id: .mockRandom(), name: "operation", stepType: .end)
        let launchVital: Vital = .mockWith(stepType: nil)
        let ttfdVital: Vital = .mockWith(stepType: nil, duration: 2_000_000_000)
        let longTask = DurationEvent(id: .mockRandom(), type: .longTask, start: 0, duration: 100)
        let hang = DurationEvent(id: .mockRandom(), type: .error, start: 0, duration: 500)

        // When
        var result = profiler.receive(
            message: .payload(OperationMessage(attributes: mockRandomAttributes(), operation: startOperation)),
            from: core
        )

        // Then
        XCTAssertFalse(result, "Profiler does not consume RUM operations before app launch")

        // When
        result = profiler.receive(
            message: .payload(OperationMessage(attributes: mockRandomAttributes(), operation: endOperation)),
            from: core
        )

        // Then
        XCTAssertFalse(result, "Profiler does not consume RUM operations before app launch")

        // When
        result = profiler.receive(
            message: .payload(TTIDMessage(attributes: mockRandomAttributes(), ttid: launchVital)),
            from: core
        )

        // Then
        XCTAssertTrue(result, "Profiler consumes app launch vitals")

        // When
        result = profiler.receive(
            message: .payload(OperationMessage(
                attributes: mockRandomAttributes(),
                operation: ttfdVital
            )),
            from: core
        )

        // Then
        XCTAssertTrue(result, "Operation messages should be consumed by continuous profiler after app launch")

        // When
        result = profiler.receive(
            message: .payload(LongTaskMessage(attributes: mockRandomAttributes(), longTask: longTask)),
            from: core
        )

        // Then
        XCTAssertTrue(result, "Long tasks should be consumed by continuous profiler after app launch")

        // When
        result = profiler.receive(
            message: .payload(AppHangMessage(attributes: mockRandomAttributes(), hang: hang)),
            from: core
        )

        // Then
        XCTAssertTrue(result, "App hangs should be consumed by continuous profiler after app launch")
    }

    func testReceiveApplicationLaunchVital_capturesOngoingRUMVitals() throws {
        // Given
        let dateProvider = DateProviderMock()
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        let profiler = continuousProfiler(isAppLaunchProfilingEnabled: true, dateProvider: dateProvider)
        addSampleToCurrentProfile()
        let sampleTime = dd_pprof_get_end_timestamp_s(try XCTUnwrap(dd_profiler_get_profile()))
        let completedOperationStart = Vital.mockWith(name: "completed-operation")
        let completedOperationEnd = Vital.mockWith(
            name: completedOperationStart.name,
            operationKey: completedOperationStart.operationKey,
            stepType: .end
        )
        let ongoingOperationStart = Vital.mockWith(name: "ongoing-operation", stepType: .start, date: dateProvider.now)
        let hang = durationEvent(id: "hang-id", type: .error, startingAt: sampleTime, duration: 500)
        let longTask = durationEvent(id: "long-task-id", type: .longTask, startingAt: sampleTime)
        let launchVital: Vital = .mockWith(stepType: nil)

        _ = profiler.receive(
            message: .payload(OperationMessage(attributes: mockRandomAttributes(), operation: completedOperationStart)),
            from: core
        )
        _ = profiler.receive(
            message: .payload(OperationMessage(attributes: mockRandomAttributes(), operation: completedOperationEnd)),
            from: core
        )
        _ = profiler.receive(
            message: .payload(OperationMessage(attributes: mockRandomAttributes(), operation: ongoingOperationStart)),
            from: core
        )
        _ = profiler.receive(
            message: .payload(AppHangMessage(attributes: mockRandomAttributes(), hang: hang)),
            from: core
        )
        _ = profiler.receive(
            message: .payload(LongTaskMessage(attributes: mockRandomAttributes(), longTask: longTask)),
            from: core
        )

        // When - receive TTID to keep it in the active continuous profile.
        let result = profiler.receive(
            message: .payload(TTIDMessage(attributes: mockRandomAttributes(), ttid: launchVital)),
            from: core
        )
        flushQueue()
        XCTAssertTrue(result)
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_RUNNING)
        XCTAssertTrue(core.metadata.isEmpty, "TTID should not cut the profile while continuous profiling keeps running")

        // When - transition to background to flush the next continuous/custom profile.
        core.context = .mockWith(applicationStateHistory: .mockWith(
            initialState: .active,
            date: dateProvider.now.addingTimeInterval(-1),
            transitions: [(state: .background, date: dateProvider.now)]
        ))
        let expectedProfileCount = core.metadata.count + 1
        _ = profiler.receive(message: .context(core.context), from: core)
        waitUntil(timeout: 1.0) {
            core.metadata.count >= expectedProfileCount
        }

        // Then
        let metadata = try XCTUnwrap(core.metadata.last as? ProfileAttachments)
        let rumEvents = try typedRUMEvents(from: metadata)
        let vitalIDs = eventIDs(ofType: "vital", in: rumEvents)
        XCTAssertEqual(Set(vitalIDs), Set([completedOperationStart.id, ongoingOperationStart.id, launchVital.id]))
        XCTAssertEqual(eventIDs(ofType: "error", in: rumEvents), [hang.id])
        XCTAssertEqual(eventIDs(ofType: "long_task", in: rumEvents), [longTask.id])
    }
}

// MARK: - Notifications

extension DatadogProfilerTests {
    func testApplicationDidEnterBackground_stopsProfiler() {
        // Given
        let dateProvider = DateProviderMock()
        let profiler = continuousProfiler(dateProvider: dateProvider)
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_RUNNING)

        // When - transition context to background while retaining foreground history
        core.context = .mockWith(applicationStateHistory: .mockWith(
            initialState: .active,
            date: dateProvider.now.addingTimeInterval(-1),
            transitions: [(state: .background, date: dateProvider.now)]
        ))
        _ = profiler.receive(message: .context(core.context), from: core)
        flushQueue()

        // Then
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_STOPPED)
        withExtendedLifetime(profiler) {}
    }

    func testTrackingConsentNotGranted_stopsDiscardsAndDropsPayloadsUntilConsentIsAllowedAgain() {
        // Given
        let profilingSamplerProvider = profilingSamplerProvider(isContinuousProfiling: true)
        profilingSamplerProvider.updateWith(
            deterministicSampler: DeterministicSampler(uuid: .mockRandom(), samplingRate: .maxSampleRate)
        )
        let dateProvider = DateProviderMock()
        let profiler = continuousProfiler(
            profilingSamplerProvider: profilingSamplerProvider,
            dateProvider: dateProvider
        )
        dd_profiler_start_testing(100, false, Int64.max, 0)
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_RUNNING)

        let trace = UnsafeMutablePointer<stack_trace_t>.allocate(capacity: 1)
        trace.pointee = .mockWith(tid: 1, addresses: [0x100001000])
        dd_pprof_add_samples(dd_profiler_get_profile(), trace, 1)
        dd_free(trace)
        XCTAssertGreaterThan(dd_pprof_sample_count(dd_profiler_get_profile()), 0)
        let longTask = DurationEvent(id: .mockRandom(), type: .longTask, start: 0, duration: 100)
        _ = profiler.receive(
            message: .payload(LongTaskMessage(attributes: mockRandomAttributes(), longTask: longTask)),
            from: core
        )

        // When
        core.context = .mockWith(
            trackingConsent: .notGranted,
            applicationStateHistory: .mockWith(
                initialState: .active,
                date: dateProvider.now.addingTimeInterval(-1),
                transitions: [(state: .background, date: dateProvider.now)]
            ),
            additionalContext: [RUMCoreContext.mockWith(sessionSampleRate: .maxSampleRate)]
        )
        _ = profiler.receive(message: .context(core.context), from: core)
        flushQueue()

        // Then
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_STOPPED)
        XCTAssertEqual(dd_pprof_sample_count(dd_profiler_get_profile()), 0)
        XCTAssertTrue(core.metadata.isEmpty)
        let profilingContext = core.context.additionalContext(ofType: ProfilingContext.self)
        XCTAssertEqual(profilingContext?.status, .stopped(reason: .manual))
        XCTAssertNil(profilingContext?.quotaReason)

        // When - payloads arrive while consent is denied, then consent becomes allowed again.
        let deniedLongTask = DurationEvent(id: .mockRandom(), type: .longTask, start: 0, duration: 100)
        _ = profiler.receive(
            message: .payload(LongTaskMessage(attributes: mockRandomAttributes(), longTask: deniedLongTask)),
            from: core
        )
        core.context = .mockWith(
            trackingConsent: .granted,
            applicationStateHistory: .mockAppInForeground(),
            additionalContext: [RUMCoreContext.mockWith(sessionSampleRate: .maxSampleRate)]
        )
        _ = profiler.receive(message: .context(core.context), from: core)
        flushQueue()
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_RUNNING)

        let allowedTrace = UnsafeMutablePointer<stack_trace_t>.allocate(capacity: 1)
        allowedTrace.pointee = .mockWith(tid: 1, addresses: [0x100001000])
        dd_pprof_add_samples(dd_profiler_get_profile(), allowedTrace, 1)
        dd_free(allowedTrace)
        XCTAssertGreaterThan(dd_pprof_sample_count(dd_profiler_get_profile()), 0)

        core.context = .mockWith(
            trackingConsent: .granted,
            applicationStateHistory: .mockWith(
                initialState: .active,
                date: dateProvider.now.addingTimeInterval(-1),
                transitions: [(state: .background, date: dateProvider.now)]
            ),
            additionalContext: [RUMCoreContext.mockWith(sessionSampleRate: .maxSampleRate)]
        )
        waitForProfileWrite(expectingWrite: false, timeout: 0.15) {
            _ = profiler.receive(message: .context(core.context), from: core)
            flushQueue()
        }

        // Then
        XCTAssertTrue(core.metadata.isEmpty)
        withExtendedLifetime(profiler) {}
    }

    func testTrackingConsentNotGranted_contextBroadcastSettlesAndProfilerCanResume() {
        // Given
        let profiler = continuousProfiler(continuousProfilingSampled: true)
        var publishedStatuses: [ProfilingContext.Status] = []
        core.onContextSet = { [weak core, weak profiler] context in
            publishedStatuses.append(context.additionalContext(ofType: ProfilingContext.self)!.status)
            // Bound feedback so a regression fails instead of leaving an endless queue of messages.
            if publishedStatuses.count < 5, let core, let profiler {
                _ = profiler.receive(message: .context(context), from: core)
            }
        }
        shareCurrentContext(with: profiler)
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_RUNNING)

        // When
        core.context.trackingConsent = .notGranted
        shareCurrentContext(with: profiler)
        for _ in 0..<5 { flushQueue() }

        // Then
        XCTAssertEqual(publishedStatuses, [.running, .stopped(reason: .manual)])
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_STOPPED)

        // When
        core.context.trackingConsent = .granted
        shareCurrentContext(with: profiler)
        for _ in 0..<5 { flushQueue() }

        // Then
        XCTAssertEqual(publishedStatuses, [.running, .stopped(reason: .manual), .running])
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_RUNNING)
        withExtendedLifetime(profiler) {}
    }

    func testApplicationDidEnterBackground_contextBroadcastSettlesAndProfilerCanResume() {
        // Given
        let dateProvider = DateProviderMock()
        let profiler = continuousProfiler(continuousProfilingSampled: true, dateProvider: dateProvider)
        var publishedStatuses: [ProfilingContext.Status] = []
        core.onContextSet = { [weak core, weak profiler] context in
            publishedStatuses.append(context.additionalContext(ofType: ProfilingContext.self)!.status)
            // Bound feedback so a regression fails instead of leaving an endless queue of messages.
            if publishedStatuses.count < 5, let core, let profiler {
                _ = profiler.receive(message: .context(context), from: core)
            }
        }
        shareCurrentContext(with: profiler)
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_RUNNING)

        // When
        core.context.applicationStateHistory = .mockWith(
            initialState: .active,
            date: dateProvider.now.addingTimeInterval(-1),
            transitions: [(state: .background, date: dateProvider.now)]
        )
        shareCurrentContext(with: profiler)
        for _ in 0..<5 { flushQueue() }

        // Then
        XCTAssertEqual(publishedStatuses, [.running, .stopped(reason: .manual)])
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_STOPPED)

        // When
        core.context.applicationStateHistory = .mockAppInForeground()
        shareCurrentContext(with: profiler)
        for _ in 0..<5 { flushQueue() }

        // Then
        XCTAssertEqual(publishedStatuses, [.running, .stopped(reason: .manual), .running])
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_RUNNING)
        withExtendedLifetime(profiler) {}
    }

    func testReceiveContext_whenProfilerIsNotCreated_publishesUnknownStatusOnlyOnce() {
        // Given
        let profiler = customProfiler()
        core.context.trackingConsent = .notGranted
        var contexts: [ProfilingContext] = []
        core.onContextSet = { context in
            contexts.append(context.additionalContext(ofType: ProfilingContext.self)!)
        }
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_NOT_CREATED)

        // When
        shareCurrentContext(with: profiler)
        shareCurrentContext(with: profiler)

        // Then
        XCTAssertEqual(contexts.map(\.status), [.unknown])
        XCTAssertNil(contexts.first?.quotaReason)
    }

    func testReceiveContext_whenProfilerIsRunning_publishesRunningStatus() throws {
        // Given
        let profiler = continuousProfiler(continuousProfilingSampled: true)
        XCTAssertEqual(dd_profiler_start(), 1)

        // When
        shareCurrentContext(with: profiler)

        // Then
        let context = try XCTUnwrap(core.context.additionalContext(ofType: ProfilingContext.self))
        XCTAssertEqual(context.status, .running)
    }

    func testReceiveContext_whenProfilerIsStopped_publishesStoppedStatus() throws {
        // Given
        let profiler = customProfiler()
        XCTAssertEqual(dd_profiler_start(), 1)
        dd_profiler_stop()

        // When
        shareCurrentContext(with: profiler)

        // Then
        let context = try XCTUnwrap(core.context.additionalContext(ofType: ProfilingContext.self))
        XCTAssertEqual(context.status, .stopped(reason: .manual))
    }

    func testReceiveContext_whenStopReasonChanges_publishesEachChange() {
        // Given
        let profiler = customProfiler()
        core.context.trackingConsent = .notGranted
        var contexts: [ProfilingContext] = []
        core.onContextSet = { context in
            contexts.append(context.additionalContext(ofType: ProfilingContext.self)!)
        }
        dd_profiler_start_testing(100, true, Int64.max, 0)
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_PREWARMED)

        // When
        shareCurrentContext(with: profiler)
        shareCurrentContext(with: profiler)
        XCTAssertEqual(dd_profiler_start(), 1)
        shareCurrentContext(with: profiler)
        shareCurrentContext(with: profiler)

        // Then
        XCTAssertEqual(contexts.map(\.status), [.stopped(reason: .prewarmed), .stopped(reason: .manual)])
    }

    func testQuotaResultUpdate_whenOnlyQuotaReasonChanges_publishesEachChange() {
        // Given
        let quotaChecker = ProfilingQuotaCheckerMock()
        let profiler = continuousProfiler(continuousProfilingSampled: true, quotaChecker: quotaChecker)
        core.context.trackingConsent = .notGranted
        XCTAssertEqual(dd_profiler_start(), 1)
        dd_profiler_stop()
        var contexts: [ProfilingContext] = []
        core.onContextSet = { context in
            contexts.append(context.additionalContext(ofType: ProfilingContext.self)!)
        }
        let quotaReasons: [DDProfiling.QuotaReason?] = [nil, .quotaExceeded, .orgDisabled, nil]

        // When
        for quotaReason in quotaReasons {
            quotaChecker.quotaResult = quotaReason.map { .init(decision: .quotaKO, reason: $0) }
            quotaChecker.onQuotaResultUpdate?(quotaChecker.quotaResult)
            shareCurrentContext(with: profiler)
            shareCurrentContext(with: profiler)
        }

        // Then
        XCTAssertEqual(contexts.map(\.quotaReason), quotaReasons)
        XCTAssertTrue(contexts.allSatisfy { $0.status == .stopped(reason: .manual) })
    }

    func testTrackingConsentPending_doesNotStopProfiler() {
        // Given
        let profilingSamplerProvider = profilingSamplerProvider(isContinuousProfiling: true)
        profilingSamplerProvider.updateWith(
            deterministicSampler: DeterministicSampler(uuid: .mockRandom(), samplingRate: .maxSampleRate)
        )
        let profiler = continuousProfiler(profilingSamplerProvider: profilingSamplerProvider)
        dd_profiler_start_testing(100, false, Int64.max, 0)

        // When
        core.context = .mockWith(
            trackingConsent: .pending,
            applicationStateHistory: .mockAppInForeground(),
            additionalContext: [RUMCoreContext.mockWith(sessionSampleRate: .maxSampleRate)]
        )
        _ = profiler.receive(message: .context(core.context), from: core)
        flushQueue()

        // Then
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_RUNNING)
        withExtendedLifetime(profiler) {}
    }

    func testApplicationDidEnterBackground_doesNothing_whenAppWasNeverInForeground() {
        // Given
        let profiler = continuousProfiler()
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)

        // App was only ever in background (e.g. UIScene based app)
        core.context = .mockWith(applicationStateHistory: .mockAppInBackground())

        // When
        _ = profiler.receive(message: .context(core.context), from: core)
        flushQueue()

        // Then
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_RUNNING)
        XCTAssertTrue(core.metadata.isEmpty)
        withExtendedLifetime(profiler) {}
    }

    func testApplicationDidEnterBackground_includesAccumulatedVitalsInProfile() throws {
        // Given
        let dateProvider = DateProviderMock()
        let profiler = continuousProfiler(dateProvider: dateProvider)
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        addSampleToCurrentProfile()

        let startOperation = Vital.mockWith(id: .mockRandom(), name: "operation")
        let endOperation = Vital.mockWith(id: .mockRandom(), name: "operation", operationKey: startOperation.operationKey, stepType: .end)
        _ = profiler.receive(message: .payload(OperationMessage(attributes: mockRandomAttributes(), operation: startOperation)), from: core)
        _ = profiler.receive(message: .payload(OperationMessage(attributes: mockRandomAttributes(), operation: endOperation)), from: core)

        // When
        core.context = .mockWith(applicationStateHistory: .mockWith(
            initialState: .active,
            date: dateProvider.now.addingTimeInterval(-1),
            transitions: [(state: .background, date: dateProvider.now)]
        ))
        waitForProfileWrite {
            _ = profiler.receive(message: .context(core.context), from: core)
        }

        // Then
        let metadata = try XCTUnwrap(core.metadata.first as? ProfileAttachments)
        let rumEvents = try typedRUMEvents(from: metadata)
        let vitalIDs = eventIDs(ofType: "vital", in: rumEvents)
        XCTAssertTrue(vitalIDs.contains(startOperation.id))
        withExtendedLifetime(profiler) {}
    }

    func testApplicationDidEnterBackground_includesTTFDVitalFromOperationMessageInProfile() throws {
        // Given
        let dateProvider = DateProviderMock()
        let profiler = continuousProfiler(dateProvider: dateProvider)
        let ttfdVital = Vital.mockWith(
            id: "ttfd-id",
            name: "time_to_full_display",
            operationKey: nil,
            stepType: nil,
            date: dateProvider.now,
            duration: 2_000_000_000
        )

        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        addSampleToCurrentProfile()
        _ = profiler.receive(message: .payload(OperationMessage(attributes: mockRandomAttributes(), operation: ttfdVital)), from: core)

        // When
        core.context = .mockWith(applicationStateHistory: .mockWith(
            initialState: .active,
            date: dateProvider.now.addingTimeInterval(-1),
            transitions: [(state: .background, date: dateProvider.now)]
        ))
        waitForProfileWrite(timeout: 0.3) {
            _ = profiler.receive(message: .context(core.context), from: core)
        }

        // Then
        let metadata = try XCTUnwrap(core.metadata.first as? ProfileAttachments)
        let rumEvents = try typedRUMEvents(from: metadata)
        let vitalIDs = eventIDs(ofType: "vital", in: rumEvents)
        XCTAssertEqual(vitalIDs, ["ttfd-id"])

        let event = try XCTUnwrap(core.events.first as? ProfileEvent)
        let attributeVitalIDs = try XCTUnwrap(event.additionalAttributes?[RUMCoreContext.IDs.vitalID] as? [String])
        XCTAssertEqual(attributeVitalIDs, ["ttfd-id"])
        withExtendedLifetime(profiler) {}
    }

    func testApplicationDidEnterBackground_correctsAttachedVitalTimestampWithServerTimeOffset() throws {
        // Given
        let dateProvider = DateProviderMock()
        let profiler = continuousProfiler(dateProvider: dateProvider)
        let serverTimeOffset: TimeInterval = 2
        let startDate = Date(timeIntervalSince1970: 10)
        let startOperation = Vital.mockWith(
            id: "operation-id",
            name: "operation",
            operationKey: "key",
            stepType: .start,
            date: startDate,
            serverTimeOffset: serverTimeOffset
        )
        let endOperation = Vital.mockWith(
            id: "operation-end-id",
            name: "operation",
            operationKey: startOperation.operationKey,
            stepType: .end,
            date: startDate.addingTimeInterval(1),
            serverTimeOffset: serverTimeOffset
        )

        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        addSampleToCurrentProfile()

        _ = profiler.receive(
            message: .payload(
                OperationMessage(
                    attributes: mockRandomAttributes(),
                    operation: startOperation
                )
            ),
            from: core
        )
        _ = profiler.receive(
            message: .payload(
                OperationMessage(
                    attributes: mockRandomAttributes(),
                    operation: endOperation
                )
            ),
            from: core
        )

        // When
        core.context = .mockWith(
            serverTimeOffset: serverTimeOffset,
            applicationStateHistory: .mockWith(
                initialState: .active,
                date: dateProvider.now.addingTimeInterval(-1),
                transitions: [(state: .background, date: dateProvider.now)]
            )
        )
        waitForProfileWrite(timeout: 0.3) {
            _ = profiler.receive(message: .context(core.context), from: core)
        }

        // Then
        let metadata = try XCTUnwrap(core.metadata.first as? ProfileAttachments)
        let vitals = try typedRUMEvents(from: metadata).filter { $0["type"] as? String == "vital" }
        let start = try XCTUnwrap(vitals.first?["start_ns"] as? Int64)
        XCTAssertEqual(start, startDate.addingTimeInterval(serverTimeOffset).timeIntervalSince1970.dd.toInt64Nanoseconds)
        withExtendedLifetime(profiler) {}
    }

    func testApplicationDidEnterBackground_includesLongTasksInProfile() throws {
        // Given
        let dateProvider = DateProviderMock()
        let profilingSamplerProvider = profilingSamplerProvider(isContinuousProfiling: true)
        profilingSamplerProvider.updateWith(
            deterministicSampler: DeterministicSampler(uuid: .mockRandom(), samplingRate: .maxSampleRate)
        )
        let profiler = continuousProfiler(profilingSamplerProvider: profilingSamplerProvider, dateProvider: dateProvider)
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        addSampleToCurrentProfile()
        let sampleTime = dd_pprof_get_end_timestamp_s(try XCTUnwrap(dd_profiler_get_profile()))

        let attributes: [AttributeKey: AttributeValue] = [
            RUMCoreContext.IDs.sessionID: "long-task-session-id",
            RUMCoreContext.IDs.viewID: ["long-task-view-id"]
        ]
        let longTask = durationEvent(id: .mockRandom(), type: .longTask, startingAt: sampleTime)
        _ = profiler.receive(message: .payload(LongTaskMessage(attributes: attributes, longTask: longTask)), from: core)

        // When
        core.context = .mockWith(applicationStateHistory: .mockWith(
            initialState: .active,
            date: dateProvider.now.addingTimeInterval(-1),
            transitions: [(state: .background, date: dateProvider.now)]
        ))
        waitForProfileWrite {
            _ = profiler.receive(message: .context(core.context), from: core)
        }

        // Then
        let metadata = try XCTUnwrap(core.metadata.first as? ProfileAttachments)
        let rumEvents = try typedRUMEvents(from: metadata)
        XCTAssertEqual(eventIDs(ofType: "long_task", in: rumEvents), [longTask.id])
        let event = try XCTUnwrap(core.events.first as? ProfileEvent)
        XCTAssertEqual(event.additionalAttributes?[RUMCoreContext.IDs.sessionID] as? String, "long-task-session-id")
        XCTAssertEqual(event.additionalAttributes?[RUMCoreContext.IDs.viewID] as? [String], ["long-task-view-id"])
        withExtendedLifetime(profiler) {}
    }

    func testApplicationDidEnterBackground_includesAppHangsInProfile() throws {
        // Given
        let dateProvider = DateProviderMock()
        let profilingSamplerProvider = profilingSamplerProvider(isContinuousProfiling: true)
        profilingSamplerProvider.updateWith(
            deterministicSampler: DeterministicSampler(uuid: .mockRandom(), samplingRate: .maxSampleRate)
        )
        let profiler = continuousProfiler(profilingSamplerProvider: profilingSamplerProvider, dateProvider: dateProvider)
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        addSampleToCurrentProfile()
        let sampleTime = dd_pprof_get_end_timestamp_s(try XCTUnwrap(dd_profiler_get_profile()))

        let attributes: [AttributeKey: AttributeValue] = [
            RUMCoreContext.IDs.sessionID: "app-hang-session-id",
            RUMCoreContext.IDs.viewID: ["app-hang-view-id"]
        ]
        let hang = durationEvent(id: .mockRandom(), type: .error, startingAt: sampleTime, duration: 500)
        XCTAssertTrue(profiler.receive(message: .payload(AppHangMessage(attributes: attributes, hang: hang)), from: core))

        // When
        core.context = .mockWith(applicationStateHistory: .mockWith(
            initialState: .active,
            date: dateProvider.now.addingTimeInterval(-1),
            transitions: [(state: .background, date: dateProvider.now)]
        ))
        waitForProfileWrite {
            _ = profiler.receive(message: .context(core.context), from: core)
        }

        // Then
        let metadata = try XCTUnwrap(core.metadata.first as? ProfileAttachments)
        let rumEvents = try typedRUMEvents(from: metadata)
        XCTAssertEqual(eventIDs(ofType: "error", in: rumEvents), [hang.id])
        let event = try XCTUnwrap(core.events.first as? ProfileEvent)
        XCTAssertEqual(event.additionalAttributes?[RUMCoreContext.IDs.sessionID] as? String, "app-hang-session-id")
        XCTAssertEqual(event.additionalAttributes?[RUMCoreContext.IDs.viewID] as? [String], ["app-hang-view-id"])
        withExtendedLifetime(profiler) {}
    }
}

// MARK: - Attachments bounded by the sampled range

extension DatadogProfilerTests {
    func testApplicationDidEnterBackground_dropsProfile_whenOnlyEventsOutsideSampledRangeRemain() throws {
        // Given
        let telemetry = TelemetryMock()
        let dateProvider = DateProviderMock()
        let profiler = continuousProfiler(
            continuousProfilingSampled: true,
            telemetryController: .init(telemetry: telemetry),
            dateProvider: dateProvider
        )
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        dd_profiler_stop()
        addSampleToCurrentProfile()
        let profile = try XCTUnwrap(dd_profiler_get_profile())
        let beforeFirstSample = dd_pprof_get_start_timestamp_s(profile) - 60
        let afterLastSample = dd_pprof_get_end_timestamp_s(profile) + 60
        let hangs = [
            durationEvent(id: "early-hang", type: .error, startingAt: beforeFirstSample),
            durationEvent(id: "late-hang", type: .error, startingAt: afterLastSample)
        ]
        let longTasks = [
            durationEvent(id: "early-long-task", type: .longTask, startingAt: beforeFirstSample),
            durationEvent(id: "late-long-task", type: .longTask, startingAt: afterLastSample)
        ]
        for hang in hangs {
            _ = profiler.receive(message: .payload(AppHangMessage(attributes: [:], hang: hang)), from: core)
        }
        for longTask in longTasks {
            _ = profiler.receive(message: .payload(LongTaskMessage(attributes: [:], longTask: longTask)), from: core)
        }

        // When
        flushProfileOnBackground(profiler, at: dateProvider.now)

        // Then
        XCTAssertTrue(core.events.isEmpty)
        XCTAssertTrue(core.metadata.isEmpty)
        let metric = try firstProfilingSessionMetric(from: telemetry)
        XCTAssertEqual(metric.startReason, ProfilingSessionMetric.StartReason.continuous.rawValue)
        XCTAssertEqual(metric.errorMessage, ProfilingSessionMetric.Constants.noProfiledEventsErrorMessage)
        XCTAssertNil(metric.duration)
        XCTAssertNil(metric.fileSize)
    }

    func testApplicationDidEnterBackground_filtersEventsAgainstCorrectedSampledRange() throws {
        // Given
        let serverTimeOffset: TimeInterval = 60
        let dateProvider = DateProviderMock()
        let profiler = continuousProfiler(continuousProfilingSampled: true, dateProvider: dateProvider)
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        dd_profiler_stop()
        addSampleToCurrentProfile()
        let profile = try XCTUnwrap(dd_profiler_get_profile())
        let originalStart = dd_pprof_get_start_timestamp_s(profile)
        let originalEnd = dd_pprof_get_end_timestamp_s(profile)
        dd_pprof_set_server_time_offset_ns(profile, serverTimeOffset.dd.toInt64Nanoseconds)
        let firstSample = dd_pprof_get_start_timestamp_s(profile)
        let lastSample = dd_pprof_get_end_timestamp_s(profile)
        dd_pprof_set_server_time_offset_ns(profile, 0)
        let beforeFirstSample = firstSample - 1
        let durationToFirstSample = firstSample.dd.toInt64Nanoseconds - beforeFirstSample.dd.toInt64Nanoseconds
        let hangs = [
            durationEvent(id: "early-hang", type: .error, startingAt: beforeFirstSample),
            durationEvent(id: "overlapping-hang", type: .error, startingAt: beforeFirstSample, duration: durationToFirstSample + 1),
            durationEvent(id: "first-boundary-hang", type: .error, startingAt: beforeFirstSample, duration: durationToFirstSample),
            durationEvent(id: "boundary-hang", type: .error, startingAt: lastSample),
            durationEvent(id: "overflow-hang", type: .error, startingAt: beforeFirstSample, duration: .max),
            durationEvent(id: "late-hang", type: .error, startingAt: lastSample + 60)
        ]
        let longTasks = [
            durationEvent(id: "early-long-task", type: .longTask, startingAt: beforeFirstSample),
            durationEvent(id: "overlapping-long-task", type: .longTask, startingAt: beforeFirstSample, duration: durationToFirstSample + 1),
            durationEvent(id: "first-boundary-long-task", type: .longTask, startingAt: beforeFirstSample, duration: durationToFirstSample),
            durationEvent(id: "boundary-long-task", type: .longTask, startingAt: lastSample),
            durationEvent(id: "late-long-task", type: .longTask, startingAt: lastSample + 60)
        ]
        for hang in hangs {
            _ = profiler.receive(message: .payload(AppHangMessage(attributes: [:], hang: hang)), from: core)
        }
        for longTask in longTasks {
            _ = profiler.receive(message: .payload(LongTaskMessage(attributes: [:], longTask: longTask)), from: core)
        }

        // When
        flushProfileOnBackground(profiler, at: dateProvider.now, serverTimeOffset: serverTimeOffset)

        // Then
        let metadata = try XCTUnwrap(core.metadata.first as? ProfileAttachments)
        let rumEvents = try typedRUMEvents(from: metadata)
        let hangIDs = ["overlapping-hang", "first-boundary-hang", "boundary-hang", "overflow-hang"]
        let longTaskIDs = ["overlapping-long-task", "first-boundary-long-task", "boundary-long-task"]
        XCTAssertEqual(eventIDs(ofType: "error", in: rumEvents), hangIDs)
        XCTAssertEqual(eventIDs(ofType: "long_task", in: rumEvents), longTaskIDs)
        let event = try XCTUnwrap(core.events.first as? ProfileEvent)
        XCTAssertEqual(event.start.timeIntervalSince1970, originalStart + serverTimeOffset, accuracy: 0.001)
        XCTAssertEqual(event.end.timeIntervalSince1970, originalEnd + serverTimeOffset, accuracy: 0.001)
        XCTAssertEqual(event.additionalAttributes?[RUMCoreContext.IDs.errorID] as? [String], hangIDs)
        XCTAssertEqual(event.additionalAttributes?[RUMCoreContext.IDs.longTaskID] as? [String], longTaskIDs)
    }

    func testApplicationDidEnterBackground_keepsVital_whenAllDurationEventsStartAfterLastSample() throws {
        // Given
        let dateProvider = DateProviderMock()
        let profiler = continuousProfiler(continuousProfilingSampled: true, dateProvider: dateProvider)
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        dd_profiler_stop()
        addSampleToCurrentProfile()
        let profile = try XCTUnwrap(dd_profiler_get_profile())
        let afterLastSample = dd_pprof_get_end_timestamp_s(profile) + 60
        let vital = Vital.mockWith(id: "vital-id", operationKey: nil, stepType: nil, date: dateProvider.now)
        let hang = durationEvent(id: "late-hang", type: .error, startingAt: afterLastSample)
        let longTask = durationEvent(id: "late-long-task", type: .longTask, startingAt: afterLastSample)
        _ = profiler.receive(message: .payload(OperationMessage(attributes: [:], operation: vital)), from: core)
        _ = profiler.receive(message: .payload(AppHangMessage(attributes: [:], hang: hang)), from: core)
        _ = profiler.receive(message: .payload(LongTaskMessage(attributes: [:], longTask: longTask)), from: core)

        // When
        flushProfileOnBackground(profiler, at: dateProvider.now)

        // Then
        let metadata = try XCTUnwrap(core.metadata.first as? ProfileAttachments)
        let rumEvents = try typedRUMEvents(from: metadata)
        XCTAssertEqual(rumEvents.count, 1)
        XCTAssertEqual(eventIDs(ofType: "vital", in: rumEvents), [vital.id])
        let event = try XCTUnwrap(core.events.first as? ProfileEvent)
        XCTAssertEqual(event.additionalAttributes?[RUMCoreContext.IDs.vitalID] as? [String], [vital.id])
        XCTAssertEqual(event.additionalAttributes?[RUMCoreContext.IDs.errorID] as? [String], [])
        XCTAssertEqual(event.additionalAttributes?[RUMCoreContext.IDs.longTaskID] as? [String], [])
    }
}

// MARK: - Sampling Decisions

extension DatadogProfilerTests {
    func testContinuousProfiler_doesNotStartProfilerAtInit_whenWaitingForInitialContext() {
        // Given
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_NOT_CREATED)

        // When
        let profiler = continuousProfiler()

        // Then
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_NOT_CREATED)
        withExtendedLifetime(profiler) {}
    }

    func testContinuousProfiler_doesNotStartProfilerAtInit_whenInitialConditionsPreventProfiling() {
        // Given
        core = PassthroughCoreMock(context: .mockWith(applicationStateHistory: .mockAppInBackground()))
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_NOT_CREATED)

        // When
        let profiler = continuousProfiler()

        // Then
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_NOT_CREATED)
        withExtendedLifetime(profiler) {}
    }

    func testContinuousProfiler_discardsAccumulatedRUMData_whenRuntimeConditionsPreventProfiling() throws {
        // Given
        let dateProvider = DateProviderMock()
        let profilingSamplerProvider = profilingSamplerProvider(isContinuousProfiling: true)
        profilingSamplerProvider.updateWith(
            deterministicSampler: DeterministicSampler(uuid: .mockRandom(), samplingRate: .maxSampleRate)
        )
        let profiler = continuousProfiler(
            profilingSamplerProvider: profilingSamplerProvider,
            dateProvider: dateProvider
        )
        let rumContext = RUMCoreContext.mockWith(sessionSampleRate: .maxSampleRate)
        core.context = .mockWith(
            applicationStateHistory: .mockAppInForeground(),
            additionalContext: [rumContext]
        )
        connectMessageReceiver(to: profiler, profilingSamplerProvider: profilingSamplerProvider)
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_RUNNING)

        let staleVital = Vital.mockWith(id: "stale-vital", stepType: nil)
        let ongoingOperation = Vital.mockWith(
            id: "ongoing-operation",
            name: "operation",
            stepType: .start,
            date: dateProvider.now
        )
        let staleHang = DurationEvent(id: "stale-hang", type: .error, start: 0, duration: 500)
        let staleLongTask = DurationEvent(id: "stale-long-task", type: .longTask, start: 0, duration: 100)
        _ = profiler.receive(
            message: .payload(OperationMessage(attributes: mockRandomAttributes(), operation: staleVital)),
            from: core
        )
        _ = profiler.receive(
            message: .payload(OperationMessage(attributes: mockRandomAttributes(), operation: ongoingOperation)),
            from: core
        )
        _ = profiler.receive(
            message: .payload(AppHangMessage(attributes: mockRandomAttributes(), hang: staleHang)),
            from: core
        )
        _ = profiler.receive(
            message: .payload(LongTaskMessage(attributes: mockRandomAttributes(), longTask: staleLongTask)),
            from: core
        )
        flushQueue()

        // When
        core.context = .mockWith(
            applicationStateHistory: .mockAppInForeground(),
            isLowPowerModeEnabled: true,
            additionalContext: [rumContext]
        )
        flushQueue()
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_STOPPED)

        core.context = .mockWith(
            applicationStateHistory: .mockAppInForeground(),
            isLowPowerModeEnabled: false,
            additionalContext: [rumContext]
        )
        flushQueue()
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_RUNNING)
        addSampleToCurrentProfile()

        let endOperation = Vital.mockWith(
            name: ongoingOperation.name,
            operationKey: ongoingOperation.operationKey,
            stepType: .end,
            date: dateProvider.now.addingTimeInterval(1)
        )
        _ = profiler.receive(
            message: .payload(OperationMessage(attributes: mockRandomAttributes(), operation: endOperation)),
            from: core
        )
        flushQueue()

        waitForProfileWrite {
            core.context = .mockWith(
                applicationStateHistory: .mockWith(
                    initialState: .active,
                    date: dateProvider.now.addingTimeInterval(-1),
                    transitions: [(state: .background, date: dateProvider.now)]
                ),
                additionalContext: [rumContext]
            )
        }

        // Then
        let metadata = try XCTUnwrap(core.metadata.first as? ProfileAttachments)
        let rumEvents = try typedRUMEvents(from: metadata)
        XCTAssertEqual(eventIDs(ofType: "vital", in: rumEvents), [ongoingOperation.id])
        XCTAssertTrue(eventIDs(ofType: "error", in: rumEvents).isEmpty)
        XCTAssertTrue(eventIDs(ofType: "long_task", in: rumEvents).isEmpty)
        withExtendedLifetime(profiler) {}
    }

    func testReceiveContext_startsContinuousProfiler_whenSamplingDecisionIsNotReceived() {
        // Given
        core = PassthroughCoreMock(context: .mockWith(applicationStateHistory: .mockAppInBackground()))
        let profilingSamplerProvider = profilingSamplerProvider(isContinuousProfiling: true)
        let profiler = continuousProfiler(profilingSamplerProvider: profilingSamplerProvider)
        connectMessageReceiver(to: profiler, profilingSamplerProvider: profilingSamplerProvider)
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_NOT_CREATED)

        // When
        core.context = .mockWith(applicationStateHistory: .mockAppInForeground())
        flushQueue()

        // Then
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_RUNNING)
        withExtendedLifetime(profiler) {}
    }

    func testReceiveContext_startsContinuousProfiler_whenSessionIsSampledIn() {
        // Given
        core = PassthroughCoreMock(context: .mockWith(applicationStateHistory: .mockAppInBackground()))
        let profilingSamplerProvider = profilingSamplerProvider(isContinuousProfiling: true)
        let profiler = continuousProfiler(profilingSamplerProvider: profilingSamplerProvider)
        connectMessageReceiver(to: profiler, profilingSamplerProvider: profilingSamplerProvider)
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_NOT_CREATED)

        // When
        core.context = .mockWith(
            applicationStateHistory: .mockAppInForeground(),
            additionalContext: [RUMCoreContext.mockWith(sessionSampleRate: .maxSampleRate)]
        )
        flushQueue()

        // Then
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_RUNNING)
        withExtendedLifetime(profiler) {}
    }

    func testReceiveContext_stopsContinuousProfiler_whenNextRUMSessionSamplesOutWithoutAppLaunch() {
        // Given: continuous profiling is running for the first RUM session.
        core = PassthroughCoreMock(context: .mockWith(applicationStateHistory: .mockAppInBackground()))
        let profilingSamplerProvider = profilingSamplerProvider(isContinuousProfiling: true)
        let profiler = continuousProfiler(profilingSamplerProvider: profilingSamplerProvider)
        connectMessageReceiver(to: profiler, profilingSamplerProvider: profilingSamplerProvider)
        core.context = .mockWith(
            applicationStateHistory: .mockAppInForeground(),
            additionalContext: [RUMCoreContext.mockWith(sessionID: UUID(), sessionSampleRate: 100)]
        )
        flushQueue()
        XCTAssertFalse(profilingSamplerProvider.isAppLaunchProfilingAvailable)
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_RUNNING)
        addSampleToCurrentProfile()

        // When: a new RUM session samples out without an app state change.
        core.context = .mockWith(
            applicationStateHistory: .mockAppInForeground(),
            additionalContext: [RUMCoreContext.mockWith(sessionID: UUID(), sessionSampleRate: 0)]
        )
        flushQueue()

        // Then: the previous session's native profile is stopped and discarded.
        XCTAssertEqual(profilingSamplerProvider.continuousProfilingSampled, false)
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_STOPPED)
        XCTAssertEqual(dd_pprof_sample_count(dd_profiler_get_profile()), 0)
        XCTAssertTrue(core.metadata.isEmpty)

        // When: the next RUM session samples in with the app still foregrounded.
        core.context = .mockWith(
            applicationStateHistory: .mockAppInForeground(),
            additionalContext: [RUMCoreContext.mockWith(sessionID: UUID(), sessionSampleRate: 100)]
        )
        flushQueue()

        // Then: continuous profiling restarts without using the initial grace period.
        XCTAssertEqual(profilingSamplerProvider.continuousProfilingSampled, true)
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_RUNNING)
        withExtendedLifetime(profiler) {}
    }

    func testReceiveContext_stopsWithoutWriting_whenSessionSamplesOutBeforeTTID() {
        // Given
        core = PassthroughCoreMock(context: .mockWith(applicationStateHistory: .mockAppInBackground()))
        let profilingSamplerProvider = profilingSamplerProvider(isContinuousProfiling: true)
        let dateProvider = DateProviderMock()
        let profiler = continuousProfiler(
            profilingSamplerProvider: profilingSamplerProvider,
            dateProvider: dateProvider
        )
        connectMessageReceiver(to: profiler, profilingSamplerProvider: profilingSamplerProvider)
        core.context = .mockWith(
            applicationStateHistory: .mockAppInForeground()
        )
        flushQueue()
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_RUNNING)
        let optimisticTrace = UnsafeMutablePointer<stack_trace_t>.allocate(capacity: 1)
        optimisticTrace.pointee = .mockWith(
            tid: 1,
            addresses: [0x100001000],
            timestamp: clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
        )
        dd_pprof_add_samples(dd_profiler_get_profile(), optimisticTrace, 1)
        dd_free(optimisticTrace)
        XCTAssertGreaterThan(dd_pprof_sample_count(dd_profiler_get_profile()), 0)

        // When - continuous profiling samples out before TTID.
        core.context = .mockWith(
            applicationStateHistory: .mockAppInForeground(),
            additionalContext: [RUMCoreContext.mockWith(sessionSampleRate: 0)]
        )
        flushQueue()

        // Then
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_STOPPED)
        XCTAssertEqual(dd_pprof_sample_count(dd_profiler_get_profile()), 0)

        // When - TTID arrives before the app moves to background.
        _ = profiler.receive(
            message: .payload(TTIDMessage(attributes: mockRandomAttributes(), ttid: .mockWith(stepType: nil))),
            from: core
        )

        waitForProfileWrite(expectingWrite: false, timeout: 0.15) {
            core.context = .mockWith(
                applicationStateHistory: .mockWith(
                    initialState: .active,
                    date: dateProvider.now.addingTimeInterval(-1),
                    transitions: [(state: .background, date: dateProvider.now)]
                ),
                additionalContext: [RUMCoreContext.mockWith(sessionSampleRate: 0)]
            )
            flushQueue()
        }

        // Then - TTID alone does not admit the stopped optimistic profile as custom profiling.
        XCTAssertTrue(core.metadata.isEmpty)
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_STOPPED)
        withExtendedLifetime(profiler) {}
    }

    func testReceiveContext_writesAppLaunchProfile_whenTTIDPrecedesContinuousSamplingOut() throws {
        // Given
        core = PassthroughCoreMock(context: .mockWith(applicationStateHistory: .mockAppInBackground()))
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        let profilingSamplerProvider = ProfilingSamplerProvider(
            continuousSampleRate: 50,
            appLaunchSampleRate: 100
        )
        let profiler = continuousProfiler(profilingSamplerProvider: profilingSamplerProvider)
        connectMessageReceiver(to: profiler, profilingSamplerProvider: profilingSamplerProvider)
        core.context = .mockWith(applicationStateHistory: .mockAppInForeground())
        flushQueue()
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_RUNNING)
        addSampleToCurrentProfile()

        let launchVital = Vital.mockWith(id: "ttid-id", name: "time_to_initial_display", stepType: nil)
        _ = profiler.receive(
            message: .payload(TTIDMessage(attributes: mockRandomAttributes(), ttid: launchVital)),
            from: core
        )
        flushQueue()
        XCTAssertTrue(core.metadata.isEmpty)

        // When - RUM samples in, but continuous profiling samples out after TTID.
        waitForProfileWrite(timeout: 1.0) {
            core.context = .mockWith(
                applicationStateHistory: .mockAppInForeground(),
                additionalContext: [
                    RUMCoreContext.mockWith(
                        sessionID: UUID(uuidString: "A1B2C3D4-E5F6-7890-ABCD-D860B2B9437A")!,
                        sessionSampleRate: 100
                    )
                ]
            )
        }

        // Then - the already captured TTID is written as the standalone app-launch profile.
        XCTAssertEqual(profilingSamplerProvider.appLaunchProfilingSampled, true)
        XCTAssertEqual(profilingSamplerProvider.continuousProfilingSampled, false)
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_STOPPED)
        let metadata = try XCTUnwrap(core.metadata.first as? ProfileAttachments)
        let rumEvents = try typedRUMEvents(from: metadata)
        XCTAssertEqual(eventIDs(ofType: "vital", in: rumEvents), ["ttid-id"])
        let event = try XCTUnwrap(core.events.first as? ProfileEvent)
        XCTAssertTrue(event.tags.contains("operation:application_launch"))
        withExtendedLifetime(profiler) {}
    }

    func testReceiveContext_discardsAppLaunchProfile_whenTTIDPrecedesRUMSamplingOut() {
        // Given
        core = PassthroughCoreMock(context: .mockWith(applicationStateHistory: .mockAppInBackground()))
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        let profilingSamplerProvider = profilingSamplerProvider(isContinuousProfiling: true, isAppLaunchProfilingEnabled: true)
        let profiler = continuousProfiler(profilingSamplerProvider: profilingSamplerProvider)
        connectMessageReceiver(to: profiler, profilingSamplerProvider: profilingSamplerProvider)
        core.context = .mockWith(applicationStateHistory: .mockAppInForeground())
        flushQueue()
        addSampleToCurrentProfile()

        // When - TTID arrives before RUM shares its sampling decision.
        _ = profiler.receive(
            message: .payload(TTIDMessage(attributes: mockRandomAttributes(), ttid: .mockWith(stepType: nil))),
            from: core
        )
        flushQueue()
        XCTAssertNil(profilingSamplerProvider.appLaunchProfilingSampled)
        XCTAssertTrue(core.metadata.isEmpty)

        // When - RUM samples out.
        core.context = .mockWith(
            applicationStateHistory: .mockAppInForeground(),
            additionalContext: [RUMCoreContext.mockWith(sessionSampleRate: 0)]
        )
        flushQueue()

        // Then - neither the saved TTID nor the launch samples are uploaded.
        XCTAssertEqual(profilingSamplerProvider.appLaunchProfilingSampled, false)
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_STOPPED)
        XCTAssertEqual(dd_pprof_sample_count(dd_profiler_get_profile()), 0)
        XCTAssertTrue(core.events.isEmpty)
        XCTAssertTrue(core.metadata.isEmpty)
        withExtendedLifetime(profiler) {}
    }

    func testReceiveContext_discardsAppLaunchProfile_whenRUMSessionSamplesOutBeforeVital() {
        // Given
        core = PassthroughCoreMock(context: .mockWith(applicationStateHistory: .mockAppInBackground()))
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        let profilingSamplerProvider = profilingSamplerProvider(isContinuousProfiling: true, isAppLaunchProfilingEnabled: true)
        let profiler = continuousProfiler(profilingSamplerProvider: profilingSamplerProvider)
        connectMessageReceiver(to: profiler, profilingSamplerProvider: profilingSamplerProvider)
        core.context = .mockWith(applicationStateHistory: .mockAppInForeground())
        flushQueue()
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_RUNNING)
        addSampleToCurrentProfile()

        // When - the RUM session samples out before TTID.
        core.context = .mockWith(
            applicationStateHistory: .mockAppInForeground(),
            additionalContext: [RUMCoreContext.mockWith(sessionSampleRate: 0)]
        )
        flushQueue()

        // Then - its launch samples are discarded immediately.
        XCTAssertEqual(profilingSamplerProvider.appLaunchProfilingSampled, false)
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_STOPPED)
        XCTAssertEqual(dd_pprof_sample_count(dd_profiler_get_profile()), 0)

        // When - TTID is processed.
        _ = profiler.receive(
            message: .payload(TTIDMessage(
                attributes: mockRandomAttributes(),
                ttid: .mockWith(id: "ttid-id", stepType: nil)
            )),
            from: core
        )
        flushQueue()

        // Then - no app-launch profile is uploaded.
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_STOPPED)
        XCTAssertTrue(core.events.isEmpty)
        XCTAssertTrue(core.metadata.isEmpty)
        withExtendedLifetime(profiler) {}
    }

    func testReceiveContext_preservesLaunchSamples_whenTTIDFollowsWhileProfilerQueueIsBacklogged() throws {
        // Given
        core = PassthroughCoreMock(context: .mockWith(applicationStateHistory: .mockAppInBackground()))
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        let profilingSamplerProvider = ProfilingSamplerProvider(
            continuousSampleRate: 50,
            appLaunchSampleRate: 100
        )
        let profiler = continuousProfiler(profilingSamplerProvider: profilingSamplerProvider)
        connectMessageReceiver(to: profiler, profilingSamplerProvider: profilingSamplerProvider)
        core.context = .mockWith(applicationStateHistory: .mockAppInForeground())
        flushQueue()
        dd_profiler_stop()
        addSampleToCurrentProfile()

        let queueGate = DispatchSemaphore(value: 0)
        profilerQueue.async {
            queueGate.wait()
        }

        // When - RUM samples in, continuous profiling samples out, and TTID arrives while the queue is blocked.
        waitForProfileWrite(timeout: 1.0) {
            core.context = .mockWith(
                applicationStateHistory: .mockAppInForeground(),
                additionalContext: [
                    RUMCoreContext.mockWith(
                        sessionID: UUID(uuidString: "A1B2C3D4-E5F6-7890-ABCD-D860B2B9437A")!,
                        sessionSampleRate: 100
                    )
                ]
            )
            _ = profiler.receive(
                message: .payload(TTIDMessage(
                    attributes: mockRandomAttributes(),
                    ttid: .mockWith(id: "ttid-id", stepType: nil)
                )),
                from: core
            )
            queueGate.signal()
        }
        flushQueue()

        // Then - the earlier context observes TTID only when its queued work is processed,
        // preserving the original native launch samples for the TTID harvest.
        XCTAssertEqual(profilingSamplerProvider.appLaunchProfilingSampled, true)
        XCTAssertEqual(profilingSamplerProvider.continuousProfilingSampled, false)
        XCTAssertEqual(core.events.count, 1)
        let metadata = try XCTUnwrap(core.metadata.first as? ProfileAttachments)
        XCTAssertEqual(
            eventIDs(ofType: "vital", in: try typedRUMEvents(from: metadata)),
            ["ttid-id"]
        )

        let pprof = try XCTUnwrap(metadata.pprofs.first { $0.filename == ProfileAttachments.Constants.pprofFilename }?.data)
        let unpackedProfile = try XCTUnwrap(pprof.withUnsafeBytes { bytes in
            perftools__profiles__profile__unpack(
                nil,
                pprof.count,
                bytes.bindMemory(to: UInt8.self).baseAddress
            )
        })
        defer { perftools__profiles__profile__free_unpacked(unpackedProfile, nil) }
        XCTAssertGreaterThan(unpackedProfile.pointee.n_sample, 0)
        withExtendedLifetime(profiler) {}
    }

    func testReceiveContext_discardsLateStartedProfile_whenNativeProfilerDidNotStartAtLaunch() {
        // Given - launch profiling sampled out before the SDK initialized.
        core = PassthroughCoreMock(context: .mockWith(applicationStateHistory: .mockAppInBackground()))
        dd_profiler_start_testing(0, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        let profilingSamplerProvider = profilingSamplerProvider(isContinuousProfiling: true, isAppLaunchProfilingEnabled: true)
        let profiler = continuousProfiler(profilingSamplerProvider: profilingSamplerProvider)
        connectMessageReceiver(to: profiler, profilingSamplerProvider: profilingSamplerProvider)

        // Continuous profiling starts later while waiting for the RUM sampling decision.
        core.context = .mockWith(applicationStateHistory: .mockAppInForeground())
        flushQueue()
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_RUNNING)
        XCTAssertFalse(dd_profiler_was_started_at_launch())

        let partialTrace = UnsafeMutablePointer<stack_trace_t>.allocate(capacity: 1)
        partialTrace.pointee = .mockWith(
            tid: 1,
            addresses: [0x100001000],
            timestamp: clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
        )
        dd_pprof_add_samples(dd_profiler_get_profile(), partialTrace, 1)
        dd_free(partialTrace)
        XCTAssertGreaterThan(dd_pprof_sample_count(dd_profiler_get_profile()), 0)

        _ = profiler.receive(
            message: .payload(TTIDMessage(attributes: mockRandomAttributes(), ttid: .mockWith(stepType: nil))),
            from: core
        )
        flushQueue()
        XCTAssertTrue(core.metadata.isEmpty)

        // When - the RUM session samples continuous profiling out.
        core.context = .mockWith(
            applicationStateHistory: .mockAppInForeground(),
            additionalContext: [RUMCoreContext.mockWith(sessionSampleRate: 0)]
        )
        flushQueue()

        // Then - the partial profile is discarded instead of being labeled as app launch.
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_STOPPED)
        XCTAssertEqual(dd_pprof_sample_count(dd_profiler_get_profile()), 0)
        XCTAssertTrue(core.events.isEmpty)
        XCTAssertTrue(core.metadata.isEmpty)
        withExtendedLifetime(profiler) {}
    }

    func testReceiveContext_preservesLaunchSamplesUntilTTID_whenOnlyAppLaunchProfilingIsEnabled() throws {
        // Given - native launch profiling starts before the SDK receives its first foreground context.
        core = PassthroughCoreMock(context: .mockWith(applicationStateHistory: .mockAppInBackground()))
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        let profiler = customProfiler(isAppLaunchProfilingEnabled: true)

        let launchTrace = UnsafeMutablePointer<stack_trace_t>.allocate(capacity: 1)
        launchTrace.pointee = .mockWith(
            tid: 1,
            addresses: [0x100001000],
            timestamp: clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
        )
        dd_pprof_add_samples(dd_profiler_get_profile(), launchTrace, 1)
        dd_free(launchTrace)
        XCTAssertGreaterThan(dd_pprof_sample_count(dd_profiler_get_profile()), 0)

        // When - the foreground context arrives with continuous profiling disabled.
        core.context = .mockWith(
            applicationStateHistory: .mockAppInForeground(),
            additionalContext: [RUMCoreContext.mockWith(sessionSampleRate: 100)]
        )
        _ = profiler.receive(message: .context(core.context), from: core)
        flushQueue()

        // Then - sampling stops, but the captured launch profile remains available for TTID.
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_STOPPED)
        XCTAssertGreaterThan(dd_pprof_sample_count(dd_profiler_get_profile()), 0)

        // When - TTID arrives within the app-launch grace period.
        waitForProfileWrite(timeout: 1.0) {
            _ = profiler.receive(
                message: .payload(TTIDMessage(
                    attributes: mockRandomAttributes(),
                    ttid: .mockWith(id: "ttid-id", stepType: nil)
                )),
                from: core
            )
            flushQueue()
        }

        // Then - the preserved profile is written as the app-launch profile.
        XCTAssertEqual(core.events.count, 1)
        let metadata = try XCTUnwrap(core.metadata.first as? ProfileAttachments)
        XCTAssertEqual(
            eventIDs(ofType: "vital", in: try typedRUMEvents(from: metadata)),
            ["ttid-id"]
        )
        let event = try XCTUnwrap(core.events.first as? ProfileEvent)
        XCTAssertTrue(event.tags.contains("operation:application_launch"))
        withExtendedLifetime(profiler) {}
    }

    func testReceiveContext_discardsLaunchSamples_whenTTIDGracePeriodHasExpired() {
        // Given
        let dateProvider = DateProviderMock()
        let clock = CPUProfilerMonotonicClockMock()
        core = PassthroughCoreMock(context: .mockWith(applicationStateHistory: .mockAppInBackground()))
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        let profiler = customProfiler(
            isAppLaunchProfilingEnabled: true,
            dateProvider: dateProvider,
            monotonicClock: clock
        )

        let launchTrace = UnsafeMutablePointer<stack_trace_t>.allocate(capacity: 1)
        launchTrace.pointee = .mockWith(
            tid: 1,
            addresses: [0x100001000],
            timestamp: clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
        )
        dd_pprof_add_samples(dd_profiler_get_profile(), launchTrace, 1)
        dd_free(launchTrace)
        XCTAssertGreaterThan(dd_pprof_sample_count(dd_profiler_get_profile()), 0)

        dateProvider.now = dateProvider.now.addingTimeInterval(DatadogProfiler.Constants.cutOffTime + 1)
        clock.elapsedTime = DatadogProfiler.Constants.cutOffTime + 1

        // When
        core.context = .mockWith(applicationStateHistory: .mockAppInForeground())
        _ = profiler.receive(message: .context(core.context), from: core)
        flushQueue()

        // Then
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_STOPPED)
        XCTAssertEqual(dd_pprof_sample_count(dd_profiler_get_profile()), 0)
        XCTAssertTrue(core.metadata.isEmpty)
        withExtendedLifetime(profiler) {}
    }

    func testReceiveOperationStart_afterContinuousProfilingSamplesOut_doesNotStartCustomProfiling() {
        // Given
        core = PassthroughCoreMock(context: .mockWith(applicationStateHistory: .mockAppInBackground()))
        let profilingSamplerProvider = profilingSamplerProvider(isContinuousProfiling: true)
        let dateProvider = DateProviderMock()
        let profiler = continuousProfiler(
            profilingSamplerProvider: profilingSamplerProvider,
            dateProvider: dateProvider
        )
        connectMessageReceiver(to: profiler, profilingSamplerProvider: profilingSamplerProvider)
        core.context = .mockWith(applicationStateHistory: .mockAppInForeground())
        flushQueue()
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_RUNNING)
        _ = profiler.receive(
            message: .payload(TTIDMessage(attributes: mockRandomAttributes(), ttid: .mockWith(stepType: nil))),
            from: core
        )

        core.context = .mockWith(
            applicationStateHistory: .mockAppInForeground(),
            additionalContext: [RUMCoreContext.mockWith(sessionSampleRate: 0)]
        )
        flushQueue()
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_STOPPED)

        let startOperation = Vital.mockWith(stepType: .start, date: dateProvider.now)

        // When
        _ = profiler.receive(
            message: .payload(OperationMessage(attributes: mockRandomAttributes(), operation: startOperation)),
            from: core
        )
        flushQueue()

        // Then
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_STOPPED)
        withExtendedLifetime(profiler) {}
    }

    func testReceiveOperationStartWhenContinuousProfilingSamplesOut_doesNotStartProfiler() {
        // Given
        dd_profiler_start_testing(0, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        let dateProvider = DateProviderMock()
        let profilingSamplerProvider = profilingSamplerProvider(isContinuousProfiling: true)
        profilingSamplerProvider.updateWith(
            deterministicSampler: DeterministicSampler(uuid: .mockRandom(), samplingRate: 0)
        )
        let profiler = continuousProfiler(
            profilingSamplerProvider: profilingSamplerProvider,
            dateProvider: dateProvider
        )
        shareCurrentContext(with: profiler)
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_NOT_STARTED)

        let startOperation = Vital.mockWith(stepType: .start, date: dateProvider.now)

        // When
        _ = profiler.receive(
            message: .payload(OperationMessage(attributes: mockRandomAttributes(), operation: startOperation)),
            from: core
        )
        flushQueue()

        // Then
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_NOT_STARTED)
        withExtendedLifetime(profiler) {}
    }

    func testTimer_stopsContinuousProfiler_whenSamplingDecisionIsNotReceived_andGraceExpires() {
        // Given
        core = PassthroughCoreMock(context: .mockWith(applicationStateHistory: .mockAppInBackground()))
        let profilingSamplerProvider = profilingSamplerProvider(isContinuousProfiling: true)
        let profiler = continuousProfiler(
            profilingSamplerProvider: profilingSamplerProvider,
            profilingInterval: 0.05,
            minProfileDuration: 0
        )
        connectMessageReceiver(to: profiler, profilingSamplerProvider: profilingSamplerProvider)
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_NOT_CREATED)

        // When
        core.context = .mockWith(applicationStateHistory: .mockAppInForeground())
        flushQueue()
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_RUNNING)
        waitUntil(timeout: 1.0) {
            dd_profiler_get_status() == DD_PROFILER_STATUS_STOPPED
        }

        // Then
        XCTAssertTrue(core.metadata.isEmpty)
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_STOPPED)
        withExtendedLifetime(profiler) {}
    }

    func testFirstPeriodicCaptureStopsProfilerWhenSamplingDecisionIsNotReceived() {
        let provider = profilingSamplerProvider(isContinuousProfiling: true)
        let profiler = continuousProfiler(profilingSamplerProvider: provider)
        shareCurrentContext(with: profiler)
        XCTAssertNil(provider.continuousProfilingSampled)
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_RUNNING)
        let completed = expectation(description: "first capture expires the initial sampling grace")
        completed.assertForOverFulfill = true

        profiler.captureSnapshot(scheduledFor: .now()) { snapshot in
            XCTAssertNil(snapshot)
            completed.fulfill()
        }
        wait(for: [completed], timeout: 1)
        flushQueue()

        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_STOPPED)
        XCTAssertTrue(core.events.isEmpty)
        XCTAssertTrue(core.metadata.isEmpty)
        withExtendedLifetime(profiler) {}
    }

    func testCustomToContinuousSamplingChangeKeepsCurrentWindowDeadline() {
        let writer = ProfileWriter(featureScope: core.scope(for: ProfilerFeature.self))
        let scheduler = ProfilingScheduler(writer: writer, profilingInterval: 1)
        let memory = EmptyProfileSnapshotProvider()
        scheduler.startPeriodic(for: memory)
        defer { scheduler.stopPeriodic(for: memory) }
        let phase = expectation(description: "custom begins partway through shared interval")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.35) { phase.fulfill() }
        wait(for: [phase], timeout: 2)
        let provider = ProfilingSamplerProvider(continuousSampleRate: 50)
        let sampledOut = RUMCoreContext.mockWith(
            sessionID: UUID(uuidString: "A1B2C3D4-E5F6-7890-ABCD-D860B2B9437A")!,
            sessionSampleRate: 100
        )
        provider.updateWith(deterministicSampler: sampledOut.sessionSampler)
        XCTAssertEqual(provider.continuousProfilingSampled, false)
        let profiler = continuousProfiler(
            profilingSamplerProvider: provider,
            writer: writer,
            scheduler: scheduler,
            profilingInterval: 1,
            minProfileDuration: 0,
            dateProvider: SystemDateProvider()
        )
        core.context = .mockWith(
            applicationStateHistory: .mockAppInForeground(),
            additionalContext: [sampledOut]
        )
        shareCurrentContext(with: profiler)
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        let start = Vital.mockWith(stepType: .start, date: Date())
        _ = profiler.receive(message: .payload(OperationMessage(attributes: [:], operation: start)), from: core)
        flushQueue()
        addSampleToCurrentProfile()
        let switchMode = expectation(description: "shared tick passes before mode transition")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.7) { switchMode.fulfill() }
        wait(for: [switchMode], timeout: 2)
        XCTAssertTrue(core.metadata.isEmpty)
        provider.updateWith(deterministicSampler: DeterministicSampler(seed: 0, samplingRate: 100))
        XCTAssertEqual(provider.continuousProfilingSampled, true)
        core.context = .mockWith(
            applicationStateHistory: .mockAppInForeground(),
            additionalContext: [RUMCoreContext.mockWith(sessionSampleRate: 100)]
        )
        waitForProfileWrite(timeout: 0.45) { shareCurrentContext(with: profiler) }
        XCTAssertFalse(core.metadata.isEmpty, "The current native window must close by its existing maximum deadline")
        withExtendedLifetime(profiler) {}
    }

    func testSharedTickCancelsCPUDeadlineForClosedWindow() {
        let writer = ProfileWriter(featureScope: core.scope(for: ProfilerFeature.self))
        let scheduler = ProfilingScheduler(writer: writer, profilingInterval: 0.8)
        let memory = EmptyProfileSnapshotProvider()
        scheduler.startPeriodic(for: memory)
        defer { scheduler.stopPeriodic(for: memory) }
        let halfway = expectation(description: "custom CPU starts between shared ticks")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.4) { halfway.fulfill() }
        wait(for: [halfway], timeout: 2)
        let provider = ProfilingSamplerProvider(continuousSampleRate: 50)
        let sampledOut = RUMCoreContext.mockWith(
            sessionID: UUID(uuidString: "A1B2C3D4-E5F6-7890-ABCD-D860B2B9437A")!,
            sessionSampleRate: 100
        )
        provider.updateWith(deterministicSampler: sampledOut.sessionSampler)
        let profiler = continuousProfiler(
            profilingSamplerProvider: provider,
            writer: writer,
            scheduler: scheduler,
            profilingInterval: 1,
            minProfileDuration: 0,
            dateProvider: SystemDateProvider()
        )
        core.context = .mockWith(
            applicationStateHistory: .mockAppInForeground(),
            additionalContext: [sampledOut]
        )
        shareCurrentContext(with: profiler)
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        let start = Vital.mockWith(stepType: .start, date: Date())
        _ = profiler.receive(message: .payload(OperationMessage(attributes: [:], operation: start)), from: core)
        flushQueue()
        addSampleToCurrentProfile()

        provider.updateWith(deterministicSampler: DeterministicSampler(seed: 0, samplingRate: 100))
        core.context = .mockWith(
            applicationStateHistory: .mockAppInForeground(),
            additionalContext: [RUMCoreContext.mockWith(sessionSampleRate: 100)]
        )
        waitForProfileWrite(timeout: 1) { shareCurrentContext(with: profiler) }
        addSampleToCurrentProfile()
        waitForProfileWrite(expectingWrite: false, timeout: 0.7) {}
        flushQueue()

        XCTAssertEqual(core.metadata.count, 1, "The shared tick must cancel the closed window's CPU deadline")
        withExtendedLifetime(profiler) {}
    }

    func testPeriodicCaptureReturnsOwnedSnapshotWithoutWriting() throws {
        let profiler = continuousProfiler(continuousProfilingSampled: true, minProfileDuration: 0)
        let rumContext = RUMCoreContext.mockWith(
            applicationID: "captured-application",
            sessionID: .mockRandom(),
            viewID: "captured-view",
            viewName: "Captured view"
        )
        core.context = .mockWith(
            applicationStateHistory: .mockAppInForeground(),
            additionalContext: [rumContext]
        )
        shareCurrentContext(with: profiler)
        let vital = Vital.mockWith(stepType: .start)
        _ = profiler.receive(
            message: .payload(OperationMessage(attributes: [RUMCoreContext.IDs.viewName: ["Event view"]], operation: vital)),
            from: core
        )
        flushQueue()
        addSampleToCurrentProfile()
        let captured = ReadWriteLock<ProfileSnapshot?>(wrappedValue: nil)
        let completed = expectation(description: "CPU snapshot captured")
        completed.assertForOverFulfill = true

        profiler.captureSnapshot(scheduledFor: .now()) { snapshot in
            captured.wrappedValue = snapshot
            completed.fulfill()
        }
        wait(for: [completed], timeout: 1)
        flushQueue()

        let snapshot = try XCTUnwrap(captured.wrappedValue)
        XCTAssertTrue(core.events.isEmpty)
        XCTAssertTrue(core.metadata.isEmpty)
        XCTAssertEqual(snapshot.attachment.filename, ProfileAttachments.Constants.pprofFilename)
        XCTAssertFalse(snapshot.attachment.data.isEmpty)
        XCTAssertEqual(snapshot.rumEvents.count, 1)
        XCTAssertEqual(snapshot.rumContext?.applicationID, rumContext.applicationID)
        XCTAssertEqual(snapshot.rumContext?.sessionID, rumContext.sessionID)
        XCTAssertEqual(snapshot.rumContext?.viewID, "captured-view")
        XCTAssertEqual(snapshot.attributes[RUMCoreContext.IDs.viewName] as? [String], ["Event view"])

        // Another capture and native destruction cannot invalidate the captured bytes or RUM context.
        addSampleToCurrentProfile()
        core.context.set(additionalContext: RUMCoreContext.mockWith(applicationID: "later-application"))
        shareCurrentContext(with: profiler)
        profiler.captureWindow(scheduledFor: .now())
        flushQueue()
        dd_profiler_stop()
        dd_profiler_destroy()

        let unpackedProfile = try XCTUnwrap(snapshot.attachment.data.withUnsafeBytes { bytes in
            perftools__profiles__profile__unpack(nil, bytes.count, bytes.bindMemory(to: UInt8.self).baseAddress)
        })
        defer { perftools__profiles__profile__free_unpacked(unpackedProfile, nil) }
        XCTAssertGreaterThan(unpackedProfile.pointee.n_sample, 0)
        XCTAssertEqual(snapshot.rumContext?.applicationID, rumContext.applicationID)
        withExtendedLifetime(profiler) {}
    }

    func testPeriodicCapturePreservesShortWindowUntilMinimumDurationDespiteWallClockJump() throws {
        let dateProvider = DateProviderMock()
        let clock = CPUProfilerMonotonicClockMock()
        let profiler = continuousProfiler(continuousProfilingSampled: true, dateProvider: dateProvider, monotonicClock: clock)
        let rumContext = RUMCoreContext.mockWith(sessionSampleRate: 100)
        core.context = .mockWith(
            serverTimeOffset: 0,
            applicationStateHistory: .mockAppInForeground(),
            additionalContext: [rumContext]
        )
        shareCurrentContext(with: profiler)
        let vital = Vital.mockWith(stepType: nil)
        _ = profiler.receive(message: .payload(OperationMessage(attributes: [:], operation: vital)), from: core)
        flushQueue()
        addSampleToCurrentProfile()
        let nativeProfile = try XCTUnwrap(dd_profiler_get_profile())
        let sampleCount = dd_pprof_sample_count(nativeProfile)
        let start = dd_pprof_get_start_timestamp_s(nativeProfile)
        dateProvider.now = dateProvider.now.addingTimeInterval(60)
        let skipped = expectation(description: "short CPU window retained")
        skipped.assertForOverFulfill = true

        profiler.captureSnapshot(scheduledFor: .now()) { snapshot in
            XCTAssertNil(snapshot)
            skipped.fulfill()
        }
        wait(for: [skipped], timeout: 1)
        flushQueue()

        XCTAssertTrue(dd_profiler_is_running())
        let retainedProfile = try XCTUnwrap(dd_profiler_get_profile())
        XCTAssertEqual(retainedProfile, nativeProfile)
        XCTAssertGreaterThanOrEqual(dd_pprof_sample_count(retainedProfile), sampleCount)
        XCTAssertTrue(core.events.isEmpty)
        XCTAssertTrue(core.metadata.isEmpty)
        let captured = ReadWriteLock<ProfileSnapshot?>(wrappedValue: nil)
        let completed = expectation(description: "CPU window reaches its minimum duration")
        completed.assertForOverFulfill = true

        clock.elapsedTime = DatadogProfiler.Constants.minProfileDuration
        profiler.captureSnapshot(scheduledFor: .now()) { snapshot in
            captured.wrappedValue = snapshot
            completed.fulfill()
        }
        wait(for: [completed], timeout: 1)
        flushQueue()

        let snapshot = try XCTUnwrap(captured.wrappedValue)
        XCTAssertEqual(snapshot.start.timeIntervalSince1970, start, accuracy: 0.000001)
        XCTAssertEqual(snapshot.rumContext?.sessionID, rumContext.sessionID)
        XCTAssertEqual(snapshot.rumEvents.compactMap { event -> String? in
            guard case .vital(let vital) = event else {
                return nil
            }
            return vital.id
        }, [vital.id])
        let unpackedProfile = try XCTUnwrap(snapshot.attachment.data.withUnsafeBytes { bytes in
            perftools__profiles__profile__unpack(nil, bytes.count, bytes.bindMemory(to: UInt8.self).baseAddress)
        })
        defer { perftools__profiles__profile__free_unpacked(unpackedProfile, nil) }
        XCTAssertGreaterThan(unpackedProfile.pointee.n_sample, 0)
        XCTAssertTrue(dd_profiler_is_running())
        XCTAssertTrue(core.events.isEmpty)
        XCTAssertTrue(core.metadata.isEmpty)

        let nextVital = Vital.mockWith(stepType: nil)
        _ = profiler.receive(message: .payload(OperationMessage(attributes: [:], operation: nextVital)), from: core)
        flushQueue()
        addSampleToCurrentProfile()
        let nextWindowSkipped = expectation(description: "next CPU window also respects its minimum duration")
        nextWindowSkipped.assertForOverFulfill = true
        profiler.captureSnapshot(scheduledFor: .now()) { snapshot in
            XCTAssertNil(snapshot)
            nextWindowSkipped.fulfill()
        }
        wait(for: [nextWindowSkipped], timeout: 1)
        XCTAssertGreaterThan(dd_pprof_sample_count(dd_profiler_get_profile()), 0)
        withExtendedLifetime(profiler) {}
    }

    func testPeriodicCaptureMeasuresMinimumDurationFromDelayedNativeStart() throws {
        let minProfileDuration: TimeInterval = 1
        let clock = CPUProfilerMonotonicClockMock()
        let profiler = continuousProfiler(
            continuousProfilingSampled: true,
            minProfileDuration: minProfileDuration,
            monotonicClock: clock
        )
        clock.elapsedTime = minProfileDuration
        XCTAssertFalse(dd_profiler_is_running())
        let rumContext = RUMCoreContext.mockWith(sessionSampleRate: 100)
        core.context = .mockWith(
            serverTimeOffset: 0,
            applicationStateHistory: .mockAppInForeground(),
            additionalContext: [rumContext]
        )
        shareCurrentContext(with: profiler)
        XCTAssertTrue(dd_profiler_is_running())
        let vital = Vital.mockWith(stepType: nil)
        _ = profiler.receive(message: .payload(OperationMessage(attributes: [:], operation: vital)), from: core)
        flushQueue()
        addSampleToCurrentProfile()
        let nativeProfile = try XCTUnwrap(dd_profiler_get_profile())
        let sampleCount = dd_pprof_sample_count(nativeProfile)
        let start = dd_pprof_get_start_timestamp_s(nativeProfile)
        let skipped = expectation(description: "new native recording remains shorter than its minimum duration")
        skipped.assertForOverFulfill = true

        profiler.captureSnapshot(scheduledFor: .now()) { snapshot in
            XCTAssertNil(snapshot)
            skipped.fulfill()
        }
        wait(for: [skipped], timeout: 1)
        flushQueue()

        XCTAssertTrue(dd_profiler_is_running())
        let retainedProfile = try XCTUnwrap(dd_profiler_get_profile())
        XCTAssertEqual(retainedProfile, nativeProfile)
        XCTAssertGreaterThanOrEqual(dd_pprof_sample_count(retainedProfile), sampleCount)
        XCTAssertTrue(core.events.isEmpty)
        XCTAssertTrue(core.metadata.isEmpty)
        let captured = ReadWriteLock<ProfileSnapshot?>(wrappedValue: nil)
        let completed = expectation(description: "delayed native recording reaches its minimum duration")
        completed.assertForOverFulfill = true

        clock.elapsedTime += minProfileDuration
        profiler.captureSnapshot(scheduledFor: .now()) { snapshot in
            captured.wrappedValue = snapshot
            completed.fulfill()
        }
        wait(for: [completed], timeout: 1)
        flushQueue()

        let snapshot = try XCTUnwrap(captured.wrappedValue)
        XCTAssertEqual(snapshot.start.timeIntervalSince1970, start, accuracy: 0.000001)
        XCTAssertFalse(snapshot.attachment.data.isEmpty)
        XCTAssertEqual(snapshot.rumContext?.sessionID, rumContext.sessionID)
        XCTAssertEqual(snapshot.rumEvents.compactMap { event -> String? in
            guard case .vital(let vital) = event else {
                return nil
            }
            return vital.id
        }, [vital.id])
        XCTAssertTrue(dd_profiler_is_running())
        XCTAssertTrue(core.events.isEmpty)
        XCTAssertTrue(core.metadata.isEmpty)
        withExtendedLifetime(profiler) {}
    }

    func testPeriodicCaptureCompletesOnceWhenItsScheduleIsStale() {
        let profiler = continuousProfiler(continuousProfilingSampled: true)
        shareCurrentContext(with: profiler)
        let completed = expectation(description: "stale CPU capture completed")
        completed.assertForOverFulfill = true

        profiler.captureSnapshot(scheduledFor: DispatchTime(uptimeNanoseconds: 0)) { snapshot in
            XCTAssertNil(snapshot)
            completed.fulfill()
        }
        wait(for: [completed], timeout: 1)
        flushQueue()

        XCTAssertTrue(core.metadata.isEmpty)
        withExtendedLifetime(profiler) {}
    }

    func testPeriodicCaptureCompletesOnceAfterQuotaRejection() {
        let quotaChecker = ProfilingQuotaCheckerMock()
        let profiler = continuousProfiler(continuousProfilingSampled: true, quotaChecker: quotaChecker)
        shareCurrentContext(with: profiler)
        quotaChecker.quotaResult = .init(decision: .quotaKO, reason: .quotaExceeded)
        quotaChecker.onQuotaResultUpdate?(quotaChecker.quotaResult)
        flushQueue()
        let completed = expectation(description: "quota-rejected CPU capture completed")
        completed.assertForOverFulfill = true

        profiler.captureSnapshot(scheduledFor: .now()) { snapshot in
            XCTAssertNil(snapshot)
            completed.fulfill()
        }
        wait(for: [completed], timeout: 1)
        flushQueue()

        XCTAssertTrue(core.metadata.isEmpty)
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_STOPPED)
        withExtendedLifetime(profiler) {}
    }

    func testPeriodicCaptureCompletesOnceAfterAllocationFailure() {
        let profiler = continuousProfiler(continuousProfilingSampled: true)
        shareCurrentContext(with: profiler)
        Self.failNativeAggregation()
        flushQueue()
        let completed = expectation(description: "failed CPU capture completed")
        completed.assertForOverFulfill = true

        profiler.captureSnapshot(scheduledFor: .now()) { snapshot in
            XCTAssertNil(snapshot)
            completed.fulfill()
        }
        wait(for: [completed], timeout: 1)
        flushQueue()

        XCTAssertTrue(core.metadata.isEmpty)
        withExtendedLifetime(profiler) {}
    }

    func testPeriodicCaptureCompletesOnceAfterProfilerIsReleased() {
        var profiler: DatadogProfiler? = continuousProfiler(continuousProfilingSampled: true)
        weak var weakProfiler = profiler
        flushQueue()
        let completed = expectation(description: "released CPU capture completed")
        completed.assertForOverFulfill = true

        profilerQueue.suspend()
        profiler?.captureSnapshot(scheduledFor: .now()) { snapshot in
            XCTAssertNil(snapshot)
            completed.fulfill()
        }
        profiler = nil
        profilerQueue.resume()
        wait(for: [completed], timeout: 1)
        flushQueue()

        XCTAssertNil(weakProfiler)
        XCTAssertTrue(core.metadata.isEmpty)
    }

    func testQueuedCaptureDoesNotFlushRestartedCPUWindow() {
        let profiler = continuousProfiler(
            continuousProfilingSampled: true,
            dateProvider: SystemDateProvider()
        )
        core.context = .mockWith(
            applicationStateHistory: .mockAppInForeground(),
            additionalContext: [RUMCoreContext.mockWith(sessionSampleRate: 100)]
        )
        shareCurrentContext(with: profiler)
        let start = Vital.mockWith(stepType: .start, date: Date())
        _ = profiler.receive(message: .payload(OperationMessage(attributes: [:], operation: start)), from: core)
        flushQueue()
        addSampleToCurrentProfile()

        // Queue a stop and restart ahead of a capture from the original schedule.
        profilerQueue.suspend()
        let background: DatadogContext = .mockWith(
            applicationStateHistory: .mockWith(
                initialState: .active,
                date: Date().addingTimeInterval(-1),
                transitions: [(state: .background, date: Date())]
            ),
            additionalContext: [RUMCoreContext.mockWith(sessionSampleRate: 100)]
        )
        _ = profiler.receive(message: .context(background), from: core)
        _ = profiler.receive(message: .context(core.context), from: core)
        profilerQueue.async { self.addSampleToCurrentProfile() }
        profiler.captureWindow(scheduledFor: .now())
        profilerQueue.resume()
        flushQueue()

        XCTAssertEqual(core.metadata.count, 1, "Only the background close should write")
        XCTAssertGreaterThan(dd_pprof_sample_count(dd_profiler_get_profile()), 0)
        withExtendedLifetime(profiler) {}
    }

    func testQueuedPeriodicCaptureDoesNotCloseWindowAfterSwitchingToCustomProfiling() {
        let provider = ProfilingSamplerProvider(continuousSampleRate: 50)
        provider.updateWith(deterministicSampler: DeterministicSampler(seed: 0, samplingRate: 100))
        let profiler = continuousProfiler(
            profilingSamplerProvider: provider,
            dateProvider: SystemDateProvider()
        )
        core.context = .mockWith(
            applicationStateHistory: .mockAppInForeground(),
            additionalContext: [RUMCoreContext.mockWith(sessionSampleRate: 100)]
        )
        shareCurrentContext(with: profiler)
        let start = Vital.mockWith(stepType: .start, date: Date())
        _ = profiler.receive(message: .payload(OperationMessage(attributes: [:], operation: start)), from: core)
        flushQueue()
        addSampleToCurrentProfile()

        profilerQueue.suspend()
        let periodicDeadline = DispatchTime.now()
        let sampledOut = RUMCoreContext.mockWith(
            sessionID: UUID(uuidString: "A1B2C3D4-E5F6-7890-ABCD-D860B2B9437A")!,
            sessionSampleRate: 100
        )
        provider.updateWith(deterministicSampler: sampledOut.sessionSampler)
        core.context = .mockWith(
            applicationStateHistory: .mockAppInForeground(),
            additionalContext: [sampledOut]
        )
        _ = profiler.receive(message: .context(core.context), from: core)
        let end = Vital.mockWith(name: start.name, operationKey: start.operationKey, stepType: .end)
        _ = profiler.receive(message: .payload(OperationMessage(attributes: [:], operation: end)), from: core)
        profiler.captureWindow(scheduledFor: periodicDeadline)
        profilerQueue.resume()
        flushQueue()

        XCTAssertEqual(profiler.operation, .customProfiling)
        XCTAssertTrue(core.metadata.isEmpty, "The cancelled periodic tick must respect the custom minimum duration")
        XCTAssertTrue(dd_profiler_is_running())
        withExtendedLifetime(profiler) {}
    }

    func testSharedTimerDoesNotCloseCustomProfileBeforeItsDeadline() {
        // Given - memory keeps the shared cadence active while CPU collects a custom profile.
        let writer = ProfileWriter(featureScope: core.scope(for: ProfilerFeature.self))
        let scheduler = ProfilingScheduler(writer: writer, profilingInterval: 0.03)
        let memory = EmptyProfileSnapshotProvider()
        scheduler.startPeriodic(for: memory)
        let profiler = customProfiler(writer: writer, scheduler: scheduler, profilingInterval: 1)
        shareCurrentContext(with: profiler)
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        let startOperation = Vital.mockWith(stepType: .start, date: Date())
        _ = profiler.receive(
            message: .payload(OperationMessage(attributes: mockRandomAttributes(), operation: startOperation)),
            from: core
        )
        flushQueue()
        addSampleToCurrentProfile()

        // When - several shared ticks occur before the custom profile's own deadline.
        waitForProfileWrite(expectingWrite: false, timeout: 0.15) {}

        // Then
        XCTAssertTrue(core.metadata.isEmpty)
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_RUNNING)
        XCTAssertGreaterThan(dd_pprof_sample_count(dd_profiler_get_profile()), 0)
        scheduler.stopPeriodic(for: memory)
        withExtendedLifetime(profiler) {}
    }

    func testCustomProfileDeadlineRearmsWhileOperationIsOngoing() {
        // Given
        let profiler = customProfiler(profilingInterval: 0.1)
        shareCurrentContext(with: profiler)
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        let startOperation = Vital.mockWith(stepType: .start, date: Date())

        // When - an unfinished operation spans two maximum-duration custom windows.
        waitForProfileWrite(timeout: 1) {
            _ = profiler.receive(
                message: .payload(OperationMessage(attributes: mockRandomAttributes(), operation: startOperation)),
                from: core
            )
            flushQueue()
            addSampleToCurrentProfile()
        }
        flushQueue()
        waitForProfileWrite(timeout: 1) {
            addSampleToCurrentProfile()
        }

        // Then - the one-shot deadline is rearmed without subscribing custom CPU work to shared ticks.
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_RUNNING)
        withExtendedLifetime(profiler) {}
    }

    func testFirstCustomOperationAfterIdleWaitsForFullCaptureInterval() {
        // Given - the native launch profiler is running before the first custom operation.
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        let dateProvider = DateProviderMock()
        let clock = CPUProfilerMonotonicClockMock()
        let profiler = customProfiler(profilingInterval: 0.2, dateProvider: dateProvider, monotonicClock: clock)
        addSampleToCurrentProfile()
        dateProvider.now = dateProvider.now.addingTimeInterval(5)
        clock.elapsedTime = 5
        let startOperation = Vital.mockWith(stepType: .start, date: dateProvider.now)

        // When - custom scheduling starts after an idle period longer than its interval.
        waitForProfileWrite(expectingWrite: false, timeout: 0.1) {
            _ = profiler.receive(
                message: .payload(OperationMessage(attributes: mockRandomAttributes(), operation: startOperation)),
                from: core
            )
            flushQueue()
        }

        // Then - a fresh custom schedule waits its full interval instead of expiring immediately.
        XCTAssertTrue(core.metadata.isEmpty)
        waitForProfileWrite(timeout: 1) {}
        XCTAssertFalse(core.metadata.isEmpty)
        withExtendedLifetime(profiler) {}
    }

    func testContinuousSampleOutBeforeTTIDRetainsCPUDeadline() {
        // Given - optimistic CPU profiling is still waiting for its launch vital.
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        let profilingSamplerProvider = ProfilingSamplerProvider(
            continuousSampleRate: 50,
            appLaunchSampleRate: 100
        )
        let profiler = continuousProfiler(
            profilingSamplerProvider: profilingSamplerProvider,
            profilingInterval: 0.2
        )
        shareCurrentContext(with: profiler)

        // When - RUM admits the launch profile but samples continuous CPU profiling out.
        let rum = RUMCoreContext.mockWith(
            sessionID: UUID(uuidString: "A1B2C3D4-E5F6-7890-ABCD-D860B2B9437A")!,
            sessionSampleRate: 100
        )
        profilingSamplerProvider.updateWith(deterministicSampler: rum.sessionSampler)
        core.context = .mockWith(
            applicationStateHistory: .mockAppInForeground(),
            additionalContext: [rum]
        )
        shareCurrentContext(with: profiler)
        XCTAssertEqual(profilingSamplerProvider.continuousProfilingSampled, false)
        XCTAssertEqual(profilingSamplerProvider.appLaunchProfilingSampled, true)
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_RUNNING)

        // Then - switching away from shared ticks retains the original CPU-only cutoff.
        waitUntil(timeout: 1) {
            dd_profiler_get_status() == DD_PROFILER_STATUS_STOPPED
        }
        XCTAssertTrue(core.metadata.isEmpty)
        withExtendedLifetime(profiler) {}
    }

    func testContinuousToCustomSamplingChangeKeepsCurrentWindowDeadline() {
        // Given - an ongoing operation has nearly filled its current CPU window.
        let dateProvider = DateProviderMock()
        let clock = CPUProfilerMonotonicClockMock()
        let profilingSamplerProvider = ProfilingSamplerProvider(continuousSampleRate: 50)
        profilingSamplerProvider.updateWith(deterministicSampler: DeterministicSampler(seed: 0, samplingRate: 100))
        let profiler = continuousProfiler(
            profilingSamplerProvider: profilingSamplerProvider,
            profilingInterval: 60,
            dateProvider: dateProvider,
            monotonicClock: clock
        )
        shareCurrentContext(with: profiler)
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        let startOperation = Vital.mockWith(stepType: .start, date: dateProvider.now)
        _ = profiler.receive(
            message: .payload(OperationMessage(attributes: mockRandomAttributes(), operation: startOperation)),
            from: core
        )
        flushQueue()
        addSampleToCurrentProfile()
        clock.elapsedTime = 59.95

        // When - CPU samples out while RUM and the operation remain eligible.
        let rum = RUMCoreContext.mockWith(
            sessionID: UUID(uuidString: "A1B2C3D4-E5F6-7890-ABCD-D860B2B9437A")!,
            sessionSampleRate: 100
        )
        profilingSamplerProvider.updateWith(deterministicSampler: rum.sessionSampler)
        core.context = .mockWith(
            applicationStateHistory: .mockAppInForeground(),
            additionalContext: [rum]
        )
        waitForProfileWrite(timeout: 1) {
            shareCurrentContext(with: profiler)
        }

        // Then - the old window closes after its remaining duration, rather than another full minute.
        XCTAssertEqual(profilingSamplerProvider.continuousProfilingSampled, false)
        XCTAssertFalse(core.metadata.isEmpty)
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_RUNNING)
        withExtendedLifetime(profiler) {}
    }

    func testContinuousToCustomSamplingChangeKeepsDeadlineAfterBackwardWallClockJump() throws {
        let dateProvider = DateProviderMock(now: Date())
        let clock = CPUProfilerMonotonicClockMock()
        let provider = ProfilingSamplerProvider(continuousSampleRate: 50)
        provider.updateWith(deterministicSampler: DeterministicSampler(seed: 0, samplingRate: 100))
        let profiler = continuousProfiler(
            profilingSamplerProvider: provider,
            profilingInterval: 60,
            dateProvider: dateProvider,
            monotonicClock: clock
        )
        shareCurrentContext(with: profiler)
        let start = Vital.mockWith(stepType: .start, date: dateProvider.now)
        _ = profiler.receive(message: .payload(OperationMessage(attributes: [:], operation: start)), from: core)
        flushQueue()
        addSampleToCurrentProfile()

        // A wall-clock correction alone must not make the CPU window old enough to capture.
        dateProvider.now = dateProvider.now.addingTimeInterval(-3_600)
        let skipped = expectation(description: "wall-clock correction keeps the short CPU window open")
        profiler.captureSnapshot(scheduledFor: .now()) { snapshot in
            XCTAssertNil(snapshot)
            skipped.fulfill()
        }
        wait(for: [skipped], timeout: 1)
        XCTAssertTrue(core.metadata.isEmpty)

        // The mode transition must use the elapsed native window, even when Date moved backwards.
        clock.elapsedTime = 59.95
        let sampledOut = RUMCoreContext.mockWith(
            sessionID: UUID(uuidString: "A1B2C3D4-E5F6-7890-ABCD-D860B2B9437A")!,
            sessionSampleRate: 100
        )
        provider.updateWith(deterministicSampler: sampledOut.sessionSampler)
        core.context = .mockWith(
            applicationStateHistory: .mockAppInForeground(since: dateProvider.now.addingTimeInterval(-1)),
            additionalContext: [sampledOut]
        )
        waitForProfileWrite(timeout: 1) { shareCurrentContext(with: profiler) }

        let metadata = try XCTUnwrap(core.metadata.first as? ProfileAttachments)
        XCTAssertEqual(try eventIDs(ofType: "vital", from: metadata), [start.id])
        XCTAssertEqual(provider.continuousProfilingSampled, false)
        XCTAssertTrue(dd_profiler_is_running())
        withExtendedLifetime(profiler) {}
    }

    func testReceiveContext_restartsContinuousProfiler_afterNativeTimeout() {
        // Given
        let profilingSamplerProvider = profilingSamplerProvider(isContinuousProfiling: true)
        profilingSamplerProvider.updateWith(
            deterministicSampler: DeterministicSampler(uuid: .mockRandom(), samplingRate: .maxSampleRate)
        )
        let profiler = continuousProfiler(profilingSamplerProvider: profilingSamplerProvider)
        dd_profiler_start_testing(100, false, 0, 0)

        let samplingExpectation = expectation(description: "native samples collected")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) {
            samplingExpectation.fulfill()
        }
        wait(for: [samplingExpectation], timeout: 1.0)

        let timedOutProfile = dd_profiler_flush_and_get_profile()
        dd_pprof_destroy(timedOutProfile)
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_TIMEOUT)

        // When - the next eligible context is received.
        core.context = .mockWith(
            applicationStateHistory: .mockAppInForeground(),
            additionalContext: [RUMCoreContext.mockWith(sessionSampleRate: .maxSampleRate)]
        )
        shareCurrentContext(with: profiler)

        // Then
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_RUNNING)
        withExtendedLifetime(profiler) {}
    }

    func testWritesProfileInCustomProfiling_evenIfContinuousProfileIsNotSampled() {
        // Given
        let dateProvider = DateProviderMock()
        let profilingSamplerProvider = profilingSamplerProvider(isContinuousProfiling: true)
        profilingSamplerProvider.updateWith(
            deterministicSampler: DeterministicSampler(uuid: .mockRandom(), samplingRate: 0)
        )
        let profiler = continuousProfiler(profilingSamplerProvider: profilingSamplerProvider, dateProvider: dateProvider)
        let startOperation = Vital.mockWith(name: "operation")
        let endOperation = Vital.mockWith(
            name: startOperation.name,
            operationKey: startOperation.operationKey,
            stepType: .end
        )
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        addSampleToCurrentProfile()

        _ = profiler.receive(message: .payload(OperationMessage(attributes: mockRandomAttributes(), operation: startOperation)), from: core)
        _ = profiler.receive(message: .payload(OperationMessage(attributes: mockRandomAttributes(), operation: endOperation)), from: core)

        // When
        core.context = .mockWith(applicationStateHistory: .mockWith(
            initialState: .active,
            date: dateProvider.now.addingTimeInterval(-1),
            transitions: [(state: .background, date: dateProvider.now)]
        ))
        waitForProfileWrite {
            _ = profiler.receive(message: .context(core.context), from: core)
        }

        // Then
        XCTAssertFalse(core.metadata.isEmpty)
        withExtendedLifetime(profiler) {}
    }

    func testWritesProfileOnTimer_whenContinuousProfileIsNotSampled_andOperationsComplete() {
        // Given
        let initialDate = Date().addingTimeInterval(-(DatadogProfiler.Constants.minProfileDuration + 3))
        let dateProvider = DateProviderMock(now: initialDate)
        let clock = CPUProfilerMonotonicClockMock()
        core.context = .mockWith(applicationStateHistory: .mockAppInForeground(since: initialDate.addingTimeInterval(-1)))

        let profilingSamplerProvider = profilingSamplerProvider(isContinuousProfiling: true)
        profilingSamplerProvider.updateWith(
            deterministicSampler: DeterministicSampler(uuid: .mockRandom(), samplingRate: 0)
        )
        let profiler = continuousProfiler(
            profilingSamplerProvider: profilingSamplerProvider,
            dateProvider: dateProvider,
            monotonicClock: clock
        )
        core.context = .mockWith(
            applicationStateHistory: .mockAppInForeground(),
            additionalContext: [RUMCoreContext.mockWith(sessionSampleRate: .maxSampleRate)]
        )
        shareCurrentContext(with: profiler)
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_RUNNING)
        addSampleToCurrentProfile()

        let startOperation = Vital.mockWith(stepType: .start, date: dateProvider.now)
        _ = profiler.receive(
            message: .payload(OperationMessage(attributes: mockRandomAttributes(), operation: startOperation)),
            from: core
        )
        flushQueue()
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_RUNNING)

        dateProvider.now = dateProvider.now.addingTimeInterval(DatadogProfiler.Constants.minProfileDuration + 1)
        clock.elapsedTime = DatadogProfiler.Constants.minProfileDuration + 1

        let endOperation = Vital.mockWith(
            name: startOperation.name,
            operationKey: startOperation.operationKey,
            stepType: .end
        )

        // When - operations complete, sampled-out continuous profiling should use the custom timer path.
        _ = profiler.receive(
            message: .payload(OperationMessage(attributes: mockRandomAttributes(), operation: endOperation)),
            from: core
        )
        waitUntil(timeout: 1.0) {
            dd_profiler_get_status() == DD_PROFILER_STATUS_STOPPED && core.metadata.isEmpty == false
        }

        // Then
        XCTAssertFalse(core.metadata.isEmpty)
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_STOPPED)
        withExtendedLifetime(profiler) {}
    }
}

// MARK: - Write Decisions

extension DatadogProfilerTests {
    func testDoesNotWriteProfile_whenNoEventsAccumulated() {
        // Given
        let dateProvider = DateProviderMock()
        let profiler = continuousProfiler(dateProvider: dateProvider)
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)

        // When
        core.context = .mockWith(applicationStateHistory: .mockWith(
            initialState: .active,
            date: dateProvider.now.addingTimeInterval(-1),
            transitions: [(state: .background, date: dateProvider.now)]
        ))
        waitForProfileWrite(expectingWrite: false) {
            _ = profiler.receive(message: .context(core.context), from: core)
        }

        // Then
        XCTAssertTrue(core.metadata.isEmpty)
        withExtendedLifetime(profiler) {}
    }

    func testDoesNotWriteProfile_whenNoEventsAccumulated_onTimerCycle() {
        // Given
        let profilingSamplerProvider = profilingSamplerProvider(isContinuousProfiling: true)
        profilingSamplerProvider.updateWith(
            deterministicSampler: DeterministicSampler(uuid: .mockRandom(), samplingRate: .maxSampleRate)
        )
        let profiler = continuousProfiler(
            profilingSamplerProvider: profilingSamplerProvider,
            profilingInterval: 0.05,
            minProfileDuration: 0
        )
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)

        // When
        waitForProfileWrite(expectingWrite: false, timeout: 0.15) {}

        // Then
        XCTAssertTrue(core.metadata.isEmpty)
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_RUNNING)
        withExtendedLifetime(profiler) {}
    }

    func testWritesProfile_whenRUMOperationsAccumulated() {
        // Given
        let dateProvider = DateProviderMock()
        let profiler = continuousProfiler(dateProvider: dateProvider)
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        addSampleToCurrentProfile()

        let startOperation = Vital.mockWith(name: "operation")
        let endOperation = Vital.mockWith(name: "operation", operationKey: startOperation.operationKey, stepType: .end)
        _ = profiler.receive(message: .payload(OperationMessage(attributes: mockRandomAttributes(), operation: startOperation)), from: core)
        _ = profiler.receive(message: .payload(OperationMessage(attributes: mockRandomAttributes(), operation: endOperation)), from: core)

        // When
        core.context = .mockWith(applicationStateHistory: .mockWith(
            initialState: .active,
            date: dateProvider.now.addingTimeInterval(-1),
            transitions: [(state: .background, date: dateProvider.now)]
        ))
        waitForProfileWrite(timeout: 0.3) {
            _ = profiler.receive(message: .context(core.context), from: core)
        }

        // Then
        XCTAssertFalse(core.metadata.isEmpty)
        withExtendedLifetime(profiler) {}
    }

    func testDoesNotWriteProfile_whenOnlyLongTasksAccumulated() throws {
        // Given
        let dateProvider = DateProviderMock()
        let profiler = continuousProfiler(dateProvider: dateProvider)
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        addSampleToCurrentProfile()
        let sampleTime = dd_pprof_get_end_timestamp_s(try XCTUnwrap(dd_profiler_get_profile()))
        let longTask = durationEvent(id: .mockRandom(), type: .longTask, startingAt: sampleTime)

        _ = profiler.receive(message: .payload(LongTaskMessage(attributes: mockRandomAttributes(), longTask: longTask)), from: core)

        // When
        core.context = .mockWith(applicationStateHistory: .mockWith(
            initialState: .active,
            date: dateProvider.now.addingTimeInterval(-1),
            transitions: [(state: .background, date: dateProvider.now)]
        ))
        waitForProfileWrite(expectingWrite: false) {
            _ = profiler.receive(message: .context(core.context), from: core)
        }

        // Then
        XCTAssertTrue(core.metadata.isEmpty)
        withExtendedLifetime(profiler) {}
    }

    func testDoesNotWriteProfile_whenOnlyAppHangsAccumulated() throws {
        // Given
        let dateProvider = DateProviderMock()
        let profiler = continuousProfiler(dateProvider: dateProvider)
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        addSampleToCurrentProfile()
        let sampleTime = dd_pprof_get_end_timestamp_s(try XCTUnwrap(dd_profiler_get_profile()))
        let hang = durationEvent(id: .mockRandom(), type: .error, startingAt: sampleTime, duration: 500)

        _ = profiler.receive(message: .payload(AppHangMessage(attributes: mockRandomAttributes(), hang: hang)), from: core)

        // When
        core.context = .mockWith(applicationStateHistory: .mockWith(
            initialState: .active,
            date: dateProvider.now.addingTimeInterval(-1),
            transitions: [(state: .background, date: dateProvider.now)]
        ))
        waitForProfileWrite(expectingWrite: false) {
            _ = profiler.receive(message: .context(core.context), from: core)
        }

        // Then
        XCTAssertTrue(core.metadata.isEmpty)
        withExtendedLifetime(profiler) {}
    }

    func testDoesNotWriteProfile_whenAppHangsAndLongTasksAccumulated_butContinuousProfilingIsSampledOut() throws {
        // Given
        let dateProvider = DateProviderMock()
        let profilingSamplerProvider = profilingSamplerProvider(isContinuousProfiling: true)
        profilingSamplerProvider.updateWith(
            deterministicSampler: DeterministicSampler(uuid: .mockRandom(), samplingRate: 0)
        )
        let profiler = continuousProfiler(profilingSamplerProvider: profilingSamplerProvider, dateProvider: dateProvider)
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        addSampleToCurrentProfile()
        let sampleTime = dd_pprof_get_end_timestamp_s(try XCTUnwrap(dd_profiler_get_profile()))
        let hang = durationEvent(id: .mockRandom(), type: .error, startingAt: sampleTime, duration: 500)
        let longTask = durationEvent(id: .mockRandom(), type: .longTask, startingAt: sampleTime)

        _ = profiler.receive(message: .payload(AppHangMessage(attributes: mockRandomAttributes(), hang: hang)), from: core)
        _ = profiler.receive(message: .payload(LongTaskMessage(attributes: mockRandomAttributes(), longTask: longTask)), from: core)

        // When
        core.context = .mockWith(applicationStateHistory: .mockWith(
            initialState: .active,
            date: dateProvider.now.addingTimeInterval(-1),
            transitions: [(state: .background, date: dateProvider.now)]
        ))
        waitForProfileWrite(expectingWrite: false) {
            _ = profiler.receive(message: .context(core.context), from: core)
        }

        // Then
        XCTAssertTrue(core.metadata.isEmpty)
        withExtendedLifetime(profiler) {}
    }

    func testApplicationWillEnterForeground_restartsProfilerAfterBackground_whenContinuousProfilingIsSampledIn() {
        // Given
        let dateProvider = DateProviderMock()
        let profilingSamplerProvider = profilingSamplerProvider(isContinuousProfiling: true)
        profilingSamplerProvider.updateWith(
            deterministicSampler: DeterministicSampler(uuid: .mockRandom(), samplingRate: .maxSampleRate)
        )
        let profiler = continuousProfiler(
            profilingSamplerProvider: profilingSamplerProvider,
            dateProvider: dateProvider
        )
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_RUNNING)

        // Send background context to stop the profiler and record the state transition
        core.context = .mockWith(applicationStateHistory: .mockWith(
            initialState: .active,
            date: dateProvider.now.addingTimeInterval(-1),
            transitions: [(state: .background, date: dateProvider.now)]
        ))
        _ = profiler.receive(message: .context(core.context), from: core)
        flushQueue()
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_STOPPED)

        // When - enter foreground
        core.context = .mockWith(applicationStateHistory: .mockWith(
            initialState: .active,
            date: dateProvider.now.addingTimeInterval(-2),
            transitions: [
                (state: .background, date: dateProvider.now.addingTimeInterval(-1)),
                (state: .inactive, date: dateProvider.now)
            ]
        ))
        _ = profiler.receive(message: .context(core.context), from: core)
        flushQueue()

        // Then
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_RUNNING)
        withExtendedLifetime(profiler) {}
    }

    func testApplicationWillEnterForeground_doesNotRestartProfilerAfterBackground_whenContinuousProfilingSamplingDecisionIsNotReceived() {
        // Given
        let dateProvider = DateProviderMock()
        let profiler = continuousProfiler(dateProvider: dateProvider)
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_NOT_CREATED)

        // Send background context to record the state transition
        core.context = .mockWith(applicationStateHistory: .mockWith(
            initialState: .active,
            date: dateProvider.now.addingTimeInterval(-1),
            transitions: [(state: .background, date: dateProvider.now)]
        ))
        _ = profiler.receive(message: .context(core.context), from: core)
        flushQueue()
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_NOT_CREATED)

        // When - enter foreground with no sampling decision and no ongoing operation
        core.context = .mockWith(applicationStateHistory: .mockWith(
            initialState: .active,
            date: dateProvider.now.addingTimeInterval(-2),
            transitions: [
                (state: .background, date: dateProvider.now.addingTimeInterval(-1)),
                (state: .inactive, date: dateProvider.now)
            ]
        ))
        _ = profiler.receive(message: .context(core.context), from: core)
        flushQueue()

        // Then
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_NOT_CREATED)
        withExtendedLifetime(profiler) {}
    }
}

// MARK: - Custom Profiling

extension DatadogProfilerTests {
    func testCustomProfiler_doesNotStartProfilerAtInit() {
        // Given
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_NOT_CREATED)

        // When
        let profiler = customProfiler()

        // Then
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_NOT_CREATED, "Custom profiler should not start at init")
        withExtendedLifetime(profiler) {}
    }

    func testCustomProfiler_doesNotStartProfilerOnFirstRUMOperationStart() {
        // Given
        dd_profiler_start_testing(0, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_NOT_STARTED)

        let dateProvider = DateProviderMock()
        let profiler = customProfiler(dateProvider: dateProvider)

        // When
        let operation = Vital.mockWith(stepType: .start, date: dateProvider.now + 1)
        _ = profiler.receive(
            message: .payload(
                OperationMessage(
                    attributes: mockRandomAttributes(),
                    operation: operation
                )
            ),
            from: core
        )
        flushQueue()

        // Then
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_NOT_STARTED)

        // When
        _ = profiler.receive(
            message: .payload(
                OperationMessage(
                    attributes: mockRandomAttributes(),
                    operation: .mockWith(
                        name: operation.name,
                        operationKey: operation.operationKey,
                        stepType: .end,
                        date: dateProvider.now + 2
                    )
                )
            ),
            from: core
        )
        flushQueue()

        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        core.context = .mockWith(applicationStateHistory: .mockWith(
            initialState: .active,
            date: dateProvider.now.addingTimeInterval(-1),
            transitions: [(state: .background, date: dateProvider.now)]
        ))
        waitForProfileWrite(expectingWrite: false) {
            _ = profiler.receive(message: .context(core.context), from: core)
        }

        // Then
        XCTAssertTrue(core.metadata.isEmpty)
        withExtendedLifetime(profiler) {}
    }

    func testCustomProfiler_doesNotRestartProfilerStoppedByContextOnOperation() {
        // Given
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_RUNNING)

        let dateProvider = DateProviderMock()
        let profiler = customProfiler(dateProvider: dateProvider)
        shareCurrentContext(with: profiler)
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_STOPPED)

        // When
        _ = profiler.receive(
            message: .payload(
                OperationMessage(
                    attributes: mockRandomAttributes(),
                    operation: .mockWith(stepType: .start, date: dateProvider.now + 1)
                )
            ),
            from: core
        )
        flushQueue()

        // Then - custom operation does not restart the stopped profiler.
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_STOPPED)
        withExtendedLifetime(profiler) {}
    }

    func testCustomProfiler_beforeReceivingAppLaunchVital() {
        // Given
        let profiler = customProfiler()
        let longTask = DurationEvent(id: .mockRandom(), type: .longTask, start: 0, duration: 100)
        let hang = DurationEvent(id: .mockRandom(), type: .error, start: 0, duration: 500)
        let operation: Vital = .mockWith(stepType: .start)

        // Then
        XCTAssertTrue(profiler.receive(message: .payload(LongTaskMessage(attributes: mockRandomAttributes(), longTask: longTask)), from: core))
        XCTAssertTrue(profiler.receive(message: .payload(AppHangMessage(attributes: mockRandomAttributes(), hang: hang)), from: core))
        XCTAssertFalse(profiler.receive(message: .payload(OperationMessage(attributes: mockRandomAttributes(), operation: operation)), from: core))
        withExtendedLifetime(profiler) {}
    }

    func testCustomProfiler_doesNotWriteProfile_whenNoEventsAccumulated() {
        // Given
        let dateProvider = DateProviderMock()
        let profiler = customProfiler(dateProvider: dateProvider)
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)

        // When - background context with no accumulated events
        core.context = .mockWith(applicationStateHistory: .mockWith(
            initialState: .active,
            date: dateProvider.now.addingTimeInterval(-1),
            transitions: [(state: .background, date: dateProvider.now)]
        ))
        waitForProfileWrite(expectingWrite: false) {
            _ = profiler.receive(message: .context(core.context), from: core)
        }

        // Then
        XCTAssertTrue(core.metadata.isEmpty)
        withExtendedLifetime(profiler) {}
    }

    func testCustomProfiler_writesProfile_whenRUMOperationsAccumulated() {
        // Given
        let initialDate = Date().addingTimeInterval(-(DatadogProfiler.Constants.minProfileDuration + 3))
        let dateProvider = DateProviderMock(now: initialDate)
        let clock = CPUProfilerMonotonicClockMock()
        // Ensure core.context has an active state that falls within dateProvider.now's range
        core.context = .mockWith(applicationStateHistory: .mockAppInForeground(since: initialDate.addingTimeInterval(-1)))
        let profiler = customProfiler(dateProvider: dateProvider, monotonicClock: clock)
        shareCurrentContext(with: profiler)
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_RUNNING)
        addSampleToCurrentProfile()

        let startOp: Vital = .mockWith(stepType: .start, date: dateProvider.now)
        _ = profiler.receive(message: .payload(OperationMessage(attributes: mockRandomAttributes(), operation: startOp)), from: core)
        flushQueue()
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_RUNNING)

        // Advance the native CPU window beyond its minimum duration.
        dateProvider.now = dateProvider.now.addingTimeInterval(DatadogProfiler.Constants.minProfileDuration + 1)
        clock.elapsedTime = DatadogProfiler.Constants.minProfileDuration + 1

        let endOp: Vital = .mockWith(name: startOp.name, operationKey: startOp.operationKey, stepType: .end)

        // When - operations complete, profiler stops and writes via timer (no background notification needed)
        _ = profiler.receive(message: .payload(OperationMessage(attributes: mockRandomAttributes(), operation: endOp)), from: core)
        waitUntil(timeout: 1.0) {
            dd_profiler_get_status() == DD_PROFILER_STATUS_STOPPED && core.metadata.isEmpty == false
        }

        // Then
        XCTAssertFalse(core.metadata.isEmpty)
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_STOPPED)
        withExtendedLifetime(profiler) {}
    }

    func testCustomProfiler_includesVitalsInProfile_whenOperationsComplete() throws {
        // Given
        let initialDate = Date().addingTimeInterval(-(DatadogProfiler.Constants.minProfileDuration + 3))
        let dateProvider = DateProviderMock(now: initialDate)
        let clock = CPUProfilerMonotonicClockMock()
        core.context = .mockWith(applicationStateHistory: .mockAppInForeground(since: initialDate.addingTimeInterval(-1)))
        let profiler = customProfiler(dateProvider: dateProvider, monotonicClock: clock)
        shareCurrentContext(with: profiler)
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        addSampleToCurrentProfile()

        let startOp = Vital.mockWith(id: "start-id", name: "operation", stepType: .start, date: dateProvider.now)
        let orphanedEnd = Vital.mockWith(id: "orphan-id", name: "other-operation", stepType: .end, date: dateProvider.now)
        _ = profiler.receive(message: .payload(OperationMessage(attributes: mockRandomAttributes(), operation: startOp)), from: core)
        _ = profiler.receive(message: .payload(OperationMessage(attributes: mockRandomAttributes(), operation: orphanedEnd)), from: core)
        flushQueue()

        dateProvider.now = dateProvider.now.addingTimeInterval(DatadogProfiler.Constants.minProfileDuration + 1)
        clock.elapsedTime = DatadogProfiler.Constants.minProfileDuration + 1

        let launchVital = Vital.mockWith(id: "ttid-id", name: "time_to_initial_display", stepType: nil)
        _ = profiler.receive(message: .payload(TTIDMessage(attributes: mockRandomAttributes(), ttid: launchVital)), from: core)

        let endOp = Vital.mockWith(id: "end-id", name: startOp.name, operationKey: startOp.operationKey, stepType: .end)

        // When
        _ = profiler.receive(message: .payload(OperationMessage(attributes: mockRandomAttributes(), operation: endOp)), from: core)
        waitUntil(timeout: 1.0) {
            dd_profiler_get_status() == DD_PROFILER_STATUS_STOPPED && core.metadata.isEmpty == false
        }

        // Then
        let metadata = try XCTUnwrap(core.metadata.first as? ProfileAttachments)
        let rumEvents = try typedRUMEvents(from: metadata)
        let vitalIDs = eventIDs(ofType: "vital", in: rumEvents)
        XCTAssertEqual(Set(vitalIDs), Set(["start-id", "ttid-id"]))
        XCTAssertFalse(vitalIDs.contains("orphan-id"))
        let event = try XCTUnwrap(core.events.first as? ProfileEvent)
        XCTAssertTrue(event.tags.contains("operation:application_launch"))
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_STOPPED)
        withExtendedLifetime(profiler) {}
    }

    func testCustomProfiler_doesNotStartProfiler_onEndOperationWithoutMatchingStart() {
        // Given
        let profiler = customProfiler()
        dd_profiler_start_testing(0, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_NOT_STARTED)

        let orphanEnd: Vital = .mockWith(stepType: .end)

        // When
        _ = profiler.receive(message: .payload(OperationMessage(attributes: mockRandomAttributes(), operation: orphanEnd)), from: core)
        flushQueue()

        // Then - no matching start vital, so profiler should not have been started
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_NOT_STARTED)
        withExtendedLifetime(profiler) {}
    }

    func testCustomProfiler_respectsMinProfileDuration() {
        // Given
        let dateProvider = DateProviderMock(now: Date())
        let profiler = customProfiler(dateProvider: dateProvider)
        shareCurrentContext(with: profiler)
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)

        let startOp: Vital = .mockWith(stepType: .start, date: dateProvider.now)
        _ = profiler.receive(message: .payload(OperationMessage(attributes: mockRandomAttributes(), operation: startOp)), from: core)
        flushQueue()
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_RUNNING)

        // Operations complete immediately (well within minProfileDuration)
        let endOp: Vital = .mockWith(name: startOp.name, operationKey: startOp.operationKey, stepType: .end)
        _ = profiler.receive(message: .payload(OperationMessage(attributes: mockRandomAttributes(), operation: endOp)), from: core)
        flushQueue()

        // Then - profiler is still running because minProfileDuration has not elapsed yet
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_RUNNING)
        withExtendedLifetime(profiler) {}
    }

    func testCustomProfiler_writesCompletedOperationDespiteForwardWallClockJump() throws {
        let dateProvider = DateProviderMock(now: Date())
        let clock = CPUProfilerMonotonicClockMock()
        let profiler = customProfiler(dateProvider: dateProvider, monotonicClock: clock)
        shareCurrentContext(with: profiler)
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        let start = Vital.mockWith(stepType: .start, date: dateProvider.now)
        _ = profiler.receive(message: .payload(OperationMessage(attributes: [:], operation: start)), from: core)
        flushQueue()
        addSampleToCurrentProfile()

        clock.elapsedTime = DatadogProfiler.Constants.minProfileDuration + 1
        dateProvider.now = dateProvider.now.addingTimeInterval(3_600)
        let end = Vital.mockWith(name: start.name, operationKey: start.operationKey, stepType: .end, date: dateProvider.now)

        // A completed window must capture immediately, regardless of the corrected wall-clock time.
        waitForProfileWrite(timeout: 1) {
            _ = profiler.receive(message: .payload(OperationMessage(attributes: [:], operation: end)), from: core)
        }
        flushQueue()

        XCTAssertEqual(core.metadata.count, 1)
        let metadata = try XCTUnwrap(core.metadata.first as? ProfileAttachments)
        XCTAssertEqual(try eventIDs(ofType: "vital", from: metadata), [start.id])
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_STOPPED)
        withExtendedLifetime(profiler) {}
    }

    func testCustomProfiler_keepsProfilerRunning_whenOperationsIsRecent() {
        // Given
        let dateProvider = DateProviderMock(now: Date())
        let profiler = customProfiler(isAppLaunchProfilingEnabled: true, dateProvider: dateProvider)
        shareCurrentContext(with: profiler)
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)

        let startOp: Vital = .mockWith(date: dateProvider.now.addingTimeInterval(1))
        _ = profiler.receive(message: .payload(OperationMessage(attributes: mockRandomAttributes(), operation: startOp)), from: core)

        // When - app launch vital received while operation is still recent
        let launchVital: Vital = .mockWith()
        _ = profiler.receive(message: .payload(TTIDMessage(attributes: mockRandomAttributes(), ttid: launchVital)), from: core)
        flushQueue()

        // Then - profiler keeps running since operation is within cutoff window
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_RUNNING)
        withExtendedLifetime(profiler) {}
    }

    func testCustomProfiler_stopsProfiler_whenOperationsExpired() {
        // Given
        let dateProvider = DateProviderMock(now: Date())
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        let profiler = customProfiler(isAppLaunchProfilingEnabled: true, dateProvider: dateProvider)
        shareCurrentContext(with: profiler)

        let startOp: Vital = .mockWith(stepType: .start, date: dateProvider.now)
        _ = profiler.receive(message: .payload(OperationMessage(attributes: mockRandomAttributes(), operation: startOp)), from: core)
        flushQueue()

        // Advance past the RUM event cutoff.
        dateProvider.now = dateProvider.now.addingTimeInterval(DatadogProfiler.Constants.cutOffTime + 1)

        // When - app launch vital received after cutoff
        let launchVital = Vital.mockWith()
        _ = profiler.receive(message: .payload(TTIDMessage(attributes: mockRandomAttributes(), ttid: launchVital)), from: core)
        flushQueue()

        // Then - profiler stops since no recent operations remain
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_STOPPED)
        withExtendedLifetime(profiler) {}
    }

    func testCustomProfiler_applicationDidEnterBackground_stopsProfilerAndSendsProfile() {
        // Given
        let dateProvider = DateProviderMock()
        let profiler = customProfiler(dateProvider: dateProvider)
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_RUNNING)

        // When
        core.context = .mockWith(applicationStateHistory: .mockWith(
            initialState: .active,
            date: dateProvider.now.addingTimeInterval(-1),
            transitions: [(state: .background, date: dateProvider.now)]
        ))
        _ = profiler.receive(message: .context(core.context), from: core)
        flushQueue()

        // Then
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_STOPPED)
        withExtendedLifetime(profiler) {}
    }

    func testCustomProfiler_applicationDidEnterBackground_includesLongTasksInProfile() throws {
        // Given
        let dateProvider = DateProviderMock()
        let profiler = customProfiler(dateProvider: dateProvider)
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        addSampleToCurrentProfile()
        let sampleTime = dd_pprof_get_end_timestamp_s(try XCTUnwrap(dd_profiler_get_profile()))

        let startOperation = Vital.mockWith(name: "operation", date: dateProvider.now)
        let endOperation = Vital.mockWith(
            name: startOperation.name,
            operationKey: startOperation.operationKey,
            stepType: .end
        )
        let longTask = durationEvent(id: .mockRandom(), type: .longTask, startingAt: sampleTime)
        _ = profiler.receive(message: .payload(OperationMessage(attributes: mockRandomAttributes(), operation: startOperation)), from: core)
        _ = profiler.receive(message: .payload(OperationMessage(attributes: mockRandomAttributes(), operation: endOperation)), from: core)
        _ = profiler.receive(message: .payload(LongTaskMessage(attributes: mockRandomAttributes(), longTask: longTask)), from: core)

        // When
        core.context = .mockWith(applicationStateHistory: .mockWith(
            initialState: .active,
            date: dateProvider.now.addingTimeInterval(-1),
            transitions: [(state: .background, date: dateProvider.now)]
        ))
        waitForProfileWrite {
            _ = profiler.receive(message: .context(core.context), from: core)
        }

        // Then
        let metadata = try XCTUnwrap(core.metadata.first as? ProfileAttachments)
        let rumEvents = try typedRUMEvents(from: metadata)
        XCTAssertEqual(eventIDs(ofType: "long_task", in: rumEvents), [longTask.id])
        withExtendedLifetime(profiler) {}
    }

    func testCustomProfiler_applicationDidEnterBackground_includesAppHangsInProfile() throws {
        // Given
        let dateProvider = DateProviderMock()
        let profiler = customProfiler(dateProvider: dateProvider)
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        addSampleToCurrentProfile()
        let sampleTime = dd_pprof_get_end_timestamp_s(try XCTUnwrap(dd_profiler_get_profile()))

        let startOperation = Vital.mockWith(name: "operation", date: dateProvider.now)
        let endOperation = Vital.mockWith(
            name: startOperation.name,
            operationKey: startOperation.operationKey,
            stepType: .end
        )
        let hang = durationEvent(id: .mockRandom(), type: .error, startingAt: sampleTime, duration: 500)
        _ = profiler.receive(message: .payload(OperationMessage(attributes: mockRandomAttributes(), operation: startOperation)), from: core)
        _ = profiler.receive(message: .payload(OperationMessage(attributes: mockRandomAttributes(), operation: endOperation)), from: core)
        _ = profiler.receive(message: .payload(AppHangMessage(attributes: mockRandomAttributes(), hang: hang)), from: core)

        // When
        core.context = .mockWith(applicationStateHistory: .mockWith(
            initialState: .active,
            date: dateProvider.now.addingTimeInterval(-1),
            transitions: [(state: .background, date: dateProvider.now)]
        ))
        waitForProfileWrite {
            _ = profiler.receive(message: .context(core.context), from: core)
        }

        // Then
        let metadata = try XCTUnwrap(core.metadata.first as? ProfileAttachments)
        let rumEvents = try typedRUMEvents(from: metadata)
        XCTAssertEqual(eventIDs(ofType: "error", in: rumEvents), [hang.id])
        withExtendedLifetime(profiler) {}
    }

    func testCustomProfiler_applicationWillEnterForeground_doesNotRestartProfiler() {
        // Given
        let dateProvider = DateProviderMock()
        dd_profiler_start_testing(0, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_NOT_STARTED)

        let profiler = customProfiler(dateProvider: dateProvider)

        // Send background context to stop the profiler
        core.context = .mockWith(applicationStateHistory: .mockWith(
            initialState: .active,
            date: dateProvider.now.addingTimeInterval(-1),
            transitions: [(state: .background, date: dateProvider.now)]
        ))
        _ = profiler.receive(message: .context(core.context), from: core)
        flushQueue()

        // When - enter foreground with no recent operations
        core.context = .mockWith(applicationStateHistory: .mockWith(
            initialState: .active,
            date: dateProvider.now.addingTimeInterval(-2),
            transitions: [
                (state: .background, date: dateProvider.now.addingTimeInterval(-1)),
                (state: .inactive, date: dateProvider.now)
            ]
        ))
        _ = profiler.receive(message: .context(core.context), from: core)
        flushQueue()

        // Then - custom profiler does not restart without recent operations (unlike continuous)
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_NOT_STARTED)
        withExtendedLifetime(profiler) {}
    }
}

// MARK: - Telemetry

extension DatadogProfilerTests {
    func testContinuousProfiler_sendsProfilingSessionMetric_whenProfileIsWritten() throws {
        // Given
        let telemetry = TelemetryMock()
        let telemetryController = ProfilingTelemetryController(telemetry: telemetry)
        let dateProvider = DateProviderMock()
        let profilingSamplerProvider = profilingSamplerProvider(isContinuousProfiling: true)
        profilingSamplerProvider.updateWith(
            deterministicSampler: DeterministicSampler(uuid: .mockRandom(), samplingRate: .maxSampleRate)
        )
        let profiler = continuousProfiler(
            profilingSamplerProvider: profilingSamplerProvider,
            telemetryController: telemetryController,
            dateProvider: dateProvider
        )
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        addSampleToCurrentProfile()
        let sampleTime = dd_pprof_get_end_timestamp_s(try XCTUnwrap(dd_profiler_get_profile()))
        let longTask = durationEvent(id: .mockRandom(), type: .longTask, startingAt: sampleTime)
        _ = profiler.receive(message: .payload(LongTaskMessage(attributes: mockRandomAttributes(), longTask: longTask)), from: core)

        // When
        core.context = .mockWith(applicationStateHistory: .mockWith(
            initialState: .active,
            date: dateProvider.now.addingTimeInterval(-1),
            transitions: [(state: .background, date: dateProvider.now)]
        ))
        waitForProfileWrite(timeout: 0.3) {
            _ = profiler.receive(message: .context(core.context), from: core)
        }

        // Then
        let metric = try firstProfilingSessionMetric(from: telemetry)
        XCTAssertEqual(metric.startReason, ProfilingSessionMetric.StartReason.continuous.rawValue)
        XCTAssertEqual(metric.cycleIndex, 0)
        XCTAssertNotNil(metric.duration)
        XCTAssertNotNil(metric.fileSize)
        XCTAssertEqual(metric.errorCode, ProfilingSessionMetric.ErrorCode.none.rawValue)
        XCTAssertNil(metric.errorMessage)

        let metricTelemetry = try XCTUnwrap(telemetry.messages.lastMetric(named: ProfilingSessionMetric.Constants.name))
        XCTAssertEqual(metricTelemetry.sampleRate, 20)
        withExtendedLifetime(profiler) {}
    }

    func testContinuousProfiler_sendsProfilingSessionMetric_whenProfileIsDropped() throws {
        // Given
        let telemetry = TelemetryMock()
        let telemetryController = ProfilingTelemetryController(telemetry: telemetry)
        let dateProvider = DateProviderMock()
        let profilingSamplerProvider = profilingSamplerProvider(isContinuousProfiling: true)
        profilingSamplerProvider.updateWith(
            deterministicSampler: DeterministicSampler(uuid: .mockRandom(), samplingRate: .maxSampleRate)
        )
        let profiler = continuousProfiler(
            profilingSamplerProvider: profilingSamplerProvider,
            telemetryController: telemetryController,
            dateProvider: dateProvider
        )
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        dd_profiler_stop()
        addSampleToCurrentProfile()

        // When
        core.context = .mockWith(applicationStateHistory: .mockWith(
            initialState: .active,
            date: dateProvider.now.addingTimeInterval(-1),
            transitions: [(state: .background, date: dateProvider.now)]
        ))
        waitForProfileWrite(expectingWrite: false, timeout: 0.3) {
            _ = profiler.receive(message: .context(core.context), from: core)
        }

        // Then
        let metric = try firstProfilingSessionMetric(from: telemetry)
        XCTAssertEqual(metric.startReason, ProfilingSessionMetric.StartReason.continuous.rawValue)
        XCTAssertEqual(metric.cycleIndex, 0)
        XCTAssertNil(metric.duration)
        XCTAssertNil(metric.fileSize)
        XCTAssertEqual(metric.errorMessage, ProfilingSessionMetric.Constants.noProfiledEventsErrorMessage)
        XCTAssertEqual(metric.errorCode, ProfilingSessionMetric.ErrorCode.none.rawValue)
        XCTAssertTrue(core.metadata.isEmpty)
        withExtendedLifetime(profiler) {}
    }

    func testContinuousProfiler_resetsCycleIndex_whenRUMSessionChanges() {
        // Given
        let telemetry = TelemetryMock()
        let telemetryController = ProfilingTelemetryController(telemetry: telemetry)
        let profiler = continuousProfiler(telemetryController: telemetryController)
        let firstSessionID: UUID = .mockAny()
        let firstSessionContext = DatadogContext.mockWith(
            applicationStateHistory: .mockAppInForeground(),
            additionalContext: [RUMCoreContext.mockWith(sessionID: firstSessionID)]
        )
        _ = profiler.receive(message: .context(firstSessionContext), from: core)
        flushQueue()
        telemetryController.sendProfile(durationMs: 1, fileSize: 1, for: .continuousProfiling)
        telemetryController.sendProfile(durationMs: 1, fileSize: 1, for: .continuousProfiling)

        // When - another context update arrives for the same RUM session.
        _ = profiler.receive(message: .context(firstSessionContext), from: core)
        flushQueue()
        telemetryController.sendProfile(durationMs: 1, fileSize: 1, for: .continuousProfiling)

        // Then - the existing cycle continues.
        var cycleIndexes = telemetry.messages.compactMap {
            ($0.asMetric?.attributes[ProfilingSessionMetric.Constants.sessionKey]
                as? ProfilingSessionMetric.Attributes)?.cycleIndex
        }
        XCTAssertEqual(cycleIndexes, [0, 1, 2])

        // When - RUM starts a new session.
        let secondSessionContext = DatadogContext.mockWith(
            applicationStateHistory: .mockAppInForeground(),
            additionalContext: [RUMCoreContext.mockWith(sessionID: .mockAny())]
        )
        _ = profiler.receive(message: .context(secondSessionContext), from: core)
        flushQueue()
        telemetryController.sendProfile(durationMs: 1, fileSize: 1, for: .continuousProfiling)

        // Then - the first continuous metric in the new session starts at zero.
        cycleIndexes = telemetry.messages.compactMap {
            ($0.asMetric?.attributes[ProfilingSessionMetric.Constants.sessionKey]
                as? ProfilingSessionMetric.Attributes)?.cycleIndex
        }
        XCTAssertEqual(cycleIndexes, [0, 1, 2, 0])
        withExtendedLifetime(profiler) {}
    }

    func testCustomProfiler_sendsProfilingSessionMetric_whenProfileIsWritten() throws {
        // Given
        let telemetry = TelemetryMock()
        let telemetryController = ProfilingTelemetryController(telemetry: telemetry)
        let initialDate = Date().addingTimeInterval(-(DatadogProfiler.Constants.minProfileDuration + 3))
        let dateProvider = DateProviderMock(now: initialDate)
        let clock = CPUProfilerMonotonicClockMock()
        core.context = .mockWith(applicationStateHistory: .mockAppInForeground(since: initialDate.addingTimeInterval(-1)))
        let profiler = customProfiler(telemetryController: telemetryController, dateProvider: dateProvider, monotonicClock: clock)
        shareCurrentContext(with: profiler)
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        addSampleToCurrentProfile()

        let startOperation = Vital.mockWith(stepType: .start, date: dateProvider.now)
        _ = profiler.receive(message: .payload(OperationMessage(attributes: mockRandomAttributes(), operation: startOperation)), from: core)
        flushQueue()

        dateProvider.now = dateProvider.now.addingTimeInterval(DatadogProfiler.Constants.minProfileDuration + 1)
        clock.elapsedTime = DatadogProfiler.Constants.minProfileDuration + 1
        let endOperation = Vital.mockWith(
            name: startOperation.name,
            operationKey: startOperation.operationKey,
            stepType: .end
        )

        // When
        _ = profiler.receive(message: .payload(OperationMessage(attributes: mockRandomAttributes(), operation: endOperation)), from: core)
        waitUntil(timeout: 1.0) {
            dd_profiler_get_status() == DD_PROFILER_STATUS_STOPPED && core.metadata.isEmpty == false
        }
        waitUntil(timeout: 1.0) {
            telemetry.messages.lastMetric(named: ProfilingSessionMetric.Constants.name) != nil
        }

        // Then
        let metric = try lastProfilingSessionMetric(from: telemetry)
        XCTAssertEqual(metric.startReason, ProfilingSessionMetric.StartReason.applicationLaunch.rawValue)
        XCTAssertNil(metric.cycleIndex)
        XCTAssertNotNil(metric.duration)
        XCTAssertNotNil(metric.fileSize)
        XCTAssertEqual(metric.stoppedReason, ProfilingContext.Status.StopReason.manual.rawValue)
        XCTAssertEqual(metric.errorCode, ProfilingSessionMetric.ErrorCode.none.rawValue)
        XCTAssertNil(metric.errorMessage)
        withExtendedLifetime(profiler) {}
    }
}

// MARK: - Profiling Quota

extension DatadogProfilerTests {
    func testQuotaIsCheckedAsSoonAsContextIsShared() {
        // Given
        let quotaChecker = ProfilingQuotaCheckerMock()
        let sessionID: UUID = .mockAny()
        core.context = .mockWith(
            applicationStateHistory: .mockAppInForeground(),
            additionalContext: [RUMCoreContext.mockWith(sessionID: sessionID, sessionSampleRate: .maxSampleRate)]
        )
        let profilingSamplerProvider = profilingSamplerProvider(isContinuousProfiling: true)
        let profiler = continuousProfiler(
            profilingSamplerProvider: profilingSamplerProvider,
            quotaChecker: quotaChecker
        )
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        connectMessageReceiver(
            to: profiler,
            profilingSamplerProvider: profilingSamplerProvider,
            quotaChecker: quotaChecker
        )

        // Then
        XCTAssertEqual(
            quotaChecker.receivedContexts.compactMap { $0.additionalContext(ofType: RUMCoreContext.self)?.sessionID },
            [sessionID.uuidString.lowercased()]
        )
        withExtendedLifetime(profiler) {}
    }

    func testQuotaRejection_stopsAndDoesNotWriteContinuousProfile() {
        // Given
        let quotaChecker = ProfilingQuotaCheckerMock()
        quotaChecker.receiveHandler = { _ in
            .init(decision: .quotaKO, reason: .quotaExceeded)
        }
        let profilingSamplerProvider = profilingSamplerProvider(isContinuousProfiling: true)
        profilingSamplerProvider.updateWith(
            deterministicSampler: DeterministicSampler(uuid: .mockRandom(), samplingRate: .maxSampleRate)
        )
        let profiler = continuousProfiler(
            profilingSamplerProvider: profilingSamplerProvider,
            quotaChecker: quotaChecker
        )
        core.context = .mockWith(
            applicationStateHistory: .mockAppInForeground(),
            additionalContext: [RUMCoreContext.mockWith(sessionSampleRate: .maxSampleRate)]
        )
        dd_profiler_start_testing(100, false, Int64.max, 0)
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_RUNNING)
        let rejectedTrace = UnsafeMutablePointer<stack_trace_t>.allocate(capacity: 1)
        rejectedTrace.pointee = .mockWith(tid: 1, addresses: [0x100001000])
        dd_pprof_add_samples(dd_profiler_get_profile(), rejectedTrace, 1)
        dd_free(rejectedTrace)
        XCTAssertGreaterThan(dd_pprof_sample_count(dd_profiler_get_profile()), 0)
        _ = profiler.receive(
            message: .payload(TTIDMessage(attributes: mockRandomAttributes(), ttid: .mockWith(stepType: nil))),
            from: core
        )
        connectMessageReceiver(
            to: profiler,
            profilingSamplerProvider: profilingSamplerProvider,
            quotaChecker: quotaChecker
        )

        waitUntil(timeout: 1.0) {
            dd_profiler_get_status() == DD_PROFILER_STATUS_STOPPED
        }

        let longTask = DurationEvent(id: .mockRandom(), type: .longTask, start: 0, duration: 100)
        _ = profiler.receive(message: .payload(LongTaskMessage(attributes: mockRandomAttributes(), longTask: longTask)), from: core)
        flushQueue()

        // When
        waitForProfileWrite(expectingWrite: false, timeout: 0.15) {}

        // Then
        XCTAssertTrue(core.metadata.isEmpty)
        XCTAssertEqual(quotaChecker.receivedContexts.count, 1)
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_STOPPED)
        XCTAssertEqual(dd_pprof_sample_count(dd_profiler_get_profile()), 0)

        withExtendedLifetime(profiler) {}
    }

    func testQuotaRejectionAfterAppLaunchVital_doesNotFlushAppLaunchProfileOnSampleOutContext() {
        // Given
        let telemetry = TelemetryMock()
        let telemetryController = ProfilingTelemetryController(telemetry: telemetry)
        let quotaChecker = ProfilingQuotaCheckerMock()
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        let profilingSamplerProvider = ProfilingSamplerProvider(
            continuousSampleRate: 100,
            appLaunchSampleRate: 100
        )
        let profiler = continuousProfiler(
            profilingSamplerProvider: profilingSamplerProvider,
            telemetryController: telemetryController,
            quotaChecker: quotaChecker
        )
        core.context = .mockWith(
            applicationStateHistory: .mockAppInForeground(),
            additionalContext: [RUMCoreContext.mockWith(sessionSampleRate: .maxSampleRate)]
        )

        // When - TTID is harvested while quota is still pending.
        _ = profiler.receive(
            message: .payload(TTIDMessage(attributes: mockRandomAttributes(), ttid: .mockWith(stepType: nil))),
            from: core
        )
        flushQueue()

        // Then - pending quota remains fail-open, so TTID itself does not drop the profile.
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_RUNNING)
        XCTAssertTrue(core.metadata.isEmpty)
        XCTAssertNil(telemetry.messages.lastMetric(named: ProfilingSessionMetric.Constants.name))

        // When - quota rejects asynchronously before the RUM sampling decision arrives.
        quotaChecker.quotaResult = .init(decision: .quotaKO, reason: .quotaExceeded)
        quotaChecker.onQuotaResultUpdate?(quotaChecker.quotaResult)
        flushQueue()

        // Then - the rejected profile is discarded.
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_STOPPED)

        // When - the later RUM sampling decision samples continuous profiling out.
        profilingSamplerProvider.updateWith(
            deterministicSampler: DeterministicSampler(seed: 1, samplingRate: 0)
        )
        core.context = .mockWith(
            applicationStateHistory: .mockAppInForeground(),
            additionalContext: [RUMCoreContext.mockWith(sessionSampleRate: 0)]
        )
        _ = profiler.receive(message: .context(core.context), from: core)
        flushQueue()

        // Then - the context path does not flush or report a second app-launch drop.
        XCTAssertEqual(profilingSamplerProvider.appLaunchProfilingSampled, false)
        XCTAssertEqual(profilingSamplerProvider.continuousProfilingSampled, false)
        XCTAssertTrue(core.metadata.isEmpty)
        XCTAssertNil(telemetry.messages.lastMetric(named: ProfilingSessionMetric.Constants.name))
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_STOPPED)

        // When - quota resets for a later session, but the rejected app-launch data is gone.
        quotaChecker.quotaResult = nil
        quotaChecker.onQuotaResultUpdate?(nil)
        _ = profiler.receive(message: .context(core.context), from: core)
        flushQueue()

        // Then - stale TTID state alone is not enough to write an app-launch profile.
        XCTAssertTrue(core.metadata.isEmpty)
        XCTAssertNil(telemetry.messages.lastMetric(named: ProfilingSessionMetric.Constants.name))
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_STOPPED)
        withExtendedLifetime(profiler) {}
    }

    func testQuotaRejectionBeforeAppLaunchVital_doesNotRestartNativeProfiler_whenAppIsBackgrounded() {
        // Given
        let quotaChecker = ProfilingQuotaCheckerMock()
        let profilingSamplerProvider = profilingSamplerProvider(isContinuousProfiling: true)
        profilingSamplerProvider.updateWith(
            deterministicSampler: DeterministicSampler(uuid: .mockRandom(), samplingRate: .maxSampleRate)
        )
        let dateProvider = DateProviderMock()
        let profiler = continuousProfiler(
            profilingSamplerProvider: profilingSamplerProvider,
            dateProvider: dateProvider,
            quotaChecker: quotaChecker
        )
        let rumContext = RUMCoreContext.mockWith(sessionSampleRate: .maxSampleRate)
        core.context = .mockWith(
            applicationStateHistory: .mockAppInForeground(since: dateProvider.now.addingTimeInterval(-1)),
            additionalContext: [rumContext]
        )
        connectMessageReceiver(
            to: profiler,
            profilingSamplerProvider: profilingSamplerProvider,
            quotaChecker: quotaChecker
        )
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_RUNNING)

        // When - the app backgrounds while quota is still pending.
        core.context = .mockWith(
            applicationStateHistory: .mockWith(
                initialState: .active,
                date: dateProvider.now.addingTimeInterval(-1),
                transitions: [(state: .background, date: dateProvider.now)]
            ),
            additionalContext: [rumContext]
        )
        flushQueue()
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_STOPPED)

        // When - quota rejects before TTID is harvested.
        quotaChecker.receiveHandler = { _ in
            .init(decision: .quotaKO, reason: .quotaExceeded)
        }
        _ = core.messageReceiver.receive(message: .context(core.context), from: core)
        flushQueue()

        // Then - app-launch preservation does not override background profiling conditions.
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_STOPPED)
        withExtendedLifetime(profiler) {}
    }

    func testQuotaRejectionBeforeAppLaunchVital_stopsNativeProfilerImmediately_whenAppLaunchVitalIsNotReceived() {
        // Given
        let quotaChecker = ProfilingQuotaCheckerMock()
        quotaChecker.receiveHandler = { _ in
            .init(decision: .quotaKO, reason: .quotaExceeded)
        }
        let profilingSamplerProvider = profilingSamplerProvider(isContinuousProfiling: true)
        profilingSamplerProvider.updateWith(
            deterministicSampler: DeterministicSampler(uuid: .mockRandom(), samplingRate: .maxSampleRate)
        )
        let dateProvider = DateProviderMock()
        let profiler = continuousProfiler(
            profilingSamplerProvider: profilingSamplerProvider,
            dateProvider: dateProvider,
            quotaChecker: quotaChecker
        )
        core.context = .mockWith(
            applicationStateHistory: .mockAppInForeground(),
            additionalContext: [RUMCoreContext.mockWith(sessionSampleRate: .maxSampleRate)]
        )
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)

        // When - quota rejects before TTID and no TTID message is ever received.
        connectMessageReceiver(
            to: profiler,
            profilingSamplerProvider: profilingSamplerProvider,
            quotaChecker: quotaChecker
        )

        // Then - quota rejection is enough to stop the native profiler; no app-launch fallback timer is needed.
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_STOPPED)
        XCTAssertTrue(core.metadata.isEmpty)
        withExtendedLifetime(profiler) {}
    }

    func testQuotaResultReset_restartsContinuousProfile_whenAppStateIsUnchanged() {
        // Given
        let quotaChecker = ProfilingQuotaCheckerMock()
        quotaChecker.receiveHandler = { _ in
            .init(decision: .quotaKO, reason: .quotaExceeded)
        }
        let profilingSamplerProvider = profilingSamplerProvider(isContinuousProfiling: true)
        profilingSamplerProvider.updateWith(
            deterministicSampler: DeterministicSampler(uuid: .mockRandom(), samplingRate: .maxSampleRate)
        )
        let firstSessionID: UUID = .mockAny()
        core.context = .mockWith(
            applicationStateHistory: .mockAppInForeground(),
            additionalContext: [RUMCoreContext.mockWith(sessionID: firstSessionID, sessionSampleRate: .maxSampleRate)]
        )
        let profiler = continuousProfiler(
            profilingSamplerProvider: profilingSamplerProvider,
            quotaChecker: quotaChecker
        )
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        _ = profiler.receive(
            message: .payload(TTIDMessage(attributes: mockRandomAttributes(), ttid: .mockWith(stepType: nil))),
            from: core
        )
        connectMessageReceiver(
            to: profiler,
            profilingSamplerProvider: profilingSamplerProvider,
            quotaChecker: quotaChecker
        )
        waitUntil(timeout: 1.0) {
            dd_profiler_get_status() == DD_PROFILER_STATUS_STOPPED
        }

        quotaChecker.receiveHandler = { _ in
            .init(decision: .quotaOK, reason: .quotaOk)
        }
        let secondSessionID: UUID = .mockAny()

        // When - RUM rotates session while the app stays active.
        core.context = .mockWith(
            applicationStateHistory: .mockAppInForeground(),
            additionalContext: [RUMCoreContext.mockWith(sessionID: secondSessionID, sessionSampleRate: .maxSampleRate)]
        )

        // Then
        waitUntil(timeout: 1.0) {
            dd_profiler_get_status() == DD_PROFILER_STATUS_RUNNING
        }
        flushQueue()
        let runningProfilingContext = core.context.additionalContext(ofType: ProfilingContext.self)
        XCTAssertEqual(runningProfilingContext?.status, .running)
        XCTAssertNil(runningProfilingContext?.quotaReason)
        XCTAssertEqual(
            quotaChecker.receivedContexts.compactMap { $0.additionalContext(ofType: RUMCoreContext.self)?.sessionID },
            [firstSessionID.uuidString.lowercased(), secondSessionID.uuidString.lowercased()]
        )
        withExtendedLifetime(profiler) {}
    }

    func testQuotaRejection_discardsRejectedRUMEventsBeforeNextAdmittedProfile() throws {
        // Given
        let telemetry = TelemetryMock()
        let telemetryController = ProfilingTelemetryController(telemetry: telemetry)
        let quotaChecker = ProfilingQuotaCheckerMock()
        quotaChecker.quotaResult = .init(decision: .quotaKO, reason: .quotaExceeded)
        let dateProvider = DateProviderMock()
        let profilingSamplerProvider = profilingSamplerProvider(isContinuousProfiling: true)
        profilingSamplerProvider.updateWith(
            deterministicSampler: DeterministicSampler(uuid: .mockRandom(), samplingRate: .maxSampleRate)
        )
        let profiler = continuousProfiler(
            profilingSamplerProvider: profilingSamplerProvider,
            telemetryController: telemetryController,
            dateProvider: dateProvider,
            quotaChecker: quotaChecker
        )
        _ = profiler.receive(
            message: .payload(TTIDMessage(attributes: mockRandomAttributes(), ttid: .mockWith(stepType: nil))),
            from: core
        )
        flushQueue()

        let rejectedLongTask = DurationEvent(id: .mockRandom(), type: .longTask, start: 0, duration: 100)
        _ = profiler.receive(
            message: .payload(LongTaskMessage(attributes: mockRandomAttributes(), longTask: rejectedLongTask)),
            from: core
        )
        flushQueue()

        // When - the stopped profiler has no native profile to flush for the rejected session.
        core.context = .mockWith(applicationStateHistory: .mockWith(
            initialState: .active,
            date: dateProvider.now.addingTimeInterval(-1),
            transitions: [(state: .background, date: dateProvider.now)]
        ))
        waitForProfileWrite(expectingWrite: false) {
            _ = profiler.receive(message: .context(core.context), from: core)
        }

        // Then - the rejected profile is not written, and the rejected RUM event is discarded.
        XCTAssertTrue(core.metadata.isEmpty)
        let noProfileMetric = try lastProfilingSessionMetric(from: telemetry)
        XCTAssertEqual(
            noProfileMetric.errorMessage,
            ProfilingSessionMetric.Constants.noProfileErrorMessage
        )

        // When - a later session is admitted and writes a profile.
        quotaChecker.quotaResult = .init(decision: .quotaOK, reason: .quotaOk)
        dateProvider.now = dateProvider.now.addingTimeInterval(1)
        core.context = .mockWith(applicationStateHistory: .mockWith(
            initialState: .background,
            date: dateProvider.now.addingTimeInterval(-1),
            transitions: [(state: .inactive, date: dateProvider.now)]
        ))
        _ = profiler.receive(message: .context(core.context), from: core)
        flushQueue()
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        addSampleToCurrentProfile()
        let sampleTime = dd_pprof_get_end_timestamp_s(try XCTUnwrap(dd_profiler_get_profile()))

        let admittedLongTask = durationEvent(id: .mockRandom(), type: .longTask, startingAt: sampleTime)
        _ = profiler.receive(
            message: .payload(LongTaskMessage(attributes: mockRandomAttributes(), longTask: admittedLongTask)),
            from: core
        )

        dateProvider.now = dateProvider.now.addingTimeInterval(1)
        core.context = .mockWith(applicationStateHistory: .mockWith(
            initialState: .active,
            date: dateProvider.now.addingTimeInterval(-1),
            transitions: [(state: .background, date: dateProvider.now)]
        ))
        waitForProfileWrite {
            _ = profiler.receive(message: .context(core.context), from: core)
        }

        // Then - only the admitted session RUM event is attached.
        let metadata = try XCTUnwrap(core.metadata.first as? ProfileAttachments)
        let rumEvents = try typedRUMEvents(from: metadata)
        XCTAssertEqual(eventIDs(ofType: "long_task", in: rumEvents), [admittedLongTask.id])
        withExtendedLifetime(profiler) {}
    }

    func testCustomProfiler_stopsAndDoesNotWriteProfile_whenQuotaIsRejected() throws {
        // Given
        let quotaChecker = ProfilingQuotaCheckerMock()
        let initialDate = Date().addingTimeInterval(-(DatadogProfiler.Constants.minProfileDuration + 3))
        let dateProvider = DateProviderMock(now: initialDate)
        let profilingSamplerProvider = profilingSamplerProvider(isContinuousProfiling: false)
        core.context = .mockWith(
            applicationStateHistory: .mockAppInForeground(since: initialDate.addingTimeInterval(-1)),
            additionalContext: [RUMCoreContext.mockWith(sessionSampleRate: .maxSampleRate)]
        )
        let profiler = continuousProfiler(
            profilingSamplerProvider: profilingSamplerProvider,
            profilingInterval: 0.05,
            dateProvider: dateProvider,
            quotaChecker: quotaChecker
        )
        connectMessageReceiver(
            to: profiler,
            profilingSamplerProvider: profilingSamplerProvider,
            quotaChecker: quotaChecker
        )
        _ = profiler.receive(
            message: .payload(TTIDMessage(attributes: mockRandomAttributes(), ttid: .mockWith(stepType: nil))),
            from: core
        )
        flushQueue()
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)

        let startOp: Vital = .mockWith(stepType: .start, date: dateProvider.now)
        _ = profiler.receive(message: .payload(OperationMessage(attributes: mockRandomAttributes(), operation: startOp)), from: core)
        flushQueue()
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_RUNNING)

        quotaChecker.receiveHandler = { _ in
            .init(decision: .quotaKO, reason: .quotaExceeded)
        }

        // When
        core.context = core.context
        waitUntil(timeout: 1.0) {
            let profilingContext = self.core.context.additionalContext(ofType: ProfilingContext.self)
            return dd_profiler_get_status() == DD_PROFILER_STATUS_STOPPED
                && profilingContext?.quotaReason == .quotaExceeded
        }

        // Then
        XCTAssertTrue(core.metadata.isEmpty)
        XCTAssertEqual(quotaChecker.receivedContexts.count, 2)
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_STOPPED)
        let profilingContext = try XCTUnwrap(core.context.additionalContext(ofType: ProfilingContext.self))
        XCTAssertEqual(profilingContext.quotaReason, .quotaExceeded)
        withExtendedLifetime(profiler) {}
    }
}

// MARK: - Application Launch Profiling

extension DatadogProfilerTests {
    func testReceiveTTIDMessage_whenLaunchProfilerDidNotStart_doesNotWriteProfileOrMetric() {
        // Given
        let telemetry = TelemetryMock()
        core = PassthroughCoreMock(context: .mockWith(
            launchInfo: .mockWith(launchReason: .userLaunch)
        ))
        dd_profiler_start_testing(0, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        let profiler = customProfiler(
            isAppLaunchProfilingEnabled: true,
            telemetryController: ProfilingTelemetryController(telemetry: telemetry)
        )
        _ = profiler.receive(message: .context(core.context), from: core)
        flushQueue()
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_NOT_STARTED)

        // When
        let result = profiler.receive(
            message: .payload(TTIDMessage(attributes: mockRandomAttributes(), ttid: appLaunchVital)),
            from: core
        )
        flushQueue()

        // Then
        XCTAssertTrue(result)
        XCTAssertTrue(core.events.isEmpty)
        XCTAssertTrue(core.metadata.isEmpty)
        XCTAssertNil(telemetry.messages.lastMetric(named: ProfilingSessionMetric.Constants.name))
    }

    func testReceiveTTIDMessage_whenLaunchProfileHasNoSamples_doesNotWriteProfile() throws {
        // Given
        let telemetry = TelemetryMock()
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        let profiler = customProfiler(
            isAppLaunchProfilingEnabled: true,
            telemetryController: ProfilingTelemetryController(telemetry: telemetry)
        )
        _ = profiler.receive(message: .context(core.context), from: core)
        flushQueue()

        // Flush any samples captured before the profiler stopped, leaving a fresh empty profile.
        if let profile = dd_profiler_flush_and_get_profile() {
            dd_pprof_destroy(profile)
        }

        // When
        let result = profiler.receive(
            message: .payload(TTIDMessage(attributes: mockRandomAttributes(), ttid: appLaunchVital)),
            from: core
        )
        flushQueue()

        // Then
        XCTAssertTrue(result)
        XCTAssertTrue(core.events.isEmpty)
        XCTAssertTrue(core.metadata.isEmpty)
        let metric = try lastProfilingSessionMetric(from: telemetry)
        XCTAssertEqual(metric.errorMessage, ProfilingSessionMetric.Constants.noProfileErrorMessage)
    }

    func testReceiveTTIDMessage_whenProfilerPrewarmed_doesNotWriteProfile() {
        // Given
        dd_profiler_start_testing(100, true, 5.seconds.dd.toInt64Nanoseconds, 0)
        let profiler = customProfiler(isAppLaunchProfilingEnabled: true)
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_PREWARMED)

        // When
        let result = profiler.receive(
            message: .payload(TTIDMessage(attributes: mockRandomAttributes(), ttid: appLaunchVital)),
            from: core
        )
        flushQueue()

        // Then
        XCTAssertTrue(result)
        XCTAssertTrue(core.events.isEmpty)
    }

    // MARK: - App-launch profile writes

    func testReceiveTTIDMessage_withValidProfileData_createsCorrectProfileEvent() throws {
        // Given
        let telemetry = TelemetryMock()
        let ttidVital = Vital.mockWith(
            id: "ttid-id",
            name: "time_to_initial_display",
            operationKey: nil,
            stepType: nil,
            duration: 1_000_000_000
        )
        let ttfdVital = Vital.mockWith(
            id: "ttfd-id",
            name: "time_to_full_display",
            operationKey: nil,
            stepType: nil,
            duration: 2_000_000_000
        )
        core = PassthroughCoreMock(
            context: .mockWith(
                service: "test-service",
                env: "staging",
                version: "1.2.3",
                source: "ios",
                sdkVersion: "4.5.6",
                os: .mockWith(version: "26.1"),
                launchInfo: .mockWith(launchReason: .backgroundLaunch)
            )
        )
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        let profiler = customProfiler(
            isAppLaunchProfilingEnabled: true,
            telemetryController: ProfilingTelemetryController(telemetry: telemetry)
        )
        _ = profiler.receive(message: .context(core.context), from: core)
        flushQueue()
        addSampleToCurrentProfile()
        let nativeProfile = try XCTUnwrap(dd_profiler_get_profile())
        let afterLastSample = dd_pprof_get_end_timestamp_s(nativeProfile) + 60
        let hang = durationEvent(id: "late-hang", type: .error, startingAt: afterLastSample)
        let longTask = durationEvent(id: "late-long-task", type: .longTask, startingAt: afterLastSample)
        _ = profiler.receive(message: .payload(AppHangMessage(attributes: [:], hang: hang)), from: core)
        _ = profiler.receive(message: .payload(LongTaskMessage(attributes: [:], longTask: longTask)), from: core)
        Thread.sleep(forTimeInterval: 0.05)
        _ = profiler.receive(
            message: .payload(OperationMessage(attributes: mockRandomAttributes(), operation: ttfdVital)),
            from: core
        )
        flushQueue()
        XCTAssertTrue(core.events.isEmpty)

        // When
        var result = false
        waitForProfileWrite {
            result = profiler.receive(
                message: .payload(TTIDMessage(attributes: mockRandomAttributes(), ttid: ttidVital)),
                from: core
            )
        }

        // Then
        XCTAssertTrue(result)
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_STOPPED)
        let profilingContext = try XCTUnwrap(core.context.additionalContext(ofType: ProfilingContext.self))
        XCTAssertEqual(profilingContext.status, .stopped(reason: .manual))

        XCTAssertEqual(core.events.count, 1)
        let event = try XCTUnwrap(core.events.first as? ProfileEvent)
        let metadata = try XCTUnwrap(core.metadata.first as? ProfileAttachments)

        XCTAssertFalse(metadata.rumEvents.isEmpty)
        XCTAssertEqual(Set(try eventIDs(ofType: "vital", from: metadata)), Set(["ttid-id", "ttfd-id"]))
        XCTAssertEqual(try eventIDs(ofType: "error", from: metadata), [])
        XCTAssertEqual(try eventIDs(ofType: "long_task", from: metadata), [])
        XCTAssertEqual(event.additionalAttributes?[RUMCoreContext.IDs.errorID] as? [String], [])
        XCTAssertEqual(event.additionalAttributes?[RUMCoreContext.IDs.longTaskID] as? [String], [])
        XCTAssertEqual(event.family, "ios")
        XCTAssertEqual(event.runtime, "ios")
        XCTAssertEqual(event.version, "4")
        XCTAssertEqual(event.attachments, [ProfileAttachments.Constants.pprofFilename, ProfileAttachments.Constants.rumEventsFilename])

        let expectedTags = [
            "service:test-service",
            "version:1.2.3",
            "sdk_version:4.5.6",
            "profiler_version:4.5.6",
            "runtime_version:26.1",
            "env:staging",
            "source:ios",
            "language:swift",
            "format:pprof",
            "remote_symbols:yes",
            "operation:application_launch"
        ].joined(separator: ",")
        XCTAssertEqual(event.tags, expectedTags)

        XCTAssertNotNil(event.start)
        XCTAssertNotNil(event.end)
        XCTAssertTrue(event.end >= event.start)
        let attributeVitalIDs = try XCTUnwrap(event.additionalAttributes?[RUMCoreContext.IDs.vitalID] as? [String])
        XCTAssertEqual(Set(attributeVitalIDs), Set(["ttid-id", "ttfd-id"]))

        let metric = try lastProfilingSessionMetric(from: telemetry)
        XCTAssertEqual(metric.startReason, ProfilingSessionMetric.StartReason.applicationLaunch.rawValue)
        XCTAssertEqual(metric.appStartInfo, "background_launch")
        XCTAssertNotNil(metric.duration)
        XCTAssertNotNil(metric.fileSize)
        XCTAssertEqual(metric.stoppedReason, ProfilingContext.Status.StopReason.manual.rawValue)
        XCTAssertEqual(metric.errorCode, ProfilingSessionMetric.ErrorCode.none.rawValue)
        XCTAssertNil(metric.errorMessage)

        let metricTelemetry = try XCTUnwrap(telemetry.messages.lastMetric(named: ProfilingSessionMetric.Constants.name))
        XCTAssertEqual(metricTelemetry.sampleRate, 20)

        // When - more RUM data and a duplicate TTID arrive after app-launch was harvested.
        _ = profiler.receive(
            message: .payload(OperationMessage(attributes: mockRandomAttributes(), operation: startOperationVital)),
            from: core
        )
        _ = profiler.receive(
            message: .payload(TTIDMessage(attributes: mockRandomAttributes(), ttid: ttidVital)),
            from: core
        )
        flushQueue()

        // Then - app-launch is emitted only once.
        XCTAssertEqual(core.events.count, 1)
    }

    func testReceiveTTIDMessage_preservesNewerContextServerTimeOffset_whenQueueIsBacklogged() throws {
        // Given
        let queue = DispatchQueue(label: "test.profiler.server-time-offset")
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        let profiler = customProfiler(isAppLaunchProfilingEnabled: true, queue: queue)
        let ttidServerTimeOffset: TimeInterval = 2
        let contextServerTimeOffset: TimeInterval = 3
        let launchDate = Date(timeIntervalSince1970: 10)
        let launchVital = Vital.mockWith(
            id: "launch-vital-id",
            name: "launch-vital-name",
            operationKey: nil,
            stepType: nil,
            date: launchDate,
            serverTimeOffset: ttidServerTimeOffset
        )
        Thread.sleep(forTimeInterval: 0.05)
        dd_profiler_stop()
        addSampleToCurrentProfile()
        let nativeProfile = try XCTUnwrap(dd_profiler_get_profile())
        let originalProfileStart = dd_pprof_get_start_timestamp_s(nativeProfile)

        let queueGate = DispatchSemaphore(value: 0)
        queue.async {
            queueGate.wait()
        }

        // When
        waitForProfileWrite(timeout: 0.3) {
            _ = profiler.receive(
                message: .payload(TTIDMessage(attributes: mockRandomAttributes(), ttid: launchVital)),
                from: core
            )
            core.context = .mockWith(
                serverTimeOffset: contextServerTimeOffset,
                applicationStateHistory: .mockAppInForeground()
            )
            _ = profiler.receive(message: .context(core.context), from: core)
            queueGate.signal()
        }
        queue.sync {}

        // Then
        XCTAssertEqual(profiler.currentServerTimeOffset, contextServerTimeOffset)
        let event = try XCTUnwrap(core.events.first as? ProfileEvent)
        XCTAssertEqual(
            event.start.timeIntervalSince1970,
            originalProfileStart + contextServerTimeOffset,
            accuracy: 0.001
        )
        let metadata = try XCTUnwrap(core.metadata.first as? ProfileAttachments)
        let vitals = try typedRUMEvents(from: metadata).filter { $0["type"] as? String == "vital" }
        let start = try XCTUnwrap(vitals.first?["start_ns"] as? Int64)
        XCTAssertEqual(
            start,
            launchDate.addingTimeInterval(ttidServerTimeOffset).timeIntervalSince1970.dd.toInt64Nanoseconds
        )
    }
}

// MARK: - Profiling Context Status

extension DatadogProfilerTests {
    func testProfilingContextStatus_mapsCorrectlyFromDDProfilerStatus() {
        let cases: [(dd_profiler_status_t, ProfilingContext.Status)] = [
            (DD_PROFILER_STATUS_NOT_STARTED, .stopped(reason: .notStarted)),
            (DD_PROFILER_STATUS_RUNNING, .running),
            (DD_PROFILER_STATUS_STOPPED, .stopped(reason: .manual)),
            (DD_PROFILER_STATUS_TIMEOUT, .stopped(reason: .timeout)),
            (DD_PROFILER_STATUS_PREWARMED, .stopped(reason: .prewarmed)),
            (DD_PROFILER_STATUS_ALLOCATION_FAILED, .error(reason: .memoryAllocationFailed)),
        ]

        for (cStatus, swiftStatus) in cases {
            XCTAssertEqual(.init(cStatus), swiftStatus, "Status mapping for \(cStatus) should be \(swiftStatus)")
        }

        XCTAssertEqual(dd_profiler_start(), 1)
        XCTAssertEqual(ProfilingContext.Status.current, .running)
    }
}

// MARK: - Profiling Defaults

extension DatadogProfilerTests {
    func testProfilingDefaults_reflectStoredValueAndCanBeDeletedRepeatedly() throws {
        let userDefaults = try XCTUnwrap(UserDefaults(suiteName: DD_PROFILING_USER_DEFAULTS_SUITE_NAME))

        // No stored value defaults to disabled.
        XCTAssertFalse(dd_is_profiling_enabled())

        // Values are shared by all instances of the profiling defaults suite.
        userDefaults.setValue(true, forKey: DD_PROFILING_IS_ENABLED_KEY)
        let otherUserDefaults = try XCTUnwrap(UserDefaults(suiteName: DD_PROFILING_USER_DEFAULTS_SUITE_NAME))
        XCTAssertEqual(otherUserDefaults.value(forKey: DD_PROFILING_IS_ENABLED_KEY) as? Bool, true)
        XCTAssertTrue(dd_is_profiling_enabled())

        userDefaults.setValue(false, forKey: DD_PROFILING_IS_ENABLED_KEY)
        XCTAssertFalse(dd_is_profiling_enabled())

        // Deletion removes the stored key and remains idempotent.
        userDefaults.setValue(true, forKey: DD_PROFILING_IS_ENABLED_KEY)
        dd_delete_profiling_defaults()
        dd_delete_profiling_defaults()
        dd_delete_profiling_defaults()
        XCTAssertFalse(dd_is_profiling_enabled())
        XCTAssertNil(userDefaults.value(forKey: DD_PROFILING_IS_ENABLED_KEY))
    }
}

// MARK: - Application Launch Quota

extension DatadogProfilerTests {
    func testReceiveTTIDMessage_whenQuotaIsRejected_dropsProfileAndSendsProfileDroppedMetric() throws {
        // Given
        let telemetry = TelemetryMock()
        let quotaChecker = ProfilingQuotaCheckerMock()
        quotaChecker.quotaResult = .init(decision: .quotaKO, reason: .quotaExceeded)
        core = PassthroughCoreMock(context: .mockWith(
            launchInfo: .mockWith(launchReason: .userLaunch)
        ))
        dd_profiler_start_testing(100, false, 5.seconds.dd.toInt64Nanoseconds, 0)
        let profiler = customProfiler(
            isAppLaunchProfilingEnabled: true,
            telemetryController: ProfilingTelemetryController(telemetry: telemetry),
            quotaChecker: quotaChecker
        )
        _ = profiler.receive(message: .context(core.context), from: core)
        flushQueue()

        Thread.sleep(forTimeInterval: 0.05)
        let rejectedLaunchProfile = try XCTUnwrap(dd_profiler_get_profile())

        // When
        _ = profiler.receive(message: .payload(TTIDMessage(attributes: mockRandomAttributes(), ttid: appLaunchVital)), from: core)
        flushQueue()

        // Then
        XCTAssertTrue(core.events.isEmpty)
        XCTAssertTrue(core.metadata.isEmpty)
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_STOPPED)
        XCTAssertNotEqual(dd_profiler_get_profile(), rejectedLaunchProfile)

        let profilingContext = try XCTUnwrap(core.context.additionalContext(ofType: ProfilingContext.self))
        XCTAssertEqual(profilingContext.quotaReason, .quotaExceeded)

        let metric = try lastProfilingSessionMetric(from: telemetry)
        XCTAssertEqual(metric.startReason, ProfilingSessionMetric.StartReason.applicationLaunch.rawValue)
        XCTAssertEqual(metric.appStartInfo, "user_launch")
        XCTAssertNil(metric.duration)
        XCTAssertNil(metric.fileSize)
        XCTAssertEqual(
            metric.errorMessage,
            "\(ProfilingSessionMetric.Constants.quotaErrorMessage) Quota reason: quota_exceeded."
        )
    }
}

// MARK: - Allocation failure

extension DatadogProfilerTests {
    func testAllocationFailure_discardsProfilesAndReportsOnceAcrossProfilingModes() {
        for (mode, isSampled) in [
            (ProfilingOperation.continuousProfiling, true),
            (.continuousProfiling, false),
            (.appLaunch, true)
        ] {
            // Given
            core = PassthroughCoreMock(context: .mockWith(applicationStateHistory: .mockAppInForeground()))
            dd_profiler_start_testing(100, false, Int64.max, 0)
            addSampleToCurrentProfile()
            let quotaChecker = ProfilingQuotaCheckerMock()
            let telemetry = TelemetryMock()
            let telemetryController = ProfilingTelemetryController(telemetry: telemetry)
            let profiler = mode == .continuousProfiling
                ? continuousProfiler(continuousProfilingSampled: isSampled, telemetryController: telemetryController, quotaChecker: quotaChecker)
                : customProfiler(isAppLaunchProfilingEnabled: true, telemetryController: telemetryController, quotaChecker: quotaChecker)
            XCTAssertEqual(profiler.operation, mode)
            if mode == .continuousProfiling && isSampled {
                _ = profiler.receive(
                    message: .payload(OperationMessage(attributes: ["existing": true], operation: .mockWith(stepType: .start, date: Date()))),
                    from: core
                )
            }
            flushQueue()

            // When
            Self.failNativeAggregation()
            _ = profiler.receive(message: .payload(TTIDMessage(attributes: ["late": true], ttid: appLaunchVital)), from: core)
            flushQueue()
            quotaChecker.quotaResult = .init(decision: .quotaKO, reason: .quotaExceeded)
            quotaChecker.onQuotaResultUpdate?(quotaChecker.quotaResult)
            quotaChecker.quotaResult = nil
            quotaChecker.onQuotaResultUpdate?(nil)
            dd_profiler_stop()
            core.context.set(additionalContext: RUMCoreContext.mockWith(sessionID: .mockRandom()))
            shareCurrentContext(with: profiler)
            _ = profiler.receive(message: .payload(OperationMessage(attributes: ["late": true], operation: .mockWith(stepType: .start))), from: core)
            shareCurrentContext(with: profiler)

            // Then
            XCTAssertTrue(core.events.isEmpty)
            XCTAssertTrue(core.metadata.isEmpty)
            XCTAssertTrue(profiler.attributes.isEmpty)
            XCTAssertNil(dd_profiler_get_profile())
            XCTAssertNil(dd_profiler_flush_and_get_profile())
            XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_ALLOCATION_FAILED)
            XCTAssertEqual(dd_profiler_start(), 0)
            XCTAssertEqual(core.context.additionalContext(ofType: ProfilingContext.self)?.status, .error(reason: .memoryAllocationFailed))
            let failures = allocationFailureMetrics(from: telemetry)
            XCTAssertEqual(failures.count, 1)
            XCTAssertEqual(failures.first?.errorCode, ProfilingSessionMetric.ErrorCode.executionFailed.rawValue)
            XCTAssertEqual(telemetry.messages.filter { $0.asMetric?.name == ProfilingSessionMetric.Constants.name }.count, 1)
            XCTAssertEqual(
                failures.first?.startReason,
                mode == .continuousProfiling
                    ? ProfilingSessionMetric.StartReason.continuous.rawValue
                    : ProfilingSessionMetric.StartReason.applicationLaunch.rawValue
            )
        }
    }

    func testAllocationFailure_withQueuedFlush_reportsOneMetricForFailedCapture() throws {
        for mode in [ProfilingOperation.continuousProfiling, .appLaunch] {
            // Given
            let dateProvider = DateProviderMock()
            core = PassthroughCoreMock(context: .mockWith(
                launchInfo: .mockWith(launchReason: .userLaunch, processLaunchDate: dateProvider.now.addingTimeInterval(-2)),
                applicationStateHistory: .mockAppInForeground()
            ))
            dd_profiler_start_testing(100, false, Int64.max, 0)
            addSampleToCurrentProfile()
            let telemetry = TelemetryMock()
            let controller = ProfilingTelemetryController(telemetry: telemetry)
            controller.register(context: core.context)
            let profiler = mode == .continuousProfiling
                ? continuousProfiler(continuousProfilingSampled: true, telemetryController: controller, dateProvider: dateProvider)
                : customProfiler(isAppLaunchProfilingEnabled: true, telemetryController: controller, dateProvider: dateProvider)

            // When - the flush reaches the profiler queue before failure cleanup.
            do {
                profilerQueue.suspend()
                defer { profilerQueue.resume() }
                if mode == .continuousProfiling {
                    core.context = .mockWith(
                        launchInfo: core.context.launchInfo,
                        applicationStateHistory: .mockWith(
                            initialState: .active,
                            date: dateProvider.now.addingTimeInterval(-1),
                            transitions: [(state: .background, date: dateProvider.now)]
                        )
                    )
                    _ = profiler.receive(message: .context(core.context), from: core)
                } else {
                    _ = profiler.receive(message: .payload(TTIDMessage(attributes: [:], ttid: appLaunchVital)), from: core)
                }
                Self.failNativeAggregation()
            }
            flushQueue()

            // Then
            XCTAssertEqual(telemetry.messages.filter { $0.asMetric?.name == ProfilingSessionMetric.Constants.name }.count, 1)
            let metric = try lastProfilingSessionMetric(from: telemetry)
            XCTAssertEqual(metric.errorCode, ProfilingSessionMetric.ErrorCode.executionFailed.rawValue)
            XCTAssertEqual(metric.errorMessage, ProfilingSessionMetric.Constants.allocationFailureErrorMessage)
            XCTAssertEqual(
                metric.startReason,
                mode == .continuousProfiling
                    ? ProfilingSessionMetric.StartReason.continuous.rawValue
                    : ProfilingSessionMetric.StartReason.applicationLaunch.rawValue
            )
            XCTAssertEqual(metric.cycleIndex, mode == .continuousProfiling ? 0 : nil)
            XCTAssertEqual(metric.appStartInfo, mode == .appLaunch ? "user_launch" : nil)
            withExtendedLifetime(profiler) {}
        }
    }

    func testAllocationFailure_cleansUpAndReportsWithoutTimerOrAnotherMessage() {
        // Given
        dd_profiler_start_testing(100, false, Int64.max, 0)
        addSampleToCurrentProfile()
        let telemetry = TelemetryMock()
        let profiler = customProfiler(isAppLaunchProfilingEnabled: true, telemetryController: .init(telemetry: telemetry))
        _ = profiler.receive(
            message: .payload(OperationMessage(attributes: ["existing": true], operation: .mockWith(stepType: nil))),
            from: core
        )
        flushQueue()
        XCTAssertFalse(profiler.attributes.isEmpty)

        // When - only the native callback can schedule cleanup.
        Self.failNativeAggregation()
        flushQueue()

        // Then - no message or context update has been sent since the failure.
        XCTAssertTrue(profiler.attributes.isEmpty)
        XCTAssertTrue(core.events.isEmpty)
        XCTAssertTrue(core.metadata.isEmpty)
        XCTAssertNil(dd_profiler_get_profile())
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_ALLOCATION_FAILED)
        XCTAssertEqual(core.context.additionalContext(ofType: ProfilingContext.self)?.status, .error(reason: .memoryAllocationFailed))
        let failures = allocationFailureMetrics(from: telemetry)
        XCTAssertEqual(failures.count, 1)
        XCTAssertEqual(failures.first?.errorCode, ProfilingSessionMetric.ErrorCode.executionFailed.rawValue)
        XCTAssertEqual(dd_profiler_start(), 0)
    }

    func testAllocationFailure_beforeProfilerRegistration_reportsOnce() {
        // Given
        dd_profiler_start_testing(100, false, Int64.max, 0)
        Self.failNativeAggregation()
        let telemetry = TelemetryMock()

        // When
        let profiler = customProfiler(isAppLaunchProfilingEnabled: true, telemetryController: .init(telemetry: telemetry))
        flushQueue()

        // Then
        XCTAssertTrue(profiler.attributes.isEmpty)
        XCTAssertTrue(core.events.isEmpty)
        XCTAssertEqual(core.context.additionalContext(ofType: ProfilingContext.self)?.status, .error(reason: .memoryAllocationFailed))
        let failures = allocationFailureMetrics(from: telemetry)
        XCTAssertEqual(failures.count, 1)
        XCTAssertEqual(failures.first?.errorCode, ProfilingSessionMetric.ErrorCode.executionFailed.rawValue)
        XCTAssertEqual(failures.first?.startReason, ProfilingSessionMetric.StartReason.applicationLaunch.rawValue)
        XCTAssertNil(failures.first?.appStartInfo)
    }

    func testAllocationFailureCallback_doesNotRetainProfiler() {
        // Given
        dd_profiler_start_testing(100, false, Int64.max, 0)
        let telemetry = TelemetryMock()
        var profiler: DatadogProfiler? = customProfiler(isAppLaunchProfilingEnabled: true, telemetryController: .init(telemetry: telemetry))
        weak var weakProfiler = profiler
        let replacementTelemetry = TelemetryMock()
        let replacement = customProfiler(isAppLaunchProfilingEnabled: true, telemetryController: .init(telemetry: replacementTelemetry))

        // When
        profiler = nil
        XCTAssertNil(weakProfiler)
        Self.failNativeAggregation()
        flushQueue()

        // Then
        XCTAssertTrue(telemetry.messages.isEmpty)
        let failures = allocationFailureMetrics(from: replacementTelemetry)
        XCTAssertEqual(failures.count, 1)
        XCTAssertEqual(failures.first?.errorCode, ProfilingSessionMetric.ErrorCode.executionFailed.rawValue)
        XCTAssertEqual(core.context.additionalContext(ofType: ProfilingContext.self)?.status, .error(reason: .memoryAllocationFailed))
        withExtendedLifetime(replacement) {}
    }
}

// MARK: - Private

private extension DatadogProfilerTests {
    static func failNativeAggregation(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(dd_profiler_start(), 1, file: file, line: line)
        dd_profiler_fail_next_aggregation_for_testing()
        for _ in 0..<4 {
            if let profile = dd_profiler_flush_and_get_profile() {
                dd_pprof_destroy(profile)
            }
            if dd_profiler_get_status() == DD_PROFILER_STATUS_ALLOCATION_FAILED {
                break
            }
        }
        dd_profiler_stop()
        XCTAssertEqual(dd_profiler_get_status(), DD_PROFILER_STATUS_ALLOCATION_FAILED, file: file, line: line)
    }

    func waitForProfileWrite(
        on targetCore: PassthroughCoreMock? = nil,
        expectingWrite: Bool = true,
        timeout: TimeInterval = 0.1,
        action: () -> Void
    ) {
        let expectation = expectingWrite
            ? expectation(description: "profile write")
            : invertedExpectation(description: "unexpected profile write")
        let targetCore = targetCore ?? core
        targetCore?.onEventWriteContext = { _ in expectation.fulfill() }
        defer { targetCore?.onEventWriteContext = nil }

        action()

        wait(for: [expectation], timeout: timeout)
    }

    func flushQueue() {
        profilerQueue.sync {}
    }

    func flushProfileOnBackground(
        _ profiler: DatadogProfiler,
        at date: Date,
        serverTimeOffset: TimeInterval = .zero
    ) {
        core.context = .mockWith(
            serverTimeOffset: serverTimeOffset,
            applicationStateHistory: .mockWith(
                initialState: .active,
                date: date.addingTimeInterval(-1),
                transitions: [(state: .background, date: date)]
            )
        )
        _ = profiler.receive(message: .context(core.context), from: core)
        flushQueue()
    }

    func durationEvent(
        id: String,
        type: DurationEvent.EventType,
        startingAt start: TimeInterval,
        duration: Int64 = 100
    ) -> DurationEvent {
        DurationEvent(id: id, type: type, start: start.dd.toInt64Nanoseconds, duration: duration)
    }

    func addSampleToCurrentProfile(
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let wasRunning = dd_profiler_is_running()
        if wasRunning {
            dd_profiler_stop()
        }
        defer {
            if wasRunning {
                XCTAssertEqual(dd_profiler_start(), 1, file: file, line: line)
            }
        }

        guard let profile = dd_profiler_get_profile() else {
            XCTFail("Expected the native profiler to have a current profile.", file: file, line: line)
            return
        }

        let trace = UnsafeMutablePointer<stack_trace_t>.allocate(capacity: 1)
        trace.pointee = .mockWith(
            tid: 1,
            addresses: [0x100001000],
            timestamp: clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
        )
        dd_pprof_add_samples(profile, trace, 1)
        dd_free(trace)

        XCTAssertGreaterThan(dd_pprof_sample_count(profile), 0, file: file, line: line)
    }

    func typedRUMEvents(from metadata: ProfileAttachments) throws -> [[String: Any]] {
        let rumEventsData = metadata.rumEvents
        return try XCTUnwrap(JSONSerialization.jsonObject(with: rumEventsData) as? [[String: Any]])
    }

    func eventIDs(ofType type: String, in rumEvents: [[String: Any]]) -> [String] {
        rumEvents
            .filter { $0["type"] as? String == type }
            .compactMap { $0["id"] as? String }
    }

    func eventIDs(ofType type: String, from metadata: ProfileAttachments) throws -> [String] {
        eventIDs(ofType: type, in: try typedRUMEvents(from: metadata))
    }

    var startOperationVital: Vital {
        .mockWith(stepType: .start)
    }

    var appLaunchVital: Vital {
        .mockWith(stepType: nil)
    }

    func continuousProfiler(
        core: PassthroughCoreMock? = nil,
        profilingSamplerProvider: ProfilingSamplerProvider? = nil,
        continuousProfilingSampled: Bool? = nil,
        profilingConditions: ProfilingConditions = ProfilingConditions(),
        writer: ProfileWriter? = nil,
        scheduler: ProfilingScheduler? = nil,
        profilingInterval: TimeInterval = .infinity,
        minProfileDuration: TimeInterval = DatadogProfiler.Constants.minProfileDuration,
        isAppLaunchProfilingEnabled: Bool = false,
        queue: DispatchQueue? = nil,
        telemetryController: ProfilingTelemetryController = .init(),
        dateProvider: DateProvider = DateProviderMock(),
        monotonicClock: MonotonicClock = SystemMonotonicClock(),
        quotaChecker: ProfilingQuotaChecking = ProfilingQuotaCheckerMock()
    ) -> DatadogProfiler {
        let profilingSamplerProvider = profilingSamplerProvider ?? ProfilingSamplerProvider(
            continuousSampleRate: .maxSampleRate,
            appLaunchSampleRate: isAppLaunchProfilingEnabled && dd_profiler_was_started_at_launch() ? .maxSampleRate : 0
        )
        if let continuousProfilingSampled {
            profilingSamplerProvider.updateWith(
                deterministicSampler: DeterministicSampler(
                    uuid: .mockRandom(),
                    samplingRate: continuousProfilingSampled ? .maxSampleRate : 0
                )
            )
        }

        let targetCore = core ?? self.core!
        let writer = writer ?? ProfileWriter(featureScope: targetCore.scope(for: ProfilerFeature.self), telemetryController: telemetryController)
        return DatadogProfiler(
            core: targetCore,
            profilingSamplerProvider: profilingSamplerProvider,
            quotaChecker: quotaChecker,
            writer: writer,
            scheduler: scheduler ?? ProfilingScheduler(writer: writer, profilingInterval: profilingInterval),
            queue: queue ?? profilerQueue,
            telemetryController: telemetryController,
            profilingConditions: profilingConditions,
            profilingInterval: profilingInterval,
            minProfileDuration: minProfileDuration,
            dateProvider: dateProvider,
            monotonicClock: monotonicClock
        )
    }

    func customProfiler(
        core: PassthroughCoreMock? = nil,
        profilingConditions: ProfilingConditions = ProfilingConditions(),
        writer: ProfileWriter? = nil,
        scheduler: ProfilingScheduler? = nil,
        profilingInterval: TimeInterval = .infinity,
        isAppLaunchProfilingEnabled: Bool = false,
        queue: DispatchQueue? = nil,
        telemetryController: ProfilingTelemetryController = .init(),
        dateProvider: DateProvider = DateProviderMock(),
        monotonicClock: MonotonicClock = SystemMonotonicClock(),
        quotaChecker: ProfilingQuotaChecking = ProfilingQuotaCheckerMock()
    ) -> DatadogProfiler {
        let profilingSamplerProvider = profilingSamplerProvider(
            isContinuousProfiling: false,
            isAppLaunchProfilingEnabled: isAppLaunchProfilingEnabled
        )
        if isAppLaunchProfilingEnabled {
            // App-launch tests using this helper model an already sampled-in RUM session.
            profilingSamplerProvider.updateWith(deterministicSampler: DeterministicSampler(seed: 1, samplingRate: 100))
        }

        let targetCore = core ?? self.core!
        let writer = writer ?? ProfileWriter(featureScope: targetCore.scope(for: ProfilerFeature.self), telemetryController: telemetryController)
        return DatadogProfiler(
            core: targetCore,
            profilingSamplerProvider: profilingSamplerProvider,
            quotaChecker: quotaChecker,
            writer: writer,
            scheduler: scheduler ?? ProfilingScheduler(writer: writer, profilingInterval: profilingInterval),
            queue: queue ?? profilerQueue,
            telemetryController: telemetryController,
            profilingConditions: profilingConditions,
            profilingInterval: profilingInterval,
            dateProvider: dateProvider,
            monotonicClock: monotonicClock
        )
    }

    func profilingSamplerProvider(
        isContinuousProfiling: Bool,
        isAppLaunchProfilingEnabled: Bool = false
    ) -> ProfilingSamplerProvider {
        ProfilingSamplerProvider(
            continuousSampleRate: isContinuousProfiling ? .maxSampleRate : 0,
            appLaunchSampleRate: isAppLaunchProfilingEnabled && dd_profiler_was_started_at_launch() ? .maxSampleRate : 0
        )
    }

    func quotaChecker() -> ProfilingQuotaCheckerMock {
        let quotaChecker = ProfilingQuotaCheckerMock()
        quotaChecker.receiveHandler = { _ in
            .init(decision: .quotaOK, reason: .quotaOk)
        }
        return quotaChecker
    }

    func shareCurrentContext(with profiler: DatadogProfiler) {
        _ = profiler.receive(message: .context(core.context), from: core)
        flushQueue()
    }

    func lastProfilingSessionMetric(from telemetry: TelemetryMock) throws -> ProfilingSessionMetric.Attributes {
        let metricTelemetry = try XCTUnwrap(telemetry.messages.lastMetric(named: ProfilingSessionMetric.Constants.name))
        return try XCTUnwrap(metricTelemetry.attributes[ProfilingSessionMetric.Constants.sessionKey] as? ProfilingSessionMetric.Attributes)
    }

    func firstProfilingSessionMetric(from telemetry: TelemetryMock) throws -> ProfilingSessionMetric.Attributes {
        let metricTelemetry = try XCTUnwrap(telemetry.messages.firstMetric(named: ProfilingSessionMetric.Constants.name))
        return try XCTUnwrap(metricTelemetry.attributes[ProfilingSessionMetric.Constants.sessionKey] as? ProfilingSessionMetric.Attributes)
    }

    func allocationFailureMetrics(from telemetry: TelemetryMock) -> [ProfilingSessionMetric.Attributes] {
        telemetry.messages
            .compactMap {
                $0.asMetric?.attributes[ProfilingSessionMetric.Constants.sessionKey] as? ProfilingSessionMetric.Attributes
            }
            .filter {
                $0.errorMessage == ProfilingSessionMetric.Constants.allocationFailureErrorMessage
            }
    }

    func connectMessageReceiver(
        to profiler: DatadogProfiler,
        profilingSamplerProvider: ProfilingSamplerProvider,
        quotaChecker: ProfilingQuotaChecking? = nil
    ) {
        var receivers: [FeatureMessageReceiver] = [
            ProfilingContextMessageReceiver(profilingSamplerProvider: profilingSamplerProvider),
            profiler
        ]
        if let quotaChecker {
            receivers.append(quotaChecker)
        }

        let messageReceiver = CombinedFeatureMessageReceiver(receivers)
        core.messageReceiver = messageReceiver
        _ = messageReceiver.receive(message: .context(core.context), from: core)
        flushQueue()
    }

    func waitUntil(
        timeout: TimeInterval,
        pollInterval: TimeInterval = 0.01,
        file: StaticString = #filePath,
        line: UInt = #line,
        condition: () -> Bool
    ) {
        let deadline = Date().addingTimeInterval(timeout)

        while Date() < deadline {
            if condition() {
                return
            }

            Thread.sleep(forTimeInterval: pollInterval)
        }

        XCTFail("Condition was not met within \(timeout) seconds.", file: file, line: line)
    }
}
private final class EmptyProfileSnapshotProvider: ProfileSnapshotProvider {
    func captureSnapshot(scheduledFor time: DispatchTime, completion: @escaping @Sendable (ProfileSnapshot?) -> Void) {
        completion(nil)
    }
}

private final class CPUProfilerMonotonicClockMock: MonotonicClock {
    @ReadWriteLock
    var elapsedTime: TimeInterval = 0
}

#endif // !os(watchOS) && !os(macOS)
