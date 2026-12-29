/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

#if os(iOS)

import SwiftUI

@available(iOS 17, *)
extension View {
    /// Masks the specified kinds of content in Session Replay recordings of this view.
    ///
    /// Use this modifier to mask content in a view and its descendants. For each kind you specify,
    /// Session Replay uses the most private level: `.maskAll` for text and images, and `.hide` for touches.
    /// Kinds you don't specify keep the privacy of the enclosing view.
    ///
    /// In the following example, Session Replay masks the text and images in the profile header:
    ///
    /// ```swift
    /// ProfileHeader(user: user)
    ///     .sessionReplayMasked([.text, .images])
    /// ```
    ///
    /// To toggle masking, pass an empty set instead of removing the modifier, which preserves the view's
    /// identity and state:
    ///
    /// ```swift
    /// ProfileHeader(user: user)
    ///     .sessionReplayMasked(isPrivate ? [.text, .images] : [])
    /// ```
    ///
    /// This modifier uses `geometryGroup()` to mark the content to mask, which also isolates its geometry
    /// from its parent.
    ///
    /// - Parameter kinds: The kinds of content to mask.
    /// - Returns: A view that masks the specified kinds of content in Session Replay.
    public func sessionReplayMasked(_ kinds: SessionReplayContentKinds) -> some View {
        background(
            SessionReplayPrivacyMarker(
                textAndInputPrivacy: kinds.contains(.text) ? .maskAll : nil,
                imagePrivacy: kinds.contains(.images) ? .maskAll : nil,
                touchPrivacy: kinds.contains(.touches) ? .hide : nil,
                hide: nil
            )
        )
        .geometryGroup()
    }

    /// Shows the specified kinds of content in Session Replay recordings of this view.
    ///
    /// Use this modifier to show content that an enclosing view or the Session Replay configuration masks.
    /// For each kind you specify, Session Replay uses the least private level: `.maskSensitiveInputs` for text,
    /// `.maskNone` for images, and `.show` for touches. Sensitive inputs, such as passwords, stay masked.
    /// Kinds you don't specify keep the privacy of the enclosing view.
    ///
    /// In the following example, Session Replay shows the plan name and masks the rest of the form:
    ///
    /// ```swift
    /// Form {
    ///     Section("Plan") {
    ///         Text(account.planName)
    ///             .sessionReplayUnmasked(.text)
    ///     }
    ///     Section("Billing") {
    ///         BillingDetails(account: account)
    ///     }
    /// }
    /// .sessionReplayMasked([.text, .images])
    /// ```
    ///
    /// This modifier uses `geometryGroup()` to mark the content to show, which also isolates its geometry
    /// from its parent.
    ///
    /// - Parameter kinds: The kinds of content to show.
    /// - Returns: A view that shows the specified kinds of content in Session Replay.
    public func sessionReplayUnmasked(_ kinds: SessionReplayContentKinds) -> some View {
        background(
            SessionReplayPrivacyMarker(
                textAndInputPrivacy: kinds.contains(.text) ? .maskSensitiveInputs : nil,
                imagePrivacy: kinds.contains(.images) ? .maskNone : nil,
                touchPrivacy: kinds.contains(.touches) ? .show : nil,
                hide: nil
            )
        )
        .geometryGroup()
    }

    /// Hides this view in Session Replay recordings.
    ///
    /// Session Replay records a placeholder instead of the view and its descendants.
    ///
    /// This modifier uses `geometryGroup()` to mark the content to hide, which also isolates its geometry
    /// from its parent.
    ///
    /// - Parameter isHidden: A Boolean value that indicates whether to hide the view. When `false`, the view
    ///   keeps the privacy of its enclosing view.
    /// - Returns: A view that Session Replay records as a placeholder when `isHidden` is `true`.
    public func sessionReplayHidden(_ isHidden: Bool = true) -> some View {
        background(
            SessionReplayPrivacyMarker(
                textAndInputPrivacy: nil,
                imagePrivacy: nil,
                touchPrivacy: nil,
                hide: isHidden ? true : nil
            )
        )
        .geometryGroup()
    }
}

/// The kinds of content that Session Replay can mask or show in a SwiftUI view.
///
/// To use other privacy levels, or to support iOS 16, use ``SessionReplayPrivacyView`` instead.
public struct SessionReplayContentKinds: OptionSet, Sendable {
    public let rawValue: UInt

    public init(rawValue: UInt) {
        self.rawValue = rawValue
    }

    /// Text and inputs.
    public static let text = SessionReplayContentKinds(rawValue: 1 << 0)
    /// Images.
    public static let images = SessionReplayContentKinds(rawValue: 1 << 1)
    /// Touch interactions.
    public static let touches = SessionReplayContentKinds(rawValue: 1 << 2)
}

#endif
