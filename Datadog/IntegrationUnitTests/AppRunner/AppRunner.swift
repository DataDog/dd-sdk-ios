/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
import DatadogInternal
@testable import TestUtilities
@testable import DatadogCore
@testable import DatadogRUM

/// A [Test Harness](https://en.wikipedia.org/wiki/Test_harness) that simulates the app environment and manages SDK lifecycle.
/// Used for testing how the SDK responds to different app states and events.
@MainActor
internal class AppRunner {
    /// Describes how the app process was launched.
    struct ProcessLaunchType {
        /// The current process’s task policy role (`task_role_t`), indicating how the process was launched (e.g., by user or system prewarming).
        /// See `__dd_private_AppLaunchHandler.taskPolicyRole` for context and resolution logic.
        let taskPolicyRole: Int
        let processInfoEnvironment: [String: String]
        let processLaunchDate: Date
        let runtimeLoadDate: Date
        let initialAppState: AppState
        let description: String

        /// Represents a user-initiated launch (cold start) in a `UISceneDelegate`-based app.
        /// In this setup, `application(_:didFinishLaunchingWithOptions:)` is called while the app is in the `BACKGROUND` state,
        /// unlike app-delegate-only apps which start in `INACTIVE`.
        ///
        /// Sets `TASK_FOREGROUND_APPLICATION` as the task policy role — confirmed through local testing.
        ///
        /// On watchOS and macOS, there is no UIScene support, so the app starts in `INACTIVE` (like app-delegate-based apps).
        /// The task policy role is also unavailable on watchOS and macOS.
        static func userLaunchInSceneDelegateBasedApp(processLaunchDate: Date) -> ProcessLaunchType {
            #if os(iOS) || os(visionOS)
            let taskPolicyRole = Int(TASK_FOREGROUND_APPLICATION.rawValue)
            let initialAppState = AppState.background
            #elseif os(watchOS) || os(macOS)
            let taskPolicyRole = __dd_private_TASK_POLICY_UNAVAILABLE
            // watchOS and macOS have no UIScene-based lifecycle; the app starts in INACTIVE state.
            let initialAppState = AppState.inactive
            #else
            let taskPolicyRole = __dd_private_TASK_POLICY_UNAVAILABLE
            let initialAppState = AppState.background
            #endif

            return .init(
                taskPolicyRole: taskPolicyRole,
                processInfoEnvironment: [:],
                processLaunchDate: processLaunchDate,
                runtimeLoadDate: processLaunchDate,
                initialAppState: initialAppState,
                description: "user launch (with scene-delegate)"
            )
        }

        /// Represents a user-initiated launch (cold start) in an `UIApplicationDelegate`-only app (with no `UISceneDelegate`).
        /// In this setup, `application(_:didFinishLaunchingWithOptions:)` is called in the `INACTIVE` state.
        ///
        /// Sets `TASK_FOREGROUND_APPLICATION` as the task policy role — confirmed through local testing.
        static func userLaunchInAppDelegateBasedApp(processLaunchDate: Date) -> ProcessLaunchType {
            #if os(iOS) || os(visionOS)
            let taskPolicyRole = Int(TASK_FOREGROUND_APPLICATION.rawValue)
            #else
            let taskPolicyRole = __dd_private_TASK_POLICY_UNAVAILABLE
            #endif

            return .init(
                taskPolicyRole: taskPolicyRole,
                processInfoEnvironment: [:],
                processLaunchDate: processLaunchDate,
                runtimeLoadDate: processLaunchDate,
                initialAppState: .inactive,
                description: "user launch (with app-delegate)"
            )
        }

        // macOS has no background state, so apps are never prewarmed or launched in the background.
        #if !os(macOS)
        /// Represents a prewarmed app process launched by the OS.
        ///
        /// Sets `TASK_DARWINBG_APPLICATION` as the task policy role, though this has not been confirmed
        /// in prewarming scenarios. This uncertainty is acceptable, as the `"ActivePrewarm"` flag in
        /// `ProcessInfo.environment` takes precedence when classifying prewarming.
        @available(tvOS, unavailable)
        static func osPrewarm(processLaunchDate: Date, runtimeLoadDate: Date) -> ProcessLaunchType {
            return .init(
                taskPolicyRole: Int(TASK_DARWINBG_APPLICATION.rawValue),
                processInfoEnvironment: ["ActivePrewarm": "1"],
                processLaunchDate: processLaunchDate,
                runtimeLoadDate: runtimeLoadDate,
                initialAppState: .background,
                description: "os prewarm"
            )
        }

        /// Represents a background launch (e.g., due to a silent push or background fetch).
        ///
        /// Sets `TASK_NONUI_APPLICATION` as the task policy role, though this has not been
        /// confirmed for background launch scenarios. This is acceptable, as the SDK determines
        /// background launch based on a heuristic: "not user launch AND not prewarming" — which is reliably detectable.
        static func backgroundLaunch(processLaunchDate: Date) -> ProcessLaunchType {
            #if os(iOS) || os(visionOS)
            let taskPolicyRole = Int(TASK_NONUI_APPLICATION.rawValue)
            #else
            let taskPolicyRole = __dd_private_TASK_POLICY_UNAVAILABLE
            #endif

            return .init(
                taskPolicyRole: taskPolicyRole,
                processInfoEnvironment: [:],
                processLaunchDate: processLaunchDate,
                runtimeLoadDate: processLaunchDate,
                initialAppState: .background,
                description: "background launch"
            )
        }
        #endif
    }

    /// Prepares the app environment for testing.
    func setUp() {
        CreateTemporaryDirectory()
    }

    /// Cleans up and resets the test environment.
    func tearDown() {
        appStateObservers.forEach { notificationCenterProvider.removeObserver($0) }
        appStateObservers = []

        DeleteTemporaryDirectory()

        #if os(macOS)
        firstWindow?.close()
        firstWindow = nil
        #endif

        appDirectory = nil
        processInfo = nil
        notificationCenterProvider = nil
        dateProvider = nil
        mediaTimeProvider = nil
        appStateProvider = nil
        appLaunchHandler = nil
        core = nil
        datadogCore = nil
    }

    // swiftlint:disable implicitly_unwrapped_optional
    private var appDirectory: (() -> Directory)!
    private var processInfo: ProcessInfoMock!
    private var notificationCenterProvider: NotificationCenterProvider!
    private var monotonicClock: MonotonicClockMock!
    private var dateProvider: DateProviderMock!
    /// Only set once RUM is enabled (see `enableRUM()`); advanced separately from `dateProvider` via `advanceMediaTime(by:)`.
    private var mediaTimeProvider: MediaTimeProviderMock?
    private var appStateProvider: AppStateProviderMock!
    private var appLaunchHandler: AppLaunchHandlerMock!
    #if canImport(UIKit) && !os(watchOS)
    private var frameInfoProvider: FrameInfoProviderMock!
    #endif
    #if os(macOS)
    private var firstWindow: NSWindow?
    #endif
    private var core: DatadogCoreProxy!
    /// The core wrapped by `core`, to read the app state the SDK has received.
    private var datadogCore: DatadogCore?
    // swiftlint:enable implicitly_unwrapped_optional
    private var appStateObservers: [NSObjectProtocol] = []

    // MARK: - App Lifecycle

    /// Simulates app launch with the given process launch type.
    func launch(_ launchType: ProcessLaunchType) {
        appDirectory = { Directory(url: temporaryDirectory) }
        processInfo = ProcessInfoMock(environment: launchType.processInfoEnvironment)
        notificationCenterProvider = Self.makeTestNotificationCenterProvider()
        monotonicClock = MonotonicClockMock()
        dateProvider = DateProviderMock(now: launchType.processLaunchDate)
        appStateProvider = AppStateProviderMock(state: launchType.initialAppState)
        appLaunchHandler = AppLaunchHandlerMock(
            taskPolicyRole: launchType.taskPolicyRole,
            processLaunchDate: launchType.processLaunchDate,
            runtimeLoadDate: launchType.runtimeLoadDate,
            didBecomeActiveDate: nil // will wait for SimulationStep.changeAppState(_:)
        )

        #if !os(macOS)
        appStateObservers = [
            notificationCenterProvider.applicationCenter.addObserver(forName: ApplicationNotifications.didBecomeActive, object: nil, queue: .main) { [weak self] _ in
                guard let self else {
                    return
                }

                runOnMainThreadSync {
                    self.appStateProvider.current = .active

                    // Simulate the application becoming active in `appLaunchHandler`:
                    self.appLaunchHandler.simulateDidBecomeActive(date: self.dateProvider.now)
                }
            },
            notificationCenterProvider.applicationCenter.addObserver(forName: ApplicationNotifications.willResignActive, object: nil, queue: .main) { [weak self] _ in
                runOnMainThreadSync {
                    self?.appStateProvider.current = .inactive
                }
            },
            notificationCenterProvider.applicationCenter.addObserver(forName: ApplicationNotifications.didEnterBackground, object: nil, queue: .main) { [weak self] _ in
                runOnMainThreadSync {
                    self?.appStateProvider.current = .background
                }
            },
            notificationCenterProvider.applicationCenter.addObserver(forName: ApplicationNotifications.willEnterForeground, object: nil, queue: .main) { [weak self] _ in
                runOnMainThreadSync {
                    self?.appStateProvider.current = .inactive
                }
            }
        ]
        #endif
    }

    private static func makeTestNotificationCenterProvider() -> NotificationCenterProvider {
        #if os(macOS)
        NotificationCenterProvider(applicationCenter: NotificationCenter(), workspaceCenter: NotificationCenter())
        #else
        NotificationCenterProvider(applicationCenter: NotificationCenter())
        #endif
    }

    #if !os(macOS)
    /// Simulates transition to the active state.
    func transitionToActive() {
        precondition(currentState != .active, "The app is already ACTIVE")
        if currentState != .inactive { // apps do not send "will enter foreground" when in INACTIVE
            notificationCenterProvider.applicationCenter.post(name: ApplicationNotifications.willEnterForeground, object: nil)
        }
        notificationCenterProvider.applicationCenter.post(name: ApplicationNotifications.didBecomeActive, object: nil)
    }

    /// Simulates transition to the background state.
    func transitionToBackground() {
        precondition(currentState != .background, "The app is already in BACKGROUND")
        if currentState != .inactive { // apps do not send "will resign active" when in INACTIVE
            notificationCenterProvider.applicationCenter.post(name: ApplicationNotifications.willResignActive, object: nil)
        }
        notificationCenterProvider.applicationCenter.post(name: ApplicationNotifications.didEnterBackground, object: nil)
    }
    #else
    /// Simulates transition to the active state.
    func transitionToActive() {
        precondition(currentState != .active, "The app is already ACTIVE")
        appStateProvider.current = .active
        appLaunchHandler.simulateDidBecomeActive(date: dateProvider.now)
        notificationCenterProvider.applicationCenter.post(name: ApplicationNotifications.didBecomeActive, object: nil)
        assertSDKAppState(.active)
    }

    /// Simulates transition to the inactive state, when another app becomes active.
    func transitionToInactive() {
        precondition(currentState == .active, "The app is not ACTIVE")
        appStateProvider.current = .inactive
        notificationCenterProvider.applicationCenter.post(name: ApplicationNotifications.didResignActive, object: nil)
        assertSDKAppState(.inactive)
    }

    /// Simulates the user hiding the app.
    func hide() {
        precondition(currentState != .hidden, "The app is already HIDDEN")
        appStateProvider.current = .hidden
        notificationCenterProvider.applicationCenter.post(name: ApplicationNotifications.didHide, object: nil)
        assertSDKAppState(.hidden)
    }

    /// Simulates the lock screen showing while the app is active.
    func lockScreen() {
        precondition(currentState == .active, "The app is not ACTIVE")
        appStateProvider.current = .lockScreen
        notificationCenterProvider.applicationCenter.post(name: ApplicationNotifications.didResignActive, object: nil)
        assertSDKAppState(.lockScreen)
    }

    /// Simulates the Mac going to sleep. The app keeps its state, but the SDK reports SLEEPING until `systemDidWake()`.
    func systemWillSleep() {
        notificationCenterProvider.workspaceCenter.post(name: WorkspaceNotifications.willSleep, object: nil)
        assertSDKAppState(.sleeping)
    }

    /// Simulates the Mac waking up from sleep.
    func systemDidWake() {
        notificationCenterProvider.workspaceCenter.post(name: WorkspaceNotifications.didWake, object: nil)
        assertSDKAppState(currentState)
    }

    /// Checks that the SDK received the transition. On macOS `isRunningInForeground` is always `true`, so the RUM
    /// assertions pass even if the SDK misses a state change.
    private func assertSDKAppState(_ expected: AppState) {
        guard let datadogCore else {
            return // The SDK is not initialized yet.
        }
        XCTAssertEqual(
            datadogCore.contextProvider.read().applicationStateHistory.currentState,
            expected,
            "The SDK did not receive the app state transition"
        )
    }
    #endif

    /// Returns the current simulated app state.
    var currentState: AppState { appStateProvider.current }

    /// Advances the current test time by the specified interval.
    func advanceTime(by interval: TimeInterval) {
        monotonicClock.advance(by: interval)
        dateProvider.now.addTimeInterval(interval)
    }

    /// Advances the mocked media-time clock (`CACurrentMediaTimeProvider`) by the specified interval.
    ///
    /// Only meant to be called alongside a *real* sleep (see `.waitRealTime(_:)`), since `FirstFrameReader`
    /// combines this clock with the real, unmocked `CACurrentMediaTime()` from `CADisplayLink` — advancing
    /// it during a purely simulated time jump (as `advanceTime(by:)` does) would desync it from that real
    /// clock and corrupt first-frame date calculations for every other test.
    func advanceMediaTime(by interval: TimeInterval) {
        mediaTimeProvider?.current += interval
    }

    /// Returns the current simulated time.
    var currentTime: Date { dateProvider.now }

    /// Simulates the first frame of an app launch.
    func displayFirstFrame(after interval: TimeInterval) {
        #if os(macOS)
        // On macOS, the SDK takes the first update of a visible window as the initial display.
        let window = NSWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.orderFront(nil)
        firstWindow = window
        notificationCenterProvider.applicationCenter.post(name: NSWindow.didUpdateNotification, object: window)
        #elseif !os(watchOS)
        self.frameInfoProvider.triggerCallback(interval: interval)
        #endif
    }

    #if !os(watchOS)
    private var lastAppearedViewController: DDViewController?

    /// Simulates `viewDidAppear()` for a given view controller.
    /// If another view controller had previously appeared, it will automatically simulate `viewDidDisappear()` for it.
    func viewDidAppear(vc: DDViewController) {
        if let lastAppearedViewController {
            viewDidDisappear(vc: lastAppearedViewController)
        }
        #if os(macOS)
        vc.viewDidAppear()
        #else
        vc.viewDidAppear(true)
        #endif
        lastAppearedViewController = vc
    }

    /// Simulates `viewDidDisappear()` for a given view controller.
    func viewDidDisappear(vc: DDViewController) {
        #if os(macOS)
        vc.viewDidDisappear()
        #else
        vc.viewDidDisappear(true)
        #endif
        if lastAppearedViewController === vc {
            lastAppearedViewController = nil
        }
    }
    #endif

    // MARK: - SDK Setup

    /// Typealias for SDK configuration closure.
    typealias SDKSetup = (inout Datadog.Configuration) -> Void

    /// Initializes the SDK using an optional setup block.
    func initializeSDK(_ sdkSetup: SDKSetup = { _ in }) {
        var config = Datadog.Configuration(clientToken: "mock-client-token", env: "env")
        config.systemDirectory = appDirectory
        config.processInfo = processInfo
        config.dateProvider = dateProvider
        config.notificationCenterProvider = notificationCenterProvider
        config.appLaunchHandler = appLaunchHandler
        config.appStateProvider = appStateProvider
        config.serverDateProvider = ServerDateProviderMock()
        sdkSetup(&config)
        do {
            let datadogCore = try DatadogCore(configuration: config, trackingConsent: .granted, instanceName: .mockAny())
            self.datadogCore = datadogCore
            core = DatadogCoreProxy(core: datadogCore)
        } catch {
            preconditionFailure("\(error)")
        }
    }

    // MARK: - RUM Setup

    /// Typealias for RUM configuration closure.
    typealias RUMSetup = (inout RUM.Configuration) -> Void

    /// Enables RUM with optional configuration.
    func enableRUM(_ rumSetup: RUMSetup = { _ in }) {
        var config = RUM.Configuration(applicationID: "mock-application-id")
        config.dateProvider = dateProvider
        config.monotonicClock = monotonicClock
        let mediaTimeProvider = MediaTimeProviderMock(current: 0)
        self.mediaTimeProvider = mediaTimeProvider
        config.mediaTimeProvider = mediaTimeProvider
        config.notificationCenterProvider = notificationCenterProvider
        #if canImport(UIKit) && !os(watchOS)
        config.frameInfoProviderFactory = { [weak self] in
            let frameInfoProvider = FrameInfoProviderMock(target: $0, selector: $1)
            self?.frameInfoProvider = frameInfoProvider
            return frameInfoProvider
        }
        #endif
        rumSetup(&config)
        RUM.enable(with: config, in: core)
    }

    /// Provides convenient access to the current `RUMMonitor`.
    var rum: RUMMonitorProtocol { RUMMonitor.shared(in: core) }

    // MARK: - Data Retrieval

    /// Flushes all pending SDK operations synchronously.
    func flush() {
        core.flush()
    }

    /// Returns grouped RUM sessions recorded during the test.
    /// - Returns: An array of `RUMSessionMatcher` grouped by `session.id`.
    func recordedRUMSessions() throws -> [RUMSessionMatcher] {
        return try RUMSessionMatcher.groupMatchersBySessions(try core.waitAndReturnRUMEventMatchers())
    }
}

fileprivate extension NotificationCenterProvider {
    func removeObserver(_ observer: Any) {
        #if os(macOS)
        applicationCenter.removeObserver(observer)
        workspaceCenter.removeObserver(observer)
        #else
        applicationCenter.removeObserver(observer)
        #endif
    }
}
