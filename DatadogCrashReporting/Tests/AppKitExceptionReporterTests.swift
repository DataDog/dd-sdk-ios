/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

#if os(macOS)
import XCTest
import AppKit
import TestUtilities
import DatadogInternal

@testable import DatadogCrashReporting

@MainActor
class AppKitExceptionReporterTests: XCTestCase {
    private let exception = NSException(
        name: .invalidArgumentException,
        reason: "-[NSView foo]: unrecognized selector sent to instance",
        userInfo: nil
    )

    private let backtrace = BacktraceReport(
        stack: "0   MyApp 0x0000000100001234 0x0000000100000000 + 4660",
        threads: [],
        binaryImages: [
            BinaryImage(
                libraryName: "MyApp",
                uuid: "6A4A2F0C-1F0A-4D4B-9E58-0D4D2C2C2C2C",
                architecture: "arm64",
                isSystemLibrary: false,
                loadAddress: "0x0000000100000000",
                maxAddress: "0x0000000100010000"
            )
        ],
        wasTruncated: false
    )

    /// Keeps AppKit's own `reportException:` from running, as it stops the test process when the
    /// `NSApplicationCrashOnExceptions` user default is set, for example globally on a developer machine.
    private var appKitReportException: ReportExceptionSink?

    override func setUpWithError() throws {
        try super.setUpWithError()
        UncaughtExceptionMarker.prepareApplication()
        let appKitReportException = ReportExceptionSink(
            method: try dd_class_getInstanceMethod(NSApplication.self, #selector(NSApplication.reportException(_:)))
        )
        appKitReportException.swizzle()
        self.appKitReportException = appKitReportException
    }

    override func tearDown() {
        appKitReportException?.unswizzle()
        appKitReportException = nil
        super.tearDown()
    }

    // MARK: - Non-fatal exceptions

    func testWhenAppKitKeepsTheAppRunning_itSendsTheExceptionAsANonFatalRUMError() throws {
        // Given
        let receiver = FeatureMessageReceiverMock()
        let core = PassthroughCoreMock(messageReceiver: receiver)
        let now = Date()
        let handler = AppKitExceptionHandler(
            core: core,
            backtrace: { _ in self.backtrace },
            crashOnExceptions: CrashOnExceptionsSetting(read: { false }),
            uncaughtExceptionHandler: { { _ in XCTFail("The app keeps running, so the exception is not a crash") } },
            dateProvider: DateProviderMock(now: now)
        )

        // When
        handler.handle(exception: exception)

        // Then
        let error = try XCTUnwrap(receiver.messages.lastPayload as? RUMErrorMessage)
        XCTAssertEqual(error.time, now)
        XCTAssertEqual(error.message, "-[NSView foo]: unrecognized selector sent to instance")
        XCTAssertEqual(error.type, "NSInvalidArgumentException")
        XCTAssertEqual(error.source, "source")
        XCTAssertEqual(error.stack, backtrace.stack)
        XCTAssertEqual(error.binaryImages, backtrace.binaryImages)
        XCTAssertTrue(error.attributes.isEmpty)
    }

    func testGivenExceptionWithoutReason_itUsesTheExceptionNameAsTheErrorMessage() throws {
        // Given
        let receiver = FeatureMessageReceiverMock()
        let core = PassthroughCoreMock(messageReceiver: receiver)
        let handler = AppKitExceptionHandler(
            core: core,
            backtrace: { _ in nil },
            crashOnExceptions: CrashOnExceptionsSetting(read: { false })
        )

        // When
        handler.handle(exception: NSException(name: .genericException, reason: nil, userInfo: nil))

        // Then
        let error = try XCTUnwrap(receiver.messages.lastPayload as? RUMErrorMessage)
        XCTAssertEqual(error.message, "NSGenericException")
        XCTAssertEqual(error.type, "NSGenericException")
    }

    func testGivenNoBacktrace_itSendsTheErrorWithoutStack() throws {
        // Given
        let receiver = FeatureMessageReceiverMock()
        let core = PassthroughCoreMock(messageReceiver: receiver)
        let handler = AppKitExceptionHandler(
            core: core,
            backtrace: { _ in nil },
            crashOnExceptions: CrashOnExceptionsSetting(read: { false })
        )

        // When
        handler.handle(exception: exception)

        // Then
        let error = try XCTUnwrap(receiver.messages.lastPayload as? RUMErrorMessage)
        XCTAssertNil(error.stack)
        XCTAssertNil(error.binaryImages)
    }

    // MARK: - Crash on exceptions

    func testWhenAppKitStopsTheApp_itPassesTheExceptionToTheUncaughtExceptionHandler() {
        // Given
        let receiver = FeatureMessageReceiverMock()
        var uncaughtExceptions: [NSException] = []
        let handler = AppKitExceptionHandler(
            core: PassthroughCoreMock(messageReceiver: receiver),
            backtrace: { _ in self.backtrace },
            crashOnExceptions: CrashOnExceptionsSetting(read: { true }),
            uncaughtExceptionHandler: { { uncaughtExceptions.append($0) } }
        )

        // When
        handler.handle(exception: exception)

        // Then
        XCTAssertEqual(uncaughtExceptions, [exception])
        XCTAssertFalse(
            receiver.messages.contains { $0.lastPayload is RUMErrorMessage },
            "The crash report describes the exception, so a RUM error would report it twice"
        )
    }

    func testWhenAppKitStopsTheApp_itMarksTheExceptionBeforePassingItToTheUncaughtExceptionHandler() {
        // Given
        let exception = NSException(name: .genericException, reason: nil, userInfo: nil)
        var wasMarked: Bool?
        var handler: AppKitExceptionHandler?
        let core = PassthroughCoreMock()
        handler = AppKitExceptionHandler(
            core: core,
            backtrace: { _ in nil },
            crashOnExceptions: CrashOnExceptionsSetting(read: { true }),
            uncaughtExceptionHandler: {
                { exception in
                    wasMarked = exception.isUncaught
                    handler?.handle(exception: exception)
                }
            }
        )

        // When
        handler?.handle(exception: exception)

        // Then
        XCTAssertEqual(wasMarked, true, "The exception must be marked, or AppKit's handler would loop back into this one")
    }

    func testItReadsTheCrashOnExceptionsUserDefaultOnlyOnce() {
        // Given
        let receiver = FeatureMessageReceiverMock()
        let core = PassthroughCoreMock(messageReceiver: receiver)
        var isCrashOnExceptionsEnabled = false
        var uncaughtExceptions: [NSException] = []
        let handler = AppKitExceptionHandler(
            core: core,
            backtrace: { _ in nil },
            crashOnExceptions: CrashOnExceptionsSetting(read: { isCrashOnExceptionsEnabled }),
            uncaughtExceptionHandler: { { uncaughtExceptions.append($0) } }
        )

        // When
        handler.handle(exception: exception)
        isCrashOnExceptionsEnabled = true
        handler.handle(exception: NSException(name: .genericException, reason: nil, userInfo: nil))

        // Then
        XCTAssertTrue(uncaughtExceptions.isEmpty, "AppKit ignores changes after its first exception, so the SDK must too")
        XCTAssertEqual(receiver.messages.filter { $0.lastPayload is RUMErrorMessage }.count, 2)
    }

    func testGivenExceptionPassedToTheUncaughtExceptionHandlers_itIgnoresIt() {
        // Given
        let receiver = FeatureMessageReceiverMock()
        let core = PassthroughCoreMock(messageReceiver: receiver)
        var uncaughtExceptions: [NSException] = []
        let exception = NSException(name: .genericException, reason: nil, userInfo: nil)
        exception.isUncaught = true

        // When
        for isCrashOnExceptionsEnabled in [false, true] {
            let handler = AppKitExceptionHandler(
                core: core,
                backtrace: { _ in self.backtrace },
                crashOnExceptions: CrashOnExceptionsSetting(read: { isCrashOnExceptionsEnabled }),
                uncaughtExceptionHandler: { { uncaughtExceptions.append($0) } }
            )
            handler.handle(exception: exception)
        }

        // Then
        XCTAssertTrue(uncaughtExceptions.isEmpty)
        XCTAssertFalse(
            receiver.messages.contains { $0.lastPayload is RUMErrorMessage },
            "An exception that nothing caught is reported by the crash reporter, so a RUM error would report it twice"
        )
    }

    func testWhenInstalledTwice_itPutsTheUncaughtExceptionMarkerInFrontOfTheUncaughtExceptionHandlersOnce() throws {
        // Given
        let core = PassthroughCoreMock()
        let first = try AppKitExceptionReporter(handler: AppKitExceptionHandler(core: core, backtrace: { _ in nil }))
        let second = try AppKitExceptionReporter(handler: AppKitExceptionHandler(core: core, backtrace: { _ in nil }))
        defer {
            first.uninstall()
            second.uninstall()
        }
        let marker = unsafeBitCast(UncaughtExceptionMarker.handler, to: UnsafeRawPointer.self)

        // When
        first.install()
        let nextHandler = unsafeBitCast(UncaughtExceptionMarker.nextHandler, to: UnsafeRawPointer?.self)
        second.install()

        // Then
        XCTAssertNotEqual(nextHandler, marker)
        XCTAssertEqual(
            unsafeBitCast(UncaughtExceptionMarker.nextHandler, to: UnsafeRawPointer?.self),
            nextHandler,
            "Enabling Crash Reporting again must not make the marker forward to itself"
        )
    }

    func testWhenInstalled_itHandlesTheExceptionsReportedToNSApplication() throws {
        // Given
        let receiver = FeatureMessageReceiverMock()
        let core = PassthroughCoreMock(messageReceiver: receiver)
        let reporter = try AppKitExceptionReporter(
            handler: AppKitExceptionHandler(core: core, backtrace: { _ in nil }, crashOnExceptions: CrashOnExceptionsSetting(read: { false }))
        )

        // When
        reporter.install()
        NSApplication.shared.reportException(exception)
        reporter.uninstall()
        NSApplication.shared.reportException(exception)

        // Then
        let errors = receiver.messages.compactMap { $0.lastPayload as? RUMErrorMessage }
        XCTAssertEqual(errors.count, 1, "Only the exception reported while installed must be handled")
        XCTAssertEqual(errors.first?.type, "NSInvalidArgumentException")
    }

    func testWhenDeinitialized_itStopsHandlingExceptions() throws {
        // Given
        let receiver = FeatureMessageReceiverMock()
        let core = PassthroughCoreMock(messageReceiver: receiver)
        var reporter: AppKitExceptionReporter? = try AppKitExceptionReporter(
            handler: AppKitExceptionHandler(core: core, backtrace: { _ in nil }, crashOnExceptions: CrashOnExceptionsSetting(read: { false }))
        )
        reporter?.install()

        // When
        reporter = nil
        NSApplication.shared.reportException(exception)

        // Then
        XCTAssertFalse(receiver.messages.contains { $0.lastPayload is RUMErrorMessage })
    }

    // MARK: - Integration with Crash Reporting

    func testWhenCrashReportingIsEnabled_itInstallsTheReporter() throws {
        // Given
        let core = FeatureRegistrationCoreMock()

        // When
        try CrashReporting.enableOrThrow(with: CrashReportingPluginMock(), in: core)

        // Then
        let feature = try XCTUnwrap(core.feature(named: Feature.crashReporting, type: CrashReportingFeature.self))
        XCTAssertNotNil(feature.appKitExceptionReporter)
    }
}

/// Swizzles `NSApplication.reportException(_:)` without calling AppKit's implementation.
private final class ReportExceptionSink: MethodSwizzler<
    @convention(c) (NSApplication, Selector, NSException) -> Void,
    @convention(block) (NSApplication, NSException) -> Void
> {
    private let method: Method

    init(method: Method) {
        self.method = method
    }

    func swizzle() {
        typealias Signature = @convention(block) (NSApplication, NSException) -> Void
        swizzle(method) { _ -> Signature in
            return { _, _ in }
        }
    }
}

private extension FeatureMessage {
    var lastPayload: Any? {
        guard case let .payload(payload) = self else {
            return nil
        }
        return payload
    }
}

private extension Array where Element == FeatureMessage {
    var lastPayload: Any? {
        last(where: { $0.lastPayload != nil })?.lastPayload
    }
}
#endif
