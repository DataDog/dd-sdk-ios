/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

#if os(iOS)
import Foundation
import UIKit

@preconcurrency import DatadogInternal

/// Rendered content for one layer snapshot.
internal final class ContentSnapshot: Sendable {
    let image: UIImage

    /// The image frame in the root layer coordinate space.
    let frame: CGRect

    let layerClass: AnyClass
    let delegateClass: AnyClass?
    let hasLayerSemantics: Bool

    let textAndInputPrivacyLevel: TextAndInputPrivacyLevel
    let imagePrivacyLevel: ImagePrivacyLevel

    init(
        image: UIImage,
        frame: CGRect,
        layerClass: AnyClass,
        delegateClass: AnyClass?,
        hasLayerSemantics: Bool,
        textAndInputPrivacyLevel: TextAndInputPrivacyLevel,
        imagePrivacyLevel: ImagePrivacyLevel
    ) {
        self.image = image
        self.frame = frame
        self.layerClass = layerClass
        self.delegateClass = delegateClass
        self.hasLayerSemantics = hasLayerSemantics
        self.textAndInputPrivacyLevel = textAndInputPrivacyLevel
        self.imagePrivacyLevel = imagePrivacyLevel
    }
}

/// A content snapshot and the geometry used to render it.
internal struct ContentSnapshotData: Sendable {
    let snapshot: ContentSnapshot

    /// The rendered rect in the source layer coordinate space.
    let localRect: CGRect

    /// The full rect selected for rendering in the source layer coordinate space.
    let renderBounds: CGRect

    /// The source layer bounds captured when the image was rendered.
    let bounds: CGRect

    /// Layer dependencies captured when the image was rendered.
    let dependencies: [CALayerReference]

    /// Whether the image was rendered without the layer's mask.
    let excludesMask: Bool
}

/// Failure reason for a layer image snapshot.
internal enum ImageSnapshotError: Error, Equatable {
    /// The recorder exhausted its time budget before rendering this image.
    case timedOut

    /// The image could not be rendered and should be ignored for this frame.
    case discarded
}

/// Result of rendering one layer image snapshot.
internal typealias ContentSnapshotResult = Result<ContentSnapshot, ImageSnapshotError>
#endif
