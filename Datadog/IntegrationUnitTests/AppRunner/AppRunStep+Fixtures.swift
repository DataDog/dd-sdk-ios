/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import XCTest
@testable import DatadogCore
@testable import DatadogRUM

@MainActor
extension AppRunStep {
    // MARK: - App Lifecycle

    static func appLaunch(type: AppRunner.ProcessLaunchType) -> AppRunStep {
        return AppRunStep({ app in
            app.launch(type)
        })
    }

    static func advanceTime(by duration: TimeInterval) -> AppRunStep {
        return AppRunStep({ app in
            app.advanceTime(by: duration)
        })
    }

    static func appBecomesActive(after dt: TimeInterval) -> AppRunStep {
        return AppRunStep({ app in
            app.advanceTime(by: dt)
            app.transitionToActive()
        })
    }

    #if !os(macOS)
    static func appEntersBackground(after dt: TimeInterval) -> AppRunStep {
        return AppRunStep({ app in
            app.advanceTime(by: dt)
            app.transitionToBackground()
        })
    }
    #else
    static func appBecomesInactive(after dt: TimeInterval) -> AppRunStep {
        return AppRunStep({ app in
            app.advanceTime(by: dt)
            app.transitionToInactive()
        })
    }

    static func appIsHidden(after dt: TimeInterval) -> AppRunStep {
        return AppRunStep({ app in
            app.advanceTime(by: dt)
            app.hide()
        })
    }

    static func screenLocks(after dt: TimeInterval) -> AppRunStep {
        return AppRunStep({ app in
            app.advanceTime(by: dt)
            app.lockScreen()
        })
    }

    static func macSleeps(after dt: TimeInterval) -> AppRunStep {
        return AppRunStep({ app in
            app.advanceTime(by: dt)
            app.systemWillSleep()
        })
    }

    static func macWakes(after dt: TimeInterval) -> AppRunStep {
        return AppRunStep({ app in
            app.advanceTime(by: dt)
            app.systemDidWake()
        })
    }
    #endif

    static func appDisplaysFirstFrame(after dt: TimeInterval = 0) -> AppRunStep {
        return AppRunStep({ app in
            app.advanceTime(by: dt)
            app.displayFirstFrame(after: dt)
        })
    }

    // MARK: - RUM Use Cases

    static func enableRUM(
        after dt: TimeInterval,
        sdkSetup: AppRunner.SDKSetup? = nil,
        rumSetup: AppRunner.RUMSetup? = nil
    ) -> AppRunStep {
        return AppRunStep({ app in
            app.advanceTime(by: dt)
            app.initializeSDK(sdkSetup ?? { _ in })
            app.enableRUM { rumConfig in
                rumSetup?(&rumConfig)
                rumConfig.telemetrySampleRate = 0
            }
        })
    }

    static func stopSession(after dt: TimeInterval) -> AppRunStep {
        return AppRunStep({ app in
            app.advanceTime(by: dt)
            app.rum.stopSession()
        })
    }

    static func timeoutSession() -> AppRunStep {
        return AppRunStep({ app in
            app.advanceTime(by: RUMSessionScope.Constants.sessionTimeoutDuration)
        })
    }

    static func startManualView(after dt: TimeInterval, viewName: String, viewKey: String = "view") -> AppRunStep {
        return AppRunStep({ app in
            app.advanceTime(by: dt)
            app.rum.startView(key: viewKey, name: viewName)
        })
    }

    static func stopManualView(after dt: TimeInterval, viewKey: String = "view") -> AppRunStep {
        return AppRunStep({ app in
            app.advanceTime(by: dt)
            app.rum.stopView(key: viewKey)
        })
    }

    #if !os(watchOS)
    static func startAutomaticView(after dt: TimeInterval, viewController: DDViewController) -> AppRunStep {
        return AppRunStep({ app in
            app.advanceTime(by: dt)
            app.viewDidAppear(vc: viewController)
        })
    }

    static func stopAutomaticView(after dt: TimeInterval, viewController: DDViewController) -> AppRunStep {
        return AppRunStep({ app in
            app.advanceTime(by: dt)
            app.viewDidDisappear(vc: viewController)
        })
    }
    #endif

    static func trackTwoActions(after1 dt1: TimeInterval, after2 dt2: TimeInterval) -> AppRunStep {
        return AppRunStep({ app in
            app.advanceTime(by: dt1)
            app.rum.addAction(type: .custom, name: "CustomAction1")
            app.advanceTime(by: dt2)
            app.rum.addAction(type: .custom, name: "CustomAction2")
        })
    }

    static func trackResource(after dt: TimeInterval, duration: TimeInterval) -> AppRunStep {
        return AppRunStep({ app in
            app.advanceTime(by: dt)
            app.rum.startResource(resourceKey: "resource", url: URL(string: "https://resource.url")!)
            app.advanceTime(by: duration)
            app.rum.stopResource(resourceKey: "resource", response: .mockAny())
        })
    }

    static func trackTwoLongTasks(after1 dt1: TimeInterval, after2 dt2: TimeInterval, duration1: TimeInterval = 0.1, duration2: TimeInterval = 0.1) -> AppRunStep {
        return AppRunStep({ app in
            app.advanceTime(by: dt1)
            app.rum._internal?.addLongTask(at: app.currentTime, duration: duration1)
            app.advanceTime(by: dt2)
            app.rum._internal?.addLongTask(at: app.currentTime, duration: duration2)
        })
    }

    static func startResource(after dt: TimeInterval, key: String, url: URL) -> AppRunStep {
        return AppRunStep({ app in
            app.advanceTime(by: dt)
            app.rum.startResource(resourceKey: key, url: url)
        })
    }

    static func stopResource(after dt: TimeInterval, key: String) -> AppRunStep {
        return AppRunStep({ app in
            app.advanceTime(by: dt)
            app.rum.stopResource(resourceKey: key, response: .mockAny())
        })
    }
}

// MARK: - Test Utils

extension AppRunStep {
    static func flushDatadogContext() -> AppRunStep {
        AppRunStep { app in
            app.flush()
        }
    }

    /// Blocks the test thread for `duration` of real (wall-clock) time. Unlike `.advanceTime(by:)`, this
    /// actually sleeps — use it only for code driven by a real timer (e.g. `TimeseriesSessionCollector`'s
    /// `DispatchSourceTimer`), not to simulate the passage of app time.
    static func waitRealTime(_ duration: TimeInterval) -> AppRunStep {
        AppRunStep { app in
            // Advances the mocked clocks in lockstep with the real sleep, in small slices, so samples
            // taken by the collector's real timer mid-wait get distinct, progressing timestamps instead
            // of all reading the same frozen mock time until a single jump at the end.
            // A slice can take longer than asked on a busy machine, so the clocks advance by the real time
            // measured, and the wait ends after `duration` of real time.
            let slice: TimeInterval = 0.1
            let start = DispatchTime.now()
            var elapsed: TimeInterval = 0
            while elapsed < duration {
                let sleepInterval = min(slice, duration - elapsed)
                let expectation = XCTestExpectation(description: "waited \(sleepInterval)s")
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + sleepInterval) { expectation.fulfill() }
                let result = XCTWaiter().wait(for: [expectation], timeout: sleepInterval + 2)
                XCTAssertEqual(result, .completed, "Timed out waiting \(sleepInterval)s of real time")
                let now = TimeInterval(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000_000
                app.advanceTime(by: now - elapsed)
                app.advanceMediaTime(by: now - elapsed)
                elapsed = now
            }
        }
    }
}
