/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
import DatadogInternal
import TestUtilities
@testable import DatadogCore
@testable import DatadogRUM

// These scenarios rely on the iOS app lifecycle (background, prewarm), which macOS doesn't have.
#if !os(macOS)
class RUMSessionStartInForegroundTests: RUMSessionTestsBase {
    // MARK: - Scenarios for enabling RUM vs application state and launch type

    private func enableRUMBeforeAppBecomesActive(_ launchType: AppRunner.ProcessLaunchType, rumSetup: AppRunner.RUMSetup? = nil) -> AppRun {
        return .given(.appLaunch(type: launchType))
            .and(.enableRUM(after: timeToSDKInit, rumSetup: rumSetup))
            .and(.appBecomesActive(after: timeToAppBecomeActive))
    }

    private func enableRUMBeforeFirstFrame(_ launchType: AppRunner.ProcessLaunchType, rumSetup: AppRunner.RUMSetup? = nil) -> AppRun {
        return self.enableRUMBeforeAppBecomesActive(launchType, rumSetup: rumSetup)
            .and(.appDisplaysFirstFrame())
    }

    private func enableRUMAfterAppBecomesActive(_ launchType: AppRunner.ProcessLaunchType, rumSetup: AppRunner.RUMSetup? = nil) -> AppRun {
        return .given(.appLaunch(type: launchType))
            .and(.appBecomesActive(after: timeToAppBecomeActive))
            .and(.enableRUM(after: timeToSDKInit, rumSetup: rumSetup))
    }

    // MARK: - User Launch

    /// User launch in `UISceneDelegate`-based app.
    private var userLaunchWithSceneDelegate: AppRunner.ProcessLaunchType { .userLaunchInSceneDelegateBasedApp(processLaunchDate: processLaunchDate) }
    /// User launch in `UIApplicationDelegate`-based app.
    private var userLaunchWithAppDelegate: AppRunner.ProcessLaunchType { .userLaunchInAppDelegateBasedApp(processLaunchDate: processLaunchDate) }

    func testGivenUserLaunch_whenNoEventIsTracked() throws {
        // Given
        let givens1 = [
            enableRUMBeforeFirstFrame(userLaunchWithSceneDelegate),
            enableRUMBeforeFirstFrame(userLaunchWithSceneDelegate) { rumConfig in
                rumConfig.trackBackgroundEvents = true
            },
            enableRUMBeforeFirstFrame(userLaunchWithAppDelegate),
            enableRUMBeforeFirstFrame(userLaunchWithAppDelegate) { rumConfig in
                rumConfig.trackBackgroundEvents = true
            }
        ]

        for given in givens1 {
            // When
            let when = given
                .when(.appEntersBackground(after: dt1))

            // When
            let session = try when.then().takeSingle()
            #if !os(watchOS)
            XCTAssertNotNil(session.ttidEvent)
            DDAssertEqual(session.timeToInitialDisplay, timeToInitialDisplay, accuracy: accuracy)
            #endif
            DDAssertEqual(session.sessionStartDate, processLaunchDate, accuracy: accuracy)
            DDAssertEqual(session.duration, timeToSDKInit + timeToAppBecomeActive + dt1, accuracy: accuracy)
            XCTAssertEqual(session.sessionPrecondition, .userAppLaunch)
            XCTAssertEqual(session.views.count, 1)
            XCTAssertEqual(session.views[0].name, applicationLaunchViewName)
            DDAssertEqual(session.views[0].duration, timeToSDKInit + timeToAppBecomeActive + dt1, accuracy: accuracy)
        }

        // Given
        let givens2 = [
            enableRUMAfterAppBecomesActive(userLaunchWithSceneDelegate),
            enableRUMAfterAppBecomesActive(userLaunchWithSceneDelegate) { rumConfig in
                rumConfig.trackBackgroundEvents = true
            },
            enableRUMAfterAppBecomesActive(userLaunchWithAppDelegate),
            enableRUMAfterAppBecomesActive(userLaunchWithAppDelegate) { rumConfig in
                rumConfig.trackBackgroundEvents = true
            }
        ]

        for given in givens2 {
            // When
            let when = given.when(.appEntersBackground(after: dt1))

            // When
            let session = try when.then().takeSingle()
            XCTAssertNil(session.ttidEvent)
            XCTAssertNil(session.timeToInitialDisplay)
            DDAssertEqual(session.sessionStartDate, processLaunchDate + timeToAppBecomeActive + timeToSDKInit, accuracy: accuracy)
            DDAssertEqual(session.duration, dt1, accuracy: accuracy)
            XCTAssertEqual(session.sessionPrecondition, .userAppLaunch)
            XCTAssertEqual(session.views.count, 1)
            XCTAssertEqual(session.views[0].name, applicationLaunchViewName)
            DDAssertEqual(session.views[0].duration, dt1, accuracy: accuracy)
        }
    }

    func testGivenUserLaunch_whenManualViewIsTracked() throws {
        // Given
        let givens1 = [
            enableRUMBeforeFirstFrame(userLaunchWithSceneDelegate),
            enableRUMBeforeFirstFrame(userLaunchWithSceneDelegate) { rumConfig in
                rumConfig.trackBackgroundEvents = true
            },
            enableRUMBeforeFirstFrame(userLaunchWithAppDelegate),
            enableRUMBeforeFirstFrame(userLaunchWithAppDelegate) { rumConfig in
                rumConfig.trackBackgroundEvents = true
            }
        ]

        for given in givens1 {
            // When
            let when1 = given
                .when(.startManualView(after: dt1, viewName: manualViewName))
                .and(.stopManualView(after: dt2))
            let when2 = given
                .when(.startManualView(after: dt1, viewName: manualViewName))
                .and(.appEntersBackground(after: dt2))
                .and(.stopManualView(after: 0))

            for when in [when1, when2] {
                // Then
                let session = try when.then().takeSingle()
                #if !os(watchOS)
                XCTAssertNotNil(session.ttidEvent)
                DDAssertEqual(session.timeToInitialDisplay, timeToInitialDisplay, accuracy: accuracy)
                #endif
                DDAssertEqual(session.sessionStartDate, processLaunchDate, accuracy: accuracy)
                DDAssertEqual(session.duration, timeToSDKInit + timeToAppBecomeActive + dt1 + dt2, accuracy: accuracy)
                XCTAssertEqual(session.sessionPrecondition, .userAppLaunch)
                XCTAssertEqual(session.views.count, 2)
                XCTAssertEqual(session.views[0].name, applicationLaunchViewName)
                DDAssertEqual(session.views[0].duration, timeToSDKInit + timeToAppBecomeActive + dt1, accuracy: accuracy)
                XCTAssertEqual(session.views[1].name, manualViewName)
                DDAssertEqual(session.views[1].duration, dt2, accuracy: accuracy)
            }
        }

        // Given
        let givens2 = [
            enableRUMAfterAppBecomesActive(userLaunchWithSceneDelegate),
            enableRUMAfterAppBecomesActive(userLaunchWithSceneDelegate) { rumConfig in
                rumConfig.trackBackgroundEvents = true
            },
            enableRUMAfterAppBecomesActive(userLaunchWithAppDelegate),
            enableRUMAfterAppBecomesActive(userLaunchWithAppDelegate) { rumConfig in
                rumConfig.trackBackgroundEvents = true
            }
        ]

        for given in givens2 {
            // When
            let when1 = given
                .when(.startManualView(after: dt1, viewName: manualViewName))
                .and(.stopManualView(after: dt2))
            let when2 = given
                .when(.startManualView(after: dt1, viewName: manualViewName))
                .and(.appEntersBackground(after: dt2))
                .and(.stopManualView(after: 0))

            for when in [when1, when2] {
                // Then
                let session = try when.then().takeSingle()
                XCTAssertNil(session.ttidEvent)
                XCTAssertNil(session.timeToInitialDisplay)
                DDAssertEqual(session.sessionStartDate, processLaunchDate + timeToAppBecomeActive + timeToSDKInit, accuracy: accuracy)
                DDAssertEqual(session.duration, dt1 + dt2, accuracy: accuracy)
                XCTAssertEqual(session.sessionPrecondition, .userAppLaunch)
                XCTAssertEqual(session.views.count, 2)
                XCTAssertEqual(session.views[0].name, applicationLaunchViewName)
                DDAssertEqual(session.views[0].duration, dt1, accuracy: accuracy)
                XCTAssertEqual(session.views[1].name, manualViewName)
                DDAssertEqual(session.views[1].duration, dt2, accuracy: accuracy)
            }
        }
    }

    func testGivenUserLaunch_whenAutomaticViewIsTracked() throws {
        #if os(watchOS)
        throw XCTSkip("This test is not available on watchOS")
        #else
        // Given
        let givens1 = [
            enableRUMBeforeFirstFrame(userLaunchWithSceneDelegate) { rumConfig in
                rumConfig.uiKitViewsPredicate = DefaultUIKitRUMViewsPredicate()
            },
            enableRUMBeforeFirstFrame(userLaunchWithSceneDelegate) { rumConfig in
                rumConfig.uiKitViewsPredicate = DefaultUIKitRUMViewsPredicate()
                rumConfig.trackBackgroundEvents = true
            },
            enableRUMBeforeFirstFrame(userLaunchWithAppDelegate) { rumConfig in
                rumConfig.uiKitViewsPredicate = DefaultUIKitRUMViewsPredicate()
            },
            enableRUMBeforeFirstFrame(userLaunchWithAppDelegate) { rumConfig in
                rumConfig.uiKitViewsPredicate = DefaultUIKitRUMViewsPredicate()
                rumConfig.trackBackgroundEvents = true
            }
        ]

        for given in givens1 {
            // When
            let when1 = given
                .when(.startAutomaticView(after: dt1, viewController: automaticView))
                .and(.stopAutomaticView(after: dt2, viewController: automaticView))
            let when2 = given
                .when(.startAutomaticView(after: dt1, viewController: automaticView))
                .and(.appEntersBackground(after: dt2))

            for when in [when1, when2] {
                // Then
                let session = try when.then().takeSingle()
                XCTAssertNotNil(session.ttidEvent)
                DDAssertEqual(session.timeToInitialDisplay, timeToInitialDisplay, accuracy: accuracy)
                DDAssertEqual(session.sessionStartDate, processLaunchDate, accuracy: accuracy)
                DDAssertEqual(session.duration, timeToSDKInit + timeToAppBecomeActive + dt1 + dt2, accuracy: accuracy)
                XCTAssertEqual(session.sessionPrecondition, .userAppLaunch)
                XCTAssertEqual(session.views.count, 2)
                XCTAssertEqual(session.views[0].name, applicationLaunchViewName)
                DDAssertEqual(session.views[0].duration, timeToSDKInit + timeToAppBecomeActive + dt1, accuracy: accuracy)
                XCTAssertEqual(session.views[1].name, automaticViewName)
                DDAssertEqual(session.views[1].duration, dt2, accuracy: accuracy)
            }
        }

        // Given
        let givens2 = [
            enableRUMAfterAppBecomesActive(userLaunchWithSceneDelegate) { rumConfig in
                rumConfig.uiKitViewsPredicate = DefaultUIKitRUMViewsPredicate()
            },
            enableRUMAfterAppBecomesActive(userLaunchWithSceneDelegate) { rumConfig in
                rumConfig.uiKitViewsPredicate = DefaultUIKitRUMViewsPredicate()
                rumConfig.trackBackgroundEvents = true
            },
            enableRUMAfterAppBecomesActive(userLaunchWithAppDelegate) { rumConfig in
                rumConfig.uiKitViewsPredicate = DefaultUIKitRUMViewsPredicate()
            },
            enableRUMAfterAppBecomesActive(userLaunchWithAppDelegate) { rumConfig in
                rumConfig.uiKitViewsPredicate = DefaultUIKitRUMViewsPredicate()
                rumConfig.trackBackgroundEvents = true
            }
        ]

        for given in givens2 {
            // When
            let when1 = given
                .when(.startAutomaticView(after: dt1, viewController: automaticView))
                .and(.stopAutomaticView(after: dt2, viewController: automaticView))
            let when2 = given
                .when(.startAutomaticView(after: dt1, viewController: automaticView))
                .and(.appEntersBackground(after: dt2))

            for when in [when1, when2] {
                let session = try when.then().takeSingle()
                XCTAssertNil(session.ttidEvent)
                XCTAssertNil(session.timeToInitialDisplay)
                DDAssertEqual(session.sessionStartDate, processLaunchDate + timeToAppBecomeActive + timeToSDKInit, accuracy: accuracy)
                DDAssertEqual(session.duration, dt1 + dt2, accuracy: accuracy)
                XCTAssertEqual(session.sessionPrecondition, .userAppLaunch)
                XCTAssertEqual(session.views.count, 2)
                XCTAssertEqual(session.views[0].name, applicationLaunchViewName)
                DDAssertEqual(session.views[0].duration, dt1, accuracy: accuracy)
                XCTAssertEqual(session.views[1].name, automaticViewName)
                DDAssertEqual(session.views[1].duration, dt2, accuracy: accuracy)
            }
        }
        #endif
    }

    func testGivenUserLaunch_whenActionsAreTracked() throws {
        // Given
        let givens1 = [
            enableRUMBeforeFirstFrame(userLaunchWithSceneDelegate),
            enableRUMBeforeFirstFrame(userLaunchWithSceneDelegate) { rumConfig in
                rumConfig.trackBackgroundEvents = true
            },
            enableRUMBeforeFirstFrame(userLaunchWithAppDelegate),
            enableRUMBeforeFirstFrame(userLaunchWithAppDelegate) { rumConfig in
                rumConfig.trackBackgroundEvents = true
            }
        ]

        for given in givens1 {
            // When
            let when1 = given
                .when(.trackTwoActions(after1: dt1, after2: dt2))
            let when2 = given
                .when(.trackTwoActions(after1: dt1, after2: dt2))
                .and(.appEntersBackground(after: 0))

            for when in [when1, when2] {
                // Then
                let session = try when.then().takeSingle()
                #if !os(watchOS)
                XCTAssertNotNil(session.ttidEvent)
                DDAssertEqual(session.timeToInitialDisplay, timeToInitialDisplay, accuracy: accuracy)
                #endif
                DDAssertEqual(session.sessionStartDate, processLaunchDate, accuracy: accuracy)
                DDAssertEqual(session.duration, timeToSDKInit + timeToAppBecomeActive + dt1 + dt2, accuracy: accuracy)
                XCTAssertEqual(session.sessionPrecondition, .userAppLaunch)
                XCTAssertEqual(session.views.count, 1)
                XCTAssertEqual(session.views[0].name, applicationLaunchViewName)
                DDAssertEqual(session.views[0].duration, timeToSDKInit + timeToAppBecomeActive + dt1 + dt2, accuracy: accuracy)
                XCTAssertNotNil(session.views[0].actionEvents.first(where: { $0.action.target?.name == "CustomAction1" }))
                XCTAssertNotNil(session.views[0].actionEvents.first(where: { $0.action.target?.name == "CustomAction2" }))
            }
        }

        // Given
        let givens2 = [
            enableRUMAfterAppBecomesActive(userLaunchWithSceneDelegate),
            enableRUMAfterAppBecomesActive(userLaunchWithSceneDelegate) { rumConfig in
                rumConfig.trackBackgroundEvents = true
            },
            enableRUMAfterAppBecomesActive(userLaunchWithAppDelegate),
            enableRUMAfterAppBecomesActive(userLaunchWithAppDelegate) { rumConfig in
                rumConfig.trackBackgroundEvents = true
            }
        ]

        for given in givens2 {
            // When
            let when1 = given
                .when(.trackTwoActions(after1: dt1, after2: dt2))
            let when2 = given
                .when(.trackTwoActions(after1: dt1, after2: dt2))
                .and(.appEntersBackground(after: 0))

            for when in [when1, when2] {
                let session = try when.then().takeSingle()
                XCTAssertNil(session.ttidEvent)
                XCTAssertNil(session.timeToInitialDisplay)
                DDAssertEqual(session.sessionStartDate, processLaunchDate + timeToAppBecomeActive + timeToSDKInit, accuracy: accuracy)
                DDAssertEqual(session.duration, dt1 + dt2, accuracy: accuracy)
                XCTAssertEqual(session.sessionPrecondition, .userAppLaunch)
                XCTAssertEqual(session.views.count, 1)
                XCTAssertEqual(session.views[0].name, applicationLaunchViewName)
                DDAssertEqual(session.views[0].duration, dt1 + dt2, accuracy: accuracy)
                XCTAssertNotNil(session.views[0].actionEvents.first(where: { $0.action.target?.name == "CustomAction1" }))
                XCTAssertNotNil(session.views[0].actionEvents.first(where: { $0.action.target?.name == "CustomAction2" }))
            }
        }
    }

    func testGivenUserLaunch_whenResourceIsTracked() throws {
        // Given
        let givens1 = [
            enableRUMBeforeFirstFrame(userLaunchWithSceneDelegate),
            enableRUMBeforeFirstFrame(userLaunchWithSceneDelegate) { rumConfig in
                rumConfig.trackBackgroundEvents = true
            },
            enableRUMBeforeFirstFrame(userLaunchWithAppDelegate),
            enableRUMBeforeFirstFrame(userLaunchWithAppDelegate) { rumConfig in
                rumConfig.trackBackgroundEvents = true
            }
        ]

        for given in givens1 {
            // When
            let when1 = given
                .when(.trackResource(after: dt1, duration: dt2))
            let when2 = given
                .when(.trackResource(after: dt1, duration: dt2))
                .and(.appEntersBackground(after: 0))

            for when in [when1, when2] {
                // Then
                let session = try when.then().takeSingle()
                #if !os(watchOS)
                XCTAssertNotNil(session.ttidEvent)
                DDAssertEqual(session.timeToInitialDisplay, timeToInitialDisplay, accuracy: accuracy)
                #endif
                DDAssertEqual(session.sessionStartDate, processLaunchDate, accuracy: accuracy)
                DDAssertEqual(session.duration, timeToSDKInit + timeToAppBecomeActive + dt1 + dt2, accuracy: accuracy)
                XCTAssertEqual(session.sessionPrecondition, .userAppLaunch)
                XCTAssertEqual(session.views.count, 1)
                XCTAssertEqual(session.views[0].name, applicationLaunchViewName)
                DDAssertEqual(session.views[0].duration, timeToSDKInit + timeToAppBecomeActive + dt1 + dt2, accuracy: accuracy)
                XCTAssertNotNil(session.views[0].resourceEvents.first(where: { $0.resource.url == "https://resource.url" }))
            }
        }

        // Given
        let givens2 = [
            enableRUMAfterAppBecomesActive(userLaunchWithSceneDelegate),
            enableRUMAfterAppBecomesActive(userLaunchWithSceneDelegate) { rumConfig in
                rumConfig.trackBackgroundEvents = true
            },
            enableRUMAfterAppBecomesActive(userLaunchWithAppDelegate),
            enableRUMAfterAppBecomesActive(userLaunchWithAppDelegate) { rumConfig in
                rumConfig.trackBackgroundEvents = true
            }
        ]

        for given in givens2 {
            // When
            let when1 = given
                .when(.trackResource(after: dt1, duration: dt2))
            let when2 = given
                .when(.trackResource(after: dt1, duration: dt2))
                .and(.appEntersBackground(after: 0))

            for when in [when1, when2] {
                // Then
                let session = try when.then().takeSingle()
                XCTAssertNil(session.ttidEvent)
                XCTAssertNil(session.timeToInitialDisplay)
                DDAssertEqual(session.sessionStartDate, processLaunchDate + timeToAppBecomeActive + timeToSDKInit, accuracy: accuracy)
                DDAssertEqual(session.duration, dt1 + dt2, accuracy: accuracy)
                XCTAssertEqual(session.sessionPrecondition, .userAppLaunch)
                XCTAssertEqual(session.views.count, 1)
                XCTAssertEqual(session.views[0].name, applicationLaunchViewName)
                DDAssertEqual(session.views[0].duration, dt1 + dt2, accuracy: accuracy)
                XCTAssertNotNil(session.views[0].resourceEvents.first(where: { $0.resource.url == "https://resource.url" }))
            }
        }
    }

    func testGivenUserLaunch_whenLongTasksAreTracked() throws {
        // Given
        let givens1 = [
            enableRUMBeforeFirstFrame(userLaunchWithSceneDelegate),
            enableRUMBeforeFirstFrame(userLaunchWithSceneDelegate) { rumConfig in
                rumConfig.trackBackgroundEvents = true
            },
            enableRUMBeforeFirstFrame(userLaunchWithAppDelegate),
            enableRUMBeforeFirstFrame(userLaunchWithAppDelegate) { rumConfig in
                rumConfig.trackBackgroundEvents = true
            }
        ]

        for given in givens1 {
            // When
            let when1 = given
                .when(.trackTwoLongTasks(after1: dt1, after2: dt2))
            let when2 = given
                .when(.trackTwoLongTasks(after1: dt1, after2: dt2))
                .and(.appEntersBackground(after: 0))

            for when in [when1, when2] {
                // Then
                let session = try when.then().takeSingle()
                #if !os(watchOS)
                XCTAssertNotNil(session.ttidEvent)
                DDAssertEqual(session.timeToInitialDisplay, timeToInitialDisplay, accuracy: accuracy)
                #endif
                DDAssertEqual(session.sessionStartDate, processLaunchDate, accuracy: accuracy)
                DDAssertEqual(session.duration, timeToSDKInit + timeToAppBecomeActive + dt1 + dt2, accuracy: accuracy)
                XCTAssertEqual(session.sessionPrecondition, .userAppLaunch)
                XCTAssertEqual(session.views.count, 1)
                XCTAssertEqual(session.views[0].name, applicationLaunchViewName)
                DDAssertEqual(session.views[0].duration, timeToSDKInit + timeToAppBecomeActive + dt1 + dt2, accuracy: accuracy)
                XCTAssertEqual(session.views[0].latestViewEvent?.view.longTask?.count, 2)
            }
        }

        // Given
        let givens2 = [
            enableRUMAfterAppBecomesActive(userLaunchWithSceneDelegate),
            enableRUMAfterAppBecomesActive(userLaunchWithSceneDelegate) { rumConfig in
                rumConfig.trackBackgroundEvents = true
            },
            enableRUMAfterAppBecomesActive(userLaunchWithAppDelegate),
            enableRUMAfterAppBecomesActive(userLaunchWithAppDelegate) { rumConfig in
                rumConfig.trackBackgroundEvents = true
            }
        ]

        for given in givens2 {
            // When
            let when1 = given
                .when(.trackTwoLongTasks(after1: dt1, after2: dt2))
            let when2 = given
                .when(.trackTwoLongTasks(after1: dt1, after2: dt2))
                .and(.appEntersBackground(after: 0))

            for when in [when1, when2] {
                // Then
                let session = try when.then().takeSingle()
                XCTAssertNil(session.ttidEvent)
                XCTAssertNil(session.timeToInitialDisplay)
                DDAssertEqual(session.sessionStartDate, processLaunchDate + timeToAppBecomeActive + timeToSDKInit, accuracy: accuracy)
                DDAssertEqual(session.duration, dt1 + dt2, accuracy: accuracy)
                XCTAssertEqual(session.sessionPrecondition, .userAppLaunch)
                XCTAssertEqual(session.views.count, 1)
                XCTAssertEqual(session.views[0].name, applicationLaunchViewName)
                DDAssertEqual(session.views[0].duration, dt1 + dt2, accuracy: accuracy)
                XCTAssertEqual(session.views[0].latestViewEvent?.view.longTask?.count, 2)
            }
        }
    }

    // MARK: - OS Prewarm Launch

    @available(tvOS, unavailable)
    private var osPrewarmLaunch: AppRunner.ProcessLaunchType { .osPrewarm(processLaunchDate: processLaunchDate, runtimeLoadDate: runtimeLoadDate) }

    func testGivenOSPrewarmLaunch_whenNoEventIsTracked() throws {
        #if os(tvOS) || os(watchOS)
        throw XCTSkip("This test is not available on tvOS nor watchOS")
        #else
        // Given
        let given1 = enableRUMBeforeAppBecomesActive(osPrewarmLaunch)
        let given2 = enableRUMBeforeAppBecomesActive(osPrewarmLaunch) { rumConfig in
            rumConfig.trackBackgroundEvents = true
        }

        for given in [given1, given2] {
            // When
            let when = given.when(.appEntersBackground(after: dt1))

            // When
            let sessions = try when.then()
            XCTAssertTrue(sessions.isEmpty)
        }

        // Given
        let given3 = enableRUMAfterAppBecomesActive(osPrewarmLaunch)
        let given4 = enableRUMAfterAppBecomesActive(osPrewarmLaunch) { rumConfig in
            rumConfig.trackBackgroundEvents = true
        }

        for given in [given3, given4] {
            // When
            let when = given.when(.appEntersBackground(after: dt1))

            // When
            let session = try when.then().takeSingle()
            XCTAssertNil(session.ttidEvent)
            XCTAssertNil(session.timeToInitialDisplay)
            DDAssertEqual(session.sessionStartDate, processLaunchDate + timeToAppBecomeActive + timeToSDKInit, accuracy: accuracy)
            DDAssertEqual(session.duration, dt1, accuracy: accuracy)
            XCTAssertEqual(session.sessionPrecondition, .userAppLaunch)
            XCTAssertEqual(session.views.count, 1)
            XCTAssertEqual(session.views[0].name, applicationLaunchViewName)
            DDAssertEqual(session.views[0].duration, dt1, accuracy: accuracy)
        }
        #endif
    }

    func testGivenOSPrewarmLaunch_whenManualViewIsTracked() throws {
        #if os(tvOS) || os(watchOS)
        throw XCTSkip("This test is not available on tvOS nor watchOS")
        #else
        // Given
        let given1 = enableRUMBeforeFirstFrame(osPrewarmLaunch)
        let given2 = enableRUMBeforeFirstFrame(osPrewarmLaunch) { rumConfig in
            rumConfig.trackBackgroundEvents = true
        }

        for given in [given1, given2] {
            // When
            let when1 = given
                .when(.startManualView(after: dt1, viewName: manualViewName))
                .and(.stopManualView(after: dt2))
            let when2 = given
                .when(.startManualView(after: dt1, viewName: manualViewName))
                .and(.appEntersBackground(after: dt2))
                .and(.stopManualView(after: 0))

            for when in [when1, when2] {
                // Then
                let session = try when.then().takeSingle()
                XCTAssertNotNil(session.ttidEvent)
                DDAssertEqual(session.timeToInitialDisplay, preWarmedTimeToInitialDisplay, accuracy: accuracy)
                DDAssertEqual(session.sessionStartDate, processLaunchDate + timeToSDKInit + timeToAppBecomeActive + dt1, accuracy: accuracy)
                DDAssertEqual(session.duration, dt2, accuracy: accuracy)
                XCTAssertEqual(session.sessionPrecondition, .prewarm)
                XCTAssertEqual(session.views.count, 1)
                XCTAssertEqual(session.views[0].name, manualViewName)
                DDAssertEqual(session.views[0].duration, dt2, accuracy: accuracy)
            }
        }

        // Given
        let given3 = enableRUMAfterAppBecomesActive(osPrewarmLaunch)
        let given4 = enableRUMAfterAppBecomesActive(osPrewarmLaunch) { rumConfig in
            rumConfig.trackBackgroundEvents = true
        }

        for given in [given3, given4] {
            // When
            let when1 = given
                .when(.startManualView(after: dt1, viewName: manualViewName))
                .and(.stopManualView(after: dt2))
            let when2 = given
                .when(.startManualView(after: dt1, viewName: manualViewName))
                .and(.appEntersBackground(after: dt2))
                .and(.stopManualView(after: 0))

            for when in [when1, when2] {
                // Then
                let session = try when.then().takeSingle()
                XCTAssertNil(session.ttidEvent)
                XCTAssertNil(session.timeToInitialDisplay)
                DDAssertEqual(session.sessionStartDate, processLaunchDate + timeToAppBecomeActive + timeToSDKInit, accuracy: accuracy)
                DDAssertEqual(session.duration, dt1 + dt2, accuracy: accuracy)
                XCTAssertEqual(session.sessionPrecondition, .userAppLaunch)
                XCTAssertEqual(session.views.count, 2)
                XCTAssertEqual(session.views[0].name, applicationLaunchViewName)
                DDAssertEqual(session.views[0].duration, dt1, accuracy: accuracy)
                XCTAssertEqual(session.views[1].name, manualViewName)
                DDAssertEqual(session.views[1].duration, dt2, accuracy: accuracy)
            }
        }
        #endif
    }

    func testGivenOSPrewarmLaunch_whenAutomaticViewIsTracked() throws {
        #if os(tvOS) || os(watchOS)
        throw XCTSkip("This test is not available on tvOS nor watchOS")
        #else
        // Given
        let given1 = enableRUMBeforeFirstFrame(osPrewarmLaunch) { rumConfig in
            rumConfig.uiKitViewsPredicate = DefaultUIKitRUMViewsPredicate()
        }
        let given2 = enableRUMBeforeFirstFrame(osPrewarmLaunch) { rumConfig in
            rumConfig.uiKitViewsPredicate = DefaultUIKitRUMViewsPredicate()
            rumConfig.trackBackgroundEvents = true
        }

        for given in [given1, given2] {
            // When
            let when1 = given
                .when(.startAutomaticView(after: dt1, viewController: automaticView))
                .and(.stopAutomaticView(after: dt2, viewController: automaticView))
            let when2 = given
                .when(.startAutomaticView(after: dt1, viewController: automaticView))
                .and(.appEntersBackground(after: dt2))

            for when in [when1, when2] {
                let session = try when.then().takeSingle()
                XCTAssertNotNil(session.ttidEvent)
                DDAssertEqual(session.timeToInitialDisplay, preWarmedTimeToInitialDisplay, accuracy: accuracy)
                DDAssertEqual(session.sessionStartDate, processLaunchDate + timeToSDKInit + timeToAppBecomeActive + dt1, accuracy: accuracy)
                DDAssertEqual(session.duration, dt2, accuracy: accuracy)
                XCTAssertEqual(session.sessionPrecondition, .prewarm)
                XCTAssertEqual(session.views.count, 1)
                XCTAssertEqual(session.views[0].name, automaticViewName)
                DDAssertEqual(session.views[0].duration, dt2, accuracy: accuracy)
            }
        }

        // Given
        let given3 = enableRUMAfterAppBecomesActive(osPrewarmLaunch) { rumConfig in
            rumConfig.uiKitViewsPredicate = DefaultUIKitRUMViewsPredicate()
        }
        let given4 = enableRUMAfterAppBecomesActive(osPrewarmLaunch) { rumConfig in
            rumConfig.uiKitViewsPredicate = DefaultUIKitRUMViewsPredicate()
            rumConfig.trackBackgroundEvents = true
        }

        for given in [given3, given4] {
            // When
            let when1 = given
                .when(.startAutomaticView(after: dt1, viewController: automaticView))
                .and(.stopAutomaticView(after: dt2, viewController: automaticView))
            let when2 = given
                .when(.startAutomaticView(after: dt1, viewController: automaticView))
                .and(.appEntersBackground(after: dt2))

            for when in [when1, when2] {
                let session = try when.then().takeSingle()
                XCTAssertNil(session.ttidEvent)
                XCTAssertNil(session.timeToInitialDisplay)
                DDAssertEqual(session.sessionStartDate, processLaunchDate + timeToAppBecomeActive + timeToSDKInit, accuracy: accuracy)
                DDAssertEqual(session.duration, dt1 + dt2, accuracy: accuracy)
                XCTAssertEqual(session.sessionPrecondition, .userAppLaunch)
                XCTAssertEqual(session.views.count, 2)
                XCTAssertEqual(session.views[0].name, applicationLaunchViewName)
                DDAssertEqual(session.views[0].duration, dt1, accuracy: accuracy)
                XCTAssertEqual(session.views[1].name, automaticViewName)
                DDAssertEqual(session.views[1].duration, dt2, accuracy: accuracy)
            }
        }
        #endif
    }

    func testGivenOSPrewarmLaunch_whenActionsAreTracked() throws {
        #if os(tvOS) || os(watchOS)
        throw XCTSkip("This test is not available on tvOS nor watchOS")
        #else
        // Given
        let given1 = enableRUMBeforeFirstFrame(osPrewarmLaunch)
        let given2 = enableRUMBeforeFirstFrame(osPrewarmLaunch) { rumConfig in
            rumConfig.trackBackgroundEvents = true
        }

        for given in [given1, given2] {
            // When
            let when1 = given
                .when(.trackTwoActions(after1: dt1, after2: dt2))
            let when2 = given
                .when(.trackTwoActions(after1: dt1, after2: dt2))
                .and(.appEntersBackground(after: 0))

            for when in [when1, when2] {
                let session = try when.then().takeSingle()
                XCTAssertNotNil(session.ttidEvent)
                DDAssertEqual(session.timeToInitialDisplay, preWarmedTimeToInitialDisplay, accuracy: accuracy)
                DDAssertEqual(session.sessionStartDate, processLaunchDate + timeToSDKInit + timeToAppBecomeActive + dt1, accuracy: accuracy)
                DDAssertEqual(session.duration, dt2, accuracy: accuracy)
                XCTAssertEqual(session.sessionPrecondition, .prewarm)
                XCTAssertEqual(session.views.count, 1)
                XCTAssertEqual(session.views[0].name, applicationLaunchViewName)
                DDAssertEqual(session.views[0].duration, dt2, accuracy: accuracy)
                XCTAssertNotNil(session.views[0].actionEvents.first(where: { $0.action.target?.name == "CustomAction1" }))
                XCTAssertNotNil(session.views[0].actionEvents.first(where: { $0.action.target?.name == "CustomAction2" }))
            }
        }

        // Given
        let given3 = enableRUMAfterAppBecomesActive(osPrewarmLaunch)
        let given4 = enableRUMAfterAppBecomesActive(osPrewarmLaunch) { rumConfig in
            rumConfig.trackBackgroundEvents = true
        }

        for given in [given3, given4] {
            // When
            let when1 = given
                .when(.trackTwoActions(after1: dt1, after2: dt2))
            let when2 = given
                .when(.trackTwoActions(after1: dt1, after2: dt2))
                .and(.appEntersBackground(after: 0))

            for when in [when1, when2] {
                let session = try when.then().takeSingle()
                XCTAssertNil(session.ttidEvent)
                XCTAssertNil(session.timeToInitialDisplay)
                DDAssertEqual(session.sessionStartDate, processLaunchDate + timeToAppBecomeActive + timeToSDKInit, accuracy: accuracy)
                DDAssertEqual(session.duration, dt1 + dt2, accuracy: accuracy)
                XCTAssertEqual(session.sessionPrecondition, .userAppLaunch)
                XCTAssertEqual(session.views.count, 1)
                XCTAssertEqual(session.views[0].name, applicationLaunchViewName)
                DDAssertEqual(session.views[0].duration, dt1 + dt2, accuracy: accuracy)
                XCTAssertNotNil(session.views[0].actionEvents.first(where: { $0.action.target?.name == "CustomAction1" }))
                XCTAssertNotNil(session.views[0].actionEvents.first(where: { $0.action.target?.name == "CustomAction2" }))
            }
        }
        #endif
    }

    func testGivenOSPrewarmLaunch_whenResourceIsTracked() throws {
        #if os(tvOS) || os(watchOS)
        throw XCTSkip("This test is not available on tvOS nor watchOS")
        #else
        // Given
        let given1 = enableRUMBeforeFirstFrame(osPrewarmLaunch)
        let given2 = enableRUMBeforeFirstFrame(osPrewarmLaunch) { rumConfig in
            rumConfig.trackBackgroundEvents = true
        }

        for given in [given1, given2] {
            // When
            let when1 = given
                .when(.trackResource(after: dt1, duration: dt2))
            let when2 = given
                .when(.trackResource(after: dt1, duration: dt2))
                .and(.appEntersBackground(after: 0))

            for when in [when1, when2] {
                let session = try when.then().takeSingle()
                XCTAssertNotNil(session.ttidEvent)
                DDAssertEqual(session.timeToInitialDisplay, preWarmedTimeToInitialDisplay, accuracy: accuracy)
                DDAssertEqual(session.sessionStartDate, processLaunchDate + timeToSDKInit + timeToAppBecomeActive + dt1, accuracy: accuracy)
                DDAssertEqual(session.duration, dt2, accuracy: accuracy)
                XCTAssertEqual(session.sessionPrecondition, .prewarm)
                XCTAssertEqual(session.views.count, 1)
                XCTAssertEqual(session.views[0].name, applicationLaunchViewName)
                DDAssertEqual(session.views[0].duration, dt2, accuracy: accuracy)
                XCTAssertNotNil(session.views[0].resourceEvents.first(where: { $0.resource.url == "https://resource.url" }))
            }
        }

        // Given
        let given3 = enableRUMAfterAppBecomesActive(osPrewarmLaunch)
        let given4 = enableRUMAfterAppBecomesActive(osPrewarmLaunch) { rumConfig in
            rumConfig.trackBackgroundEvents = true
        }

        for given in [given3, given4] {
            // When
            let when1 = given
                .when(.trackResource(after: dt1, duration: dt2))
            let when2 = given
                .when(.trackResource(after: dt1, duration: dt2))
                .and(.appEntersBackground(after: 0))

            for when in [when1, when2] {
                let session = try when.then().takeSingle()
                XCTAssertNil(session.ttidEvent)
                XCTAssertNil(session.timeToInitialDisplay)
                DDAssertEqual(session.sessionStartDate, processLaunchDate + timeToAppBecomeActive + timeToSDKInit, accuracy: accuracy)
                DDAssertEqual(session.duration, dt1 + dt2, accuracy: accuracy)
                XCTAssertEqual(session.sessionPrecondition, .userAppLaunch)
                XCTAssertEqual(session.views.count, 1)
                XCTAssertEqual(session.views[0].name, applicationLaunchViewName)
                DDAssertEqual(session.views[0].duration, dt1 + dt2, accuracy: accuracy)
                XCTAssertNotNil(session.views[0].resourceEvents.first(where: { $0.resource.url == "https://resource.url" }))
            }
        }
        #endif
    }

    func testGivenOSPrewarmLaunch_whenLongTasksAreTracked() throws {
        #if os(tvOS) || os(watchOS)
        throw XCTSkip("This test is not available on tvOS nor watchOS")
        #else
        // Given
        let given1 = enableRUMBeforeFirstFrame(osPrewarmLaunch)
        let given2 = enableRUMBeforeFirstFrame(osPrewarmLaunch) { rumConfig in
            rumConfig.trackBackgroundEvents = true
        }

        for given in [given1, given2] {
            // When
            let when1 = given
                .when(.trackTwoLongTasks(after1: dt1, after2: dt2))
            let when2 = given
                .when(.trackTwoLongTasks(after1: dt1, after2: dt2))
                .and(.appEntersBackground(after: 0))

            for when in [when1, when2] {
                // Then
                let session = try when.then().takeSingle()
                XCTAssertNotNil(session.ttidEvent)
                DDAssertEqual(session.timeToInitialDisplay, preWarmedTimeToInitialDisplay, accuracy: accuracy)
                DDAssertEqual(session.sessionStartDate, processLaunchDate + timeToSDKInit + timeToAppBecomeActive + dt1, accuracy: accuracy)
                DDAssertEqual(session.duration, dt2, accuracy: accuracy)
                XCTAssertEqual(session.sessionPrecondition, .prewarm)
                XCTAssertEqual(session.views.count, 1)
                XCTAssertEqual(session.views[0].name, applicationLaunchViewName)
                DDAssertEqual(session.views[0].duration, dt2, accuracy: accuracy)
                XCTAssertEqual(session.views[0].viewEvents.last?.view.longTask?.count, 2)
            }
        }

        // Given
        let given3 = enableRUMAfterAppBecomesActive(osPrewarmLaunch)
        let given4 = enableRUMAfterAppBecomesActive(osPrewarmLaunch) { rumConfig in
            rumConfig.trackBackgroundEvents = true
        }

        for given in [given3, given4] {
            // When
            let when1 = given
                .when(.trackTwoLongTasks(after1: dt1, after2: dt2))
            let when2 = given
                .when(.trackTwoLongTasks(after1: dt1, after2: dt2))
                .and(.appEntersBackground(after: 0))

            for when in [when1, when2] {
                // Then
                let session = try when.then().takeSingle()
                XCTAssertNil(session.ttidEvent)
                XCTAssertNil(session.timeToInitialDisplay)
                DDAssertEqual(session.sessionStartDate, processLaunchDate + timeToAppBecomeActive + timeToSDKInit, accuracy: accuracy)
                DDAssertEqual(session.duration, dt1 + dt2, accuracy: accuracy)
                XCTAssertEqual(session.sessionPrecondition, .userAppLaunch)
                XCTAssertEqual(session.views.count, 1)
                XCTAssertEqual(session.views[0].name, applicationLaunchViewName)
                DDAssertEqual(session.views[0].duration, dt1 + dt2, accuracy: accuracy)
            }
        }
        #endif
    }

    // MARK: - Background Launch

    private var backgroundLaunch: AppRunner.ProcessLaunchType { .backgroundLaunch(processLaunchDate: processLaunchDate) }

    func testGivenBackgroundLaunch_whenNoEventIsTracked() throws {
        #if os(tvOS) || os(watchOS)
        throw XCTSkip("This test is not available on tvOS and watchOS")
        #else
        // Given
        let given1 = enableRUMBeforeFirstFrame(backgroundLaunch)
        let given2 = enableRUMBeforeFirstFrame(backgroundLaunch) { rumConfig in
            rumConfig.trackBackgroundEvents = true
        }

        for given in [given1, given2] {
            // When
            let when = given.when(.appEntersBackground(after: dt1))

            // When
            let sessions = try when.then()
            XCTAssertTrue(sessions.isEmpty)
        }

        // Given
        let given3 = enableRUMAfterAppBecomesActive(backgroundLaunch)
        let given4 = enableRUMAfterAppBecomesActive(backgroundLaunch) { rumConfig in
            rumConfig.trackBackgroundEvents = true
        }

        for given in [given3, given4] {
            // When
            let when = given.when(.appEntersBackground(after: dt1))

            // When
            let session = try when.then().takeSingle()
            XCTAssertNil(session.ttidEvent)
            XCTAssertNil(session.timeToInitialDisplay)
            DDAssertEqual(session.sessionStartDate, processLaunchDate + timeToAppBecomeActive + timeToSDKInit, accuracy: accuracy)
            DDAssertEqual(session.duration, dt1, accuracy: accuracy)
            XCTAssertEqual(session.sessionPrecondition, .userAppLaunch)
            XCTAssertEqual(session.views.count, 1)
            XCTAssertEqual(session.views[0].name, applicationLaunchViewName)
            DDAssertEqual(session.views[0].duration, dt1, accuracy: accuracy)
        }
        #endif
    }

    func testGivenBackgroundLaunch_whenManualViewIsTracked() throws {
        #if os(tvOS) || os(watchOS)
        throw XCTSkip("This test is not available on tvOS and watchOS")
        #else
        // Given
        let given1 = enableRUMBeforeFirstFrame(backgroundLaunch)
        let given2 = enableRUMBeforeFirstFrame(backgroundLaunch) { rumConfig in
            rumConfig.trackBackgroundEvents = true
        }

        for given in [given1, given2] {
            // When
            let when1 = given
                .when(.startManualView(after: dt1, viewName: manualViewName))
                .and(.stopManualView(after: dt2))
            let when2 = given
                .when(.startManualView(after: dt1, viewName: manualViewName))
                .and(.appEntersBackground(after: dt2))
                .and(.stopManualView(after: 0))

            for when in [when1, when2] {
                // Then
                let session = try when.then().takeSingle()
                XCTAssertNil(session.ttidEvent)
                XCTAssertNil(session.timeToInitialDisplay)
                DDAssertEqual(session.sessionStartDate, processLaunchDate + timeToSDKInit + timeToAppBecomeActive + dt1, accuracy: accuracy)
                DDAssertEqual(session.duration, dt2, accuracy: accuracy)
                XCTAssertEqual(session.sessionPrecondition, .backgroundLaunch)
                XCTAssertEqual(session.views.count, 1)
                XCTAssertEqual(session.views[0].name, manualViewName)
                DDAssertEqual(session.views[0].duration, dt2, accuracy: accuracy)
            }
        }

        // Given
        let given3 = enableRUMAfterAppBecomesActive(backgroundLaunch)
        let given4 = enableRUMAfterAppBecomesActive(backgroundLaunch) { rumConfig in
            rumConfig.trackBackgroundEvents = true
        }

        for given in [given3, given4] {
            // When
            let when1 = given
                .when(.startManualView(after: dt1, viewName: manualViewName))
                .and(.stopManualView(after: dt2))
            let when2 = given
                .when(.startManualView(after: dt1, viewName: manualViewName))
                .and(.appEntersBackground(after: dt2))
                .and(.stopManualView(after: 0))

            for when in [when1, when2] {
                // Then
                let session = try when.then().takeSingle()
                XCTAssertNil(session.timeToInitialDisplay)
                DDAssertEqual(session.sessionStartDate, processLaunchDate + timeToAppBecomeActive + timeToSDKInit, accuracy: accuracy)
                DDAssertEqual(session.duration, dt1 + dt2, accuracy: accuracy)
                XCTAssertEqual(session.sessionPrecondition, .userAppLaunch)
                XCTAssertEqual(session.views.count, 2)
                XCTAssertEqual(session.views[0].name, applicationLaunchViewName)
                DDAssertEqual(session.views[0].duration, dt1, accuracy: accuracy)
                XCTAssertEqual(session.views[1].name, manualViewName)
                DDAssertEqual(session.views[1].duration, dt2, accuracy: accuracy)
            }
        }
        #endif
    }

    func testGivenBackgroundLaunch_whenAutomaticViewIsTracked() throws {
        #if os(tvOS) || os(watchOS)
        throw XCTSkip("This test is not available on tvOS nor watchOS")
        #else
        // Given
        let given1 = enableRUMBeforeFirstFrame(backgroundLaunch) { rumConfig in
            rumConfig.uiKitViewsPredicate = DefaultUIKitRUMViewsPredicate()
        }
        let given2 = enableRUMBeforeFirstFrame(backgroundLaunch) { rumConfig in
            rumConfig.uiKitViewsPredicate = DefaultUIKitRUMViewsPredicate()
            rumConfig.trackBackgroundEvents = true
        }

        for given in [given1, given2] {
            // When
            let when1 = given
                .when(.startAutomaticView(after: dt1, viewController: automaticView))
                .and(.stopAutomaticView(after: dt2, viewController: automaticView))
            let when2 = given
                .when(.startAutomaticView(after: dt1, viewController: automaticView))
                .and(.appEntersBackground(after: dt2))

            for when in [when1, when2] {
                let session = try when.then().takeSingle()
                XCTAssertNil(session.timeToInitialDisplay)
                XCTAssertNil(session.ttidEvent)
                DDAssertEqual(session.sessionStartDate, processLaunchDate + timeToSDKInit + timeToAppBecomeActive + dt1, accuracy: accuracy)
                DDAssertEqual(session.duration, dt2, accuracy: accuracy)
                XCTAssertEqual(session.sessionPrecondition, .backgroundLaunch)
                XCTAssertEqual(session.views.count, 1)
                XCTAssertEqual(session.views[0].name, automaticViewName)
                DDAssertEqual(session.views[0].duration, dt2, accuracy: accuracy)
            }
        }

        // Given
        let given3 = enableRUMAfterAppBecomesActive(backgroundLaunch) { rumConfig in
            rumConfig.uiKitViewsPredicate = DefaultUIKitRUMViewsPredicate()
        }
        let given4 = enableRUMAfterAppBecomesActive(backgroundLaunch) { rumConfig in
            rumConfig.uiKitViewsPredicate = DefaultUIKitRUMViewsPredicate()
            rumConfig.trackBackgroundEvents = true
        }

        for given in [given3, given4] {
            // When
            let when1 = given
                .when(.startAutomaticView(after: dt1, viewController: automaticView))
                .and(.stopAutomaticView(after: dt2, viewController: automaticView))
            let when2 = given
                .when(.startAutomaticView(after: dt1, viewController: automaticView))
                .and(.appEntersBackground(after: dt2))

            for when in [when1, when2] {
                let session = try when.then().takeSingle()
                XCTAssertNil(session.ttidEvent)
                XCTAssertNil(session.timeToInitialDisplay)
                DDAssertEqual(session.sessionStartDate, processLaunchDate + timeToAppBecomeActive + timeToSDKInit, accuracy: accuracy)
                DDAssertEqual(session.duration, dt1 + dt2, accuracy: accuracy)
                XCTAssertEqual(session.sessionPrecondition, .userAppLaunch)
                XCTAssertEqual(session.views.count, 2)
                XCTAssertEqual(session.views[0].name, applicationLaunchViewName)
                DDAssertEqual(session.views[0].duration, dt1, accuracy: accuracy)
                XCTAssertEqual(session.views[1].name, automaticViewName)
                DDAssertEqual(session.views[1].duration, dt2, accuracy: accuracy)
            }
        }
        #endif
    }

    func testGivenBackgroundLaunch_whenActionsAreTracked() throws {
        #if os(tvOS) || os(watchOS)
        throw XCTSkip("This test is not available on tvOS and watchOS")
        #else
        // Given
        let given1 = enableRUMBeforeFirstFrame(backgroundLaunch)
        let given2 = enableRUMBeforeFirstFrame(backgroundLaunch) { rumConfig in
            rumConfig.trackBackgroundEvents = true
        }

        for given in [given1, given2] {
            // When
            let when1 = given
                .when(.trackTwoActions(after1: dt1, after2: dt2))
            let when2 = given
                .when(.trackTwoActions(after1: dt1, after2: dt2))
                .and(.appEntersBackground(after: 0))

            for when in [when1, when2] {
                let session = try when.then().takeSingle()
                XCTAssertNil(session.timeToInitialDisplay)
                XCTAssertNil(session.ttidEvent)
                DDAssertEqual(session.sessionStartDate, processLaunchDate + timeToSDKInit + timeToAppBecomeActive + dt1, accuracy: accuracy)
                DDAssertEqual(session.duration, dt2, accuracy: accuracy)
                XCTAssertEqual(session.sessionPrecondition, .backgroundLaunch)
                XCTAssertEqual(session.views.count, 1)
                XCTAssertEqual(session.views[0].name, applicationLaunchViewName)
                DDAssertEqual(session.views[0].duration, dt2, accuracy: accuracy)
                XCTAssertNotNil(session.views[0].actionEvents.first(where: { $0.action.target?.name == "CustomAction1" }))
                XCTAssertNotNil(session.views[0].actionEvents.first(where: { $0.action.target?.name == "CustomAction2" }))
            }
        }

        // Given
        let given3 = enableRUMAfterAppBecomesActive(backgroundLaunch)
        let given4 = enableRUMAfterAppBecomesActive(backgroundLaunch) { rumConfig in
            rumConfig.trackBackgroundEvents = true
        }

        for given in [given3, given4] {
            // When
            let when1 = given
                .when(.trackTwoActions(after1: dt1, after2: dt2))
            let when2 = given
                .when(.trackTwoActions(after1: dt1, after2: dt2))
                .and(.appEntersBackground(after: 0))

            for when in [when1, when2] {
                let session = try when.then().takeSingle()
                XCTAssertNil(session.ttidEvent)
                XCTAssertNil(session.timeToInitialDisplay)
                DDAssertEqual(session.sessionStartDate, processLaunchDate + timeToAppBecomeActive + timeToSDKInit, accuracy: accuracy)
                DDAssertEqual(session.duration, dt1 + dt2, accuracy: accuracy)
                XCTAssertEqual(session.sessionPrecondition, .userAppLaunch)
                XCTAssertEqual(session.views.count, 1)
                XCTAssertEqual(session.views[0].name, applicationLaunchViewName)
                DDAssertEqual(session.views[0].duration, dt1 + dt2, accuracy: accuracy)
                XCTAssertNotNil(session.views[0].actionEvents.first(where: { $0.action.target?.name == "CustomAction1" }))
                XCTAssertNotNil(session.views[0].actionEvents.first(where: { $0.action.target?.name == "CustomAction2" }))
            }
        }
        #endif
    }

    func testGivenBackgroundLaunch_whenResourceIsTracked() throws {
        #if os(tvOS) || os(watchOS)
        throw XCTSkip("This test is not available on tvOS and watchOS")
        #else
        // Given
        let given1 = enableRUMBeforeFirstFrame(backgroundLaunch)
        let given2 = enableRUMBeforeFirstFrame(backgroundLaunch) { rumConfig in
            rumConfig.trackBackgroundEvents = true
        }

        for given in [given1, given2] {
            // When
            let when1 = given
                .when(.trackResource(after: dt1, duration: dt2))
            let when2 = given
                .when(.trackResource(after: dt1, duration: dt2))
                .and(.appEntersBackground(after: 0))

            for when in [when1, when2] {
                let session = try when.then().takeSingle()
                XCTAssertNil(session.timeToInitialDisplay)
                XCTAssertNil(session.ttidEvent)
                DDAssertEqual(session.sessionStartDate, processLaunchDate + timeToSDKInit + timeToAppBecomeActive + dt1, accuracy: accuracy)
                DDAssertEqual(session.duration, dt2, accuracy: accuracy)
                XCTAssertEqual(session.sessionPrecondition, .backgroundLaunch)
                XCTAssertEqual(session.views.count, 1)
                XCTAssertEqual(session.views[0].name, applicationLaunchViewName)
                DDAssertEqual(session.views[0].duration, dt2, accuracy: accuracy)
                XCTAssertNotNil(session.views[0].resourceEvents.first(where: { $0.resource.url == "https://resource.url" }))
            }
        }

        // Given
        let given3 = enableRUMAfterAppBecomesActive(backgroundLaunch)
        let given4 = enableRUMAfterAppBecomesActive(backgroundLaunch) { rumConfig in
            rumConfig.trackBackgroundEvents = true
        }

        for given in [given3, given4] {
            // When
            let when1 = given
                .when(.trackResource(after: dt1, duration: dt2))
            let when2 = given
                .when(.trackResource(after: dt1, duration: dt2))
                .and(.appEntersBackground(after: 0))

            for when in [when1, when2] {
                let session = try when.then().takeSingle()
                XCTAssertNil(session.ttidEvent)
                XCTAssertNil(session.timeToInitialDisplay)
                DDAssertEqual(session.sessionStartDate, processLaunchDate + timeToAppBecomeActive + timeToSDKInit, accuracy: accuracy)
                DDAssertEqual(session.duration, dt1 + dt2, accuracy: accuracy)
                XCTAssertEqual(session.sessionPrecondition, .userAppLaunch)
                XCTAssertEqual(session.views.count, 1)
                XCTAssertEqual(session.views[0].name, applicationLaunchViewName)
                DDAssertEqual(session.views[0].duration, dt1 + dt2, accuracy: accuracy)
                XCTAssertNotNil(session.views[0].resourceEvents.first(where: { $0.resource.url == "https://resource.url" }))
            }
        }
        #endif
    }

    func testGivenBackgroundLaunch_whenLongTasksAreTracked() throws {
        #if os(tvOS) || os(watchOS)
        throw XCTSkip("This test is not available on tvOS and watchOS")
        #else
        // Given
        let given1 = enableRUMBeforeFirstFrame(backgroundLaunch)
        let given2 = enableRUMBeforeFirstFrame(backgroundLaunch) { rumConfig in
            rumConfig.trackBackgroundEvents = true
        }

        for given in [given1, given2] {
            // When
            let when1 = given
                .when(.trackTwoLongTasks(after1: dt1, after2: dt2))
            let when2 = given
                .when(.trackTwoLongTasks(after1: dt1, after2: dt2))
                .and(.appEntersBackground(after: 0))

            for when in [when1, when2] {
                // Then
                let session = try when.then().takeSingle()
                XCTAssertNil(session.timeToInitialDisplay)
                XCTAssertNil(session.ttidEvent)
                DDAssertEqual(session.sessionStartDate, processLaunchDate + timeToSDKInit + timeToAppBecomeActive + dt1, accuracy: accuracy)
                DDAssertEqual(session.duration, dt2, accuracy: accuracy)
                XCTAssertEqual(session.sessionPrecondition, .backgroundLaunch)
                XCTAssertEqual(session.views.count, 1)
                XCTAssertEqual(session.views[0].name, applicationLaunchViewName)
                DDAssertEqual(session.views[0].duration, dt2, accuracy: accuracy)
                XCTAssertEqual(session.views[0].viewEvents.last?.view.longTask?.count, 2)
            }
        }

        // Given
        let given3 = enableRUMAfterAppBecomesActive(backgroundLaunch)
        let given4 = enableRUMAfterAppBecomesActive(backgroundLaunch) { rumConfig in
            rumConfig.trackBackgroundEvents = true
        }

        for given in [given3, given4] {
            // When
            let when1 = given
                .when(.trackTwoLongTasks(after1: dt1, after2: dt2))
            let when2 = given
                .when(.trackTwoLongTasks(after1: dt1, after2: dt2))
                .and(.appEntersBackground(after: 0))

            for when in [when1, when2] {
                // Then
                let session = try when.then().takeSingle()
                XCTAssertNil(session.ttidEvent)
                XCTAssertNil(session.timeToInitialDisplay)
                DDAssertEqual(session.sessionStartDate, processLaunchDate + timeToAppBecomeActive + timeToSDKInit, accuracy: accuracy)
                DDAssertEqual(session.duration, dt1 + dt2, accuracy: accuracy)
                XCTAssertEqual(session.sessionPrecondition, .userAppLaunch)
                XCTAssertEqual(session.views.count, 1)
                XCTAssertEqual(session.views[0].name, applicationLaunchViewName)
                DDAssertEqual(session.views[0].duration, dt1 + dt2, accuracy: accuracy)
            }
        }
        #endif
    }
}
#else
class RUMSessionStartInForegroundTests: RUMSessionTestsBase {
    /// On macOS, apps start INACTIVE and all launches are user launches.
    func testGivenUserLaunch_whenNoEventIsTracked() throws {
        // Given
        let given = userSession()

        // When
        let when = given.when(.trackTwoActions(after1: dt1, after2: dt2))

        // Then
        let session = try when.then().takeSingle()
        XCTAssertNotNil(session.ttidEvent)
        DDAssertEqual(session.timeToInitialDisplay, timeToInitialDisplay, accuracy: accuracy)
        DDAssertEqual(session.sessionStartDate, processLaunchDate, accuracy: accuracy)
        DDAssertEqual(session.duration, timeToSDKInit + timeToAppBecomeActive + dt1 + dt2, accuracy: accuracy)
        XCTAssertEqual(session.sessionPrecondition, .userAppLaunch)
        XCTAssertEqual(session.views.count, 1)
        XCTAssertEqual(session.views[0].name, applicationLaunchViewName)
        DDAssertEqual(session.views[0].duration, timeToSDKInit + timeToAppBecomeActive + dt1 + dt2, accuracy: accuracy)
    }

    /// Unlike on iOS, the initial display is reported when the SDK starts after the app became active: the first
    /// window update after `RUM.enable()` gives the time to initial display.
    func testGivenUserLaunch_whenRUMIsEnabledAfterAppBecomesActive() throws {
        // Given
        let given = AppRun.given(.appLaunch(type: .userLaunchInSceneDelegateBasedApp(processLaunchDate: processLaunchDate)))
            .and(.appBecomesActive(after: timeToAppBecomeActive))
            .and(.enableRUM(after: timeToSDKInit))

        // When
        let when = given
            .when(.appDisplaysFirstFrame(after: dt1))
            .and(.trackTwoActions(after1: dt2, after2: dt3))

        // Then
        let session = try when.then().takeSingle()
        XCTAssertNotNil(session.ttidEvent)
        DDAssertEqual(session.timeToInitialDisplay, timeToAppBecomeActive + timeToSDKInit + dt1, accuracy: accuracy)
        DDAssertEqual(session.sessionStartDate, processLaunchDate + timeToAppBecomeActive + timeToSDKInit, accuracy: accuracy)
        XCTAssertEqual(session.sessionPrecondition, .userAppLaunch)
        XCTAssertEqual(session.views.count, 1)
        XCTAssertEqual(session.views[0].name, applicationLaunchViewName)
    }

    func testGivenUserLaunch_whenAutomaticViewIsTracked() throws {
        // Given
        let given = userSessionWithAutomaticView()

        // When
        let when = given.when(.trackTwoActions(after1: dt1, after2: dt2))

        // Then
        let session = try when.then().takeSingle()
        XCTAssertNotNil(session.ttidEvent)
        DDAssertEqual(session.sessionStartDate, processLaunchDate, accuracy: accuracy)
        XCTAssertEqual(session.sessionPrecondition, .userAppLaunch)
        XCTAssertEqual(session.views.count, 2)
        XCTAssertEqual(session.views[0].name, applicationLaunchViewName)
        DDAssertEqual(session.views[0].duration, timeToSDKInit + timeToAppBecomeActive, accuracy: accuracy)
        XCTAssertEqual(session.views[1].name, automaticViewName)
        DDAssertEqual(session.views[1].duration, dt1 + dt2, accuracy: accuracy)
        XCTAssertEqual(session.views[1].actionEvents.count, 2)
    }

    func testGivenUserLaunch_whenAppIsHiddenOrInactive_itKeepsTrackingEventsInTheSameSession() throws {
        // Given
        let given = userSessionWithManualView()

        // When
        let when = given
            .when(.appIsHidden(after: dt1))
            .and(.trackResource(after: dt2, duration: dt3))
            .and(.appBecomesActive(after: dt4))
            .and(.appBecomesInactive(after: dt5))
            .and(.trackTwoActions(after1: dt6, after2: dt7))

        // Then
        let session = try when.then().takeSingle()
        XCTAssertEqual(session.sessionPrecondition, .userAppLaunch)
        XCTAssertEqual(session.views.count, 2)
        XCTAssertEqual(session.views[1].name, manualViewName)
        XCTAssertEqual(session.views[1].resourceEvents.count, 1)
        XCTAssertEqual(session.views[1].actionEvents.count, 2)
    }
}
#endif
