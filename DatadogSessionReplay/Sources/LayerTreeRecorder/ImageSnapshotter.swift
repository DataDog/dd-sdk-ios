/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

#if os(iOS)
import DatadogInternal
import Foundation
import QuartzCore
import UIKit

/// Captures rendered image snapshots from layer snapshot requests.
internal protocol ImageSnapshotting: AnyObject {
    /// Renders images for the optimized layer tree within the given time budget.
    @MainActor
    func takeImageSnapshots(
        for root: CALayerSnapshot,
        changeset: CALayerChangeset,
        timeout: TimeInterval
    ) async -> ImageSnapshotBatch
}

/// Rendered snapshots produced by `ImageSnapshotter`.
internal struct ImageSnapshotBatch: Sendable {
    let contentSnapshots: [Int64: ContentSnapshotResult]
    let maskSnapshots: [Int64: MaskSnapshotResult]

    init(
        contentSnapshots: [Int64: ContentSnapshotResult] = [:],
        maskSnapshots: [Int64: MaskSnapshotResult] = [:]
    ) {
        self.contentSnapshots = contentSnapshots
        self.maskSnapshots = maskSnapshots
    }
}

@MainActor
internal final class ImageSnapshotter: ImageSnapshotting {
    private enum Constants {
        static let yieldThreshold: TimeInterval = 0.008
    }

    private let cache: ImageSnapshotCache
    private let screenChangeFilter: ScreenChangeFilter
    private let scale: CGFloat?
    private let timeSource: any TimeSource
    private let telemetry: any Telemetry

    init(
        cache: ImageSnapshotCache = ImageSnapshotCache(),
        screenChangeFilter: ScreenChangeFilter = ScreenChangeFilter(),
        scale: CGFloat? = nil,
        timeSource: any TimeSource = MediaTimeSource(),
        telemetry: any Telemetry = NOPTelemetry()
    ) {
        self.cache = cache
        self.screenChangeFilter = screenChangeFilter
        self.scale = scale
        self.timeSource = timeSource
        self.telemetry = telemetry
    }

    func takeImageSnapshots(
        for root: CALayerSnapshot,
        changeset: CALayerChangeset,
        timeout: TimeInterval
    ) async -> ImageSnapshotBatch {
        // Invalidate changed layers before request extraction. Occlusion pruning can
        // remove changed layers from the snapshot tree, but their cached images must not
        // be reused if they become visible again later.
        cache.removeContentSnapshotDataForChanges(in: changeset)
        cache.removeMaskSnapshotDataForChanges(in: changeset)

        let requests = root.imageSnapshotRequests(for: changeset, cache: cache)
        cache.updateFrameNumber(for: requests)

        guard !requests.isEmpty else {
            return .init()
        }

        let startTime = timeSource.now
        var lastYieldTime = startTime
        var contentSnapshots: [Int64: ContentSnapshotResult] = [:]
        var maskSnapshots: [Int64: MaskSnapshotResult] = [:]

        contentSnapshots.reserveCapacity(requests.count)
        maskSnapshots.reserveCapacity(requests.count)

        var firstUnprocessedIndex = requests.endIndex

        for index in requests.indices {
            let now = timeSource.now

            if Task.isCancelled || (now - startTime) >= timeout {
                firstUnprocessedIndex = index
                break
            }

            let request = requests[index]

            switch request {
            case .content(let request):
                contentSnapshots[request.replayID] = takeContentSnapshot(
                    for: request,
                    excludingMask: excludesMask(for: request, maskSnapshots: maskSnapshots)
                )
            case .mask(let request):
                maskSnapshots[request.replayID] = takeMaskSnapshot(for: request)
            }

            if now - lastYieldTime >= Constants.yieldThreshold {
                await Task.yield()
                lastYieldTime = timeSource.now
            }
        }

        if firstUnprocessedIndex < requests.endIndex {
            for request in requests[firstUnprocessedIndex...] {
                if request.hasChanges {
                    switch request {
                    case .content:
                        cache.removeContentSnapshotData(forReplayID: request.replayID)
                    case .mask:
                        cache.removeMaskSnapshotData(forReplayID: request.replayID)
                    }
                }

                switch request {
                case .content:
                    contentSnapshots[request.replayID] = .failure(.timedOut)
                case .mask:
                    maskSnapshots[request.replayID] = .failure(.timedOut)
                }
            }
        }

        return .init(contentSnapshots: contentSnapshots, maskSnapshots: maskSnapshots)
    }

    /// Whether to render the content without its deferred mask.
    ///
    /// The replay can apply the mask after the filters only if the mask's snapshot succeeded. The
    /// mask request comes before the content request, so its result for this pass is already known.
    private func excludesMask(
        for request: ContentSnapshotRequest,
        maskSnapshots: [Int64: MaskSnapshotResult]
    ) -> Bool {
        guard
            let maskReplayID = request.deferredMaskReplayID,
            case .success = maskSnapshots[maskReplayID]
        else {
            return false
        }

        return true
    }

    private func takeContentSnapshot(for request: ContentSnapshotRequest, excludingMask: Bool) -> ContentSnapshotResult {
        do {
            let resolvedRequest = try request.resolved(excludingMask: excludingMask)
            let snapshot: ContentSnapshot

            if !resolvedRequest.needsSnapshot, let cachedSnapshot = request.previousSnapshotData?.snapshot {
                snapshot = ContentSnapshot(
                    image: cachedSnapshot.image,
                    frame: resolvedRequest.geometry.frame,
                    layerClass: request.layerClass,
                    delegateClass: request.delegateClass,
                    hasLayerSemantics: request.hasLayerSemantics,
                    textAndInputPrivacyLevel: request.textAndInputPrivacyLevel,
                    imagePrivacyLevel: request.imagePrivacyLevel
                )
            } else {
                snapshot = ContentSnapshot(
                    image: try renderImage(
                        for: resolvedRequest.layer,
                        in: resolvedRequest.geometry.localRect,
                        opaque: request.isOpaque && resolvedRequest.geometry.renderBounds.equalTo(request.bounds),
                        excludingMask: excludingMask
                    ),
                    frame: resolvedRequest.geometry.frame,
                    layerClass: request.layerClass,
                    delegateClass: request.delegateClass,
                    hasLayerSemantics: request.hasLayerSemantics,
                    textAndInputPrivacyLevel: request.textAndInputPrivacyLevel,
                    imagePrivacyLevel: request.imagePrivacyLevel
                )
            }

            cache.setContentSnapshotData(
                .init(
                    snapshot: snapshot,
                    localRect: resolvedRequest.geometry.localRect,
                    renderBounds: resolvedRequest.geometry.renderBounds,
                    bounds: request.bounds,
                    dependencies: request.dependencies,
                    excludesMask: excludingMask
                ),
                forReplayID: request.replayID
            )
            return .success(snapshot)
        } catch ImageSnapshotRequestResolutionError.missingLayer {
            cache.removeContentSnapshotData(forReplayID: request.replayID)
            return .failure(.discarded)
        } catch let objc as ObjcException {
            telemetry.error(
                "[SR] Failed to capture layer image snapshot due to Objective-C runtime exception",
                error: objc.error
            )
            cache.removeContentSnapshotData(forReplayID: request.replayID)
            return .failure(.discarded)
        } catch {
            return .failure(.discarded)
        }
    }

    private func takeMaskSnapshot(for request: MaskSnapshotRequest) -> MaskSnapshotResult {
        do {
            let resolvedRequest = try request.resolved()
            let snapshot: MaskSnapshot

            if !resolvedRequest.needsSnapshot, let cachedSnapshot = request.previousSnapshotData?.snapshot {
                snapshot = cachedSnapshot
            } else {
                snapshot = MaskSnapshot(
                    image: try renderMaskImage(
                        for: resolvedRequest.layer,
                        in: resolvedRequest.bounds,
                        frame: resolvedRequest.frame
                    )
                )
            }

            cache.setMaskSnapshotData(
                .init(
                    snapshot: snapshot,
                    bounds: resolvedRequest.bounds,
                    frame: resolvedRequest.frame,
                    dependencies: request.dependencies
                ),
                forReplayID: request.replayID
            )
            return .success(snapshot)
        } catch ImageSnapshotRequestResolutionError.missingLayer {
            cache.removeMaskSnapshotData(forReplayID: request.replayID)
            return .failure(.discarded)
        } catch let objc as ObjcException {
            telemetry.error(
                "[SR] Failed to capture layer mask snapshot due to Objective-C runtime exception",
                error: objc.error
            )
            cache.removeMaskSnapshotData(forReplayID: request.replayID)
            return .failure(.discarded)
        } catch {
            return .failure(.discarded)
        }
    }

    private func renderImage(
        for layer: CALayer,
        in rect: CGRect,
        opaque: Bool,
        excludingMask: Bool
    ) throws -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: rect.size, opaque: opaque, scale: scale)
        let origin = CGPoint(x: -rect.origin.x, y: -rect.origin.y)

        return try screenChangeFilter.ignoringChanges {
            try layer.withoutMask(if: excludingMask) {
                try renderer.image(of: layer, at: origin)
            }
        }
    }

    private func renderMaskImage(for layer: CALayer, in bounds: CGRect, frame: CGRect) throws -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: bounds.size, opaque: false, scale: scale)

        // Render in owner coordinates.
        // Offset masks are supported, but transformed masks are out of scope.
        let origin = CGPoint(x: frame.minX - bounds.minX, y: frame.minY - bounds.minY)

        return try screenChangeFilter.ignoringChanges {
            try renderer.image(of: layer, at: origin)
        }
    }
}

extension UIGraphicsImageRenderer {
    /// Creates a renderer for layer snapshots.
    ///
    /// - Parameters:
    ///   - size: The size of the images, in points.
    ///   - opaque: Whether the images have no transparent pixels.
    ///   - scale: The scale of the images, or `nil` to keep the default format's scale, the device's
    ///     main screen scale.
    fileprivate convenience init(size: CGSize, opaque: Bool, scale: CGFloat?) {
        let format = UIGraphicsImageRendererFormat.default()
        format.opaque = opaque

        // RUM-19081: Automatic preferred range can crash when rendering certain SwiftUI layers before iOS 18
        if #unavailable(iOS 18.0) {
            format.preferredRange = .standard
        }

        if let scale {
            format.scale = scale
        }

        self.init(size: size, format: format)
    }

    /// Renders `layer` into a new image, with the layer's origin at `origin`.
    ///
    /// An Objective-C exception raised while rendering is thrown as a Swift error.
    @MainActor
    fileprivate func image(of layer: CALayer, at origin: CGPoint) throws -> UIImage {
        try objc_rethrow {
            image { context in
                context.cgContext.translateBy(x: origin.x, y: origin.y)
                layer.render(in: context.cgContext)
            }
        }
    }
}

extension CALayer {
    /// Calls `body` with this layer's mask removed if `condition` is true, then puts the mask back.
    ///
    /// The mask is removed and put back inside one transaction with actions disabled, so the change
    /// never reaches the screen and the mask's order-in and order-out actions don't run. Rendering
    /// the layer inside `body` captures its content without the mask.
    @MainActor
    fileprivate func withoutMask<T>(if condition: Bool, _ body: () throws -> T) rethrows -> T {
        guard condition, let mask else {
            return try body()
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.mask = nil

        defer {
            self.mask = mask
            CATransaction.commit()
        }

        return try body()
    }
}
#endif
