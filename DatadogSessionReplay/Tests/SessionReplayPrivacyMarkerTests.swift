/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

#if os(iOS)
import SwiftUI
import Testing
import TestUtilities
import UIKit

@testable import DatadogSessionReplay

@Suite(.datadogTesting)
@MainActor
struct SessionReplayPrivacyMarkerTests {
    @available(iOS 17, *)
    @Test("The marker updates its container when the privacy level changes")
    func updatesContainerWhenPrivacyLevelChanges() throws {
        // Given
        let hostingController = UIHostingController(rootView: TextPrivacyView(textAndInputPrivacy: .maskAll))
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = hostingController
        window.makeKeyAndVisible()
        hostingController.view.layoutIfNeeded()
        defer { window.isHidden = true }

        let container = try #require(window.privacyMarker?.container)
        try #require(container.dd._privacyOverrides?.textAndInputPrivacy == .maskAll)

        // When
        hostingController.rootView = TextPrivacyView(textAndInputPrivacy: .maskSensitiveInputs)
        hostingController.view.layoutIfNeeded()

        // Then
        #expect(container.dd._privacyOverrides?.textAndInputPrivacy == .maskSensitiveInputs)
    }

    @available(iOS 17, *)
    @Test("The marker clears its container when the content is removed")
    func clearsContainerWhenContentIsRemoved() throws {
        // Given
        let hostingController = UIHostingController(rootView: TextPrivacyView(textAndInputPrivacy: .maskAll))
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = hostingController
        window.makeKeyAndVisible()
        hostingController.view.layoutIfNeeded()
        defer { window.isHidden = true }

        let container = try #require(window.privacyMarker?.container)

        // When
        hostingController.rootView = TextPrivacyView(textAndInputPrivacy: .maskAll, isShown: false)
        hostingController.view.layoutIfNeeded()

        // Then
        #expect(window.privacyMarker == nil)
        #expect(container.dd._privacyOverrides == SessionReplayPrivacyOverrides())
    }

    @Test("The marker writes nothing when its container's frame doesn't match its own")
    func ignoresContainerWithDifferentFrame() {
        // Given
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        let container = UIView(frame: CGRect(x: 20, y: 40, width: 200, height: 100))
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 200, height: 50))
        let marker = SessionReplayPrivacyMarkerView(frame: host.bounds)
        marker.overrides.textAndInputPrivacy = .maskAll
        host.addSubview(marker)
        container.addSubview(host)

        // When
        window.addSubview(container)

        // Then
        #expect(marker.container == nil)
        #expect(container.dd._privacyOverrides == nil)
    }
}

@available(iOS 17, *)
private struct TextPrivacyView: View {
    var textAndInputPrivacy: TextAndInputPrivacyLevel
    var isShown = true

    var body: some View {
        VStack {
            Text("Before")
            if isShown {
                Text("Overridden")
                    .background(
                        SessionReplayPrivacyMarker(
                            textAndInputPrivacy: textAndInputPrivacy,
                            imagePrivacy: nil,
                            touchPrivacy: nil,
                            hide: nil
                        )
                    )
                    .geometryGroup()
            }
            Text("After")
        }
    }
}

private extension UIView {
    var privacyMarker: SessionReplayPrivacyMarkerView? {
        allSubviewsMatching { $0 is SessionReplayPrivacyMarkerView }.first as? SessionReplayPrivacyMarkerView
    }
}
#endif
