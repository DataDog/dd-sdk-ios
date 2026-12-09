/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
import Darwin
// swiftlint:disable duplicate_imports
import DatadogCrashReportingPrivate
import DatadogCrashReportingPrivate.Testing
// swiftlint:enable duplicate_imports

class MonoSignalForwardingTests: XCTestCase {
    private let pc: UInt = 0x1000_0000
    private let sp: UInt = 0x2000_0000
    private var context: UnsafeMutableRawPointer! // swiftlint:disable:this implicitly_unwrapped_optional

    override func setUp() {
        super.setUp()
        FakeHandlers.reset()
        dd_mono_forwarding_reset_for_testing()
        context = dd_mono_test_context_create(pc, sp)
    }

    override func tearDown() {
        dd_mono_test_context_destroy(context)
        dd_mono_forwarding_reset_for_testing()
        super.tearDown()
    }

    // MARK: - Forwarding

    func testManagedNullCheck_monoRecovers_kscrashIsNotCalled() {
        // Given
        configureForwarding(for: SIGSEGV)
        FakeHandlers.monoRecovers = true

        // When
        handle(SIGSEGV, faultAddress: 0x8)

        // Then
        XCTAssertEqual(FakeHandlers.monoCalls, 1)
        XCTAssertEqual(FakeHandlers.kscrashCalls, 0)
    }

    func testManagedNullCheckOnSIGBUS_monoRecovers_kscrashIsNotCalled() {
        // Given
        configureForwarding(for: SIGBUS)
        FakeHandlers.monoRecovers = true

        // When
        handle(SIGBUS, faultAddress: 0x8)

        // Then
        XCTAssertEqual(FakeHandlers.monoCalls, 1)
        XCTAssertEqual(FakeHandlers.kscrashCalls, 0)
    }

    func testMonoDoesNotRecover_callsKSCrashOnce() {
        // Given
        configureForwarding(for: SIGSEGV)
        FakeHandlers.monoRecovers = false

        // When
        handle(SIGSEGV, faultAddress: 0x8)

        // Then
        XCTAssertEqual(FakeHandlers.monoCalls, 1)
        XCTAssertEqual(FakeHandlers.kscrashCalls, 1)
    }

    func testNativeFault_isNotForwardedToMono() {
        // Given
        configureForwarding(for: SIGSEGV)
        FakeHandlers.isManagedCode = false

        // When
        handle(SIGSEGV, faultAddress: 0x8)

        // Then
        XCTAssertEqual(FakeHandlers.monoCalls, 0)
        XCTAssertEqual(FakeHandlers.kscrashCalls, 1)
    }

    func testFaultAt4KB_isForwardedToMono() {
        // Given: Mono's implicit null check limit (`mono_target_pagesize()`) is 4 KB, inclusive
        configureForwarding(for: SIGSEGV)
        FakeHandlers.monoRecovers = true

        // When
        handle(SIGSEGV, faultAddress: 4_096)

        // Then
        XCTAssertEqual(FakeHandlers.monoCalls, 1)
        XCTAssertEqual(FakeHandlers.kscrashCalls, 0)
    }

    func testFaultAbove4KB_isNotForwardedToMono() {
        // Given: above Mono's limit, even within the 16 KB iOS page, Mono treats the fault as a native crash
        configureForwarding(for: SIGSEGV)

        // When
        handle(SIGSEGV, faultAddress: 4_097)

        // Then
        XCTAssertEqual(FakeHandlers.monoCalls, 0)
        XCTAssertEqual(FakeHandlers.kscrashCalls, 1)
    }

    func testFaultAddressEqualsPC_isNotForwardedToMono() {
        // Given: a jump to a null address, not a data access
        configureForwarding(for: SIGSEGV)
        dd_mono_test_context_set_pc(context, 0x8)

        // When
        handle(SIGSEGV, faultAddress: 0x8)

        // Then
        XCTAssertEqual(FakeHandlers.monoCalls, 0)
        XCTAssertEqual(FakeHandlers.kscrashCalls, 1)
    }

    func testThreadWithoutMonoDomain_isNotForwardedToMono() {
        // Given
        configureForwarding(for: SIGSEGV)
        FakeHandlers.hasDomain = false

        // When
        handle(SIGSEGV, faultAddress: 0x8)

        // Then
        XCTAssertEqual(FakeHandlers.monoCalls, 0)
        XCTAssertEqual(FakeHandlers.kscrashCalls, 1)
    }

    func testWithoutForwarding_callsNothing() {
        // Given: `dd_mono_forwarding_install` never succeeded

        // When
        handle(SIGSEGV, faultAddress: 0x8)

        // Then
        XCTAssertEqual(FakeHandlers.monoCalls, 0)
        XCTAssertEqual(FakeHandlers.kscrashCalls, 0)
    }

    // MARK: - Forwarding without Mono's API (device builds)

    func testExecutableRange_pcInExecutable_monoRecovers_kscrashIsNotCalled() {
        // Given
        configureForwardingByExecutableRange(for: SIGSEGV)
        FakeHandlers.monoRecovers = true

        // When
        handle(SIGSEGV, faultAddress: 0x8)

        // Then
        XCTAssertEqual(FakeHandlers.monoCalls, 1)
        XCTAssertEqual(FakeHandlers.kscrashCalls, 0)
    }

    func testExecutableRange_monoDoesNotRecover_callsKSCrashOnce() {
        // Given
        configureForwardingByExecutableRange(for: SIGSEGV)

        // When
        handle(SIGSEGV, faultAddress: 0x8)

        // Then
        XCTAssertEqual(FakeHandlers.monoCalls, 1)
        XCTAssertEqual(FakeHandlers.kscrashCalls, 1)
    }

    func testExecutableRange_pcOutsideExecutable_isNotForwardedToMono() {
        // Given: a fault in another image (a system framework, the Datadog SDK...)
        configureForwardingByExecutableRange(for: SIGSEGV)
        dd_mono_test_context_set_pc(context, pc + 0x1000)

        // When
        handle(SIGSEGV, faultAddress: 0x8)

        // Then
        XCTAssertEqual(FakeHandlers.monoCalls, 0)
        XCTAssertEqual(FakeHandlers.kscrashCalls, 1)
    }

    func testExecutableRange_faultAbove4KB_isNotForwardedToMono() {
        // Given
        configureForwardingByExecutableRange(for: SIGSEGV)

        // When
        handle(SIGSEGV, faultAddress: 4_097)

        // Then
        XCTAssertEqual(FakeHandlers.monoCalls, 0)
        XCTAssertEqual(FakeHandlers.kscrashCalls, 1)
    }

    // MARK: - Installation

    func testInstall_withNonMonoPreviousHandlers_installsNothing() {
        // Given: SIGSEGV and SIGBUS handlers from an image that doesn't export Mono's API (libsystem_c)
        let originals = saveActions()
        defer { restore(originals) }
        // Never called: the test raises no signal while it's installed.
        let nonMonoHandler = unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "abort"), to: SignalHandler.self)
        setAction(nonMonoHandler, for: SIGSEGV)
        setAction(nonMonoHandler, for: SIGBUS)

        // When
        let captured = dd_mono_forwarding_capture_previous_handlers()
        setAction(FakeHandlers.kscrash, for: SIGSEGV)
        setAction(FakeHandlers.kscrash, for: SIGBUS)
        let installed = dd_mono_forwarding_install()

        // Then
        XCTAssertFalse(captured)
        XCTAssertFalse(installed)
        XCTAssertEqual(currentHandler(for: SIGSEGV), handlerAddress(FakeHandlers.kscrash))
        XCTAssertEqual(currentHandler(for: SIGBUS), handlerAddress(FakeHandlers.kscrash))
    }

    func testInstall_withMonoPreviousHandlers_installsForwardingOnTopOfKSCrash() {
        // Given: Mono's handlers, from this test image, which exports `mono_jit_info_table_find` and `mono_domain_get`
        let originals = saveActions()
        defer { restore(originals) }
        setAction(FakeHandlers.mono, for: SIGSEGV)
        setAction(FakeHandlers.mono, for: SIGBUS)

        // When
        let captured = dd_mono_forwarding_capture_previous_handlers()
        setAction(FakeHandlers.kscrash, for: SIGSEGV) // KSCrash installs its handlers
        setAction(FakeHandlers.kscrash, for: SIGBUS)
        let installed = dd_mono_forwarding_install()

        // Then
        XCTAssertTrue(captured)
        XCTAssertTrue(installed)
        XCTAssertEqual(currentHandler(for: SIGSEGV), handlerAddress(dd_mono_forwarding_handle_signal))
        XCTAssertEqual(currentHandler(for: SIGBUS), handlerAddress(dd_mono_forwarding_handle_signal))

        // When: the kernel delivers a signal that looks like a managed null check (on Darwin, `raise` sets
        // `si_code` like a hardware fault and `si_addr` to 0) and Mono doesn't recover from it
        raise(SIGBUS)

        // Then: it goes to Mono first, then to KSCrash
        XCTAssertEqual(FakeHandlers.monoCalls, 1)
        XCTAssertEqual(FakeHandlers.kscrashCalls, 1)
    }

    func testInstall_withoutMonoAPI_detectsDotNetByItsObjectiveCClass() throws {
        // Given: Mono's API isn't exported (device builds), but the handlers' image (this test image) defines the
        // .NET for iOS runtime's `XamarinGCHandle` class
        let originals = saveActions()
        defer { restore(originals) }
        dd_mono_forwarding_ignore_mono_api_for_testing(true)
        defer { dd_mono_forwarding_ignore_mono_api_for_testing(false) }
        XCTAssertNotNil(NSClassFromString("XamarinGCHandle"))
        setAction(FakeHandlers.mono, for: SIGSEGV)
        setAction(FakeHandlers.mono, for: SIGBUS)

        // When
        let captured = dd_mono_forwarding_capture_previous_handlers()
        setAction(FakeHandlers.kscrash, for: SIGSEGV)
        setAction(FakeHandlers.kscrash, for: SIGBUS)
        let installed = dd_mono_forwarding_install()

        // Then
        XCTAssertTrue(captured)
        XCTAssertTrue(installed)

        // When: a fault whose PC is outside this image (`raise` runs in libsystem_kernel)
        raise(SIGBUS)

        // Then: it goes to KSCrash only
        XCTAssertEqual(FakeHandlers.monoCalls, 0)
        XCTAssertEqual(FakeHandlers.kscrashCalls, 1)
    }

    func testEnablingTwice_keepsForwardingToMono() {
        // Given: forwarding installed in an app whose executable holds the runtime's `XamarinGCHandle` class, Mono's
        // handlers and, when the SDK is linked statically, the forwarding handler itself
        let originals = saveActions()
        defer { restore(originals) }
        dd_mono_forwarding_ignore_mono_api_for_testing(true)
        defer { dd_mono_forwarding_ignore_mono_api_for_testing(false) }
        setAction(FakeHandlers.mono, for: SIGSEGV)
        setAction(FakeHandlers.mono, for: SIGBUS)
        XCTAssertTrue(dd_mono_forwarding_capture_previous_handlers())
        setAction(FakeHandlers.kscrash, for: SIGSEGV)
        setAction(FakeHandlers.kscrash, for: SIGBUS)
        XCTAssertTrue(dd_mono_forwarding_install())

        // When: Crash Reporting is enabled again (KSCrash is already installed, so only capture runs)
        XCTAssertTrue(dd_mono_forwarding_capture_previous_handlers())

        // Then: a managed null check still goes to Mono, not back to the forwarding handler
        FakeHandlers.monoRecovers = true
        dd_mono_test_context_set_pc(context, UInt(bitPattern: handlerAddress(FakeHandlers.mono)))
        handle(SIGSEGV, faultAddress: 0x8)
        XCTAssertEqual(FakeHandlers.monoCalls, 1)
        XCTAssertEqual(FakeHandlers.kscrashCalls, 0)
    }

    func testInstall_whenKSCrashDidNotInstall_installsNothing() {
        // Given
        let originals = saveActions()
        defer { restore(originals) }
        setAction(FakeHandlers.mono, for: SIGSEGV)
        setAction(FakeHandlers.mono, for: SIGBUS)

        // When: KSCrash fails to install, so Mono's handlers are still the current ones
        let captured = dd_mono_forwarding_capture_previous_handlers()
        let installed = dd_mono_forwarding_install()

        // Then
        XCTAssertTrue(captured)
        XCTAssertFalse(installed)
        XCTAssertEqual(currentHandler(for: SIGSEGV), handlerAddress(FakeHandlers.mono))
    }

    // MARK: - Helpers

    private func configureForwarding(for signum: Int32) {
        var mono = action(FakeHandlers.mono)
        var kscrash = action(FakeHandlers.kscrash)
        dd_mono_forwarding_set_for_testing(signum, &mono, &kscrash, FakeHandlers.findManagedCode, FakeHandlers.currentDomain)
    }

    private func configureForwardingByExecutableRange(for signum: Int32) {
        var mono = action(FakeHandlers.mono)
        var kscrash = action(FakeHandlers.kscrash)
        dd_mono_forwarding_set_executable_range_for_testing(signum, &mono, &kscrash, pc - 0x100, pc + 0x100)
    }

    private func handle(_ signum: Int32, faultAddress: UInt) {
        var info = siginfo_t()
        info.si_signo = signum
        info.si_code = SEGV_ACCERR
        info.si_addr = UnsafeMutableRawPointer(bitPattern: faultAddress)
        dd_mono_forwarding_handle_signal(signum, &info, context)
    }
}

// MARK: - Fake Mono and KSCrash

private typealias SignalHandler = @convention(c) (Int32, UnsafeMutablePointer<__siginfo>?, UnsafeMutableRawPointer?) -> Void

private enum FakeHandlers {
    static var monoCalls = 0
    static var kscrashCalls = 0
    static var monoRecovers = false
    static var isManagedCode = true
    static var hasDomain = true

    static func reset() {
        monoCalls = 0
        kscrashCalls = 0
        monoRecovers = false
        isManagedCode = true
        hasDomain = true
    }

    /// Recovers like Mono: moves the context's PC to the `NullReferenceException` throw path.
    static let mono: SignalHandler = { _, _, context in
        FakeHandlers.monoCalls += 1
        if FakeHandlers.monoRecovers, let context {
            dd_mono_test_context_set_pc(context, dd_mono_test_context_get_pc(context) + 4)
        }
    }

    static let kscrash: SignalHandler = { _, _, _ in
        FakeHandlers.kscrashCalls += 1
    }

    static let findManagedCode: dd_mono_find_managed_code_fn = { _, _ in
        FakeHandlers.isManagedCode ? UnsafeMutableRawPointer(bitPattern: 0x1) : nil
    }

    static let currentDomain: dd_mono_get_current_domain_fn = {
        FakeHandlers.hasDomain ? UnsafeMutableRawPointer(bitPattern: 0x1) : nil
    }
}

/// The .NET for iOS runtime defines this class in the app executable, next to Mono.
@objc(XamarinGCHandle)
private class FakeXamarinGCHandle: NSObject {}

/// Mono's embedding API, exported from this test image so that `FakeHandlers.mono` is detected as Mono's handler.
@_cdecl("mono_jit_info_table_find")
public func fakeMonoJitInfoTableFind(_ domain: UnsafeMutableRawPointer?, _ address: UnsafeMutableRawPointer?) -> UnsafeMutableRawPointer? {
    FakeHandlers.findManagedCode(domain, address)
}

@_cdecl("mono_domain_get")
public func fakeMonoDomainGet() -> UnsafeMutableRawPointer? {
    FakeHandlers.currentDomain()
}

// MARK: - Process signal handlers

private func action(_ handler: SignalHandler) -> sigaction {
    var action = sigaction()
    action.__sigaction_u = __sigaction_u(__sa_sigaction: handler)
    action.sa_flags = SA_SIGINFO | SA_ONSTACK
    return action
}

private func setAction(_ handler: SignalHandler, for signum: Int32) {
    var new = action(handler)
    sigaction(signum, &new, nil)
}

private func currentHandler(for signum: Int32) -> UnsafeRawPointer? {
    var current = sigaction()
    sigaction(signum, nil, &current)
    return unsafeBitCast(current.__sigaction_u.__sa_sigaction, to: UnsafeRawPointer?.self)
}

private func handlerAddress(_ handler: SignalHandler) -> UnsafeRawPointer? {
    unsafeBitCast(handler, to: UnsafeRawPointer?.self)
}

private func saveActions() -> [Int32: sigaction] {
    var saved: [Int32: sigaction] = [:]
    for signum in [SIGSEGV, SIGBUS] {
        var current = sigaction()
        sigaction(signum, nil, &current)
        saved[signum] = current
    }
    return saved
}

private func restore(_ actions: [Int32: sigaction]) {
    for (signum, var action) in actions {
        sigaction(signum, &action, nil)
    }
}
