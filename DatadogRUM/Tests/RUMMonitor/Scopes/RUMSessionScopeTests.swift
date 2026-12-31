/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
@testable import DatadogInternal
@testable import DatadogRUM
@testable import TestUtilities

class RUMSessionScopeTests: XCTestCase {
    let context: DatadogContext = .mockAny()
    let writer = FileWriterMock()

    private lazy var parent = RUMApplicationScope(
        dependencies: .mockWith(rumApplicationID: "rum-123")
    )

    func testDefaultContext() {
        let scope: RUMSessionScope = .mockWith(parent: parent)

        XCTAssertEqual(scope.context.rumApplicationID, "rum-123")
        XCTAssertNotEqual(scope.context.sessionID, .nullUUID)
        XCTAssertTrue(scope.context.isSessionActive)
        XCTAssertNil(scope.context.activeViewID)
        XCTAssertNil(scope.context.activeViewPath)
        XCTAssertNil(scope.context.activeUserActionID)
    }

    func testContextWhenSessionIsRejectedBySampler() {
        let scope: RUMSessionScope = .mockWith(
            parent: parent,
            dependencies: .mockWith(samplingRate: 0)
       )

        XCTAssertEqual(scope.context.rumApplicationID, "rum-123")
        XCTAssertFalse(scope.sampler.isSampled)
        XCTAssertNil(scope.context.activeViewID)
        XCTAssertNil(scope.context.activeViewPath)
        XCTAssertNil(scope.context.activeUserActionID)
    }

    func testWhenSessionExceedsMaxDuration_itGetsClosed() {
        let currentTime = Date()
        let clock = MonotonicClockMock(elapsedTime: 123)
        let scope: RUMSessionScope = .mockWith(
            parent: parent,
            startTime: currentTime,
            dependencies: .mockWith(samplingRate: .mockRandom(), monotonicClock: clock)
        )

        XCTAssertTrue(scope.process(command: RUMCommandMock(time: currentTime), context: context, writer: writer))

        // Keep interacting while only elapsed time advances, so inactivity cannot end the session.
        let sessionEnd = clock.elapsedTime + RUMSessionScope.Constants.sessionMaxDuration
        while clock.elapsedTime + RUMSessionScope.Constants.sessionTimeoutDuration - 1 < sessionEnd {
            clock.advance(by: RUMSessionScope.Constants.sessionTimeoutDuration - 1)
            XCTAssertTrue(scope.process(command: RUMCommandMock(time: currentTime, isUserInteraction: true), context: context, writer: writer))
        }
        clock.advance(by: sessionEnd - clock.elapsedTime)

        XCTAssertFalse(scope.process(command: RUMCommandMock(time: currentTime), context: context, writer: writer))
        XCTAssertEqual(scope.endReason, .maxDuration)
        XCTAssertEqual(scope.sessionStartTime, currentTime)
    }

    func testWhenSessionIsInactiveForCertainDuration_itGetsClosed() {
        let currentTime = Date()
        let clock = MonotonicClockMock(elapsedTime: 123)
        let scope: RUMSessionScope = .mockWith(
            parent: parent,
            startTime: currentTime,
            dependencies: .mockWith(samplingRate: .mockRandom(), monotonicClock: clock)
        )

        XCTAssertTrue(scope.process(command: RUMCommandMock(time: currentTime), context: context, writer: writer))

        // Push time forward by less than the session timeout duration:
        clock.advance(by: 0.5 * RUMSessionScope.Constants.sessionTimeoutDuration)

        XCTAssertTrue(scope.process(command: RUMCommandMock(time: currentTime), context: context, writer: writer))

        // Reach the exact timeout boundary without changing the command date.
        clock.advance(by: 0.5 * RUMSessionScope.Constants.sessionTimeoutDuration)

        XCTAssertFalse(scope.process(command: RUMCommandMock(time: currentTime), context: context, writer: writer))
        XCTAssertEqual(scope.endReason, .timeOut)
    }

    func testWhenCommandIsProcessedAfterTimeout_itUsesCapturedReceiptTime() {
        let clock = MonotonicClockMock()
        let scope = RUMSessionScope.mockWith(dependencies: .mockWith(monotonicClock: clock))
        let beforeTimeout = RUMSessionScope.Constants.sessionTimeoutDuration - 1
        clock.advance(by: beforeTimeout + 2)

        XCTAssertTrue(scope.process(command: RUMCommandMock(), monotonicTime: beforeTimeout, context: context, writer: writer))
        XCTAssertFalse(scope.process(command: RUMCommandMock(), monotonicTime: beforeTimeout + 2, context: context, writer: writer))
        XCTAssertEqual(scope.endReason, .timeOut)
    }

    /// Creates a sampled session that is stopped while a Resource is still pending, so it is kept.
    private func createStoppedSessionKeptByPendingResource(clock: MonotonicClockMock) -> RUMSessionScope {
        let scope = RUMSessionScope.mockWith(parent: parent, dependencies: .mockWith(samplingRate: 100, monotonicClock: clock))
        _ = scope.process(command: RUMStartViewCommand.mockAny(), context: context, writer: writer)
        _ = scope.process(command: RUMStartResourceCommand.mockWith(resourceKey: "pending-resource"), context: context, writer: writer)
        XCTAssertTrue(scope.process(command: RUMStopSessionCommand.mockAny(), context: context, writer: writer))
        return scope
    }

    func testGivenStoppedSessionKeptByPendingResource_whenItTimesOut_itEndsWithStopReason() {
        // Given
        let clock = MonotonicClockMock()
        let scope = createStoppedSessionKeptByPendingResource(clock: clock)

        // When
        clock.advance(by: RUMSessionScope.Constants.sessionTimeoutDuration)
        let isKept = scope.process(command: RUMCommandMock(isUserInteraction: true), context: context, writer: writer)

        // Then
        XCTAssertFalse(isKept)
        XCTAssertEqual(scope.endReason, .stopAPI)
    }

    func testGivenStoppedSessionKeptByPendingResource_whenItReachesMaxDuration_itEndsWithStopReason() {
        // Given
        let clock = MonotonicClockMock()
        let scope = createStoppedSessionKeptByPendingResource(clock: clock)
        while clock.elapsedTime + RUMSessionScope.Constants.sessionTimeoutDuration - 1 < RUMSessionScope.Constants.sessionMaxDuration {
            clock.advance(by: RUMSessionScope.Constants.sessionTimeoutDuration - 1)
            XCTAssertTrue(scope.process(command: RUMCommandMock(isUserInteraction: true), context: context, writer: writer))
        }

        // When
        clock.advance(by: RUMSessionScope.Constants.sessionMaxDuration - clock.elapsedTime)
        let isKept = scope.process(command: RUMCommandMock(isUserInteraction: true), context: context, writer: writer)

        // Then
        XCTAssertFalse(isKept)
        XCTAssertEqual(scope.endReason, .stopAPI)
    }

    func testWhenOlderInteractionIsProcessed_itDoesNotMoveInactivityBackwards() {
        let scope = RUMSessionScope.mockWith()
        _ = scope.process(command: RUMCommandMock(isUserInteraction: true), monotonicTime: 10, context: context, writer: writer)
        _ = scope.process(command: RUMCommandMock(isUserInteraction: true), monotonicTime: 9, context: context, writer: writer)

        XCTAssertEqual(scope.lastInteraction, 10)
        let beforeTimeout = 10 + RUMSessionScope.Constants.sessionTimeoutDuration - 1
        XCTAssertTrue(scope.process(command: RUMCommandMock(), monotonicTime: beforeTimeout, context: context, writer: writer))
        XCTAssertFalse(scope.process(command: RUMCommandMock(), monotonicTime: beforeTimeout + 1, context: context, writer: writer))
    }

    func testWhenSessionReceivesInteractiveEvent_itStaysAlive() {
        var currentTime = Date()
        let clock = MonotonicClockMock()
        let scope: RUMSessionScope = .mockWith(
            parent: parent,
            startTime: currentTime,
            dependencies: .mockWith(samplingRate: .mockRandom(), monotonicClock: clock)
        )

        for _ in 0...10 {
            // Push time forward by less than the session timeout duration:
            advance(&currentTime, clock, by: 0.5 * RUMSessionScope.Constants.sessionTimeoutDuration)
            XCTAssertTrue(scope.process(command: RUMCommandMock(time: currentTime, isUserInteraction: true), context: context, writer: writer))
        }

        XCTAssertTrue(scope.process(command: RUMCommandMock(time: currentTime), context: context, writer: writer))
    }

    func testWhenSessionReceivesNonInteractiveEvent_itGetsClosed() {
        var currentTime = Date()
        let clock = MonotonicClockMock()
        let scope: RUMSessionScope = .mockWith(
            parent: parent,
            startTime: currentTime,
            dependencies: .mockWith(samplingRate: .mockRandom(), monotonicClock: clock)
        )

        for _ in 0...8 {
            // Push time forward by less than the session timeout duration:
            advance(&currentTime, clock, by: 0.1 * RUMSessionScope.Constants.sessionTimeoutDuration)
            XCTAssertTrue(scope.process(command: RUMCommandMock(time: currentTime, isUserInteraction: false), context: context, writer: writer))
        }

        advance(&currentTime, clock, by: 0.1 * RUMSessionScope.Constants.sessionTimeoutDuration)
        XCTAssertFalse(scope.process(command: RUMCommandMock(time: currentTime), context: context, writer: writer))
    }

    func testItManagesViewScopeLifecycle() {
        let scope: RUMSessionScope = .mockWith(parent: parent, startTime: Date())
        XCTAssertEqual(scope.viewScopes.count, 0)

        _ = scope.process(command: RUMStartViewCommand.mockWith(identity: .mockViewIdentifier()), context: context, writer: writer)
        XCTAssertEqual(scope.viewScopes.count, 1)
        _ = scope.process(command: RUMStopViewCommand.mockWith(identity: .mockViewIdentifier()), context: context, writer: writer)
        XCTAssertEqual(scope.viewScopes.count, 0)

        _ = scope.process(command: RUMStartViewCommand.mockWith(identity: .mockViewIdentifier()), context: context, writer: writer)
        XCTAssertEqual(scope.viewScopes.count, 1)
        _ = scope.process(command: RUMStopViewCommand.mockWith(identity: .mockViewIdentifier()), context: context, writer: writer)
        XCTAssertEqual(scope.viewScopes.count, 0)
    }

    func testWhenViewStarts_itUpdatesTheViewCache() throws {
        // Given
        let dateProvider = RelativeDateProvider()
        let ttl: TimeInterval = .mockRandom(min: 2, max: 10)
        let viewCache = ViewCache(dateProvider: SystemDateProvider(), ttl: ttl)

        let scope: RUMSessionScope = .mockWith(
            parent: parent,
            startTime: dateProvider.now,
            dependencies: .mockWith(viewCache: viewCache)
        )

        // When - starting a view
        _ = scope.process(
            command: RUMStartViewCommand.mockWith(
                time: dateProvider.now,
                attributes: ["foo": "bar 2"],
                identity: .mockRandomString()
            ),
            context: context,
            writer: writer
        )

        dateProvider.advance(bySeconds: 1)

        // Then - the view is added to the cache
        let firstViewID = try XCTUnwrap(scope.viewScopes.first?.context.activeViewID?.toRUMDataFormat)
        XCTAssertEqual(viewCache.lastView(before: dateProvider.now.timeIntervalSince1970.dd.toInt64Milliseconds), firstViewID)

        // When - updating the view
        dateProvider.advance(bySeconds: ttl)

        _ = scope.process(
            command: RUMStopViewCommand.mockWith(
                time: dateProvider.now
            ),
            context: context,
            writer: writer
        )

        // Then - it updates the timestamp in cache
        XCTAssertEqual(viewCache.lastView(before: dateProvider.now.timeIntervalSince1970.dd.toInt64Milliseconds), firstViewID)
    }

    func testGivenSingleSceneH1HasPendingResource_whenNavigatingThroughDetailToH2_itKeepsOccurrencesIsolated() throws {
        let scope: RUMSessionScope = .mockWith(parent: parent, startTime: Date())
        let homeIdentity = ViewIdentifier("home")
        let detailIdentity = ViewIdentifier("detail")
        let resourceKey = "h1-resource"

        _ = scope.process(
            command: RUMStartViewCommand.mockWith(
                attributes: ["occurrence": "home-1"],
                identity: homeIdentity,
                name: "Home"
            ),
            context: context,
            writer: writer
        )
        let firstHome = try XCTUnwrap(scope.viewScopes.first(where: \.isActiveView))
        let firstHomeViewID = firstHome.viewUUID

        _ = scope.process(
            command: RUMStartResourceCommand.mockWith(resourceKey: resourceKey),
            context: context,
            writer: writer
        )
        _ = scope.process(
            command: RUMStopViewCommand.mockWith(identity: homeIdentity),
            context: context,
            writer: writer
        )
        _ = scope.process(
            command: RUMStartViewCommand.mockWith(identity: detailIdentity, name: "Detail"),
            context: context,
            writer: writer
        )
        let detailViewID = try XCTUnwrap(scope.viewScopes.first(where: \.isActiveView)?.viewUUID)
        XCTAssertNotEqual(firstHomeViewID, detailViewID)

        _ = scope.process(
            command: RUMStartViewCommand.mockWith(
                attributes: ["occurrence": "home-2"],
                identity: homeIdentity,
                name: "Home"
            ),
            context: context,
            writer: writer
        )
        let returnedHome = try XCTUnwrap(scope.viewScopes.first(where: \.isActiveView))

        // A later start belongs only to the new Home occurrence.
        XCTAssertEqual(firstHome.attributes["occurrence"] as? String, "home-1")
        XCTAssertEqual(returnedHome.attributes["occurrence"] as? String, "home-2")
        XCTAssertNotEqual(firstHome.viewUUID, returnedHome.viewUUID)
        XCTAssertEqual(scope.viewScopes.filter(\.isActiveView).count, 1)

        _ = scope.process(
            command: RUMAddUserActionCommand.mockWith(
                actionType: .custom,
                name: "h2-action"
            ),
            context: context,
            writer: writer
        )
        _ = scope.process(
            command: RUMStopResourceCommand.mockWith(resourceKey: resourceKey),
            context: context,
            writer: writer
        )

        let resource = try XCTUnwrap(writer.events(ofType: RUMResourceEvent.self).last)
        XCTAssertEqual(resource.view.id, firstHomeViewID.toRUMDataFormat)
        let action = try XCTUnwrap(writer.events(ofType: RUMActionEvent.self).last)
        XCTAssertEqual(action.view.id, returnedHome.viewUUID.toRUMDataFormat)
        XCTAssertTrue(scope.viewScopes.first(where: \.isActiveView) === returnedHome)
        XCTAssertEqual(scope.viewScopes.filter(\.isActiveView).count, 1)
    }

    func testGivenInactiveH1AndActiveH2_whenH2Stops_itDoesNotMutateH1() throws {
        let scope: RUMSessionScope = .mockWith(parent: parent, startTime: Date())
        let homeIdentity = ViewIdentifier("home")
        let detailIdentity = ViewIdentifier("detail")
        let resourceKey = "h1-resource"

        _ = scope.process(
            command: RUMStartViewCommand.mockWith(
                attributes: ["occurrence": "home-1"],
                identity: homeIdentity,
                name: "Home"
            ),
            context: context,
            writer: writer
        )
        let firstHome = try XCTUnwrap(scope.viewScopes.first(where: \.isActiveView))
        let firstHomeViewID = firstHome.viewUUID
        _ = scope.process(
            command: RUMStartResourceCommand.mockWith(resourceKey: resourceKey),
            context: context,
            writer: writer
        )
        _ = scope.process(
            command: RUMStopViewCommand.mockWith(identity: homeIdentity),
            context: context,
            writer: writer
        )
        _ = scope.process(
            command: RUMStartViewCommand.mockWith(identity: detailIdentity, name: "Detail"),
            context: context,
            writer: writer
        )
        _ = scope.process(
            command: RUMStartViewCommand.mockWith(
                attributes: [:],
                identity: homeIdentity,
                name: "Home"
            ),
            context: context,
            writer: writer
        )
        let secondHome = try XCTUnwrap(scope.viewScopes.first(where: \.isActiveView))
        XCTAssertEqual(firstHome.attributes["occurrence"] as? String, "home-1")

        _ = scope.process(
            command: RUMAddUserActionCommand.mockWith(
                actionType: .custom,
                name: "h2-action"
            ),
            context: context,
            writer: writer
        )
        _ = scope.process(
            command: RUMStopViewCommand.mockWith(
                attributes: ["occurrence": "late-stop"],
                identity: homeIdentity
            ),
            context: context,
            writer: writer
        )

        // The active H2 legitimately receives the stop attributes; inactive H1 must not.
        XCTAssertEqual(firstHome.attributes["occurrence"] as? String, "home-1")
        XCTAssertEqual(secondHome.attributes["occurrence"] as? String, "late-stop")
        XCTAssertFalse(secondHome.isActiveView)
        XCTAssertEqual(scope.viewScopes.filter(\.isActiveView).count, 0)
        let action = try XCTUnwrap(writer.events(ofType: RUMActionEvent.self).last)
        XCTAssertEqual(action.view.id, secondHome.viewUUID.toRUMDataFormat)

        _ = scope.process(
            command: RUMStopResourceCommand.mockWith(resourceKey: resourceKey),
            context: context,
            writer: writer
        )
        let resource = try XCTUnwrap(writer.events(ofType: RUMResourceEvent.self).last)
        XCTAssertEqual(resource.view.id, firstHomeViewID.toRUMDataFormat)
        XCTAssertEqual(scope.viewScopes.filter(\.isActiveView).count, 0)
    }

    // MARK: - Background Events Tracking

    #if !os(macOS)
    func testGivenAppInBackgroundAndNoViewScopeAndBackgroundEventsTrackingEnabled_whenCommandCanStartBackgroundView_itCreatesBackgroundScope() {
        // Given
        let sessionStartTime = Date()

        var context = self.context
        context.applicationStateHistory = .mockAppInBackground(since: sessionStartTime) // app in background

        let scope: RUMSessionScope = .mockWith(
            isInitialSession: .mockRandom(), // no matter if initial session or not
            parent: parent,
            startTime: sessionStartTime,
            dependencies: .mockWith(
                trackBackgroundEvents: true // BET enabled
            )
        )
        XCTAssertTrue(scope.viewScopes.isEmpty, "There is no view scope")

        // When
        let commandTime = sessionStartTime.addingTimeInterval(1)
        let command = RUMCommandMock(time: commandTime, canStartBackgroundView: true)
        XCTAssertTrue(scope.process(command: command, context: context, writer: writer))

        // Then
        XCTAssertEqual(scope.viewScopes.count, 1, "It should start background view scope")
        XCTAssertEqual(scope.viewScopes[0].viewStartTime, commandTime, "Background view should be started at command time")
        XCTAssertEqual(scope.viewScopes[0].viewName, RUMOffViewEventsHandlingRule.Constants.backgroundViewName)
        XCTAssertEqual(scope.viewScopes[0].viewPath, RUMOffViewEventsHandlingRule.Constants.backgroundViewURL)
    }

    func testGivenAppInBackgroundAndNoActiveViewScopeAndBackgroundEventsTrackingEnabled_whenCommandCanStartBackgroundView_itCreatesBackgroundScope() {
        // Given
        let sessionStartTime = Date()

        var context = self.context
        context.applicationStateHistory = .mockAppInBackground(since: sessionStartTime) // app in background

        let scope: RUMSessionScope = .mockWith(
            isInitialSession: .mockRandom(), // no matter if initial session or not
            parent: parent,
            startTime: sessionStartTime,
            dependencies: .mockWith(
                trackBackgroundEvents: true // BET enabled
            )
        )

        var commandTime = sessionStartTime.addingTimeInterval(1)
        _ = scope.process(command: RUMStartViewCommand.mockWith(time: commandTime, identity: ViewIdentifier("view")), context: context, writer: writer)
        _ = scope.process(command: RUMStartResourceCommand.mockAny(), context: context, writer: writer)
        _ = scope.process(command: RUMStopViewCommand.mockWith(time: commandTime.addingTimeInterval(0.5), identity: ViewIdentifier("view")), context: context, writer: writer)

        XCTAssertEqual(scope.viewScopes.count, 1, "There is one view scope...")
        XCTAssertFalse(scope.viewScopes[0].isActiveView, "... but the view is not active")

        // When
        commandTime = commandTime.addingTimeInterval(1)
        let command = RUMCommandMock(time: commandTime, canStartBackgroundView: true)
        XCTAssertTrue(scope.process(command: command, context: context, writer: writer))

        // Then
        XCTAssertEqual(scope.viewScopes.count, 2, "It should start background view scope")
        XCTAssertEqual(scope.viewScopes[1].viewStartTime, commandTime, "Background view should be started at command time")
        XCTAssertEqual(scope.viewScopes[1].viewName, RUMOffViewEventsHandlingRule.Constants.backgroundViewName)
        XCTAssertEqual(scope.viewScopes[1].viewPath, RUMOffViewEventsHandlingRule.Constants.backgroundViewURL)
    }

    func testGivenAppInBackgroundAndNoViewScopeAndBackgroundEventsTrackingEnabled_whenCommandCanNotStartBackgroundView_itDoesNotCreateBackgroundScope() {
        // Given
        let sessionStartTime = Date()

        var context = self.context
        context.applicationStateHistory = .mockAppInBackground(since: sessionStartTime) // app in background

        let scope: RUMSessionScope = .mockWith(
            isInitialSession: .mockRandom(), // no matter if initial session or not
            parent: parent,
            startTime: sessionStartTime,
            dependencies: .mockWith(
                trackBackgroundEvents: true // BET enabled
            )
        )
        XCTAssertTrue(scope.viewScopes.isEmpty, "There is no view scope")

        // When
        let commandTime = sessionStartTime.addingTimeInterval(1)
        let command = RUMCommandMock(time: commandTime, canStartBackgroundView: false)
        XCTAssertTrue(scope.process(command: command, context: context, writer: writer))

        // Then
        XCTAssertTrue(scope.viewScopes.isEmpty, "It should not start any view scope")
    }

    func testGivenAppInAnyStateAndNoViewScopeAndBackgroundEventsTrackingDisabled_whenReceivingAnyCommand_itDoesNotCreateBackgroundScope() {
        // Given
        let sessionStartTime = Date()

        var context = self.context
        context.applicationStateHistory = .mockRandom(since: sessionStartTime) // no matter of app state (if foreground or background)

        let scope: RUMSessionScope = .mockWith(
            isInitialSession: .mockRandom(), // no matter if initial session or not
            parent: parent,
            startTime: sessionStartTime,
            dependencies: .mockWith(
                trackBackgroundEvents: false // BET disabled
            )
        )
        XCTAssertTrue(scope.viewScopes.isEmpty, "There is no view scope")

        // When
        let commandTime = sessionStartTime.addingTimeInterval(1)
        let command = RUMCommandMock(time: commandTime, canStartBackgroundView: .mockRandom())
        XCTAssertTrue(scope.process(command: command, context: context, writer: writer))

        // Then
        XCTAssertTrue(scope.viewScopes.isEmpty, "It should not start any view scope")
    }
    #endif

    #if os(macOS)
    func testOnMacOS_givenNoActiveViewAndBackgroundEventsTrackingDisabled_whenErrorIsAdded_itIsTrackedInNoActiveView() throws {
        // Given
        let sessionStartTime = Date()

        var context = self.context
        context.applicationStateHistory = .mockAppInForeground(since: sessionStartTime) // macOS apps are always in the foreground

        let scope: RUMSessionScope = .mockWith(
            isInitialSession: .mockRandom(),
            parent: parent,
            startTime: sessionStartTime,
            dependencies: .mockWith(
                trackBackgroundEvents: false // BET disabled
            )
        )

        var commandTime = sessionStartTime.addingTimeInterval(1)
        _ = scope.process(command: RUMStartViewCommand.mockWith(time: commandTime, identity: ViewIdentifier("view")), context: context, writer: writer)
        _ = scope.process(command: RUMStopViewCommand.mockWith(time: commandTime.addingTimeInterval(0.5), identity: ViewIdentifier("view")), context: context, writer: writer)
        XCTAssertFalse(scope.viewScopes.contains(where: { $0.isActiveView }), "The last window closed, so no view is active")

        // When
        commandTime = commandTime.addingTimeInterval(1)
        XCTAssertTrue(scope.process(command: RUMAddCurrentViewErrorCommand.mockWithErrorMessage(time: commandTime), context: context, writer: writer))

        // Then
        let activeView = try XCTUnwrap(scope.viewScopes.last(where: { $0.isActiveView }))
        XCTAssertEqual(activeView.viewName, "NoActiveView")
        XCTAssertEqual(activeView.viewPath, "com/datadog/no-active-view/view")
        XCTAssertEqual(activeView.viewStartTime, commandTime)
        let error = try XCTUnwrap(writer.events(ofType: RUMErrorEvent.self).last)
        XCTAssertEqual(error.view.name, "NoActiveView")
    }
    #endif

    // MARK: - Application Launch Events Tracking

    func testGivenAppInForegroundAndNotInitialSessionWithNoViewTrackedBefore_itDoesNotCreateAppLaunchScope() {
        // Given
        let sessionStartTime = Date()

        var context = self.context
        context.applicationStateHistory = .mockAppInForeground(since: sessionStartTime) // app in foreground

        let scope: RUMSessionScope = .mockWith(
            isInitialSession: false, // not initial session
            parent: parent,
            startTime: sessionStartTime,
            dependencies: .mockWith(
                trackBackgroundEvents: .mockRandom() // no matter of BET state
            )
        )
        XCTAssertTrue(scope.viewScopes.isEmpty, "There is no view scope")

        // When
        let commandTime = sessionStartTime.addingTimeInterval(1)
        let command = RUMCommandMock(time: commandTime, canStartBackgroundView: .mockRandom())
        XCTAssertTrue(scope.process(command: command, context: context, writer: writer))

        // Then
        XCTAssertTrue(scope.viewScopes.isEmpty, "It should not start any view scope")
    }

    // MARK: - Manual Views Auto-Stop on Background

    func testGivenActiveManualView_whenAppEntersBackground_itStopsTheView() throws {
        // Given
        let sessionStartTime = Date()
        let scope: RUMSessionScope = .mockWith(parent: parent, startTime: sessionStartTime)

        let viewIdentity = ViewIdentifier("manual-view")
        let startCommandTime = sessionStartTime.addingTimeInterval(1)
        _ = scope.process(
            command: RUMStartViewCommand.mockWith(
                time: startCommandTime,
                identity: viewIdentity,
                name: "ManualView",
                path: "ManualViewPath",
                instrumentationType: .manual
            ),
            context: context,
            writer: writer
        )
        XCTAssertEqual(scope.viewScopes.count, 1)
        let startedView = scope.viewScopes[0]
        XCTAssertTrue(startedView.isActiveView)

        // When
        let backgroundCommandTime = startCommandTime.addingTimeInterval(1)
        _ = scope.process(
            command: RUMHandleAppLifecycleEventCommand(time: backgroundCommandTime, event: .didEnterBackground),
            context: context,
            writer: writer
        )

        // Then
        XCTAssertFalse(startedView.isActiveView, "The manual view should be stopped")
        XCTAssertTrue(startedView.identity == viewIdentity)
        // The stopped view has no pending resources, so it completes and is removed from the session's view scopes:
        XCTAssertTrue(scope.viewScopes.isEmpty, "No new view scope should be created")
    }

    func testGivenManualViewStoppedOnBackground_whenAppEntersForeground_itRestartsTheViewWithSameIdentity() throws {
        // Given
        let sessionStartTime = Date()
        let scope: RUMSessionScope = .mockWith(parent: parent, startTime: sessionStartTime)

        let viewIdentity = ViewIdentifier("manual-view")
        let startCommandTime = sessionStartTime.addingTimeInterval(1)
        _ = scope.process(
            command: RUMStartViewCommand.mockWith(
                time: startCommandTime,
                attributes: ["foo": "bar"],
                identity: viewIdentity,
                name: "ManualView",
                path: "ManualViewPath",
                instrumentationType: .manual
            ),
            context: context,
            writer: writer
        )

        let backgroundCommandTime = startCommandTime.addingTimeInterval(1)
        _ = scope.process(
            command: RUMHandleAppLifecycleEventCommand(time: backgroundCommandTime, event: .didEnterBackground),
            context: context,
            writer: writer
        )
        XCTAssertTrue(scope.viewScopes.isEmpty, "Precondition: the manual view is stopped and completed")

        // When
        let foregroundCommandTime = backgroundCommandTime.addingTimeInterval(1)
        _ = scope.process(
            command: RUMHandleAppLifecycleEventCommand(time: foregroundCommandTime, event: .willEnterForeground),
            monotonicTime: 3,
            context: context,
            writer: writer
        )

        // Then
        XCTAssertEqual(scope.viewScopes.count, 1, "A new view scope should be started, restoring the manual view")
        let restartedView = try XCTUnwrap(scope.viewScopes.last)
        XCTAssertTrue(restartedView.isActiveView)
        XCTAssertTrue(restartedView.identity == viewIdentity)
        XCTAssertEqual(restartedView.viewName, "ManualView")
        XCTAssertEqual(restartedView.viewPath, "ManualViewPath")
        XCTAssertEqual(restartedView.viewStartTime, foregroundCommandTime)
        XCTAssertEqual(restartedView.attributes["foo"] as? String, "bar", "The view attributes should be restored")
        let lastViewEvent = try XCTUnwrap(writer.events(ofType: RUMViewEvent.self).last)
        XCTAssertEqual(lastViewEvent.view.id, restartedView.viewUUID.toRUMDataFormat, "The restored view should send its first update")
        XCTAssertEqual(scope.lastInteraction, 3, "Restoring the view should extend the session, as an explicit start does")
    }

    #if !os(macOS)
    func testGivenManualViewSuspendedAndBackgroundViewActive_whenAppEntersForeground_itDoesNotExtendBackgroundViewDuration() throws {
        // Given
        let sessionStartTime = Date()
        let scope: RUMSessionScope = .mockWith(
            parent: parent,
            startTime: sessionStartTime,
            dependencies: .mockWith(trackBackgroundEvents: true, featureFlags: [.viewUpdates: false]) // so each update is a full view event
        )
        let viewIdentity = ViewIdentifier("manual-view")
        _ = scope.process(
            command: RUMStartViewCommand.mockWith(time: sessionStartTime, identity: viewIdentity, instrumentationType: .manual),
            context: context,
            writer: writer
        )

        var backgroundContext = context
        backgroundContext.applicationStateHistory = .mockAppInBackground(since: sessionStartTime)
        _ = scope.process(
            command: RUMHandleAppLifecycleEventCommand(time: sessionStartTime.addingTimeInterval(1), event: .didEnterBackground),
            context: backgroundContext,
            writer: writer
        )
        _ = scope.process(
            command: RUMAddCurrentViewErrorCommand.mockWithErrorMessage(time: sessionStartTime.addingTimeInterval(2)),
            context: backgroundContext,
            writer: writer
        )
        let backgroundView = try XCTUnwrap(scope.viewScopes.last)
        XCTAssertEqual(backgroundView.viewPath, RUMOffViewEventsHandlingRule.Constants.backgroundViewURL, "Precondition: 'Background' view is active")

        // When
        _ = scope.process(
            command: RUMHandleAppLifecycleEventCommand(time: sessionStartTime.addingTimeInterval(60), event: .willEnterForeground),
            context: context,
            writer: writer
        )

        // Then
        let lastBackgroundViewEvent = try XCTUnwrap(
            writer.events(ofType: RUMViewEvent.self).last { $0.view.id == backgroundView.viewUUID.toRUMDataFormat }
        )
        XCTAssertLessThan(lastBackgroundViewEvent.view.timeSpent, 1.dd.toInt64Nanoseconds, "The time until foreground should not be added")
        XCTAssertFalse(backgroundView.isActiveView)
        XCTAssertEqual(scope.viewScopes.count, 1, "Only the restored manual view should remain")
        XCTAssertTrue(scope.viewScopes.first?.identity == viewIdentity)
    }
    #endif

    func testGivenNoActiveView_whenAppEntersBackgroundAndForeground_itDoesNotSendSpuriousViewCommands() {
        // Given
        let sessionStartTime = Date()
        let scope: RUMSessionScope = .mockWith(parent: parent, startTime: sessionStartTime)
        XCTAssertTrue(scope.viewScopes.isEmpty, "Precondition: there is no active view")

        // When
        let backgroundCommandTime = sessionStartTime.addingTimeInterval(1)
        _ = scope.process(
            command: RUMHandleAppLifecycleEventCommand(time: backgroundCommandTime, event: .didEnterBackground),
            context: context,
            writer: writer
        )
        let foregroundCommandTime = backgroundCommandTime.addingTimeInterval(1)
        _ = scope.process(
            command: RUMHandleAppLifecycleEventCommand(time: foregroundCommandTime, event: .willEnterForeground),
            context: context,
            writer: writer
        )

        // Then
        XCTAssertTrue(scope.viewScopes.isEmpty, "No view scope should be created")
    }

    func testGivenManualViewAlreadyStoppedBeforeBackgrounding_whenAppEntersBackgroundAndForeground_itDoesNotRestartIt() {
        // Given
        let sessionStartTime = Date()
        let scope: RUMSessionScope = .mockWith(parent: parent, startTime: sessionStartTime)

        let viewIdentity = ViewIdentifier("manual-view")
        let startCommandTime = sessionStartTime.addingTimeInterval(1)
        _ = scope.process(
            command: RUMStartViewCommand.mockWith(
                time: startCommandTime,
                identity: viewIdentity,
                name: "ManualView",
                path: "ManualViewPath",
                instrumentationType: .manual
            ),
            context: context,
            writer: writer
        )
        let stopCommandTime = startCommandTime.addingTimeInterval(1)
        _ = scope.process(
            command: RUMStopViewCommand.mockWith(time: stopCommandTime, identity: viewIdentity),
            context: context,
            writer: writer
        )
        // The manually-stopped view has no pending resources, so it already completed and got removed:
        XCTAssertTrue(scope.viewScopes.isEmpty, "Precondition: the manual view is already stopped")

        // When
        let backgroundCommandTime = stopCommandTime.addingTimeInterval(1)
        _ = scope.process(
            command: RUMHandleAppLifecycleEventCommand(time: backgroundCommandTime, event: .didEnterBackground),
            context: context,
            writer: writer
        )
        let foregroundCommandTime = backgroundCommandTime.addingTimeInterval(1)
        _ = scope.process(
            command: RUMHandleAppLifecycleEventCommand(time: foregroundCommandTime, event: .willEnterForeground),
            context: context,
            writer: writer
        )

        // Then
        XCTAssertTrue(scope.viewScopes.isEmpty, "No new view scope should be created")
    }

    func testGivenManualViewSuspendedOnBackground_whenAppStopsOrReplacesItInBackground_itIsNotRestartedOnForeground() {
        let suspendedViewIdentity = ViewIdentifier("suspended-view")
        let otherViewIdentity = ViewIdentifier("other-view")
        let commandsSentInBackground: [(Date) -> [RUMCommand]] = [
            { [RUMStopViewCommand.mockWith(time: $0, identity: suspendedViewIdentity)] },
            {
                [
                    RUMStartViewCommand.mockWith(time: $0, identity: otherViewIdentity, instrumentationType: .manual),
                    RUMStopViewCommand.mockWith(time: $0, identity: otherViewIdentity),
                ]
            },
        ]

        for makeCommands in commandsSentInBackground {
            // Given
            let sessionStartTime = Date()
            let scope: RUMSessionScope = .mockWith(parent: parent, startTime: sessionStartTime)

            let startCommandTime = sessionStartTime.addingTimeInterval(1)
            _ = scope.process(
                command: RUMStartViewCommand.mockWith(time: startCommandTime, identity: suspendedViewIdentity, instrumentationType: .manual),
                context: context,
                writer: writer
            )
            let backgroundCommandTime = startCommandTime.addingTimeInterval(1)
            _ = scope.process(
                command: RUMHandleAppLifecycleEventCommand(time: backgroundCommandTime, event: .didEnterBackground),
                context: context,
                writer: writer
            )

            // When
            makeCommands(backgroundCommandTime.addingTimeInterval(1)).forEach {
                _ = scope.process(command: $0, context: context, writer: writer)
            }
            _ = scope.process(
                command: RUMHandleAppLifecycleEventCommand(time: backgroundCommandTime.addingTimeInterval(2), event: .willEnterForeground),
                context: context,
                writer: writer
            )

            // Then
            XCTAssertTrue(scope.viewScopes.isEmpty, "The view stopped or replaced in background should not be restarted")
        }
    }

    func testGivenAutomaticViewRestartedOnForeground_whenManualViewIsRestored_itIsTheOnlyActiveView() throws {
        // Given
        let sessionStartTime = Date()
        let scope: RUMSessionScope = .mockWith(parent: parent, startTime: sessionStartTime)

        let automaticViewIdentity = ViewIdentifier("automatic-view")
        let manualViewIdentity = ViewIdentifier("manual-view")
        let automaticViewStart: (Date) -> RUMStartViewCommand = {
            .mockWith(time: $0, identity: automaticViewIdentity, instrumentationType: .swiftuiAutomatic)
        }
        let startCommandTime = sessionStartTime.addingTimeInterval(1)
        _ = scope.process(command: automaticViewStart(startCommandTime), context: context, writer: writer)
        _ = scope.process(
            command: RUMStartViewCommand.mockWith(time: startCommandTime.addingTimeInterval(1), identity: manualViewIdentity, instrumentationType: .manual),
            context: context,
            writer: writer
        )
        let backgroundCommandTime = startCommandTime.addingTimeInterval(2)
        _ = scope.process(
            command: RUMHandleAppLifecycleEventCommand(time: backgroundCommandTime, event: .didEnterBackground),
            context: context,
            writer: writer
        )

        // When
        // On foreground, `RUMViewsHandler` restarts its automatic view before sending the lifecycle event
        let foregroundCommandTime = backgroundCommandTime.addingTimeInterval(1)
        _ = scope.process(command: automaticViewStart(foregroundCommandTime), context: context, writer: writer)
        _ = scope.process(
            command: RUMHandleAppLifecycleEventCommand(time: foregroundCommandTime, event: .willEnterForeground),
            context: context,
            writer: writer
        )

        // Then
        let activeViews = scope.viewScopes.filter { $0.isActiveView }
        XCTAssertEqual(activeViews.count, 1, "Only the restored manual view should be active")
        XCTAssertTrue(activeViews.first?.identity == manualViewIdentity)
    }

    func testGivenActiveViewNotEligibleForAutoStop_whenAppEntersBackgroundAndForeground_itKeepsTheViewRunning() throws {
        let cases: [(instrumentationType: InstrumentationType, trackViewsAutomaticStopOnBackground: Bool)] = [
            (.manual, false), // auto-stop disabled in configuration
            (.swiftuiAutomatic, true), // automatic views are stopped by `RUMViewsHandler`, not by the session scope
        ]

        for (instrumentationType, trackViewsAutomaticStopOnBackground) in cases {
            // Given
            let sessionStartTime = Date()
            let scope: RUMSessionScope = .mockWith(
                parent: parent,
                startTime: sessionStartTime,
                dependencies: .mockWith(trackViewsAutomaticStopOnBackground: trackViewsAutomaticStopOnBackground)
            )

            let viewIdentity = ViewIdentifier("view")
            let startCommandTime = sessionStartTime.addingTimeInterval(1)
            _ = scope.process(
                command: RUMStartViewCommand.mockWith(time: startCommandTime, identity: viewIdentity, instrumentationType: instrumentationType),
                context: context,
                writer: writer
            )
            let startedView = try XCTUnwrap(scope.viewScopes.first)

            // When
            let backgroundCommandTime = startCommandTime.addingTimeInterval(1)
            _ = scope.process(
                command: RUMHandleAppLifecycleEventCommand(time: backgroundCommandTime, event: .didEnterBackground),
                context: context,
                writer: writer
            )
            _ = scope.process(
                command: RUMHandleAppLifecycleEventCommand(time: backgroundCommandTime.addingTimeInterval(1), event: .willEnterForeground),
                context: context,
                writer: writer
            )

            // Then
            XCTAssertTrue(startedView.isActiveView, "The \(instrumentationType) view should keep running")
            XCTAssertEqual(scope.viewScopes.count, 1, "No view should be restarted")
            XCTAssertTrue(scope.viewScopes.first === startedView)
        }
    }

    // MARK: - Sampling

    func testWhenSessionIsRejectedBySampler_itDoesNotCreateViewScopes() {
        let scope: RUMSessionScope = .mockWith(
            parent: parent,
            startTime: Date(),
            dependencies: .mockWith(samplingRate: 0)
        )

        XCTAssertEqual(scope.viewScopes.count, 0)
        XCTAssertTrue(
            scope.process(command: RUMStartViewCommand.mockWith(identity: .mockViewIdentifier()), context: context, writer: writer),
            "Rejected session should be kept until it expires or reaches the timeout."
        )
        XCTAssertEqual(scope.viewScopes.count, 0)
    }

    // MARK: - Updating Fatal Error Context

    func testWhenSessionScopeIsCreated_itUpdatesFatalErrorContextWithSessionState() throws {
        let featureScope = FeatureScopeMock()
        let fatalErrorContext = FatalErrorContextNotifierMock()
        let randomIsInitialSession: Bool = .mockRandom()
        let randomIsReplayBeingRecorded: Bool = .mockRandom()
        let randomSampleRate: SampleRate = .mockRandom(min: 0, max: 100)

        // When
        let scope: RUMSessionScope = .mockWith(
            isInitialSession: randomIsInitialSession,
            parent: parent,
            context: .mockWith(
                additionalContext: [
                    SessionReplayCoreContext.HasReplay(value: randomIsReplayBeingRecorded)
                ]
            ),
            dependencies: .mockWith(
                featureScope: featureScope,
                samplingRate: randomSampleRate,
                fatalErrorContext: fatalErrorContext
            )
        )

        // Then
        let expectedSessionState = RUMSessionState(
            sessionUUID: scope.sessionUUID.rawValue,
            isSampled: DeterministicSampler(
                uuid: scope.sessionUUID.rawValue,
                samplingRate: randomSampleRate
            ).sample(),
            isInitialSession: randomIsInitialSession,
            hasTrackedAnyView: false,
            didStartWithReplay: randomIsReplayBeingRecorded
        )
        let actualSessionState = try XCTUnwrap(fatalErrorContext.sessionState)
        XCTAssertEqual(actualSessionState, expectedSessionState)
    }

    func testWhenSessionScopeStartsAnyView_itUpdatesFatalErrorContextWithSessionState() throws {
        let featureScope = FeatureScopeMock()
        let fatalErrorContext = FatalErrorContextNotifierMock()
        let randomIsInitialSession: Bool = .mockRandom()
        let randomIsReplayBeingRecorded: Bool = .mockRandom()

        // Given
        let sessionStartTime = Date()
        let scope: RUMSessionScope = .mockWith(
            isInitialSession: randomIsInitialSession,
            parent: parent,
            startTime: sessionStartTime,
            context: .mockWith(
                additionalContext: [
                    SessionReplayCoreContext.HasReplay(value: randomIsReplayBeingRecorded)
                ]
            ),
            dependencies: .mockWith(
                featureScope: featureScope,
                fatalErrorContext: fatalErrorContext
            )
        )

        // When
        _ = scope.process(command: RUMStartViewCommand.mockWith(time: sessionStartTime), context: context, writer: writer)

        XCTAssertFalse(scope.viewScopes.isEmpty, "Session started some view")

        // Then
        let expectedSessionState = RUMSessionState(
            sessionUUID: scope.sessionUUID.rawValue,
            isSampled: true,
            isInitialSession: randomIsInitialSession,
            hasTrackedAnyView: true,
            didStartWithReplay: randomIsReplayBeingRecorded
        )
        let actualSessionState = try XCTUnwrap(fatalErrorContext.sessionState)
        XCTAssertEqual(actualSessionState, expectedSessionState)
    }

    func testWhenSampledSessionIsStopped_itNotifiesTheStopOnce() throws {
        let fatalErrorContext = FatalErrorContextNotifierMock()

        // Given
        let sessionStartTime = Date()
        let scope: RUMSessionScope = .mockWith(
            parent: parent,
            startTime: sessionStartTime,
            dependencies: .mockWith(samplingRate: 100, fatalErrorContext: fatalErrorContext)
        )
        _ = scope.process(command: RUMStartViewCommand.mockWith(time: sessionStartTime, identity: ViewIdentifier("view")), context: context, writer: writer)

        // When
        _ = scope.process(command: RUMStopSessionCommand.mockWith(time: sessionStartTime + 1), context: context, writer: writer)

        // Then
        XCTAssertEqual(fatalErrorContext.sessionStopCount, 1)
        XCTAssertTrue(fatalErrorContext.viewsPublishedAfterStop.isEmpty, "There is no active view after the stop")
    }

    func testWhenNotSampledSessionIsStopped_itNotifiesTheStopOnce() throws {
        let fatalErrorContext = FatalErrorContextNotifierMock()

        // Given
        let sessionStartTime = Date()
        let scope: RUMSessionScope = .mockWith(
            parent: parent,
            startTime: sessionStartTime,
            dependencies: .mockWith(samplingRate: 0, fatalErrorContext: fatalErrorContext)
        )
        _ = scope.process(command: RUMStartViewCommand.mockWith(time: sessionStartTime, identity: ViewIdentifier("view")), context: context, writer: writer)

        // When
        _ = scope.process(command: RUMStopSessionCommand.mockWith(time: sessionStartTime + 1), context: context, writer: writer)

        // Then
        XCTAssertEqual(fatalErrorContext.sessionStopCount, 1)
    }

    func testGivenStoppedSessionKeptForPendingResource_whenTimeseriesDataArrives_itDoesNotReplaceTheCurrentSessionState() throws {
        let fatalErrorContext = FatalErrorContextNotifierMock()
        let timeseriesCollector = TimeseriesCollectorMock(hasData: false)

        // Given
        let sessionStartTime = Date()
        let scope: RUMSessionScope = .mockWith(
            parent: parent,
            startTime: sessionStartTime,
            dependencies: .mockWith(fatalErrorContext: fatalErrorContext, timeseriesCollector: timeseriesCollector)
        )
        _ = scope.process(command: RUMStartViewCommand.mockWith(time: sessionStartTime, identity: ViewIdentifier("view")), context: context, writer: writer)
        _ = scope.process(command: RUMStartResourceCommand.mockWith(resourceKey: "pending", time: sessionStartTime + 1), context: context, writer: writer)
        XCTAssertTrue(scope.process(command: RUMStopSessionCommand.mockWith(time: sessionStartTime + 2), context: context, writer: writer), "The session is kept for its pending resource")

        // When
        let successorState: RUMSessionState = .mockWith(sessionUUID: .mockRandom(), isSampled: true, hasTrackedAnyView: true)
        fatalErrorContext.sessionState = successorState // a new session started meanwhile
        timeseriesCollector.hasData = true
        _ = scope.process(command: RUMCommandMock(time: sessionStartTime + 3), context: context, writer: writer)

        // Then
        XCTAssertEqual(fatalErrorContext.sessionState, successorState, "The ended session must not republish its state")
    }

    func testWhenTimeseriesCollectorHasCollectedData_itUpdatesFatalErrorContextWithSessionState() throws {
        let fatalErrorContext = FatalErrorContextNotifierMock()
        let timeseriesCollector = TimeseriesCollectorMock(hasData: false)

        // Given
        let sessionStartTime = Date()
        let scope: RUMSessionScope = .mockWith(
            parent: parent,
            startTime: sessionStartTime,
            dependencies: .mockWith(
                fatalErrorContext: fatalErrorContext,
                timeseriesCollector: timeseriesCollector
            )
        )
        _ = scope.process(command: RUMStartViewCommand.mockWith(time: sessionStartTime), context: context, writer: writer)
        XCTAssertEqual(fatalErrorContext.sessionState?.hasTimeseries, false)

        // When
        timeseriesCollector.hasData = true
        _ = scope.process(command: RUMCommandMock(time: sessionStartTime.addingTimeInterval(1)), context: context, writer: writer)

        // Then
        XCTAssertEqual(fatalErrorContext.sessionState?.hasTimeseries, true)
    }

    func testWhenSessionScopeHasNoActiveView_itUpdatesFatalErrorContextWithView() throws {
        let featureScope = FeatureScopeMock()
        let fatalErrorContext = FatalErrorContextNotifierMock()

        // Given
        let sessionStartTime = Date()
        let scope: RUMSessionScope = .mockWith(
            parent: parent,
            startTime: sessionStartTime,
            dependencies: .mockWith(
                featureScope: featureScope,
                fatalErrorContext: fatalErrorContext
            )
        )

        // When
        let command = RUMStartViewCommand.mockWith(time: sessionStartTime, identity: .mockViewIdentifier(), name: "ActiveView")
        _ = scope.process(command: command, context: context, writer: writer)

        // Then
        XCTAssertEqual(fatalErrorContext.view?.view.name, "ActiveView")

        // When
        _ = scope.process(command: RUMStopViewCommand.mockWith(time: sessionStartTime.addingTimeInterval(1), identity: .mockViewIdentifier()), context: context, writer: writer)

        // Then
        XCTAssertNil(fatalErrorContext.view)
    }

    func testWhenSessionEnds_itUpdatesFatalErrorContextWithView() throws {
        let featureScope = FeatureScopeMock()
        let fatalErrorContext = FatalErrorContextNotifierMock()

        // Given
        let scope: RUMSessionScope = .mockWith(
            parent: parent,
            startTime: Date(),
            dependencies: .mockWith(
                featureScope: featureScope,
                fatalErrorContext: fatalErrorContext
            )
        )

        let command = RUMStartViewCommand.mockWith(time: Date(), identity: .mockViewIdentifier(), name: "ActiveView")

        // When
        _ = scope.process(command: command, context: context, writer: writer)

        // Then
        XCTAssertEqual(fatalErrorContext.view?.view.name, "ActiveView")

        // When
        _ = scope.process(command: RUMStopSessionCommand.mockWith(time: Date()), context: context, writer: writer)

        // Then
        XCTAssertNil(fatalErrorContext.view)
    }

    // MARK: - Stopping Sessions

    func testGivenActiveSession_whenStopSessionEvent_itSetsSessionActiveFalse() {
        // Given
        let scope: RUMSessionScope = .mockWith(
            parent: parent,
            startTime: Date()
        )

        // When
        let command = RUMStopSessionCommand.mockWith(time: Date())

        let result = scope.process(command: command, context: context, writer: writer)

        // Then
        XCTAssertFalse(scope.isActive)
        XCTAssertFalse(result)
    }

    func testGivenStoppedSession_itUpdatesContext() {
        // Given
        let scope: RUMSessionScope = .mockWith(
            parent: parent,
            startTime: Date()
        )
        _ = scope.process(command: RUMStopSessionCommand.mockWith(time: Date()), context: context, writer: writer)

        // When
        let context = scope.context

        XCTAssertFalse(context.isSessionActive)
    }

    func testGivenActiveSessionWithActiveView_whenStopSessionEvent_itStopsTheActiveView() throws {
        // Given
        let scope: RUMSessionScope = .mockWith(
            parent: parent,
            startTime: Date()
        )
        _ = scope.process(command: RUMStartViewCommand.mockWith(time: Date()), context: context, writer: writer)
        let view = try XCTUnwrap(scope.viewScopes.first)

        // When
        let command = RUMStopSessionCommand.mockWith(time: Date())

        let result = scope.process(command: command, context: context, writer: writer)

        // Then
        XCTAssertFalse(view.isActiveView)
        XCTAssertFalse(result)
    }

    func testWhenSessionScopeHasViewsWithPendingResources_whenStopSession_itKeepsTheScope() throws {
        // Given
        let scope: RUMSessionScope = .mockWith(
            parent: parent,
            startTime: Date()
        )
        XCTAssertTrue(scope.process(command: RUMStartViewCommand.mockWith(time: Date()), context: context, writer: writer))
        XCTAssertTrue(scope.process(command: RUMStartResourceCommand.mockWith(time: Date()), context: context, writer: writer))
        let view = try XCTUnwrap(scope.viewScopes.first)

        // When
        let command: RUMStopSessionCommand = .mockWith(time: Date())
        let keep = scope.process(command: command, context: context, writer: writer)

        // Then
        XCTAssertFalse(scope.isActive)
        XCTAssertFalse(view.isActiveView)
        XCTAssertTrue(keep, "The scope should be kept because it has pending events")
    }

    func testWhenSessionScopeHasViewsWithPendingResources_itClosesTheScopeWhenResourcesFinish() throws {
        // Given
        let scope: RUMSessionScope = .mockWith(
            parent: parent,
            startTime: Date()
        )
        _ = scope.process(command: RUMStartViewCommand.mockWith(time: Date()), context: context, writer: writer)
        let startResourceCommand = RUMStartResourceCommand.mockWith(time: Date())
        XCTAssertTrue(scope.process(command: startResourceCommand, context: context, writer: writer))
        XCTAssertTrue(scope.process(command: RUMStopSessionCommand.mockWith(time: Date()), context: context, writer: writer))

        // When
        let command = RUMStopResourceCommand.mockWith(resourceKey: startResourceCommand.resourceKey, time: Date())
        let keep = scope.process(command: command, context: context, writer: writer)

        // Then
        XCTAssertFalse(scope.isActive)
        XCTAssertFalse(keep, "The scope should be closed")
    }

    #if !os(watchOS)
    func testWhenSampledSessionIsStopped_itStopsSavingItsViewsForWatchdogTerminations() throws {
        let featureScope = FeatureScopeMock()
        let watchdogTermination = WatchdogTerminationMonitor(
            appStateManager: .mockRandom(),
            checker: .mockRandom(),
            storage: NOPDatadogCore().storage,
            feature: featureScope,
            reporter: WatchdogTerminationReporter.mockRandom()
        )
        watchdogTermination.currentState = .started

        // Given
        let sessionStartTime = Date()
        let scope: RUMSessionScope = .mockWith(
            parent: parent,
            startTime: sessionStartTime,
            dependencies: .mockWith(samplingRate: 100, watchdogTermination: watchdogTermination)
        )
        _ = scope.process(command: RUMStartViewCommand.mockWith(time: sessionStartTime, identity: ViewIdentifier("view")), context: context, writer: writer)

        // When
        _ = scope.process(command: RUMStopSessionCommand.mockWith(time: sessionStartTime + 1), context: context, writer: writer)

        // Then
        var savedView: RUMViewEvent??
        featureScope.rumDataStore.value(forKey: .watchdogRUMViewEvent) { savedView = $0 }
        XCTAssertNil(try XCTUnwrap(savedView))
    }

    func testWhenNotSampledSessionIsStopped_itSavesTheStopForWatchdogTerminations() throws {
        let featureScope = FeatureScopeMock()
        let watchdogTermination = WatchdogTerminationMonitor(
            appStateManager: .mockRandom(),
            checker: .mockRandom(),
            storage: NOPDatadogCore().storage,
            feature: featureScope,
            reporter: WatchdogTerminationReporter.mockRandom()
        )
        watchdogTermination.currentState = .started

        // Given
        let scope: RUMSessionScope = .mockWith(
            parent: parent,
            startTime: Date(),
            dependencies: .mockWith(samplingRate: 0, watchdogTermination: watchdogTermination)
        )

        // When
        _ = scope.process(command: RUMStopSessionCommand.mockWith(time: Date()), context: context, writer: writer)

        // Then
        var savedView: RUMViewEvent??
        featureScope.rumDataStore.value(forKey: .watchdogRUMViewEvent) { savedView = $0 }
        XCTAssertNil(try XCTUnwrap(savedView))
    }
    #endif

    func testWhenScopeEnded_itDoesNotStartNewViews() throws {
        // Given
        let scope: RUMSessionScope = .mockWith(
            parent: parent,
            startTime: Date()
        )
        _ = scope.process(command: RUMStopSessionCommand.mockWith(time: Date()), context: context, writer: writer)

        // When
        let command = RUMStartViewCommand.mockWith(time: Date())
        let result = scope.process(command: command, context: context, writer: writer)

        // Then
        XCTAssertTrue(scope.viewScopes.isEmpty)
        XCTAssertFalse(result)
    }

    func testWhenScopeEnded_itDoesNotCreateAnApplicationLaunchView() {
        // Note - This should happen because the application context should prevent against
        // it, but just in case
        // Given
        let scope: RUMSessionScope = .mockWith(
            parent: parent,
            startTime: Date()
        )
        _ = scope.process(command: RUMStopSessionCommand.mockWith(time: Date()), context: context, writer: writer)

        // When
        let command = RUMApplicationStartCommand(time: Date(), globalAttributes: [:], attributes: [:])
        let result = scope.process(command: command, context: context, writer: writer)

        // Then
        XCTAssertTrue(scope.viewScopes.isEmpty)
        XCTAssertFalse(result)
    }

    // MARK: - Usage

    func testGivenSessionWithNoActiveScope_whenReceivingRUMCommand_itLogsWarning() throws {
        func recordWarningOnReceiving(command: RUMCommand) -> String? {
            // Given
            let scope: RUMSessionScope = .mockWith(
                parent: parent,
                startTime: Date()
            )
            XCTAssertEqual(scope.viewScopes.count, 0)

            let dd = DD.mockWith(logger: CoreLoggerMock())
            defer { dd.reset() }

            // When
            _ = scope.process(command: command, context: context, writer: writer)

            // Then
            XCTAssertEqual(scope.viewScopes.count, 0)
            return dd.logger.warnLog?.message
        }

        let randomCommand = RUMCommandMock(time: Date(), canStartBackgroundView: false)
        let randomCommandLog = try XCTUnwrap(recordWarningOnReceiving(command: randomCommand))
        XCTAssertEqual(
            randomCommandLog,
            """
            \(String(describing: randomCommand)) was detected, but no view is active. To track views automatically, configure
            `RUM.Configuration.uiKitViewsPredicate` or use `.trackRUMView()` modifier in SwiftUI. You can also track views manually
            with `RUMMonitor.shared().startView()` and `RUMMonitor.shared().stopView()`.
            """
        )
    }

    func testGivenSessionWithNoActiveScope_whenReceivingSilentCommand_itDoesNotLogWarning() throws {
        func recordWarningOnReceiving(command: RUMCommand) -> String? {
            // Given
            let scope: RUMSessionScope = .mockWith(
                parent: parent,
                startTime: Date()
            )
            XCTAssertEqual(scope.viewScopes.count, 0)

            let dd = DD.mockWith(logger: CoreLoggerMock())
            defer { dd.reset() }

            // When
            _ = scope.process(command: command, context: context, writer: writer)

            // Then
            XCTAssertEqual(scope.viewScopes.count, 0)
            return dd.logger.warnLog?.message
        }

        let silentCommands: [RUMCommand] = [
            RUMKeepSessionAliveCommand(time: Date(), attributes: [:]),
            RUMUpdatePerformanceMetric(metric: .flutterBuildTime, value: 1.0, time: Date(), attributes: [:])
        ]

        for command in silentCommands {
            let log = recordWarningOnReceiving(command: command)
            XCTAssertNil(log, "It shouldn't log warning when receiving silent command: \(command)")
        }
    }

    // MARK: - Feature Operation Integration Tests

    func testProcessesFeatureOperationCommand_DelegatesToManager() {
        // Given
        let command: RUMOperationStepVitalCommand = .mockAny()
        let scope: RUMSessionScope = .mockWith(parent: parent)

        // When
        let result = scope.process(command: command, context: context, writer: writer)

        // Then
        XCTAssertTrue(result)
    }

    // MARK: - App launch metrics

    func testWhenSessionScopeReceivesTTIDCommand_itIsProcessedAccordingly() {
        // Given
        let command: RUMTimeToInitialDisplayCommand = .mockAny()
        let scope: RUMSessionScope = .mockWith(parent: parent)

        // When
        let result = scope.process(command: command, context: context, writer: writer)

        // Then
        XCTAssertTrue(result)
    }

    #if !os(watchOS)
    func testWhenSessionScopeReceivesTTIDCommand_itWritesAppLaunchVital() throws {
        // Given
        let processLaunchDate = Date()
        let context: DatadogContext = .mockWith(
            launchInfo: .mockWith(launchReason: .userLaunch, processLaunchDate: processLaunchDate)
        )
        let command: RUMTimeToInitialDisplayCommand = .mockWith(time: processLaunchDate.addingTimeInterval(1))
        let scope: RUMSessionScope = .mockWith(parent: parent, context: context)

        // When
        _ = scope.process(command: command, context: context, writer: writer)

        // Then
        let vital = try XCTUnwrap(writer.events(ofType: RUMVitalAppLaunchEvent.self).first?.vital)
        XCTAssertEqual(vital.appLaunchMetric, .ttid)
        XCTAssertEqual(vital.duration, Double(1.0.dd.toInt64Nanoseconds))
    }
    #endif

    func testWhenSessionScopeReceivesTTFDCommand_itIsProcessedAccordingly() {
        // Given
        let command: RUMTimeToFullDisplayCommand = .mockAny()
        let scope: RUMSessionScope = .mockWith(parent: parent)

        // When
        let result = scope.process(command: command, context: context, writer: writer)

        // Then
        XCTAssertTrue(result)
    }

    // MARK: - Timeseries collector lifecycle

    func testWhenSessionScopeIsCreated_itStartsTimeseriesCollector() {
        // Given
        let collector = TimeseriesCollectorSpy()

        // When
        let _: RUMSessionScope = .mockWith(
            parent: parent,
            dependencies: .mockWith(timeseriesCollector: collector)
        )

        // Then
        XCTAssertEqual(collector.startCallCount, 1)
        XCTAssertEqual(collector.stopCallCount, 0)
    }

    func testWhenSessionExpiresDueToMaxDuration_itStopsTimeseriesCollector() {
        // Given
        let collector = TimeseriesCollectorSpy()
        var currentTime = Date()
        let clock = MonotonicClockMock()
        let scope: RUMSessionScope = .mockWith(
            parent: parent,
            startTime: currentTime,
            dependencies: .mockWith(monotonicClock: clock, timeseriesCollector: collector)
        )

        // When — push past the max session duration
        advance(&currentTime, clock, by: RUMSessionScope.Constants.sessionMaxDuration)
        _ = scope.process(command: RUMCommandMock(time: currentTime), context: context, writer: writer)

        // Then
        XCTAssertEqual(collector.stopCallCount, 1)
    }

    func testWhenSessionExpiresDueToInactivity_itStopsTimeseriesCollector() {
        // Given
        let collector = TimeseriesCollectorSpy()
        var currentTime = Date()
        let clock = MonotonicClockMock()
        let scope: RUMSessionScope = .mockWith(
            parent: parent,
            startTime: currentTime,
            dependencies: .mockWith(monotonicClock: clock, timeseriesCollector: collector)
        )

        _ = scope.process(command: RUMCommandMock(time: currentTime), context: context, writer: writer)

        // When — push past the session inactivity timeout
        advance(&currentTime, clock, by: RUMSessionScope.Constants.sessionTimeoutDuration)
        _ = scope.process(command: RUMCommandMock(time: currentTime), context: context, writer: writer)

        // Then
        XCTAssertEqual(collector.stopCallCount, 1)
    }

    func testWhenSessionScopeStartsNewSession_itStartsCollectorWithCorrectSessionID() {
        // Given
        let collector = TimeseriesCollectorSpy()
        let applicationID = "test-app-id"

        // When
        let scope: RUMSessionScope = .mockWith(
            parent: parent,
            dependencies: .mockWith(
                rumApplicationID: applicationID,
                timeseriesCollector: collector
            )
        )

        // Then
        XCTAssertEqual(collector.startCallCount, 1)
        XCTAssertEqual(collector.lastStartedApplicationID, applicationID)
        XCTAssertNotNil(collector.lastStartedSessionID, "Session ID should be set")
        XCTAssertFalse(collector.lastStartedSessionID?.isEmpty ?? true)
        XCTAssertEqual(collector.lastStartedSessionType, .user)
    }

    func testWhenSessionIsNotSampled_itDoesNotStartTimeseriesCollector() {
        // Given
        let collector = TimeseriesCollectorSpy()

        // When
        _ = RUMSessionScope.mockWith(
            parent: parent,
            dependencies: .mockWith(samplingRate: 0, timeseriesCollector: collector)
        )

        // Then
        XCTAssertEqual(collector.startCallCount, 0)
    }

    #if !os(macOS)
    func testWhenSessionIsCreatedInBackground_itStartsThenPausesTimeseriesCollector() {
        // Given
        let collector = TimeseriesCollectorSpy()
        let sessionStartTime = Date()
        var context = self.context
        context.applicationStateHistory = .mockAppInBackground(since: sessionStartTime)

        // When
        _ = RUMSessionScope.mockWith(
            parent: parent,
            startTime: sessionStartTime,
            context: context,
            dependencies: .mockWith(timeseriesCollector: collector)
        )

        // Then
        XCTAssertEqual(collector.startCallCount, 1)
        XCTAssertEqual(collector.pauseCallCount, 1)
    }
    #endif

    func testWhenAppEntersBackground_itPausesTimeseriesCollector() {
        // Given
        let collector = TimeseriesCollectorSpy()
        let currentTime = Date()
        let scope: RUMSessionScope = .mockWith(
            parent: parent,
            startTime: currentTime,
            dependencies: .mockWith(timeseriesCollector: collector)
        )

        // When
        _ = scope.process(
            command: RUMHandleAppLifecycleEventCommand(time: currentTime, event: .didEnterBackground),
            context: context,
            writer: writer
        )

        // Then
        XCTAssertEqual(collector.pauseCallCount, 1)
        XCTAssertEqual(collector.resumeCallCount, 0)
    }

    func testWhenAppEntersForeground_itResumesTimeseriesCollector() {
        // Given
        let collector = TimeseriesCollectorSpy()
        let currentTime = Date()
        let scope: RUMSessionScope = .mockWith(
            parent: parent,
            startTime: currentTime,
            dependencies: .mockWith(timeseriesCollector: collector)
        )

        // When
        _ = scope.process(
            command: RUMHandleAppLifecycleEventCommand(time: currentTime, event: .willEnterForeground),
            context: context,
            writer: writer
        )

        // Then
        XCTAssertEqual(collector.resumeCallCount, 1)
        XCTAssertEqual(collector.pauseCallCount, 0)
    }

    // MARK: - View Cache Lifetime

    func testGivenLongLivedView_whenNextViewStarts_itRetainsDelayedContainerUntilInactiveTTL() throws {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let inactiveTTL: TimeInterval = 10
        let dateProvider = DateProviderMock(now: start)
        let viewCache = ViewCache(dateProvider: dateProvider, ttl: inactiveTTL)
        let sessionContext: DatadogContext = .mockWith(
            serverTimeOffset: 0,
            additionalContext: [SessionReplayCoreContext.HasReplay(value: true)]
        )
        let scope = makeSessionScope(
            viewCache: viewCache,
            startTime: start,
            context: sessionContext,
            dateProvider: dateProvider
        )

        let viewAID = try startView(
            in: scope,
            identity: ViewIdentifier("A"),
            at: start,
            dateProvider: dateProvider,
            context: sessionContext
        )
        let navigation = start.addingTimeInterval(100)
        let viewBID = try startView(
            in: scope,
            identity: ViewIdentifier("B"),
            at: navigation,
            dateProvider: dateProvider,
            context: sessionContext
        )
        viewCache.insert(
            id: "legacy-inactive",
            timestamp: milliseconds(start.addingTimeInterval(50)),
            hasReplay: true
        )

        dateProvider.now = navigation.addingTimeInterval(inactiveTTL)
        XCTAssertEqual(viewCache.lastView(before: milliseconds(navigation)), viewAID)

        let afterRetention = navigation.addingTimeInterval(inactiveTTL + 0.01)
        dateProvider.now = afterRetention
        XCTAssertNil(viewCache.lastView(before: milliseconds(navigation)))
        XCTAssertEqual(
            viewCache.lastView(before: milliseconds(navigation.addingTimeInterval(0.01))),
            viewBID
        )
    }

    func testGivenStoppedView_whenRetentionExpires_itReleasesCachedContainer() throws {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let inactiveTTL: TimeInterval = 10
        let dateProvider = DateProviderMock(now: start)
        let viewCache = ViewCache(dateProvider: dateProvider, ttl: inactiveTTL)
        let sessionContext: DatadogContext = .mockWith(
            serverTimeOffset: 0,
            additionalContext: [SessionReplayCoreContext.HasReplay(value: true)]
        )
        let scope = makeSessionScope(
            viewCache: viewCache,
            startTime: start,
            context: sessionContext,
            dateProvider: dateProvider
        )
        let viewAID = try startView(
            in: scope,
            identity: ViewIdentifier("A"),
            at: start,
            dateProvider: dateProvider,
            context: sessionContext
        )

        let resourceStart = start.addingTimeInterval(0.5)
        dateProvider.now = resourceStart
        _ = scope.process(
            command: RUMStartResourceCommand.mockWith(
                resourceKey: "retained-resource",
                time: resourceStart
            ),
            context: sessionContext,
            writer: writer
        )

        let stop = start.addingTimeInterval(1)
        dateProvider.now = stop
        _ = scope.process(
            command: RUMStopViewCommand.mockWith(time: stop, identity: ViewIdentifier("A")),
            context: sessionContext,
            writer: writer
        )
        let laterCleanup = stop.addingTimeInterval(inactiveTTL - 0.01)
        dateProvider.now = laterCleanup
        _ = scope.process(
            command: RUMStopViewCommand.mockWith(
                time: laterCleanup,
                identity: ViewIdentifier("A")
            ),
            context: sessionContext,
            writer: writer
        )

        XCTAssertEqual(viewCache.lastView(before: milliseconds(laterCleanup)), viewAID)
        let afterRetention = stop.addingTimeInterval(inactiveTTL + 0.01)
        dateProvider.now = afterRetention
        XCTAssertNil(viewCache.lastView(before: milliseconds(afterRetention)))
    }

    func testGivenStoppedSession_whenRetentionExpires_itReleasesCachedContainer() throws {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let inactiveTTL: TimeInterval = 10
        let dateProvider = DateProviderMock(now: start)
        let viewCache = ViewCache(dateProvider: dateProvider, ttl: inactiveTTL)
        let sessionContext: DatadogContext = .mockWith(
            serverTimeOffset: 0,
            additionalContext: [SessionReplayCoreContext.HasReplay(value: true)]
        )
        let scope = makeSessionScope(
            viewCache: viewCache,
            startTime: start,
            context: sessionContext,
            dateProvider: dateProvider
        )
        let viewAID = try startView(
            in: scope,
            identity: ViewIdentifier("A"),
            at: start,
            dateProvider: dateProvider,
            context: sessionContext
        )

        let stop = start.addingTimeInterval(1)
        dateProvider.now = stop
        XCTAssertFalse(
            scope.process(
                command: RUMStopSessionCommand.mockWith(time: stop),
                context: sessionContext,
                writer: writer
            )
        )

        let beforeRetention = stop.addingTimeInterval(inactiveTTL - 0.01)
        dateProvider.now = beforeRetention
        XCTAssertEqual(viewCache.lastView(before: milliseconds(beforeRetention)), viewAID)
        let afterRetention = stop.addingTimeInterval(inactiveTTL + 0.01)
        dateProvider.now = afterRetention
        XCTAssertNil(viewCache.lastView(before: milliseconds(afterRetention)))
    }

    func testGivenTimedOutSession_whenRetentionExpires_itReleasesCachedContainer() throws {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let inactiveTTL: TimeInterval = 10
        let dateProvider = DateProviderMock(now: start)
        let viewCache = ViewCache(dateProvider: dateProvider, ttl: inactiveTTL)
        let sessionContext: DatadogContext = .mockWith(
            serverTimeOffset: 0,
            additionalContext: [SessionReplayCoreContext.HasReplay(value: true)]
        )
        let scope = makeSessionScope(
            viewCache: viewCache,
            startTime: start,
            context: sessionContext,
            dateProvider: dateProvider
        )
        let viewAID = try startView(
            in: scope,
            identity: ViewIdentifier("A"),
            at: start,
            dateProvider: dateProvider,
            context: sessionContext
        )

        let timeout = start.addingTimeInterval(RUMSessionScope.Constants.sessionTimeoutDuration + 0.001)
        dateProvider.now = timeout
        XCTAssertFalse(
            scope.process(
                command: RUMCommandMock(time: timeout),
                context: sessionContext,
                writer: writer
            )
        )
        XCTAssertEqual(scope.endReason, .timeOut)

        let beforeRetention = timeout.addingTimeInterval(inactiveTTL - 0.01)
        dateProvider.now = beforeRetention
        XCTAssertEqual(viewCache.lastView(before: milliseconds(beforeRetention)), viewAID)
        let afterRetention = timeout.addingTimeInterval(inactiveTTL + 0.01)
        dateProvider.now = afterRetention
        XCTAssertNil(viewCache.lastView(before: milliseconds(afterRetention)))
    }

    func testGivenExpiredSession_whenRetentionExpires_itReleasesCachedContainer() throws {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let inactiveTTL: TimeInterval = 10
        let dateProvider = DateProviderMock(now: start)
        let viewCache = ViewCache(dateProvider: dateProvider, ttl: inactiveTTL)
        let sessionContext: DatadogContext = .mockWith(
            serverTimeOffset: 0,
            additionalContext: [SessionReplayCoreContext.HasReplay(value: true)]
        )
        let scope = makeSessionScope(
            viewCache: viewCache,
            startTime: start,
            context: sessionContext,
            dateProvider: dateProvider
        )
        let viewAID = try startView(
            in: scope,
            identity: ViewIdentifier("A"),
            at: start,
            dateProvider: dateProvider,
            context: sessionContext
        )

        let expiration = start.addingTimeInterval(RUMSessionScope.Constants.sessionMaxDuration + 0.001)
        let interactionInterval = RUMSessionScope.Constants.sessionTimeoutDuration - 1
        var interaction = start
        while interaction.addingTimeInterval(interactionInterval) < expiration {
            interaction = interaction.addingTimeInterval(interactionInterval)
            dateProvider.now = interaction
            XCTAssertTrue(
                scope.process(
                    command: RUMCommandMock(time: interaction, isUserInteraction: true),
                    context: sessionContext,
                    writer: writer
                )
            )
        }

        dateProvider.now = expiration
        XCTAssertFalse(
            scope.process(
                command: RUMCommandMock(time: expiration, isUserInteraction: true),
                context: sessionContext,
                writer: writer
            )
        )
        XCTAssertEqual(scope.endReason, .maxDuration)

        let beforeRetention = expiration.addingTimeInterval(inactiveTTL - 0.01)
        dateProvider.now = beforeRetention
        XCTAssertEqual(viewCache.lastView(before: milliseconds(beforeRetention)), viewAID)
        let afterRetention = expiration.addingTimeInterval(inactiveTTL + 0.01)
        dateProvider.now = afterRetention
        XCTAssertNil(viewCache.lastView(before: milliseconds(afterRetention)))
    }

    func testGivenReleasedSession_whenRetentionExpires_itReleasesCachedContainer() throws {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let inactiveTTL: TimeInterval = 10
        let dateProvider = DateProviderMock(now: start)
        let viewCache = ViewCache(dateProvider: dateProvider, ttl: inactiveTTL)
        let sessionContext: DatadogContext = .mockWith(
            serverTimeOffset: 0,
            additionalContext: [SessionReplayCoreContext.HasReplay(value: true)]
        )
        let release = start.addingTimeInterval(1)
        let viewAID: String
        weak var releasedScope: RUMSessionScope?

        do {
            let scope = makeSessionScope(
                viewCache: viewCache,
                startTime: start,
                context: sessionContext,
                dateProvider: dateProvider
            )
            releasedScope = scope
            viewAID = try startView(
                in: scope,
                identity: ViewIdentifier("A"),
                at: start,
                dateProvider: dateProvider,
                context: sessionContext
            )
            dateProvider.now = release
            XCTAssertEqual(viewCache.lastView(before: milliseconds(release)), viewAID)
        }

        XCTAssertNil(releasedScope)
        let beforeRetention = release.addingTimeInterval(inactiveTTL - 0.01)
        dateProvider.now = beforeRetention
        XCTAssertEqual(viewCache.lastView(before: milliseconds(beforeRetention)), viewAID)
        let afterRetention = release.addingTimeInterval(inactiveTTL + 0.01)
        dateProvider.now = afterRetention
        XCTAssertNil(viewCache.lastView(before: milliseconds(afterRetention)))
    }

    func testGivenRestoredSession_whenViewTransfers_itCachesFreshContainer() throws {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let dateProvider = DateProviderMock(now: start)
        let viewCache = ViewCache(dateProvider: dateProvider, ttl: 10)
        let sessionContext: DatadogContext = .mockWith(
            serverTimeOffset: 0,
            additionalContext: [SessionReplayCoreContext.HasReplay(value: true)]
        )
        var oldScope: RUMSessionScope? = makeSessionScope(
            viewCache: viewCache,
            startTime: start,
            context: sessionContext,
            dateProvider: dateProvider
        )
        let oldViewID = try startView(
            in: try XCTUnwrap(oldScope),
            identity: ViewIdentifier("A"),
            at: start,
            dateProvider: dateProvider,
            context: sessionContext
        )

        let restoration = start.addingTimeInterval(1)
        dateProvider.now = restoration
        let restoredScope = RUMSessionScope(
            from: try XCTUnwrap(oldScope),
            startTime: restoration,
            monotonicStartTime: dateProvider.now.timeIntervalSinceReferenceDate,
            startPrecondition: .userAppLaunch,
            context: sessionContext,
            transferActiveView: true,
            applicationState: .mockAny()
        )
        let restoredViewID = try XCTUnwrap(restoredScope.viewScopes.last).viewUUID.toRUMDataFormat

        weak var releasedOldScope: RUMSessionScope? = oldScope
        let oldRelease = restoration.addingTimeInterval(0.5)
        dateProvider.now = oldRelease
        oldScope = nil

        XCTAssertNil(releasedOldScope)
        XCTAssertNotEqual(restoredViewID, oldViewID)
        let afterRetention = oldRelease.addingTimeInterval(10.01)
        dateProvider.now = afterRetention
        XCTAssertEqual(viewCache.lastView(before: milliseconds(afterRetention)), restoredViewID)
    }

    func testGivenSessionViewCache_whenCapacityIsExceeded_itPreservesNewestViews() throws {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let dateProvider = DateProviderMock(now: start)
        let viewCache = ViewCache(dateProvider: dateProvider, ttl: 100, capacity: 2)
        let sessionContext: DatadogContext = .mockWith(
            serverTimeOffset: 0,
            additionalContext: [SessionReplayCoreContext.HasReplay(value: true)]
        )
        let scope = makeSessionScope(
            viewCache: viewCache,
            startTime: start,
            context: sessionContext,
            dateProvider: dateProvider
        )

        let viewAID = try startView(
            in: scope,
            identity: ViewIdentifier("A"),
            at: start,
            dateProvider: dateProvider,
            context: sessionContext
        )
        let viewBStart = start.addingTimeInterval(1)
        let viewBID = try startView(
            in: scope,
            identity: ViewIdentifier("B"),
            at: viewBStart,
            dateProvider: dateProvider,
            context: sessionContext
        )
        let viewCStart = start.addingTimeInterval(2)
        let viewCID = try startView(
            in: scope,
            identity: ViewIdentifier("C"),
            at: viewCStart,
            dateProvider: dateProvider,
            context: sessionContext
        )

        XCTAssertNil(viewCache.lastView(before: milliseconds(viewBStart)))
        XCTAssertEqual(viewCache.lastView(before: milliseconds(viewCStart)), viewBID)
        XCTAssertEqual(
            viewCache.lastView(before: milliseconds(viewCStart.addingTimeInterval(0.001))),
            viewCID
        )
        XCTAssertNotEqual(viewAID, viewBID)
    }

    /// Advances both the simulated wall clock (what `RUMCommand.time` carries) and the session clock
    /// (what bounds session lifetime), as real elapsed time would move both.
    private func advance(_ currentTime: inout Date, _ clock: MonotonicClockMock, by interval: TimeInterval) {
        currentTime.addTimeInterval(interval)
        clock.advance(by: interval)
    }

    private func makeSessionScope(
        viewCache: ViewCache,
        startTime: Date,
        context: DatadogContext,
        dateProvider: DateProvider
    ) -> RUMSessionScope {
        .mockWith(
            parent: parent,
            startTime: startTime,
            context: context,
            dependencies: .mockWith(
                samplingRate: 100,
                viewCache: viewCache,
                monotonicClock: DateProviderMonotonicClock(dateProvider: dateProvider)
            )
        )
    }

    private func startView(
        in scope: RUMSessionScope,
        identity: ViewIdentifier,
        at time: Date,
        dateProvider: DateProviderMock,
        context: DatadogContext
    ) throws -> String {
        dateProvider.now = time
        _ = scope.process(
            command: RUMStartViewCommand.mockWith(
                time: time,
                identity: identity,
                name: "view",
                path: "view"
            ),
            context: context,
            writer: writer
        )
        return try XCTUnwrap(scope.viewScopes.last).viewUUID.toRUMDataFormat
    }

    private func milliseconds(_ date: Date) -> Int64 {
        date.timeIntervalSince1970.dd.toInt64Milliseconds
    }

    // MARK: - Resource Completion Ownership

    func testGivenRetainedResource_whenItSucceeds_itDoesNotCountInAnotherViewsAction() throws {
        let time = Date.mockDecember15th2019At10AMUTC()
        let scope: RUMSessionScope = .mockWith(parent: parent, startTime: time, dependencies: .mockWith(samplingRate: 100, trackFrustrations: true))
        let h1 = ViewIdentifier("previous-view"), h2 = ViewIdentifier("current-view")
        let resourceKey = "previous-view-success"

        _ = scope.process(
            command: RUMStartViewCommand.mockWith(time: time, identity: h1),
            context: context,
            writer: writer
        )
        let h1View = try XCTUnwrap(scope.viewScopes.last)
        _ = scope.process(
            command: RUMStartResourceCommand.mockWith(resourceKey: resourceKey, time: time.addingTimeInterval(0.010), url: "https://example.com/h1-success"),
            context: context,
            writer: writer
        )
        _ = scope.process(
            command: RUMStartViewCommand.mockWith(time: time.addingTimeInterval(0.020), identity: h2),
            context: context,
            writer: writer
        )
        let h2View = try XCTUnwrap(scope.viewScopes.last)
        _ = scope.process(
            command: RUMStartUserActionCommand.mockWith(time: time.addingTimeInterval(0.030), actionType: resourceActionType, name: "H2 continuous"),
            context: context,
            writer: writer
        )
        _ = scope.process(
            command: RUMAddResourceMetricsCommand.mockWith(resourceKey: resourceKey, time: time.addingTimeInterval(0.040), metrics: resourceMetrics(at: time)),
            context: context,
            writer: writer
        )
        _ = scope.process(
            command: RUMStopResourceCommand.mockWith(
                resourceKey: resourceKey,
                time: time.addingTimeInterval(0.050),
                kind: .native,
                httpStatusCode: 200,
                size: 42
            ),
            context: context,
            writer: writer
        )
        _ = scope.process(
            command: RUMStopUserActionCommand.mockWith(time: time.addingTimeInterval(0.060), actionType: resourceActionType),
            context: context,
            writer: writer
        )

        let resources = writer.events(ofType: RUMResourceEvent.self)
        XCTAssertEqual(resources.count, 1)
        let resource = try XCTUnwrap(resources.first)
        XCTAssertEqual(resource.session.id, scope.context.sessionID.toRUMDataFormat)
        XCTAssertEqual(resource.view.id, h1View.viewUUID.toRUMDataFormat)
        XCTAssertEqual(resource.resource.encodedBodySize, 1_500)
        XCTAssertEqual(resource.resource.decodedBodySize, 2_048)
        let actions = writer.events(ofType: RUMActionEvent.self)
        XCTAssertEqual(actions.count, 1)
        let action = try XCTUnwrap(actions.first)
        XCTAssertEqual(action.view.id, h2View.viewUUID.toRUMDataFormat)
        XCTAssertEqual(try XCTUnwrap(action.action.resource).count, 0)
        XCTAssertEqual(try XCTUnwrap(action.action.error).count, 0)
        XCTAssertNil(action.action.frustration)
    }

    func testGivenRetainedResource_whenItFails_itDoesNotFrustrateAnotherViewsAction() throws {
        let time = Date.mockDecember15th2019At10AMUTC()
        let scope: RUMSessionScope = .mockWith(parent: parent, startTime: time, dependencies: .mockWith(samplingRate: 100, trackFrustrations: true))
        let h1 = ViewIdentifier("previous-view-error"), h2 = ViewIdentifier("current-error-view")
        let resourceKey = "previous-view-error"

        _ = scope.process(
            command: RUMStartViewCommand.mockWith(time: time, identity: h1),
            context: context,
            writer: writer
        )
        let h1View = try XCTUnwrap(scope.viewScopes.last)
        _ = scope.process(
            command: RUMStartResourceCommand.mockWith(resourceKey: resourceKey, time: time.addingTimeInterval(0.010), url: "https://example.com/h1-error"),
            context: context,
            writer: writer
        )
        _ = scope.process(
            command: RUMStartViewCommand.mockWith(time: time.addingTimeInterval(0.020), identity: h2),
            context: context,
            writer: writer
        )
        let h2View = try XCTUnwrap(scope.viewScopes.last)
        _ = scope.process(
            command: RUMStartUserActionCommand.mockWith(time: time.addingTimeInterval(0.030), actionType: resourceActionType, name: "H2 continuous"),
            context: context,
            writer: writer
        )
        _ = scope.process(
            command: RUMAddResourceMetricsCommand.mockWith(resourceKey: resourceKey, time: time.addingTimeInterval(0.040), metrics: resourceMetrics(at: time)),
            context: context,
            writer: writer
        )
        _ = scope.process(
            command: RUMStopResourceWithErrorCommand.mockWithErrorMessage(
                resourceKey: resourceKey,
                time: time.addingTimeInterval(0.050),
                message: "H1 error",
                type: "TestResourceError",
                source: .network,
                httpStatusCode: 500
            ),
            context: context,
            writer: writer
        )
        _ = scope.process(
            command: RUMStopUserActionCommand.mockWith(time: time.addingTimeInterval(0.060), actionType: resourceActionType),
            context: context,
            writer: writer
        )

        let errors = writer.events(ofType: RUMErrorEvent.self)
        XCTAssertEqual(errors.count, 1)
        let error = try XCTUnwrap(errors.first)
        XCTAssertEqual(error.session.id, scope.context.sessionID.toRUMDataFormat)
        XCTAssertEqual(error.view.id, h1View.viewUUID.toRUMDataFormat)
        XCTAssertEqual(error.error.resource?.url, "https://example.com/h1-error")
        let actions = writer.events(ofType: RUMActionEvent.self)
        XCTAssertEqual(actions.count, 1)
        let action = try XCTUnwrap(actions.first)
        XCTAssertEqual(action.view.id, h2View.viewUUID.toRUMDataFormat)
        XCTAssertEqual(try XCTUnwrap(action.action.resource).count, 0)
        XCTAssertEqual(try XCTUnwrap(action.action.error).count, 0)
        XCTAssertNil(action.action.frustration)
    }

    func testGivenForeignResourceCompletion_whenActionExpires_itPreservesClockDrivenExpiration() throws {
        let time = Date(timeIntervalSinceReferenceDate: 0)
        let scope: RUMSessionScope = .mockWith(parent: parent, startTime: time, dependencies: .mockWith(samplingRate: 100))
        let resourceKey = "completion-after-action-expiry"
        _ = scope.process(
            command: RUMStartViewCommand.mockWith(time: time, identity: ViewIdentifier("h1")),
            context: context,
            writer: writer
        )
        _ = scope.process(
            command: RUMStartResourceCommand.mockWith(resourceKey: resourceKey, time: time.addingTimeInterval(0.010)),
            context: context,
            writer: writer
        )
        _ = scope.process(
            command: RUMStartViewCommand.mockWith(time: time.addingTimeInterval(0.020), identity: ViewIdentifier("h2")),
            context: context,
            writer: writer
        )
        let actionStart = time.addingTimeInterval(0.030)
        _ = scope.process(
            command: RUMAddUserActionCommand.mockWith(time: actionStart, actionType: resourceActionType, name: "H2 discrete"),
            context: context,
            writer: writer
        )
        _ = scope.process(
            command: RUMStopResourceCommand.mockWith(
                resourceKey: resourceKey,
                time: actionStart.addingTimeInterval(RUMUserActionScope.Constants.discreteActionTimeoutDuration + 0.001),
                kind: .native
            ),
            context: context,
            writer: writer
        )

        let actions = writer.events(ofType: RUMActionEvent.self)
        XCTAssertEqual(actions.count, 1)
        let action = try XCTUnwrap(actions.first)
        XCTAssertLessThanOrEqual(abs(try XCTUnwrap(action.action.loadingTime) - RUMUserActionScope.Constants.discreteActionTimeoutDuration.dd.toInt64Nanoseconds), 1)
        XCTAssertEqual(try XCTUnwrap(action.action.resource).count, 0)
    }

    func testGivenForeignResourceMetrics_whenActionExpires_itPreservesClockDrivenExpiration() throws {
        let time = Date(timeIntervalSinceReferenceDate: 0)
        let scope: RUMSessionScope = .mockWith(parent: parent, startTime: time, dependencies: .mockWith(samplingRate: 100))
        let resourceKey = "metrics-after-action-expiry"
        _ = scope.process(
            command: RUMStartViewCommand.mockWith(time: time, identity: ViewIdentifier("h1")),
            context: context,
            writer: writer
        )
        _ = scope.process(
            command: RUMStartResourceCommand.mockWith(resourceKey: resourceKey, time: time.addingTimeInterval(0.010)),
            context: context,
            writer: writer
        )
        _ = scope.process(
            command: RUMStartViewCommand.mockWith(time: time.addingTimeInterval(0.020), identity: ViewIdentifier("h2")),
            context: context,
            writer: writer
        )
        let actionStart = time.addingTimeInterval(0.030)
        _ = scope.process(
            command: RUMAddUserActionCommand.mockWith(time: actionStart, actionType: resourceActionType, name: "H2 discrete"),
            context: context,
            writer: writer
        )
        _ = scope.process(
            command: RUMAddResourceMetricsCommand.mockWith(
                resourceKey: resourceKey,
                time: actionStart.addingTimeInterval(RUMUserActionScope.Constants.discreteActionTimeoutDuration + 0.001),
                metrics: resourceMetrics(at: time)
            ),
            context: context,
            writer: writer
        )

        let actions = writer.events(ofType: RUMActionEvent.self)
        XCTAssertEqual(actions.count, 1)
        let action = try XCTUnwrap(actions.first)
        XCTAssertLessThanOrEqual(abs(try XCTUnwrap(action.action.loadingTime) - RUMUserActionScope.Constants.discreteActionTimeoutDuration.dd.toInt64Nanoseconds), 1)
        XCTAssertEqual(try XCTUnwrap(action.action.resource).count, 0)
    }

    func testGivenSameViewResource_whenItSucceeds_itCountsInCurrentAction() throws {
        let time = Date.mockDecember15th2019At10AMUTC()
        let scope: RUMSessionScope = .mockWith(parent: parent, startTime: time, dependencies: .mockWith(samplingRate: 100))
        let resourceKey = "same-view-success"
        _ = scope.process(
            command: RUMStartViewCommand.mockWith(time: time, identity: ViewIdentifier("same")),
            context: context,
            writer: writer
        )
        _ = scope.process(
            command: RUMStartUserActionCommand.mockWith(time: time.addingTimeInterval(0.010), actionType: resourceActionType),
            context: context,
            writer: writer
        )
        _ = scope.process(
            command: RUMStartResourceCommand.mockWith(resourceKey: resourceKey, time: time.addingTimeInterval(0.020)),
            context: context,
            writer: writer
        )
        _ = scope.process(
            command: RUMAddResourceMetricsCommand.mockWith(resourceKey: resourceKey, time: time.addingTimeInterval(0.030), metrics: resourceMetrics(at: time)),
            context: context,
            writer: writer
        )
        _ = scope.process(
            command: RUMStopResourceCommand.mockWith(resourceKey: resourceKey, time: time.addingTimeInterval(0.040), kind: .native),
            context: context,
            writer: writer
        )
        _ = scope.process(
            command: RUMStopUserActionCommand.mockWith(time: time.addingTimeInterval(0.050), actionType: resourceActionType),
            context: context,
            writer: writer
        )
        let actions = writer.events(ofType: RUMActionEvent.self)
        XCTAssertEqual(actions.count, 1)
        XCTAssertEqual(try XCTUnwrap(actions.first).action.resource?.count, 1)
    }

    func testGivenSameViewResource_whenItFails_itCountsAndFrustratesCurrentAction() throws {
        let time = Date.mockDecember15th2019At10AMUTC()
        let scope: RUMSessionScope = .mockWith(parent: parent, startTime: time, dependencies: .mockWith(samplingRate: 100, trackFrustrations: true))
        let resourceKey = "same-view-error"
        _ = scope.process(
            command: RUMStartViewCommand.mockWith(time: time, identity: ViewIdentifier("same")),
            context: context,
            writer: writer
        )
        _ = scope.process(
            command: RUMStartUserActionCommand.mockWith(time: time.addingTimeInterval(0.010), actionType: resourceActionType),
            context: context,
            writer: writer
        )
        _ = scope.process(
            command: RUMStartResourceCommand.mockWith(resourceKey: resourceKey, time: time.addingTimeInterval(0.020)),
            context: context,
            writer: writer
        )
        _ = scope.process(
            command: RUMAddResourceMetricsCommand.mockWith(resourceKey: resourceKey, time: time.addingTimeInterval(0.030), metrics: resourceMetrics(at: time)),
            context: context,
            writer: writer
        )
        _ = scope.process(
            command: RUMStopResourceWithErrorCommand.mockWithErrorMessage(
                resourceKey: resourceKey,
                time: time.addingTimeInterval(0.040),
                message: "same error",
                type: "TestResourceError",
                source: .network,
                httpStatusCode: 500
            ),
            context: context,
            writer: writer
        )
        _ = scope.process(
            command: RUMStopUserActionCommand.mockWith(time: time.addingTimeInterval(0.050), actionType: resourceActionType),
            context: context,
            writer: writer
        )
        let actions = writer.events(ofType: RUMActionEvent.self)
        XCTAssertEqual(actions.count, 1)
        let action = try XCTUnwrap(actions.first)
        XCTAssertEqual(try XCTUnwrap(action.action.error).count, 1)
        #if os(macOS)
        XCTAssertEqual(action.action.frustration?.type, [.errorClick])
        #else
        XCTAssertEqual(action.action.frustration?.type, [.errorTap])
        #endif
    }

    func testGivenSameViewResponseAndError_whenResourceCompletes_itPreservesActionErrorSignal() throws {
        let time = Date.mockDecember15th2019At10AMUTC()
        let scope: RUMSessionScope = .mockWith(
            parent: parent,
            startTime: time,
            dependencies: .mockWith(samplingRate: 100, trackFrustrations: true)
        )
        let resourceKey = "same-view-response-and-error"
        _ = scope.process(
            command: RUMStartViewCommand.mockWith(time: time, identity: ViewIdentifier("same")),
            context: context,
            writer: writer
        )
        let view = try XCTUnwrap(scope.viewScopes.last)
        _ = scope.process(
            command: RUMStartUserActionCommand.mockWith(
                time: time.addingTimeInterval(0.010),
                actionType: resourceActionType,
                name: "Search"
            ),
            context: context,
            writer: writer
        )
        _ = scope.process(
            command: RUMStartResourceCommand.mockWith(
                resourceKey: resourceKey,
                time: time.addingTimeInterval(0.020),
                url: "https://example.com/same-view-response-and-error"
            ),
            context: context,
            writer: writer
        )
        _ = scope.process(
            command: RUMAddResourceMetricsCommand.mockWith(
                resourceKey: resourceKey,
                time: time.addingTimeInterval(0.030),
                metrics: resourceMetrics(at: time)
            ),
            context: context,
            writer: writer
        )
        _ = scope.process(
            command: RUMStopResourceCommand.mockWith(
                resourceKey: resourceKey,
                time: time.addingTimeInterval(0.040),
                kind: .native,
                httpStatusCode: 200,
                size: 42
            ),
            context: context,
            writer: writer
        )
        _ = scope.process(
            command: RUMStopResourceWithErrorCommand.mockWithErrorMessage(
                resourceKey: resourceKey,
                time: time.addingTimeInterval(0.050),
                message: "response and error",
                type: "NetworkError",
                source: .network,
                httpStatusCode: 200
            ),
            context: context,
            writer: writer
        )
        _ = scope.process(
            command: RUMStopUserActionCommand.mockWith(
                time: time.addingTimeInterval(0.060),
                actionType: resourceActionType
            ),
            context: context,
            writer: writer
        )

        let resources = writer.events(ofType: RUMResourceEvent.self)
        XCTAssertEqual(resources.count, 1)
        let resource = try XCTUnwrap(resources.first)
        XCTAssertEqual(resource.session.id, scope.context.sessionID.toRUMDataFormat)
        XCTAssertEqual(resource.view.id, view.viewUUID.toRUMDataFormat)
        XCTAssertEqual(resource.resource.encodedBodySize, 1_500)
        XCTAssertEqual(resource.resource.decodedBodySize, 2_048)
        XCTAssertTrue(writer.events(ofType: RUMErrorEvent.self).isEmpty)

        let actions = writer.events(ofType: RUMActionEvent.self)
        XCTAssertEqual(actions.count, 1)
        let action = try XCTUnwrap(actions.first)
        XCTAssertEqual(action.session.id, scope.context.sessionID.toRUMDataFormat)
        XCTAssertEqual(action.view.id, view.viewUUID.toRUMDataFormat)
        XCTAssertEqual(try XCTUnwrap(action.action.resource).count, 1)
        XCTAssertEqual(try XCTUnwrap(action.action.error).count, 1)
        #if os(macOS)
        XCTAssertEqual(action.action.frustration?.type, [.errorClick])
        #else
        XCTAssertEqual(action.action.frustration?.type, [.errorTap])
        #endif
    }

    private var resourceActionType: RUMActionType {
        #if os(macOS)
        .click
        #else
        .tap
        #endif
    }

    private func resourceMetrics(at time: Date) -> ResourceMetrics {
        .mockWith(
            fetch: .init(start: time.addingTimeInterval(0.010), end: time.addingTimeInterval(0.020)),
            dns: .init(start: time.addingTimeInterval(0.011), end: time.addingTimeInterval(0.012)),
            responseBodySize: (encoded: 1_500, decoded: 2_048)
        )
    }
}

// MARK: - Test Helpers

private class TimeseriesCollectorSpy: TimeseriesCollecting {
    weak var activeContextReader: RUMActiveContextReader?
    var startCallCount = 0
    var pauseCallCount = 0
    var resumeCallCount = 0
    var stopCallCount = 0
    var lastStartedSessionID: String?
    var lastStartedApplicationID: String?
    var lastStartedSessionType: RUMSessionType?
    var lastStoppedSessionID: String?
    var lastPausedSessionID: String?
    var lastResumedSessionID: String?

    func start(sessionID: String, applicationID: String, sessionType: RUMSessionType) {
        startCallCount += 1
        lastStartedSessionID = sessionID
        lastStartedApplicationID = applicationID
        lastStartedSessionType = sessionType
    }

    func pause(sessionID: String) {
        pauseCallCount += 1
        lastPausedSessionID = sessionID
    }

    func resume(sessionID: String) {
        resumeCallCount += 1
        lastResumedSessionID = sessionID
    }

    func stop(sessionID: String) {
        stopCallCount += 1
        lastStoppedSessionID = sessionID
    }

    var noteActivityCallCount = 0
    var lastActivitySessionID: String?

    func noteActivity(sessionID: String) {
        noteActivityCallCount += 1
        lastActivitySessionID = sessionID
    }

    var flushCallCount = 0

    func flush() {
        flushCallCount += 1
    }

    func stopForTermination() {}

    func hasCollectedData(sessionID: String) -> Bool {
        return false
    }
}

extension RUMSessionScopeTests {
    func testGivenAutomaticUnownedCompletion_itDoesNotMutateCurrentAction() throws {
        let fixture = RUMResourceCompletionFixture()
        fixture.startView("current")
        fixture.startAction("current")
        fixture.send(try fixture.automaticCompletion(error: false))
        fixture.send(try fixture.automaticCompletion(error: true))
        fixture.stopAction()
        try fixture.assertAction("current", resources: 0, errors: 0)
        XCTAssertTrue(fixture.resources.isEmpty)
        XCTAssertTrue(fixture.errors.isEmpty)
    }

    func testGivenResourceStartedBeforeReplacementAction_itCountsOnlyCurrentOwningAction() throws {
        let fixture = RUMResourceCompletionFixture()
        let completion = try fixture.automaticCompletion(error: true)
        let key = try XCTUnwrap(completion as? RUMResourceCommand).resourceKey
        fixture.startView("owner")
        fixture.startResource(key)
        fixture.startAction("first")
        fixture.stopAction()
        fixture.startAction("replacement")
        fixture.send(completion)
        fixture.stopAction()
        try fixture.assertAction("first", resources: 0, errors: 0)
        try fixture.assertAction("replacement", resources: 0, errors: 1)
        XCTAssertEqual(fixture.errors.count, 1)
    }

    func testGivenUnknownManualCompletions_itPreservesLegacyActionCounts() throws {
        let fixture = RUMResourceCompletionFixture()
        fixture.startView("manual")
        fixture.startAction("manual")
        fixture.stopResource("unknown")
        fixture.stopResource("unknown")
        fixture.failResource("unknown")
        fixture.stopAction()
        try fixture.assertAction("manual", resources: 2, errors: 1)
        XCTAssertTrue(fixture.resources.isEmpty)
        XCTAssertTrue(fixture.errors.isEmpty)
    }

    func testGivenTimedOutSessionResource_whenItSucceeds_itDoesNotCountInNewSessionAction() throws {
        try assertExpiredSessionCompletion(by: .timeOut, error: false)
    }

    func testGivenTimedOutSessionResource_whenItFails_itDoesNotFrustrateNewSessionAction() throws {
        try assertExpiredSessionCompletion(by: .timeOut, error: true)
    }

    func testGivenMaxDurationSessionResource_whenItSucceeds_itDoesNotCountInNewSessionAction() throws {
        try assertExpiredSessionCompletion(by: .maxDuration, error: false)
    }

    func testGivenMaxDurationSessionResource_whenItFails_itDoesNotFrustrateNewSessionAction() throws {
        try assertExpiredSessionCompletion(by: .maxDuration, error: true)
    }

    func testGivenReusedExpiredSessionResourceKey_whenBothResourcesComplete_itCountsOneResourceInNewSessionAction() throws {
        try assertReusedExpiredSessionResourceKey(startExpiresSession: false)
    }

    func testGivenReusingStartExpiresSession_whenBothResourcesComplete_itCountsOneResourceInNewSessionAction() throws {
        try assertReusedExpiredSessionResourceKey(startExpiresSession: true)
    }

    func testGivenCompletionExpiresSession_whenKeyIsStoppedAgain_itPreservesLegacyActionCounts() throws {
        let fixture = RUMResourceCompletionFixture(applicationScope: true)
        fixture.startView("expired")
        fixture.startResource("late")
        fixture.expireSession(by: .timeOut)
        // The expired Resource's completion ends its session, so the key no longer refers to it.
        fixture.stopResource("late")
        fixture.startView("current")
        fixture.startAction("current")
        fixture.stopResource("late")
        fixture.stopAction()
        try fixture.assertAction("current", resources: 1, errors: 0)
        XCTAssertTrue(fixture.resources.isEmpty)
    }

    private func assertReusedExpiredSessionResourceKey(
        startExpiresSession: Bool,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let fixture = RUMResourceCompletionFixture(applicationScope: true)
        fixture.startView("expired")
        fixture.startResource("reused")
        fixture.expireSession(by: .timeOut)
        if !startExpiresSession {
            fixture.startView("current")
        }
        // When the start expires the session, the new session restarts the last view to track it.
        fixture.startResource("reused")
        fixture.startAction("current")
        // One stop completes the expired Resource. Only the stop owned by a tracked view counts.
        fixture.stopResource("reused")
        fixture.stopResource("reused")
        fixture.stopAction()
        try fixture.assertAction("current", resources: 1, errors: 0, file: file, line: line)
        XCTAssertEqual(fixture.resources.count, 1, file: file, line: line)
    }

    private func assertExpiredSessionCompletion(
        by reason: RUMSessionScope.EndReason,
        error: Bool,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let fixture = RUMResourceCompletionFixture(applicationScope: true)
        fixture.startView("expired")
        fixture.startResource("late")
        fixture.expireSession(by: reason)
        fixture.startView("current")
        fixture.startAction("current")
        error ? fixture.failResource("late") : fixture.stopResource("late")
        fixture.stopAction()
        try fixture.assertAction("current", resources: 0, errors: 0, file: file, line: line)
        XCTAssertTrue(fixture.resources.isEmpty, file: file, line: line)
        XCTAssertTrue(fixture.errors.isEmpty, file: file, line: line)
    }

    func testGivenReusedManualKey_itCompletesCurrentTrackedResource() throws {
        let fixture = RUMResourceCompletionFixture()
        fixture.startView("old")
        fixture.startResource("reused")
        fixture.stopResource("reused")
        let old = try XCTUnwrap(fixture.resources.first).view.id
        fixture.startView("new")
        fixture.startAction("new")
        fixture.startResource("reused")
        fixture.failResource("reused")
        fixture.stopAction()
        XCTAssertEqual(fixture.resources.count, 1)
        XCTAssertEqual(fixture.errors.count, 1)
        XCTAssertNotEqual(try XCTUnwrap(fixture.errors.first).view.id, old)
        try fixture.assertAction("new", resources: 0, errors: 1)
    }

    func testGivenAmbiguousAutomaticKey_itSettlesKnownOwnersWithoutMutatingForeignAction() throws {
        let fixture = RUMResourceCompletionFixture()
        let completion = try fixture.automaticCompletion(error: false)
        let key = try XCTUnwrap(completion as? RUMResourceCommand).resourceKey
        fixture.startView("one")
        fixture.startResource(key)
        fixture.startView("two")
        fixture.startResource(key)
        fixture.startView("foreign")
        fixture.startAction("foreign")
        fixture.send(completion)
        fixture.stopAction()
        try fixture.assertAction("foreign", resources: 0, errors: 0)
        XCTAssertEqual(fixture.resources.count, 2)
        XCTAssertEqual(Set(fixture.resources.map { $0.view.id }).count, 2)
        XCTAssertTrue(fixture.errors.isEmpty)
        XCTAssertEqual(fixture.session?.viewScopes.count, 1)
        XCTAssertTrue(fixture.session?.viewScopes.allSatisfy { $0.resourceScopes.isEmpty } == true)
    }

    func testGivenMultipleManualOwners_itPreservesOwnersAndIgnoresForeignAction() throws {
        let fixture = RUMResourceCompletionFixture()
        fixture.startView("one")
        fixture.startResource("shared")
        fixture.startView("two")
        fixture.startResource("shared")
        fixture.startView("foreign")
        fixture.startAction("foreign")
        fixture.stopResource("shared")
        fixture.stopAction()
        XCTAssertEqual(fixture.resources.count, 2)
        XCTAssertEqual(Set(fixture.resources.map { $0.view.id }).count, 2)
        try fixture.assertAction("foreign", resources: 0, errors: 0)
    }
}

final class RUMResourceCompletionFixture {
    let application: RUMApplicationScope
    let session: RUMSessionScope?
    let writer = FileWriterMock()
    let context: DatadogContext
    private let monotonicClock = MonotonicClockMock()
    /// Advances the injected monotonic clock by the same interval as this simulated wall clock.
    var time = Date.mockDecember15th2019At10AMUTC() {
        didSet { monotonicClock.advance(by: time.timeIntervalSince(oldValue)) }
    }
    var resources: [RUMResourceEvent] { writer.events(ofType: RUMResourceEvent.self) }
    var errors: [RUMErrorEvent] { writer.events(ofType: RUMErrorEvent.self) }
    private var actionType: RUMActionType {
        #if os(macOS)
        return .click
        #else
        return .tap
        #endif
    }

    init(applicationScope: Bool = false) {
        let dependencies = RUMScopeDependencies.mockWith(samplingRate: 100, trackFrustrations: true, monotonicClock: monotonicClock)
        context = .mockWith(sdkInitDate: time, launchInfo: .mockWith(launchReason: .userLaunch))
        application = RUMApplicationScope(dependencies: dependencies)
        session = applicationScope ? nil : .mockWith(parent: application, startTime: time, dependencies: dependencies)
        if applicationScope { send(RUMSDKInitCommand(time: time, globalAttributes: [:])) }
    }

    func send(_ incoming: RUMCommand) {
        var command = incoming
        command.time = time
        _ = (session as RUMScope? ?? application).process(command: command, context: context, writer: writer)
        time.addTimeInterval(0.01)
    }
    func startView(_ key: String) { send(RUMStartViewCommand.mockWith(identity: ViewIdentifier(key))) }
    func startAction(_ name: String) { send(RUMStartUserActionCommand.mockWith(actionType: actionType, name: name)) }
    func stopAction() { send(RUMStopUserActionCommand.mockWith(actionType: actionType)) }
    func startResource(_ key: String) { send(RUMStartResourceCommand.mockWith(resourceKey: key, url: "https://example.com/transfer")) }
    func stopResource(_ key: String) { send(RUMStopResourceCommand.mockWith(resourceKey: key, kind: .native, httpStatusCode: 200)) }
    func failResource(_ key: String) { send(RUMStopResourceWithErrorCommand.mockWithErrorMessage(resourceKey: key, source: .network, httpStatusCode: 200)) }

    /// Advances time so that the next command ends the session for `reason`.
    func expireSession(by reason: RUMSessionScope.EndReason) {
        let timeout = RUMSessionScope.Constants.sessionTimeoutDuration
        switch reason {
        case .timeOut:
            time.addTimeInterval(timeout)
        case .maxDuration:
            let expiration = time.addingTimeInterval(RUMSessionScope.Constants.sessionMaxDuration)
            // Interactions keep the session from timing out before it reaches its max duration.
            while expiration.timeIntervalSince(time) > timeout / 2 {
                time.addTimeInterval(timeout / 2)
                startAction("keep-alive")
                stopAction()
            }
            time = expiration
        case .stopAPI:
            XCTFail("Stopped sessions are not expired; send `RUMStopSessionCommand` instead")
        }
    }

    func automaticCompletion(error: Bool) throws -> RUMCommand {
        let subscriber = RUMCommandSubscriberMock()
        let handler = URLSessionRUMResourcesHandler(dateProvider: RelativeDateProvider(using: time), rumAttributesProvider: nil, distributedTracing: nil, headerProcessor: nil, disallowList: nil, telemetry: NOPTelemetry())
        handler.publish(to: subscriber)
        let interception = URLSessionTaskInterception(request: .mockAny(), isFirstParty: false, trackingMode: .automatic)
        interception.register(response: .mockResponseWith(statusCode: 200), error: error ? URLError(.networkConnectionLost) : nil)
        handler.interceptionDidComplete(interception: interception)
        return try XCTUnwrap(subscriber.lastReceivedCommand)
    }

    func assertAction(_ name: String, resources: Int64, errors: Int64, file: StaticString = #filePath, line: UInt = #line) throws {
        let actions = writer.events(ofType: RUMActionEvent.self).filter { $0.action.target?.name == name }
        XCTAssertEqual(actions.count, 1, file: file, line: line)
        let action = try XCTUnwrap(actions.first, file: file, line: line)
        XCTAssertEqual(action.action.resource?.count, resources, file: file, line: line)
        XCTAssertEqual(action.action.error?.count, errors, file: file, line: line)
        XCTAssertEqual(action.action.frustration != nil, errors > 0, file: file, line: line)
    }
}
