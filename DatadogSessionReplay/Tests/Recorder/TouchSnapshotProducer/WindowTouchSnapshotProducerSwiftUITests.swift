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
struct WindowTouchSnapshotProducerSwiftUITests {
    @available(iOS 17, *)
    @Test("A touch on nested content gets the innermost touch privacy override")
    func touchOnNestedContentGetsInnermostOverride() throws {
        // Given
        let hostingController = UIHostingController(rootView: NestedTouchPrivacyView())
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = hostingController
        window.makeKeyAndVisible()
        hostingController.view.layoutIfNeeded()
        defer { window.isHidden = true }

        let hostingView = try #require(hostingController.view)
        let inner = try #require(hostingView.frame(ofContentWith: .hide))
        let outer = try #require(hostingView.frame(ofContentWith: .show))
        let producer = WindowTouchSnapshotProducer(windowObserver: AppWindowObserverMock())

        // When
        let innerTouch = UITouchMock(location: CGPoint(x: inner.midX, y: inner.midY), view: hostingView)
        let outerTouch = UITouchMock(location: CGPoint(x: outer.midX, y: outer.minY + 1), view: hostingView)

        // Then
        #expect(producer.resolveTouchOverride(for: innerTouch) == .hide)
        #expect(producer.resolveTouchOverride(for: outerTouch) == .show)
    }

    @available(iOS 17, *)
    @Test("A touch outside content with a touch privacy override gets no override")
    func touchOutsideOverriddenContentGetsNoOverride() throws {
        // Given
        let hostingController = UIHostingController(rootView: NestedTouchPrivacyView())
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = hostingController
        window.makeKeyAndVisible()
        hostingController.view.layoutIfNeeded()
        defer { window.isHidden = true }

        let hostingView = try #require(hostingController.view)
        let outer = try #require(hostingView.frame(ofContentWith: .show))
        let producer = WindowTouchSnapshotProducer(windowObserver: AppWindowObserverMock())

        // When
        let touch = UITouchMock(location: CGPoint(x: outer.midX, y: outer.minY - 1), view: hostingView)

        // Then
        #expect(producer.resolveTouchOverride(for: touch) == nil)
    }

    enum Concealment: CaseIterable {
        case hidden
        case transparent
    }

    @available(iOS 17, *)
    @Test("A touch ignores the touch privacy of SwiftUI content that isn't visible", arguments: Concealment.allCases)
    func touchIgnoresContentThatIsNotVisible(concealment: Concealment) throws {
        // Given
        let hostingController = UIHostingController(rootView: Text("Touches shown").sessionReplayUnmasked(.touches))
        let viewController = UIViewController()
        viewController.view.dd.sessionReplayPrivacyOverrides.touchPrivacy = .hide
        viewController.view.addSubview(hostingController.view)
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = viewController
        window.makeKeyAndVisible()
        hostingController.view.frame = viewController.view.bounds
        hostingController.view.layoutIfNeeded()
        defer { window.isHidden = true }

        // The screen conceals the content after SwiftUI shows it
        switch concealment {
        case .hidden:
            hostingController.view.isHidden = true
        case .transparent:
            hostingController.view.alpha = 0
        }

        let screen = try #require(viewController.view)
        let content = try #require(screen.frame(ofContentWith: .show))
        let producer = WindowTouchSnapshotProducer(windowObserver: AppWindowObserverMock())

        // When
        let touch = UITouchMock(location: CGPoint(x: content.midX, y: content.midY), view: screen)

        // Then
        #expect(producer.resolveTouchOverride(for: touch) == .hide)
    }
}

@available(iOS 17, *)
private struct NestedTouchPrivacyView: View {
    var body: some View {
        VStack(spacing: 20) {
            Text("Outside")
            VStack(spacing: 20) {
                Text("Touches shown")
                Text("Touches hidden")
                    .sessionReplayMasked(.touches)
            }
            .sessionReplayUnmasked(.touches)
        }
    }
}

private extension UIView {
    func frame(ofContentWith touchPrivacy: TouchPrivacyLevel) -> CGRect? {
        allSubviewsMatching { ($0 as? SessionReplayPrivacyMarkerView)?.overrides.touchPrivacy == touchPrivacy }
            .first
            .map { $0.convert($0.bounds, to: self) }
    }
}
#endif
