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

    // MARK: - Helpers

    private func configureForwarding(for signum: Int32) {
        var mono = action(FakeHandlers.mono)
        var kscrash = action(FakeHandlers.kscrash)
        dd_mono_forwarding_set_for_testing(signum, &mono, &kscrash, FakeHandlers.findManagedCode, FakeHandlers.currentDomain)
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

// MARK: - Process signal handlers

private func action(_ handler: SignalHandler) -> sigaction {
    var action = sigaction()
    action.__sigaction_u = __sigaction_u(__sa_sigaction: handler)
    action.sa_flags = SA_SIGINFO | SA_ONSTACK
    return action
}
