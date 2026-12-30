/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import TestUtilities
import XCTest

private extension ExampleApplication {
    func tapPushToNextView() {
        tapButton(titled: "Push to Next View")
    }

    func tapPresentModalView() {
        tapButton(titled: "Present Modal View")
    }

    func swipeRightInteraction() {
        let coordinate1 = coordinate(withNormalizedOffset: .init(dx: 0, dy: 0.5))
        let coordinate2 = coordinate(withNormalizedOffset: .init(dx: 0.80, dy: 0.5))
        coordinate1.press(forDuration: 0.5, thenDragTo: coordinate2)
    }
}

class RUMSwiftUIManualInstrumentationScenarioTests: IntegrationTests, RUMCommonAsserts {
    func testSwiftUIManualScenario() throws {
        // Server session recording RUM events send to `HTTPServerMock`.
        let recording = server.obtainUniqueRecordingSession()

        let app = ExampleApplication()
        app.launchWith(
            testScenarioClassName: "RUMSwiftUIManualInstrumentationScenario",
            serverConfiguration: HTTPServerMockConfiguration(
                rumEndpoint: recording.recordingURL
            )
        )

        // start on "SwiftUI.View 1"
        app.tapPushToNextView() // go to "SwiftUI.View 2"
        app.tapPushToNextView() // go to "SwiftUI.View 3"
        app.tapPresentModalView() // go to "SwiftUI.View 4"
        app.swipeDownInteraction() // go to "SwiftUI.View 3"
        app.tapTapBar(item: "Screen 100") // go to "SwiftUI.View 100"
        app.tapPresentModalView() // go to "SwiftUI.View 101"
        // Rebuild the sheet's tracking modifier before dismissal.
        app.tapButton(titled: "Update Screen 101")
        XCTAssertTrue(app.buttons["Updated Screen 101"].waitForExistence(timeout: 5))
        app.swipeDownInteraction() // go back to "SwiftUI.View 100"
        app.tapButton(titled: "Update Screen 100")
        app.tapTapBar(item: "Navigation View") // go to "SwiftUI.View 3"

        try app.endRUMSession()

        // Get RUM Sessions with expected number of View visits
        let requests = try recording.pullRecordedRequests(timeout: dataDeliveryTimeout) { requests in
            try RUMSessionMatcher.singleSession(from: requests)?.hasEnded() ?? false
        }

        assertRUM(requests: requests)

        let session = try XCTUnwrap(RUMSessionMatcher.singleSession(from: requests))
        sendCIAppLog(session)

        guard session.views.count >= 10 else {
            return XCTFail("Unexpected view sequence: \(session.views.map(\.name))")
        }

        let initialView = session.views[0]
        XCTAssertTrue(initialView.isApplicationLaunchView(), "The session should start with 'application launch' view")
        XCTAssertNotNil(session.ttidEvent)
        XCTAssertGreaterThan(session.timeToInitialDisplay!, 0)

        XCTAssertEqual(session.views[1].name, "SwiftUI View 1")
        XCTAssertTrue(session.views[1].path.matches(regex: "SwiftUI View 1\\/[0-9]*"))
        XCTAssertEqual(session.views[1].actionEvents[0].action.target?.name, "Tap Push to Next View")
        RUMSessionMatcher.assertViewWasEventuallyInactive(session.views[1]) // go to "Screen 2"

        XCTAssertEqual(session.views[2].name, "SwiftUI View 2")
        XCTAssertTrue(session.views[2].path.matches(regex: "SwiftUI View 2\\/[0-9]*"))
        XCTAssertEqual(session.views[2].actionEvents[0].action.target?.name, "Tap Push to Next View")
        RUMSessionMatcher.assertViewWasEventuallyInactive(session.views[2])// go to "Screen 3"

        XCTAssertEqual(session.views[3].name, "SwiftUI View 3")
        XCTAssertTrue(session.views[3].path.matches(regex: "SwiftUI View 3\\/[0-9]*"))
        XCTAssertEqual(session.views[3].actionEvents[0].action.target?.name, "Tap Modal View")
        RUMSessionMatcher.assertViewWasEventuallyInactive(session.views[3])// go to "Screen 4"

        XCTAssertEqual(session.views[4].name, "UIKit View 4")
        XCTAssertEqual(session.views[4].path, "Runner.UIScreenViewController")
        RUMSessionMatcher.assertViewWasEventuallyInactive(session.views[4])// go to "Screen 3"

        XCTAssertEqual(session.views[5].name, "SwiftUI View 3")
        XCTAssertTrue(session.views[5].path.matches(regex: "SwiftUI View 3\\/[0-9]*"))
        RUMSessionMatcher.assertViewWasEventuallyInactive(session.views[5])// go to "Screen 100"

        XCTAssertEqual(session.views[6].name, "SwiftUI View 100")
        XCTAssertTrue(session.views[6].path.matches(regex: "SwiftUI View 100\\/[0-9]*"))
        XCTAssertEqual(session.views[6].actionEvents[0].action.target?.name, "Tap Modal View")
        RUMSessionMatcher.assertViewWasEventuallyInactive(session.views[6])// go to "Screen 101"

        XCTAssertEqual(session.views[7].name, "SwiftUI View 101")
        XCTAssertEqual(session.views[7].actionEvents.first?.action.target?.name, "Update Screen 101")
        XCTAssertTrue(session.views[7].path.matches(regex: "SwiftUI View 101\\/[0-9]*"))
        RUMSessionMatcher.assertViewWasEventuallyInactive(session.views[7])// go to "Screen 100"

        XCTAssertEqual(session.views[8].name, "SwiftUI View 100")
        XCTAssertEqual(session.views[8].actionEvents.first?.action.target?.name, "Update Screen 100")
        XCTAssertTrue(session.views[8].path.matches(regex: "SwiftUI View 100\\/[0-9]*"))
        RUMSessionMatcher.assertViewWasEventuallyInactive(session.views[8])// go to "Screen 3"

        XCTAssertEqual(session.views[9].name, "SwiftUI View 3")
        XCTAssertTrue(session.views[9].path.matches(regex: "SwiftUI View 3\\/[0-9]*"))
    }
}
