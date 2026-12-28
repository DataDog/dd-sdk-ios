/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

#if os(macOS)
import AppKit
import DatadogInternal

/// Reports the `NSException`s that AppKit catches.
///
/// AppKit catches the `NSException`s raised on the main thread while it handles an event, and passes them to
/// `-[NSApplication reportException:]`, which logs them and keeps the app running. They never reach the uncaught
/// exception handler installed by the crash reporter, so this type swizzles `reportException:` and passes each exception
/// to an `AppKitExceptionHandler` before AppKit handles it.
///
/// `reportException:` is also called for exceptions that nothing caught: AppKit installs an uncaught exception handler
/// that calls it, and the crash reporter forwards uncaught exceptions to that handler after writing the crash report.
/// To tell the two apart, `install()` also installs the `UncaughtExceptionMarker`.
@MainActor
internal final class AppKitExceptionReporter {
    let reportException: ReportException

    init(handler: AppKitExceptionHandler) throws {
        reportException = try ReportException(handler: handler)
    }

    func install() {
        UncaughtExceptionMarker.install()
        reportException.swizzle()
    }

    func uninstall() {
        reportException.unswizzle()
    }

    deinit {
        reportException.unswizzle()
    }

    // MARK: - Swizzlings

    /// Swizzles the `NSApplication.reportException(_:)`
    class ReportException: MethodSwizzler <
        @convention(c) (NSApplication, Selector, NSException) -> Void,
        @convention(block) (NSApplication, NSException) -> Void
    > {
        private static let selector = #selector(NSApplication.reportException(_:))
        private let method: Method
        private let handler: AppKitExceptionHandler

        init(handler: AppKitExceptionHandler) throws {
            self.method = try dd_class_getInstanceMethod(NSApplication.self, Self.selector)
            self.handler = handler
        }

        func swizzle() {
            typealias Signature = @convention(block) (NSApplication, NSException) -> Void
            swizzle(method) { previousImplementation -> Signature in
                return { [weak handler = self.handler] application, exception in
                    handler?.handle(exception: exception)
                    previousImplementation(application, Self.selector, exception)
                }
            }
        }
    }
}

/// Decides how an `NSException` caught by AppKit is reported.
///
/// - By default, AppKit keeps the app running, so the exception is sent to RUM as a non-fatal error, with the stack
///   where it was raised.
/// - If the app sets the `NSApplicationCrashOnExceptions` user default to `true`, AppKit stops the app with a trap
///   right after `reportException:`. The exception is passed to the uncaught exception handlers first, as if nothing had
///   caught it, so the crash report has its name, reason and stack instead of a `SIGTRAP` signal.
internal final class AppKitExceptionHandler {
    /// The core for sending RUM errors.
    private weak var core: DatadogCoreProtocol?
    /// Generates the backtrace of an exception. It returns `nil` when the crash reporting plugin can't symbolicate it.
    private let backtrace: (NSException) -> BacktraceReport?
    /// Whether AppKit stops the app after reporting an exception.
    private let crashOnExceptions: CrashOnExceptionsSetting
    /// Returns the uncaught exception handlers that write the crash report.
    private let uncaughtExceptionHandler: () -> ((NSException) -> Void)?
    private let dateProvider: DateProvider

    init(
        core: DatadogCoreProtocol,
        backtrace: @escaping (NSException) -> BacktraceReport?,
        crashOnExceptions: CrashOnExceptionsSetting = .shared,
        uncaughtExceptionHandler: @escaping () -> ((NSException) -> Void)? = { UncaughtExceptionMarker.nextHandler },
        dateProvider: DateProvider = SystemDateProvider()
    ) {
        self.core = core
        self.backtrace = backtrace
        self.crashOnExceptions = crashOnExceptions
        self.uncaughtExceptionHandler = uncaughtExceptionHandler
        self.dateProvider = dateProvider
    }

    func handle(exception: NSException) {
        guard !exception.isUncaught else {
            // The exception is on its way through the uncaught exception handlers, so the crash reporter reports it.
            return
        }

        if crashOnExceptions.isEnabled {
            // The uncaught exception handlers end with AppKit's, which calls `reportException:` again. Marking the
            // exception first makes that call skip this handler, and AppKit then stops the app with a trap. Once the
            // crash reporter has written the report for this exception, it stops monitoring, so the trap does not
            // overwrite that report.
            exception.isUncaught = true
            uncaughtExceptionHandler()?(exception)
            return
        }

        let report = backtrace(exception)

        core?.send(
            message: .payload(
                RUMErrorMessage(
                    time: dateProvider.now,
                    message: exception.reason ?? exception.name.rawValue,
                    source: "source",
                    type: exception.name.rawValue,
                    stack: report?.stack,
                    attributes: [:],
                    binaryImages: report?.binaryImages
                )
            )
        )
    }
}

/// Whether AppKit stops the app after reporting an exception, set with the `NSApplicationCrashOnExceptions` user default.
///
/// AppKit reads the user default when it handles its first exception and ignores later changes for the rest of the
/// process, so `shared` reads it once, at the same time, and keeps it even if Crash Reporting is enabled again.
internal final class CrashOnExceptionsSetting {
    /// The user default that makes AppKit stop the app when it catches an exception.
    static let userDefaultsKey = "NSApplicationCrashOnExceptions"

    static let shared = CrashOnExceptionsSetting {
        UserDefaults.standard.bool(forKey: CrashOnExceptionsSetting.userDefaultsKey) // swiftlint:disable:this required_reason_api_name
    }

    private let read: () -> Bool

    @ReadWriteLock
    private var value: Bool?

    init(read: @escaping () -> Bool) {
        self.read = read
    }

    /// Reads the setting on first access, then returns that value.
    var isEnabled: Bool {
        var isEnabled = false
        _value.mutate { value in
            let readValue = value ?? read()
            value = readValue
            isEnabled = readValue
        }
        return isEnabled
    }
}

// MARK: - Uncaught exceptions

/// Marks the exceptions passed to the uncaught exception handlers, so `AppKitExceptionHandler` can skip them.
///
/// AppKit replaces the uncaught exception handler, without forwarding to it, when it creates `NSApplication.shared`, so
/// the app must be created before the crash reporter and the marker install their handlers. See `prepareApplication()`.
///
/// Its state is process-wide, like the uncaught exception handler slot itself, rather than owned by an SDK instance.
/// It is only written by `install()`, which runs on the main thread while Crash Reporting is enabled.
internal enum UncaughtExceptionMarker {
    /// The uncaught exception handlers installed before the marker, including the crash reporter's.
    private(set) static var nextHandler: (@convention(c) (NSException) -> Void)?
    private static var isInstalled = false

    /// The marker itself.
    static let handler: @convention(c) (NSException) -> Void = markUncaughtException

    /// Creates `NSApplication.shared`, and with it AppKit's uncaught exception handler, before the crash reporter installs
    /// its own. `Datadog.initialize` usually has created it already.
    @MainActor
    static func prepareApplication() {
        _ = NSApplication.shared
    }

    /// Puts the marker in front of the uncaught exception handlers, once per process.
    ///
    /// Installing it again would make it forward to a handler installed after it, which forwards back to the marker.
    /// It is never removed, as a handler installed after it may forward to it.
    @MainActor
    static func install() {
        guard !isInstalled else {
            return
        }
        isInstalled = true
        nextHandler = NSGetUncaughtExceptionHandler()
        NSSetUncaughtExceptionHandler(handler)
    }
}

private var isUncaughtKey: Void?

/// Marks the exception as uncaught, then forwards it to the next uncaught exception handlers.
private func markUncaughtException(_ exception: NSException) {
    exception.isUncaught = true
    UncaughtExceptionMarker.nextHandler?(exception)
}

internal extension NSException {
    /// Whether the exception has been passed to the uncaught exception handlers.
    var isUncaught: Bool {
        get { objc_getAssociatedObject(self, &isUncaughtKey) as? Bool ?? false }
        set { objc_setAssociatedObject(self, &isUncaughtKey, newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
    }
}
#endif
