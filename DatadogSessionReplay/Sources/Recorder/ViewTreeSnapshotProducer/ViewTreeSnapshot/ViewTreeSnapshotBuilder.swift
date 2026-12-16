/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

#if os(iOS)
import Foundation
import UIKit
import WebKit

@_spi(Internal)
import DatadogInternal

/// Builds `ViewTreeSnapshot` for given root view.
///
/// Note: This builder is used by `Recorder` on the main thread.
internal struct ViewTreeSnapshotBuilder {
    /// Records subtree of the root view.
    let viewTreeRecorder: ViewTreeRecorder
    /// Generates stable IDs for traversed views.
    let idsGenerator: NodeIDGenerator
    /// A weak core reference.
    weak var core: DatadogCoreProtocol?
    /// Feature flags for Session Replay.
    let featureFlags: SessionReplay.Configuration.FeatureFlags
    /// The webviews cache.
    let webViewCache: NSHashTable<WKWebView> = .weakObjects()
    /// The embedded content views cache.
    let embeddedContentViewCache = NSMapTable<UIView, NSNumber>.weakToStrongObjects()

    /// Builds the `ViewTreeSnapshot` for given root view.
    ///
    /// - Parameter rootView: the root view
    /// - Parameter recorderContext: the context of the Recorder from the moment of requesting this snapshot
    /// - Returns: snapshot describing the view tree starting in `rootView`. All properties in snapshot nodes
    /// are computed relatively to the `rootView` (e.g. the `x` and `y` position of all descendant nodes  is given
    /// as its position in the root, no matter of nesting level).
    func createSnapshot(of rootView: UIView, with recorderContext: Recorder.Context) -> ViewTreeSnapshot {
        return createSnapshot(of: [rootView], viewportView: rootView, with: recorderContext)
    }

    /// Builds a single `ViewTreeSnapshot` across multiple root views (e.g. stacked `UIWindow`s) ordered back-to-front.
    ///
    /// - Parameters:
    ///   - rootViews: root views ordered from back to front.
    ///   - viewportView: view defining the viewport size and shared coordinate space.
    ///   - recorderContext: the context of the Recorder from the moment of requesting this snapshot.
    /// - Returns: snapshot combining all recorded nodes in back-to-front order.
    func createSnapshot(of rootViews: [UIView], viewportView: UIView, with recorderContext: Recorder.Context) -> ViewTreeSnapshot {
        let heatmapCache: HeatmapCache? = featureFlags[.heatmaps] ? HeatmapCache() : nil
        let context = ViewTreeRecordingContext(
            recorder: recorderContext,
            coordinateSpace: viewportView,
            ids: idsGenerator,
            webViewCache: webViewCache,
            embeddedContentViewCache: embeddedContentViewCache,
            heatmapCache: heatmapCache,
            clip: viewportView.bounds
        )
        let nodes = rootViews.flatMap { viewTreeRecorder.record($0, in: context) }
        let snapshot = ViewTreeSnapshot(
            date: recorderContext.date.addingTimeInterval(recorderContext.viewServerTimeOffset ?? 0),
            context: recorderContext,
            viewportSize: viewportView.bounds.size,
            nodes: nodes,
            webViewSlotIDs: Set(webViewCache.allObjects.map(\.hash)),
            embeddedContentSlots: embeddedContentSlots()
        )
        if let heatmapCache {
            core?.heatmapIdentifierRegistry?.setHeatmapIdentifiers(
                heatmapCache.identifiers,
                requiresDescendantLookup: false
            )
        }
        return snapshot
    }

    private func embeddedContentSlots() -> [WireframeID: String] {
        var result: [WireframeID: String] = [:]

        for key in embeddedContentViewCache.keyEnumerator() {
            guard
                let view = key as? UIView,
                let slotID = view.dd.sessionReplaySlotID,
                let wireframeID = embeddedContentViewCache.object(forKey: view)?.int64Value
            else {
                continue
            }
            result[wireframeID] = slotID
        }

        return result
    }
}

extension ViewTreeSnapshotBuilder {
    init(
        additionalNodeRecorders: [NodeRecorder],
        core: DatadogCoreProtocol,
        featureFlags: SessionReplay.Configuration.FeatureFlags
    ) {
        self.init(
            viewTreeRecorder: ViewTreeRecorder(
                nodeRecorders: createDefaultNodeRecorders(featureFlags: featureFlags) + additionalNodeRecorders
            ),
            idsGenerator: NodeIDGenerator(),
            core: core,
            featureFlags: featureFlags
        )
    }
}

/// An arrays of default node recorders executed for the root view-tree hierarchy.
internal func createDefaultNodeRecorders(featureFlags: SessionReplay.Configuration.FeatureFlags) -> [NodeRecorder] {
    var recorders: [NodeRecorder] = [
        UnsupportedViewRecorder(
            identifier: UUID(),
            featureFlags: featureFlags
        ),
        EmbeddedContentViewRecorder(identifier: UUID()),
        UIViewRecorder(identifier: UUID()),
        UILabelRecorder(identifier: UUID()),
        UIImageViewRecorder(identifier: UUID()),
        UITextFieldRecorder(identifier: UUID()),
        UITextViewRecorder(identifier: UUID()),
        UISwitchRecorder(identifier: UUID()),
        UISliderRecorder(identifier: UUID()),
        UISegmentRecorder(identifier: UUID()),
        UIStepperRecorder(identifier: UUID()),
        UINavigationBarRecorder(identifier: UUID()),
        UITabBarRecorder(identifier: UUID()),
        UIPickerViewRecorder(identifier: UUID()),
        UIDatePickerRecorder(identifier: UUID()),
        WKWebViewRecorder(identifier: UUID()),
        UIProgressViewRecorder(identifier: UUID()),
        UIActivityIndicatorRecorder(identifier: UUID()),
    ]

    recorders.append(UIHostingViewRecorder(identifier: UUID()))

    return recorders
}
#endif
