/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

#if os(iOS)
import CoreGraphics
import DatadogInternal
import Foundation

/// Builds the composition tree produced by the layer recording pipeline.
internal class CompositionTreeBuilder {
    private typealias TextInputSemantics = CALayerSnapshot.SemanticObservation.TextInputSemantics
    private typealias VisualEffect = CALayerSnapshot.SemanticObservation.VisualEffect
    private static let defaultBundleIdentifier = Bundle.main.bundleIdentifier ?? "unknown"

    private struct Context {
        var textInput: TextInputSemantics?
        var visualEffects: [VisualEffect] = []
        var heatmapPath: [String] = []

        mutating func merge(_ observation: CALayerSnapshot.SemanticObservation) {
            if let textInput = observation.textInputSemantics {
                self.textInput = textInput
            }

            if let visualEffect = observation.visualEffect {
                visualEffects.append(visualEffect)
            }
        }

        mutating func append(heatmapKey: String?) {
            if let heatmapKey {
                heatmapPath.append(heatmapKey)
            }
        }

        func cornerRadius(for snapshot: CALayerSnapshot) -> CGFloat? {
            guard
                snapshot.cornerRadii == .zero,
                visualEffects.contains(.liquidLens)
            else {
                return nil
            }

            return min(snapshot.absoluteFrame.width, snapshot.absoluteFrame.height) / 2
        }
    }

    struct Output {
        let compositionTree: SRCompositionTree
        let wireframes: [SRWireframe]
        let resources: [Resource]
        let heatmapIdentifiers: [ObjectIdentifier: HeatmapIdentifier]
    }

    private let root: CALayerSnapshot
    private let screenName: String?
    private let bundleIdentifier: String

    private var layers: [SRCompositionLayer] = []
    private var wireframes: [SRWireframe] = []
    private var resources: [Resource] = []
    private var heatmapIdentifiers: [ObjectIdentifier: HeatmapIdentifier] = [:]

    private let compositionLayerBuilder: CompositionLayerBuilder
    private var layerWireframeBuilder: LayerWireframeBuilder

    init(
        root: CALayerSnapshot,
        webViewSlotIDs: Set<Int>,
        embeddedContentSlots: [Int64: String],
        imageSnapshots: ImageSnapshotBatch,
        redactor: ContentSnapshotRedactor,
        screenName: String? = nil,
        bundleIdentifier: String? = nil
    ) {
        self.root = root
        self.screenName = screenName
        self.bundleIdentifier = bundleIdentifier ?? Self.defaultBundleIdentifier
        self.compositionLayerBuilder = CompositionLayerBuilder(
            maskSnapshots: imageSnapshots.maskSnapshots
        )
        self.layerWireframeBuilder = LayerWireframeBuilder(
            contentSnapshots: imageSnapshots.contentSnapshots,
            webViewSlotIDs: webViewSlotIDs,
            redactor: redactor,
            embeddedContentSlots: embeddedContentSlots
        )
    }

    func build() -> Output {
        layers.removeAll(keepingCapacity: true)
        wireframes.removeAll(keepingCapacity: true)
        resources.removeAll(keepingCapacity: true)
        heatmapIdentifiers.removeAll(keepingCapacity: true)
        layerWireframeBuilder.reset()

        let rootLayer = makeCompositionLayer(from: root, context: Context())
        let hiddenWebViewWireframes = layerWireframeBuilder.makeHiddenWebViewWireframes()
        let hiddenEmbeddedContentWireframes = layerWireframeBuilder.makeHiddenEmbeddedContentWireframes()
        let output = Output(
            compositionTree: SRCompositionTree(
                layers: layers,
                root: rootLayer
            ),
            wireframes: hiddenWebViewWireframes + hiddenEmbeddedContentWireframes + wireframes,
            resources: resources,
            heatmapIdentifiers: heatmapIdentifiers
        )

        return output
    }

    private func makeCompositionLayer(
        from snapshot: CALayerSnapshot,
        context: Context
    ) -> SRCompositionLayer {
        let output = compositionLayerBuilder.build(
            from: snapshot,
            children: children(for: snapshot, context: context),
            inheritedEffects: context.visualEffects
        )

        if let resource = output.resource {
            resources.append(resource)
        }

        return output.layer
    }

    private func children(
        for snapshot: CALayerSnapshot,
        context: Context
    ) -> [SRCompositionLayerChild] {
        var context = context
        context.merge(snapshot.observation)
        context.append(heatmapKey: snapshot.heatmapKey)

        guard !snapshot.sublayers.isEmpty else {
            return makeWireframeReference(for: snapshot, context: context)
                .map { [$0] } ?? []
        }

        var children: [SRCompositionLayerChild] = []

        // Append a wireframe for the layer background, gradient, or border
        // We don't support containers with image or custom content because `CALayer.render(in:)`
        // renders both the layer and its sublayers
        if snapshot.hasBackgroundColor
            || snapshot.hasBorder
            || snapshot.observation.gradient != nil
            || snapshot.requiresGlassApproximation,
           let backgroundWireframe = makeWireframeReference(for: snapshot, context: context) {
            children.append(backgroundWireframe)
        }

        for sublayer in snapshot.sublayers {
            appendChildReferences(for: sublayer, context: context, to: &children)
        }

        return children
    }

    private func appendChildReferences(
        for snapshot: CALayerSnapshot,
        context: Context,
        to children: inout [SRCompositionLayerChild]
    ) {
        switch snapshot.compositionTreeRepresentation(inheritedEffects: context.visualEffects) {
        case .wireframe:
            var context = context
            context.append(heatmapKey: snapshot.heatmapKey)
            if let reference = makeWireframeReference(for: snapshot, context: context) {
                children.append(reference)
            }
        case .layer:
            let layer = makeCompositionLayer(from: snapshot, context: context)
            layers.append(layer)
            children.append(.init(id: layer.id, type: .layer))
        case .passthrough:
            children.append(contentsOf: self.children(for: snapshot, context: context))
        }
    }

    private func makeWireframeReference(
        for snapshot: CALayerSnapshot,
        context: Context
    ) -> SRCompositionLayerChild? {
        let heatmapIdentifier = makeHeatmapIdentifier(from: context.heatmapPath)

        guard let output = layerWireframeBuilder.build(
            from: snapshot,
            textInput: context.textInput,
            cornerRadius: context.cornerRadius(for: snapshot),
            heatmapIdentifier: heatmapIdentifier
        ) else {
            return nil
        }

        if let resource = output.resource {
            resources.append(resource)
        }

        if let heatmapIdentifier, let layerIdentifier = snapshot.layer.identifier {
            heatmapIdentifiers[layerIdentifier] = heatmapIdentifier
        }

        wireframes.append(output.wireframe)
        return SRCompositionLayerChild(id: output.wireframe.id, type: .wireframe)
    }

    private func makeHeatmapIdentifier(from path: [String]) -> HeatmapIdentifier? {
        guard !path.isEmpty, let screenName else {
            return nil
        }

        return HeatmapIdentifier(
            elementPath: path,
            screenName: screenName,
            bundleIdentifier: bundleIdentifier
        )
    }
}

private extension CALayerSnapshot.SemanticObservation {
    var gradient: GradientSemantics? {
        guard case .gradient(let gradient) = semantics else {
            return nil
        }
        return gradient
    }

    var textInputSemantics: TextInputSemantics? {
        guard case .textInput(let textInput) = semantics else {
            return nil
        }
        return textInput
    }

    var visualEffect: CALayerSnapshot.SemanticObservation.VisualEffect? {
        guard case .visualEffect(let visualEffect) = semantics else {
            return nil
        }
        return visualEffect
    }
}
#endif
