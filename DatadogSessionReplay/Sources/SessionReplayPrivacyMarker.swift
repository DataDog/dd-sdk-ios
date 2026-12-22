/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

#if os(iOS)

import SwiftUI
import UIKit
import DatadogInternal

/// A view that applies Session Replay privacy overrides to the content it marks.
///
/// Place the marker in the content's background, then group the content with `geometryGroup()`:
///
/// ```swift
/// content
///     .background(SessionReplayPrivacyMarker(...))
///     .geometryGroup()
/// ```
///
/// The group gives the content its own container view, and the marker writes its overrides onto that view.
/// A `nil` override keeps the privacy of the enclosing view.
internal struct SessionReplayPrivacyMarker: UIViewRepresentable {
    let textAndInputPrivacy: TextAndInputPrivacyLevel?
    let imagePrivacy: ImagePrivacyLevel?
    let touchPrivacy: TouchPrivacyLevel?
    let hide: Bool?

    func makeUIView(context: Context) -> SessionReplayPrivacyMarkerView {
        SessionReplayPrivacyMarkerView()
    }

    func updateUIView(_ marker: SessionReplayPrivacyMarkerView, context: Context) {
        marker.overrides.textAndInputPrivacy = textAndInputPrivacy
        marker.overrides.imagePrivacy = imagePrivacy
        marker.overrides.touchPrivacy = touchPrivacy
        marker.overrides.hide = hide
        marker.updateContainer()
    }
}

/// The UIKit view that writes a privacy marker's overrides onto the content's container view.
///
/// If the container's bounds differ from the marker's, the container holds more than the content, so the
/// marker writes nothing and the content keeps the privacy of its enclosing view.
internal final class SessionReplayPrivacyMarkerView: UIView {
    let overrides = SessionReplayPrivacyOverrides()

    private(set) weak var container: UIView? {
        didSet {
            if oldValue !== container {
                oldValue?.dd._privacyOverrides?.reset()
            }
            container?.dd.sessionReplayPrivacyOverrides.setOverrides(overrides)
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        return nil
    }

    // SwiftUI can move or resize the marker after inserting it, so check the container again
    // whenever the hierarchy or the layout changes.

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updateContainer()
    }

    override func didMoveToSuperview() {
        super.didMoveToSuperview()
        updateContainer()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateContainer()
    }

    func updateContainer() {
        container = groupContainer
    }

    private var groupContainer: UIView? {
        // SwiftUI puts the marker in a host view inside the container.
        guard window != nil, let container = superview?.superview else {
            return nil
        }

        return convert(bounds, to: container) == container.bounds ? container : nil
    }
}

private extension SessionReplayPrivacyOverrides {
    func setOverrides(_ other: SessionReplayPrivacyOverrides) {
        textAndInputPrivacy = other.textAndInputPrivacy
        imagePrivacy = other.imagePrivacy
        touchPrivacy = other.touchPrivacy
        hide = other.hide
    }

    func reset() {
        textAndInputPrivacy = nil
        imagePrivacy = nil
        touchPrivacy = nil
        hide = nil
    }
}

#endif
