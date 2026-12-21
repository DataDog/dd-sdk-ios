/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
import TestUtilities
import DatadogInternal
@testable import DatadogRUM

private class WatchdogThreadMock: AppHangsObservingThread {
    var started: Bool?
    weak var delegate: AppHangsObservingThreadDelegate?

    func start(with delegate: AppHangsObservingThreadDelegate) {
        started = true
        self.delegate = delegate
    }
    func stop() { started = false }
    func flush() {}
}

/// Returns the next view on each read, then keeps returning the last one.
/// `startHang(hang:)` reads the view once when the hang starts and once when it saves the hang, so two views
/// simulate an update that happens between these reads.
private class FatalErrorContextSequenceMock: FatalErrorContextNotifying {
    var sessionState: RUMSessionState?
    var views: [RUMViewEvent?]
    var globalAttributes: [String: Encodable] = [:]

    init(views: [RUMViewEvent?]) {
        self.views = views
    }

    var view: RUMViewEvent? {
        get { views.count > 1 ? views.removeFirst() : views.first ?? nil }
        set { views = [newValue] }
    }

    func sessionDidStop() {}
}

class AppHangsMonitorTests: XCTestCase {
    private let featureScope = FeatureScopeMock()
    private let watchdogThread = WatchdogThreadMock()
    private let fatalErrorContext = FatalErrorContextNotifier(messageBus: NOPFeatureScope())
    private let currentProcessID = UUID()
    private let dateProvider = DateProviderMock()
    private let uuidGenerator = RUMUUIDGeneratorMock()
    private var dd: DDMock<CoreLoggerMock>! // swiftlint:disable:this implicitly_unwrapped_optional
    private var monitor: AppHangsMonitor! // swiftlint:disable:this implicitly_unwrapped_optional

    override func setUp() {
        dd = DD.mockWith(logger: CoreLoggerMock())
        monitor = AppHangsMonitor(
            featureScope: featureScope,
            watchdogThread: watchdogThread,
            fatalErrorContext: fatalErrorContext,
            processID: currentProcessID,
            dateProvider: dateProvider,
            uuidGenerator: uuidGenerator,
            eventsMapper: .mockNoOp()
        )
    }

    override func tearDown() {
        monitor = nil
        dd.reset()
    }

    func testStartAndStop() throws {
        // Given
        XCTAssertNil(watchdogThread.started)

        // When, Then
        monitor.start()
        XCTAssertEqual(watchdogThread.started, true)

        // When, Then
        monitor.stop()
        XCTAssertEqual(watchdogThread.started, false)
    }

    // MARK: - Non-Fatal App Hangs Monitoring

    func testWhenAppHangEnds_itSendsAppHangCommand() throws {
        // Given
        let subscriber = RUMCommandSubscriberMock()
        monitor.nonFatalHangsHandler.publish(to: subscriber)
        monitor.start()
        defer { monitor.stop() }

        // When
        let hang: AppHang = .mockRandom()
        let duration: TimeInterval = .mockRandom(min: 1, max: 4)
        watchdogThread.delegate?.hangEnded(hang, duration: duration)

        // Then
        let command = try XCTUnwrap(subscriber.lastReceivedCommand as? RUMAddCurrentViewAppHangCommand)
        XCTAssertEqual(command.time, hang.startDate)
        XCTAssertEqual(command.hangDuration, duration)
        XCTAssertEqual(command.message, AppHangsMonitor.Constants.appHangErrorMessage)
        XCTAssertEqual(command.type, AppHangsMonitor.Constants.appHangErrorType)
        XCTAssertEqual(command.stack, hang.backtraceResult.stack)
        DDAssertReflectionEqual(command.threads, hang.backtraceResult.threads)
        DDAssertReflectionEqual(command.binaryImages, hang.backtraceResult.binaryImages)
        XCTAssertEqual(command.isStackTraceTruncated, hang.backtraceResult.wasTruncated)
    }

    func testDisabledAndNotAvailableStackMessagesAreDistinct() {
        // Each message is otherwise only asserted against its own constant, so copy-pasting them equal would keep
        // every test green while silently collapsing "Crash Reporting opted out" into "Crash Reporting never enabled".
        XCTAssertNotEqual(
            AppHangsMonitor.Constants.appHangStackDisabledErrorMessage,
            AppHangsMonitor.Constants.appHangStackNotAvailableErrorMessage
        )
    }

    func testWhenAppHangEndsWithBacktraceGenerationDisabled_itSendsAppHangCommandWithNoStackTrace() throws {
        // Given
        let subscriber = RUMCommandSubscriberMock()
        monitor.nonFatalHangsHandler.publish(to: subscriber)
        monitor.start()
        defer { monitor.stop() }

        // When
        let hang: AppHang = .mockWith(backtraceResult: .disabled)
        watchdogThread.delegate?.hangEnded(hang, duration: .mockRandom(min: 1, max: 4))

        // Then
        let command = try XCTUnwrap(subscriber.lastReceivedCommand as? RUMAddCurrentViewAppHangCommand)
        XCTAssertEqual(command.message, AppHangsMonitor.Constants.appHangErrorMessage)
        XCTAssertEqual(command.type, AppHangsMonitor.Constants.appHangErrorType)
        XCTAssertEqual(command.stack, AppHangsMonitor.Constants.appHangStackDisabledErrorMessage)
        XCTAssertNil(command.threads)
        XCTAssertNil(command.binaryImages)
        XCTAssertNil(command.isStackTraceTruncated)
    }

    // MARK: - Fatal App Hangs Monitoring

    func testGivenFatalErrorViewContextAvailable_whenAppHangStarts_itSavesPendingAppHangToDataStore() throws {
        // Given
        monitor.start()
        defer { monitor.stop() }
        fatalErrorContext.view = .mockRandom()

        // When
        let hang: AppHang = .mockRandom()
        watchdogThread.delegate?.hangStarted(hang)

        // Then
        XCTAssertNotNil(featureScope.dataStoreMock.value(forKey: RUMDataStore.Key.fatalAppHangKey.rawValue))
        XCTAssertEqual(dd.logger.debugMessages, ["No pending App Hang found"])
    }

    func testGivenFatalErrorViewContextNotAvailable_whenAppHangStarts_itLogsDebug() throws {
        // Given
        monitor.start()
        defer { monitor.stop() }
        fatalErrorContext.view = nil

        // When
        let hang: AppHang = .mockRandom()
        watchdogThread.delegate?.hangStarted(hang)

        // Then
        XCTAssertNil(featureScope.dataStoreMock.value(forKey: RUMDataStore.Key.fatalAppHangKey.rawValue))
        XCTAssertEqual(
            dd.logger.debugMessages,
            [
                "No pending App Hang found",
                "App Hang is being detected, but won't be considered fatal as there is no active RUM view"
            ]
        )
    }

    func testWhenAppHangGetsCancelled_itDeletesPendingAppHangInDataStore() throws {
        // Given
        monitor.start()
        defer { monitor.stop() }
        fatalErrorContext.view = .mockRandom()

        // When
        let hang: AppHang = .mockRandom()
        watchdogThread.delegate?.hangStarted(hang)
        watchdogThread.delegate?.hangCancelled(hang)

        // Then
        XCTAssertNil(featureScope.dataStoreMock.value(forKey: RUMDataStore.Key.fatalAppHangKey.rawValue))
        XCTAssertEqual(dd.logger.debugLog?.message, "No pending App Hang found")
    }

    func testWhenAppHangEnds_itDeletesPendingAppHangInDataStore() throws {
        // Given
        monitor.start()
        defer { monitor.stop() }
        fatalErrorContext.view = .mockRandom()

        // When
        let hang: AppHang = .mockRandom()
        let duration: TimeInterval = .mockAny()
        watchdogThread.delegate?.hangStarted(hang)
        watchdogThread.delegate?.hangEnded(hang, duration: duration)

        // Then
        XCTAssertNil(featureScope.dataStoreMock.value(forKey: RUMDataStore.Key.fatalAppHangKey.rawValue))
        XCTAssertEqual(dd.logger.debugMessages, ["No pending App Hang found"])
    }

    // MARK: - Fatal App Hangs - Testing Conditional Uploads

    func testGivenPendingHangStartedLessThan4HoursAgo_whenStartedInAnotherProcess_itSendsBothRUMErrorAndRUMViewEvent() throws {
        let currentDate: Date = .mockDecember15th2019At10AMUTC()
        let hangDate: Date = currentDate.secondsAgo(.random(in: 0...4.hours))
        let view: RUMViewEvent = .mockRandom()
        let hang: AppHang = .mockWith(startDate: hangDate)

        // Given
        featureScope.contextMock.trackingConsent = .granted
        monitor.start()
        fatalErrorContext.view = view
        watchdogThread.delegate?.hangStarted(hang)
        monitor.stop()

        // When
        featureScope.contextMock.trackingConsent = .mockRandom() // no matter of the consent in restarted session

        let monitor = AppHangsMonitor(
            featureScope: featureScope,
            watchdogThread: watchdogThread,
            fatalErrorContext: fatalErrorContext,
            processID: UUID(), // different process
            dateProvider: DateProviderMock(now: currentDate),
            uuidGenerator: RUMUUIDGeneratorMock(),
            eventsMapper: .mockNoOp()
        )
        monitor.start()
        defer { monitor.stop() }

        // Then
        XCTAssertEqual(
            dd.logger.debugMessages,
            [
                "No pending App Hang found", // from hanged process
                "Sending fatal App hang as RUM error with issuing RUM view update", // from next process
            ]
        )

        XCTAssertEqual(featureScope.eventsWritten.count, 2, "It must send both RUM error and RUM view")
        XCTAssertEqual(featureScope.eventsWritten(ofType: RUMErrorEvent.self).count, 1)
        XCTAssertEqual(featureScope.eventsWritten(ofType: RUMViewEvent.self).count, 1)
        XCTAssertNil(featureScope.dataStoreMock.value(forKey: RUMDataStore.Key.fatalAppHangKey.rawValue))
    }

    func testGivenPendingHangStartedMoreThan4HoursAgo_whenStartedInAnotherProcess_itSendsOnlyRUMError() throws {
        let currentDate: Date = .mockDecember15th2019At10AMUTC()
        let hangDate: Date = currentDate.secondsAgo(.random(in: 4.hours..<24.hours))
        let view: RUMViewEvent = .mockRandom()
        let hang: AppHang = .mockWith(startDate: hangDate)

        // Given
        featureScope.contextMock.trackingConsent = .granted
        monitor.start()
        fatalErrorContext.view = view
        watchdogThread.delegate?.hangStarted(hang)
        monitor.stop()

        // When
        featureScope.contextMock.trackingConsent = .mockRandom() // no matter of the consent in restarted session

        let monitor = AppHangsMonitor(
            featureScope: featureScope,
            watchdogThread: watchdogThread,
            fatalErrorContext: fatalErrorContext,
            processID: UUID(), // different process
            dateProvider: DateProviderMock(now: currentDate),
            uuidGenerator: RUMUUIDGeneratorMock(),
            eventsMapper: .mockNoOp()
        )
        monitor.start()
        defer { monitor.stop() }

        // Then
        XCTAssertEqual(
            dd.logger.debugMessages,
            [
                "No pending App Hang found", // from hanged process
                "Sending fatal App hang as RUM error without updating RUM view", // from next process
            ]
        )

        XCTAssertEqual(featureScope.eventsWritten.count, 1, "It must send only RUM error")
        XCTAssertEqual(featureScope.eventsWritten(ofType: RUMErrorEvent.self).count, 1)
        XCTAssertNil(featureScope.dataStoreMock.value(forKey: RUMDataStore.Key.fatalAppHangKey.rawValue))
    }

    func testGivenPendingHangStartedWithPendingOrNotGrantedConsent_whenStartedInAnotherProcess_itSendsNoEvent() throws {
        let consent: TrackingConsent = .mockRandom(otherThan: TrackingConsent.granted)
        let view: RUMViewEvent = .mockRandom()
        let hang: AppHang = .mockRandom()

        // Given
        featureScope.contextMock.trackingConsent = consent
        monitor.start()
        fatalErrorContext.view = view
        watchdogThread.delegate?.hangStarted(hang)
        monitor.stop()

        // When
        featureScope.contextMock.trackingConsent = .mockRandom() // no matter of the consent in restarted session

        let monitor = AppHangsMonitor(
            featureScope: featureScope,
            watchdogThread: watchdogThread,
            fatalErrorContext: fatalErrorContext,
            processID: UUID(), // different process
            dateProvider: DateProviderMock(),
            uuidGenerator: RUMUUIDGeneratorMock(),
            eventsMapper: .mockNoOp()
        )
        monitor.start()
        defer { monitor.stop() }

        // Then
        XCTAssertEqual(
            dd.logger.debugMessages,
            [
                "No pending App Hang found", // from hanged process
                "Skipped sending fatal App Hang as it was recorded with \(consent) consent", // from next process
            ]
        )

        XCTAssertEqual(featureScope.eventsWritten.count, 0, "It must send no event")
        XCTAssertNil(featureScope.dataStoreMock.value(forKey: RUMDataStore.Key.fatalAppHangKey.rawValue))
    }

    func testGivenPendingHangWithTooManyAttributes_whenStartedInAnotherProcess_itSanitizesRUMErrorContextBeforeWriting() throws {
        let numberOfAttributes = AttributesSanitizer.Constraints.maxNumberOfAttributes * 2
        let currentDate: Date = .mockDecember15th2019At10AMUTC()
        let hangDate: Date = currentDate.secondsAgo(.random(in: 0...4.hours))
        var view: RUMViewEvent = .mockRandom()
        view.context = RUMEventAttributes(
            contextInfo: Dictionary(uniqueKeysWithValues: (0..<numberOfAttributes).map { ("attribute-\($0)", String.mockAny() as Encodable) })
        )
        let hang: AppHang = .mockWith(startDate: hangDate)

        // Given
        featureScope.contextMock.trackingConsent = .granted
        monitor.start()
        fatalErrorContext.view = view
        watchdogThread.delegate?.hangStarted(hang)
        monitor.stop()

        // When
        let monitor = AppHangsMonitor(
            featureScope: featureScope,
            watchdogThread: watchdogThread,
            fatalErrorContext: fatalErrorContext,
            processID: UUID(), // different process
            dateProvider: DateProviderMock(now: currentDate),
            uuidGenerator: RUMUUIDGeneratorMock(),
            eventsMapper: .mockNoOp()
        )
        monitor.start()
        defer { monitor.stop() }

        // Then
        let sentRUMError = try XCTUnwrap(featureScope.eventsWritten(ofType: RUMErrorEvent.self).first)
        let contextInfoCount = sentRUMError.context?.contextInfo.count ?? 0
        XCTAssertEqual(contextInfoCount, AttributesSanitizer.Constraints.maxNumberOfAttributes)
    }

    func testGivenPendingHangWithTooManyAttributes_whenStartedInAnotherProcess_itSanitizesRUMViewContextBeforeWriting() throws {
        let numberOfAttributes = AttributesSanitizer.Constraints.maxNumberOfAttributes * 2
        let currentDate: Date = .mockDecember15th2019At10AMUTC()
        let hangDate: Date = currentDate.secondsAgo(.random(in: 0...4.hours))
        var view: RUMViewEvent = .mockRandom()
        view.context = RUMEventAttributes(
            contextInfo: Dictionary(uniqueKeysWithValues: (0..<numberOfAttributes).map { ("attribute-\($0)", String.mockAny() as Encodable) })
        )
        let hang: AppHang = .mockWith(startDate: hangDate)

        // Given
        featureScope.contextMock.trackingConsent = .granted
        monitor.start()
        fatalErrorContext.view = view
        watchdogThread.delegate?.hangStarted(hang)
        monitor.stop()

        // When
        let monitor = AppHangsMonitor(
            featureScope: featureScope,
            watchdogThread: watchdogThread,
            fatalErrorContext: fatalErrorContext,
            processID: UUID(), // different process
            dateProvider: DateProviderMock(now: currentDate),
            uuidGenerator: RUMUUIDGeneratorMock(),
            eventsMapper: .mockNoOp()
        )
        monitor.start()
        defer { monitor.stop() }

        // Then
        let sentRUMView = try XCTUnwrap(featureScope.eventsWritten(ofType: RUMViewEvent.self).first)
        let contextInfoCount = sentRUMView.context?.contextInfo.count ?? 0
        XCTAssertEqual(contextInfoCount, AttributesSanitizer.Constraints.maxNumberOfAttributes)
    }

    // MARK: - Fatal App Hangs - Testing Uploaded Data

    func testWhenSendingRUMViewEvent_itIsLinkedToPreviousRUMSessionAndIncludesErrorInformation() throws {
        let currentDate: Date = .mockDecember15th2019At10AMUTC()
        let hangDate: Date = currentDate.secondsAgo(.random(in: 0...4.hours))
        let serverTimeOffset: TimeInterval = .mockRandom()
        // `viewIsActive: true` and `crashCount: nil` are seeded explicitly so the diff is
        // deterministic AND robust against changes to mockRandomWith's defaults.
        let lastView: RUMViewEvent = .mockRandomWith(viewIsActive: true, crashCount: nil)
        let hang: AppHang = .mockWith(startDate: hangDate)

        // Given
        featureScope.contextMock.trackingConsent = .granted
        featureScope.contextMock.serverTimeOffset = serverTimeOffset
        monitor.start()
        fatalErrorContext.view = lastView
        watchdogThread.delegate?.hangStarted(hang)
        monitor.stop()

        // When
        featureScope.contextMock.trackingConsent = .mockRandom() // no matter of the consent in restarted session

        let monitor = AppHangsMonitor(
            featureScope: featureScope,
            watchdogThread: watchdogThread,
            fatalErrorContext: fatalErrorContext,
            processID: UUID(), // different process
            dateProvider: DateProviderMock(now: currentDate),
            uuidGenerator: RUMUUIDGeneratorMock(),
            eventsMapper: .mockNoOp()
        )
        monitor.start()
        defer { monitor.stop() }

        // Then
        let viewEvent = try XCTUnwrap(featureScope.eventsWritten(ofType: RUMViewEvent.self).first)

        // Assert exactly which fields the recovery code mutates — catches PII leak regressions
        // by ensuring no other fields are silently added or modified during recovery.
        DDAssertJSONDiff(lastView, viewEvent) { diffs in
            diffs.assertExact(
                different: [
                    "_dd.document_version",
                    "date",
                    "ddtags",
                    "view.error.count",
                    "view.is_active"
                ],
                added: ["view.crash.count"]
            )
        }

        XCTAssertEqual(viewEvent.application.id, lastView.application.id)
        XCTAssertEqual(viewEvent.session.id, lastView.session.id)
        XCTAssertEqual(viewEvent.view.id, lastView.view.id)
        XCTAssertEqual(viewEvent.dd.documentVersion, lastView.dd.documentVersion + 1, "It must increment document version")
        XCTAssertEqual(viewEvent.view.error.count, lastView.view.error.count + 1, "It must count the hang error")
        XCTAssertEqual(viewEvent.view.crash?.count, 1, "It must count crash")
        XCTAssertEqual(viewEvent.view.isActive, false, "The view must be marked as inactive.")

        XCTAssertEqual(viewEvent.service, lastView.service)
        XCTAssertEqual(viewEvent.version, lastView.version)
        XCTAssertEqual(viewEvent.buildVersion, lastView.buildVersion)
        XCTAssertEqual(viewEvent.view.name, lastView.view.name)
        XCTAssertEqual(viewEvent.view.url, lastView.view.url)
        XCTAssertEqual(viewEvent.view.resource.count, lastView.view.resource.count)
        XCTAssertEqual(viewEvent.view.action.count, lastView.view.action.count)
        XCTAssertEqual(
            viewEvent.date,
            hangDate.addingTimeInterval(serverTimeOffset).timeIntervalSince1970.dd.toInt64Milliseconds - 1,
            "It must be issued at hang date corrected by recorded offset and shifted back by 1ms"
        )
        XCTAssertEqual(viewEvent.dd.session?.plan, .plan1, "All RUM events should use RUM Lite plan")
        DDAssertReflectionEqual(viewEvent.device, lastView.device)
        DDAssertReflectionEqual(viewEvent.os, lastView.os)
        DDAssertJSONEqual(viewEvent.connectivity, lastView.connectivity)
        DDAssertJSONEqual(viewEvent.usr, lastView.usr)
    }

    func testWhenSendingRUMErrorEvent_itIsLinkedToPreviousRUMSessionAndIncludesErrorInformation() throws {
        let currentDate: Date = .mockDecember15th2019At10AMUTC()
        let hangDate: Date = currentDate.secondsAgo(.random(in: 0...4.hours))
        let serverTimeOffset: TimeInterval = .mockRandom()
        let lastView: RUMViewEvent = .mockRandom()
        let hangBacktrace: BacktraceReport = .mockWith(
            stack: """
            0: stack-trace line 0
            1: stack-trace line 1
            2: stack-trace line 2
            """,
            threads: [
                .init(name: "Thread 0", stack: "thread 0 stack", crashed: true, state: nil),
                .init(name: "Thread 1", stack: "thread 1 stack", crashed: false, state: nil),
                .init(name: "Thread 2", stack: "thread 2 stack", crashed: false, state: nil),
            ],
            binaryImages: [
                .init(libraryName: "library1", uuid: "uuid1", architecture: "arch", isSystemLibrary: true, loadAddress: "0xLoad1", maxAddress: "0xMax1"),
                .init(libraryName: "library2", uuid: "uuid2", architecture: "arch", isSystemLibrary: true, loadAddress: "0xLoad2", maxAddress: "0xMax2"),
                .init(libraryName: "library3", uuid: "uuid3", architecture: "arch", isSystemLibrary: false, loadAddress: "0xLoad3", maxAddress: "0xMax3"),
            ],
            wasTruncated: .random()
        )
        let hang: AppHang = .mockWith(startDate: hangDate, backtraceResult: .succeeded(hangBacktrace))

        // Given
        featureScope.contextMock.trackingConsent = .granted
        featureScope.contextMock.serverTimeOffset = serverTimeOffset
        monitor.start()
        fatalErrorContext.view = lastView
        watchdogThread.delegate?.hangStarted(hang)
        monitor.stop()

        // When
        featureScope.contextMock.trackingConsent = .mockRandom() // no matter of the consent in restarted session

        let monitor = AppHangsMonitor(
            featureScope: featureScope,
            watchdogThread: watchdogThread,
            fatalErrorContext: fatalErrorContext,
            processID: UUID(), // different process
            dateProvider: DateProviderMock(now: currentDate),
            uuidGenerator: RUMUUIDGeneratorMock(),
            eventsMapper: .mockNoOp()
        )
        monitor.start()
        defer { monitor.stop() }

        // Then
        let errorEvent = try XCTUnwrap(featureScope.eventsWritten(ofType: RUMErrorEvent.self).first)
        XCTAssertEqual(errorEvent.application.id, lastView.application.id)
        XCTAssertEqual(errorEvent.session.id, lastView.session.id)
        XCTAssertEqual(errorEvent.view.id, lastView.view.id)
        DDTAssertValidRUMUUID(errorEvent.error.id)
        XCTAssertEqual(errorEvent.error.category, .appHang)
        XCTAssertEqual(errorEvent.error.isCrash, true, "Fatal hang must be marked as crash")
        XCTAssertEqual(errorEvent.view.name, lastView.view.name, "It must include view attributes")
        XCTAssertEqual(errorEvent.view.referrer, lastView.view.referrer, "It must include view attributes")
        XCTAssertEqual(errorEvent.view.url, lastView.view.url, "It must include view attributes")
        DDAssertJSONEqual(
            AnyEncodable(errorEvent.context?.contextInfo),
            AnyEncodable(lastView.context?.contextInfo),
            "It must include the user context from the last view"
        )
        XCTAssertEqual(
            errorEvent.date,
            hangDate.addingTimeInterval(serverTimeOffset).timeIntervalSince1970.dd.toInt64Milliseconds,
            "It must include error date corrected by recorded server time offset"
        )
        XCTAssertEqual(errorEvent.error.type, AppHangsMonitor.Constants.appHangErrorType)
        XCTAssertEqual(errorEvent.error.message, AppHangsMonitor.Constants.appHangErrorMessage)
        XCTAssertEqual(
            errorEvent.error.stack,
            """
            0: stack-trace line 0
            1: stack-trace line 1
            2: stack-trace line 2
            """
        )
        XCTAssertEqual(errorEvent.dd.session?.plan, .plan1, "All RUM events should use RUM Lite plan")
        DDAssertJSONEqual(errorEvent.error.threads, hangBacktrace.threads.toRUMDataFormat)
        DDAssertJSONEqual(errorEvent.error.binaryImages, hangBacktrace.binaryImages.toRUMDataFormat)
        XCTAssertEqual(errorEvent.error.wasTruncated, hangBacktrace.wasTruncated)
    }

    func testWhenSendingRUMErrorEvent_itIncludesTimeSinceAppLaunch() throws {
        let appLaunchDate: Date = .mockDecember15th2019At10AMUTC()
        let hangTimeSinceAppStart: TimeInterval = .mockRandom(min: 1, max: 10)
        let hang: AppHang = .mockWith(startDate: appLaunchDate.addingTimeInterval(hangTimeSinceAppStart))

        // Given (track hang in previous app session)
        featureScope.contextMock.trackingConsent = .granted
        featureScope.contextMock.launchInfo = .mockWith(processLaunchDate: appLaunchDate)
        featureScope.contextMock.serverTimeOffset = 0
        monitor.start()
        fatalErrorContext.view = .mockRandom()
        watchdogThread.delegate?.hangStarted(hang)
        monitor.stop()

        // When (app is restarted)
        let appRestartDate = appLaunchDate.addingTimeInterval(.mockRandom(min: 10, max: 100))
        featureScope.contextMock.launchInfo = .mockWith(processLaunchDate: appRestartDate)
        featureScope.contextMock.serverTimeOffset = .mockRandom(min: 0, max: 100)
        let monitor = AppHangsMonitor(
            featureScope: featureScope,
            watchdogThread: watchdogThread,
            fatalErrorContext: fatalErrorContext,
            processID: UUID(), // different process
            dateProvider: DateProviderMock(now: appRestartDate),
            uuidGenerator: RUMUUIDGeneratorMock(),
            eventsMapper: .mockNoOp()
        )
        monitor.start()
        defer { monitor.stop() }

        // Then
        let errorEvent = try XCTUnwrap(featureScope.eventsWritten(ofType: RUMErrorEvent.self).first)
        XCTAssertEqual(errorEvent.error.category, .appHang)
        XCTAssertEqual(errorEvent.error.timeSinceAppStart, hangTimeSinceAppStart.dd.toInt64Milliseconds)
    }

    // MARK: - Fatal App Hangs - Testing View Updates During the Hang

    func testWhenActiveViewIsUpdatedDuringPendingHang_itReportsFatalHangWithTheLatestView() throws {
        let currentDate: Date = .mockDecember15th2019At10AMUTC()
        let viewID: String = .mockRandom()
        let viewAtHangStart: RUMViewEvent = .mockRandomWith(viewID: viewID, documentVersion: 3)
        let viewDuringHang: RUMViewEvent = .mockRandomWith(viewID: viewID, documentVersion: 7)

        // Given
        featureScope.contextMock.trackingConsent = .granted
        monitor.start()
        fatalErrorContext.view = viewAtHangStart
        watchdogThread.delegate?.hangStarted(.mockWith(startDate: currentDate.secondsAgo(1)))

        // When
        XCTAssertFalse(monitor.receive(message: .payload(RUMViewEventPayload(viewDuringHang)), from: NOPDatadogCore()), "It must not block the message propagation")
        monitor.stop()
        let nextMonitor = startMonitorInAnotherProcess(now: currentDate)
        defer { nextMonitor.stop() }

        // Then
        let viewEvent = try XCTUnwrap(featureScope.eventsWritten(ofType: RUMViewEvent.self).first)
        XCTAssertEqual(viewEvent.dd.documentVersion, 8, "It must update the view from the last version sent during the hang")
        let errorEvent = try XCTUnwrap(featureScope.eventsWritten(ofType: RUMErrorEvent.self).first)
        XCTAssertEqual(errorEvent.view.url, viewDuringHang.view.url)
    }

    func testWhenOlderUpdateOrOtherViewIsReceivedDuringPendingHang_itKeepsThePendingView() throws {
        let currentDate: Date = .mockDecember15th2019At10AMUTC()
        let viewID: String = .mockRandom()
        let viewAtHangStart: RUMViewEvent = .mockRandomWith(viewID: viewID, documentVersion: 7)

        // Given
        featureScope.contextMock.trackingConsent = .granted
        monitor.start()
        fatalErrorContext.view = viewAtHangStart
        watchdogThread.delegate?.hangStarted(.mockWith(startDate: currentDate.secondsAgo(1)))

        // When
        _ = monitor.receive(message: .payload(RUMViewEventPayload(RUMViewEvent.mockRandomWith(viewID: viewID, documentVersion: 7))), from: NOPDatadogCore())
        _ = monitor.receive(message: .payload(RUMViewEventPayload(RUMViewEvent.mockRandomWith(viewID: viewID, documentVersion: 3))), from: NOPDatadogCore())
        _ = monitor.receive(message: .payload(RUMViewEventPayload(RUMViewEvent.mockRandomWith(viewID: .mockRandom(), documentVersion: 9))), from: NOPDatadogCore())
        monitor.stop()
        let nextMonitor = startMonitorInAnotherProcess(now: currentDate)
        defer { nextMonitor.stop() }

        // Then
        let viewEvent = try XCTUnwrap(featureScope.eventsWritten(ofType: RUMViewEvent.self).first)
        XCTAssertEqual(viewEvent.view.id, viewID)
        XCTAssertEqual(viewEvent.dd.documentVersion, 8)
        XCTAssertEqual(viewEvent.view.url, viewAtHangStart.view.url)
    }

    func testWhenActiveViewIsUpdatedBeforePendingHangIsSaved_itSavesTheLatestView() throws {
        let currentDate: Date = .mockDecember15th2019At10AMUTC()
        let viewID: String = .mockRandom()
        let viewAtHangStart: RUMViewEvent = .mockRandomWith(viewID: viewID, documentVersion: 3)
        let viewBeforeSave: RUMViewEvent = .mockRandomWith(viewID: viewID, documentVersion: 5)
        let fatalErrorContext = FatalErrorContextSequenceMock(views: [viewAtHangStart, viewBeforeSave])

        // Given
        featureScope.contextMock.trackingConsent = .granted
        let monitor = AppHangsMonitor(
            featureScope: featureScope,
            watchdogThread: watchdogThread,
            fatalErrorContext: fatalErrorContext,
            processID: currentProcessID,
            dateProvider: dateProvider,
            uuidGenerator: uuidGenerator,
            eventsMapper: .mockNoOp()
        )
        monitor.start()

        // When
        watchdogThread.delegate?.hangStarted(.mockWith(startDate: currentDate.secondsAgo(1)))
        monitor.stop()
        let nextMonitor = startMonitorInAnotherProcess(now: currentDate)
        defer { nextMonitor.stop() }

        // Then
        let viewEvent = try XCTUnwrap(featureScope.eventsWritten(ofType: RUMViewEvent.self).first)
        XCTAssertEqual(viewEvent.dd.documentVersion, 6)
    }

    func testWhenActiveViewIsUpdatedWithNoPendingHang_itSavesNoHang() throws {
        // Given
        monitor.start()
        defer { monitor.stop() }
        let view: RUMViewEvent = .mockRandomWith(documentVersion: 3)
        fatalErrorContext.view = view

        // When
        _ = monitor.receive(message: .payload(RUMViewEventPayload(RUMViewEvent.mockRandomWith(viewID: view.view.id, documentVersion: 4))), from: NOPDatadogCore())
        XCTAssertNil(featureScope.dataStoreMock.value(forKey: RUMDataStore.Key.fatalAppHangKey.rawValue))

        // When
        let hang: AppHang = .mockRandom()
        watchdogThread.delegate?.hangStarted(hang)
        watchdogThread.delegate?.hangEnded(hang, duration: .mockAny())
        _ = monitor.receive(message: .payload(RUMViewEventPayload(RUMViewEvent.mockRandomWith(viewID: view.view.id, documentVersion: 5))), from: NOPDatadogCore())

        // Then
        XCTAssertNil(featureScope.dataStoreMock.value(forKey: RUMDataStore.Key.fatalAppHangKey.rawValue))
        XCTAssertNil(featureScope.dataStoreMock.value(forKey: RUMDataStore.Key.fatalAppHangViewKey.rawValue))
    }

    func testWhenActiveViewIsUpdatedAfterHangIsCancelled_itSavesNoHang() throws {
        // Given
        monitor.start()
        defer { monitor.stop() }
        let view: RUMViewEvent = .mockRandomWith(documentVersion: 3)
        fatalErrorContext.view = view
        let hang: AppHang = .mockRandom()
        watchdogThread.delegate?.hangStarted(hang)
        _ = monitor.receive(message: .payload(RUMViewEventPayload(RUMViewEvent.mockRandomWith(viewID: view.view.id, documentVersion: 4))), from: NOPDatadogCore())

        // When
        watchdogThread.delegate?.hangCancelled(hang)
        _ = monitor.receive(message: .payload(RUMViewEventPayload(RUMViewEvent.mockRandomWith(viewID: view.view.id, documentVersion: 5))), from: NOPDatadogCore())

        // Then
        XCTAssertNil(featureScope.dataStoreMock.value(forKey: RUMDataStore.Key.fatalAppHangKey.rawValue))
        XCTAssertNil(featureScope.dataStoreMock.value(forKey: RUMDataStore.Key.fatalAppHangViewKey.rawValue))
    }

    func testWhenConsentIsRevokedDuringPendingHang_itKeepsTheViewRecordedWithGrantedConsent() throws {
        let currentDate: Date = .mockDecember15th2019At10AMUTC()
        let viewID: String = .mockRandom()

        // Given
        featureScope.contextMock.trackingConsent = .granted
        monitor.start()
        fatalErrorContext.view = .mockRandomWith(viewID: viewID, documentVersion: 3)
        watchdogThread.delegate?.hangStarted(.mockWith(startDate: currentDate.secondsAgo(1)))

        // When
        featureScope.contextMock.trackingConsent = .mockRandom(otherThan: .granted)
        _ = monitor.receive(message: .payload(RUMViewEventPayload(RUMViewEvent.mockRandomWith(viewID: viewID, documentVersion: 7))), from: NOPDatadogCore())
        monitor.stop()
        let nextMonitor = startMonitorInAnotherProcess(now: currentDate)
        defer { nextMonitor.stop() }

        // Then
        let viewEvent = try XCTUnwrap(featureScope.eventsWritten(ofType: RUMViewEvent.self).first)
        XCTAssertEqual(viewEvent.dd.documentVersion, 4)
    }

    // MARK: - Fatal App Hangs - Testing Event Mappers

    func testWhenSendingFatalHang_itAppliesErrorEventMapperButNotViewEventMapperAgain() throws {
        let currentDate: Date = .mockDecember15th2019At10AMUTC()

        // Given
        featureScope.contextMock.trackingConsent = .granted
        monitor.start()
        fatalErrorContext.view = .mockRandom()
        watchdogThread.delegate?.hangStarted(.mockWith(startDate: currentDate.secondsAgo(1)))
        monitor.stop()

        // When
        let nextMonitor = startMonitorInAnotherProcess(
            now: currentDate,
            eventsMapper: .mockWith(
                viewEventMapper: { view in
                    var view = view
                    view.context = RUMEventAttributes(contextInfo: ["mapped": "view"])
                    return view
                },
                errorEventMapper: { error in
                    var error = error
                    error.context = RUMEventAttributes(contextInfo: ["mapped": "error"])
                    return error
                }
            )
        )
        defer { nextMonitor.stop() }

        // Then
        let errorEvent = try XCTUnwrap(featureScope.eventsWritten(ofType: RUMErrorEvent.self).first)
        XCTAssertEqual(errorEvent.context?.contextInfo["mapped"] as? String, "error")
        let viewEvent = try XCTUnwrap(featureScope.eventsWritten(ofType: RUMViewEvent.self).first)
        XCTAssertNil(viewEvent.context?.contextInfo["mapped"], "The saved view was already mapped when it was built")
    }

    func testGivenPendingHangStartedMoreThan4HoursAgo_whenSendingFatalHang_itAppliesErrorEventMapper() throws {
        let currentDate: Date = .mockDecember15th2019At10AMUTC()

        // Given
        featureScope.contextMock.trackingConsent = .granted
        monitor.start()
        fatalErrorContext.view = .mockRandom()
        watchdogThread.delegate?.hangStarted(.mockWith(startDate: currentDate.secondsAgo(.random(in: 4.hours..<24.hours))))
        monitor.stop()

        // When
        let nextMonitor = startMonitorInAnotherProcess(
            now: currentDate,
            eventsMapper: .mockWith(
                errorEventMapper: { error in
                    var error = error
                    error.context = RUMEventAttributes(contextInfo: ["mapped": "error"])
                    return error
                }
            )
        )
        defer { nextMonitor.stop() }

        // Then
        let errorEvent = try XCTUnwrap(featureScope.eventsWritten(ofType: RUMErrorEvent.self).first)
        XCTAssertEqual(errorEvent.context?.contextInfo["mapped"] as? String, "error")
        XCTAssertEqual(featureScope.eventsWritten(ofType: RUMViewEvent.self).count, 0)
    }

    func testWhenErrorEventMapperDropsFatalHang_itSendsTheUnmodifiedError() throws {
        let currentDate: Date = .mockDecember15th2019At10AMUTC()

        // Given
        featureScope.contextMock.trackingConsent = .granted
        monitor.start()
        fatalErrorContext.view = .mockRandom()
        watchdogThread.delegate?.hangStarted(.mockWith(startDate: currentDate.secondsAgo(1)))
        monitor.stop()

        // When
        let nextMonitor = startMonitorInAnotherProcess(now: currentDate, eventsMapper: .mockWith(errorEventMapper: { _ in nil }))
        defer { nextMonitor.stop() }

        // Then
        let errorEvent = try XCTUnwrap(featureScope.eventsWritten(ofType: RUMErrorEvent.self).first)
        XCTAssertEqual(errorEvent.error.type, AppHangsMonitor.Constants.appHangErrorType)
        XCTAssertEqual(featureScope.eventsWritten(ofType: RUMViewEvent.self).count, 1)
        XCTAssertEqual(
            dd.logger.warnLog?.message,
            "errorEventMapper returned 'nil' for a fatal App Hang. Discarding fatal App Hangs is not supported. The unmodified event will be sent."
        )
    }

    /// Starts a monitor in another process, which reports the fatal App Hang saved by the previous process.
    private func startMonitorInAnotherProcess(now: Date, eventsMapper: RUMEventsMapper = .mockNoOp()) -> AppHangsMonitor {
        let monitor = AppHangsMonitor(
            featureScope: featureScope,
            watchdogThread: watchdogThread,
            fatalErrorContext: fatalErrorContext,
            processID: UUID(), // different process
            dateProvider: DateProviderMock(now: now),
            uuidGenerator: RUMUUIDGeneratorMock(),
            eventsMapper: eventsMapper
        )
        monitor.start()
        return monitor
    }
}
