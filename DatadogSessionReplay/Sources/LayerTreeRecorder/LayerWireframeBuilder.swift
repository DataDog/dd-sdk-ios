/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

#if os(iOS)
import DatadogInternal
import UIKit

/// Maps layer snapshots to wireframes and resources.
internal struct LayerWireframeBuilder {
    typealias TextInputSemantics = CALayerSnapshot.SemanticObservation.TextInputSemantics

    struct Output {
        let wireframe: SRWireframe
        let resource: Resource?
    }

    private let contentSnapshots: [Int64: ContentSnapshotResult]
    private let webViewSlotIDs: Set<Int>
    private var pendingWebViewSlotIDs: Set<Int>
    private let embeddedContentSlots: [Int64: String]
    private var pendingEmbeddedContentSlots: [Int64: String]
    private let redactor: ContentSnapshotRedactor

    init(
        contentSnapshots: [Int64: ContentSnapshotResult],
        webViewSlotIDs: Set<Int>,
        redactor: ContentSnapshotRedactor,
        embeddedContentSlots: [Int64: String] = [:]
    ) {
        self.contentSnapshots = contentSnapshots
        self.webViewSlotIDs = webViewSlotIDs
        self.pendingWebViewSlotIDs = webViewSlotIDs
        self.redactor = redactor
        self.embeddedContentSlots = embeddedContentSlots
        self.pendingEmbeddedContentSlots = embeddedContentSlots
    }

    mutating func reset() {
        pendingWebViewSlotIDs = webViewSlotIDs
        pendingEmbeddedContentSlots = embeddedContentSlots
    }

    mutating func build(
        from snapshot: CALayerSnapshot,
        textInput: TextInputSemantics?,
        cornerRadius: CGFloat?,
        heatmapIdentifier: HeatmapIdentifier? = nil
    ) -> Output? {
        guard !snapshot.isPrivate else {
            return Output(
                wireframe: SRWireframe(
                    placeholderFor: snapshot,
                    label: .hiddenPlaceholder,
                    permanentId: heatmapIdentifier?.rawValue
                ),
                resource: nil
            )
        }

        switch (
            snapshot.observation.semantics,
            contentSnapshots[snapshot.replayID]
        ) {
        case (.unsupported(let label), _):
            return Output(
                wireframe: SRWireframe(
                    placeholderFor: snapshot,
                    label: label,
                    permanentId: heatmapIdentifier?.rawValue
                ),
                resource: nil
            )
        case (.layer, .some(let result)),
            (.image, .some(let result)):
            return makeContentSnapshotOutput(
                for: snapshot,
                result: result,
                textInput: textInput,
                cornerRadius: cornerRadius,
                permanentId: heatmapIdentifier?.rawValue
            )
        case (.layer, .none):
            return SRWireframe(
                layerSnapshot: snapshot,
                cornerRadius: cornerRadius,
                permanentId: heatmapIdentifier?.rawValue
            )
                .map { Output(wireframe: $0, resource: nil) }
        case (.gradient(let gradient), _):
            return SRWireframe(
                layerSnapshot: snapshot,
                backgroundGradient: SRShapeGradient(gradient: gradient),
                cornerRadius: cornerRadius,
                permanentId: heatmapIdentifier?.rawValue
            ).map { Output(wireframe: $0, resource: nil) }
        case (.label(let label), _):
            return SRWireframe(
                layerSnapshot: snapshot,
                label: label,
                cornerRadius: cornerRadius,
                permanentId: heatmapIdentifier?.rawValue
            ).map { Output(wireframe: $0, resource: nil) }
        case (.textInput, .none):
            return SRWireframe(
                layerSnapshot: snapshot,
                cornerRadius: cornerRadius,
                permanentId: heatmapIdentifier?.rawValue
            )
                .map { Output(wireframe: $0, resource: nil) }
        case (.image(let image), .none) where image.hasContent:
            let wireframe = SRWireframe(
                placeholderFor: snapshot,
                label: snapshot.imagePrivacyLevel == .maskNonBundledOnly
                    ? .contentImagePlaceholder
                    : .imagePlaceholder,
                permanentId: heatmapIdentifier?.rawValue
            )
            return Output(wireframe: wireframe, resource: nil)
        case (.image, .none):
            return SRWireframe(
                layerSnapshot: snapshot,
                cornerRadius: cornerRadius,
                permanentId: heatmapIdentifier?.rawValue
            )
                .map { Output(wireframe: $0, resource: nil) }
        case (.webView(let webView), _):
            pendingWebViewSlotIDs.remove(webView.slotID)
            return Output(
                wireframe: SRWireframe(
                    layerSnapshot: snapshot,
                    webView: webView,
                    permanentId: heatmapIdentifier?.rawValue
                ),
                resource: nil
            )
        case (.embeddedContent(let embeddedContent), _):
            pendingEmbeddedContentSlots.removeValue(forKey: snapshot.replayID)
            return Output(
                wireframe: SRWireframe(
                    layerSnapshot: snapshot,
                    embeddedContent: embeddedContent,
                    permanentId: heatmapIdentifier?.rawValue
                ),
                resource: nil
            )
        case (.visualEffect, _) where snapshot.requiresGlassApproximation:
            return Output(
                wireframe: SRWireframe(
                    layerSnapshot: snapshot,
                    backgroundColor: .systemBackground,
                    cornerRadius: snapshot.glassCornerRadii?.uniformCornerRadius,
                    permanentId: heatmapIdentifier?.rawValue
                ),
                resource: nil
            )
        case (.visualEffect(.glassGroup), _) where snapshot.cornerRadii != .zero:
            return Output(
                wireframe: SRWireframe(
                    layerSnapshot: snapshot,
                    backgroundColor: .systemBackground,
                    permanentId: heatmapIdentifier?.rawValue
                ),
                resource: nil
            )
        case (.visualEffect(.backdrop), _):
            return Output(
                wireframe: SRWireframe(
                    layerSnapshot: snapshot,
                    backgroundColor: .systemBackground,
                    permanentId: heatmapIdentifier?.rawValue
                ),
                resource: nil
            )
        case (.visualEffect(.background(let color)), _):
            return Output(
                wireframe: SRWireframe(
                    layerSnapshot: snapshot,
                    backgroundColor: color ?? .secondarySystemFill,
                    permanentId: heatmapIdentifier?.rawValue
                ),
                resource: nil
            )
        case (.visualEffect(.scrollPocket(let edge)), _):
            guard let gradient = SRShapeGradient(scrollPocketEdge: edge) else {
                return nil
            }
            return SRWireframe(
                layerSnapshot: snapshot,
                backgroundGradient: gradient,
                permanentId: heatmapIdentifier?.rawValue
            )
                .map { Output(wireframe: $0, resource: nil) }
        default:
            return nil
        }
    }

    mutating func makeHiddenWebViewWireframes() -> [SRWireframe] {
        let wireframes = pendingWebViewSlotIDs.map(SRWireframe.init(hiddenWebViewSlotID:))
        pendingWebViewSlotIDs.removeAll()
        return wireframes
    }

    mutating func makeHiddenEmbeddedContentWireframes() -> [SRWireframe] {
        let wireframes = pendingEmbeddedContentSlots.map {
            SRWireframe(hiddenEmbeddedContentReplayID: $0.key, slotID: $0.value)
        }
        pendingEmbeddedContentSlots.removeAll()
        return wireframes
    }

    private func makeContentSnapshotOutput(
        for layerSnapshot: CALayerSnapshot,
        result: ContentSnapshotResult,
        textInput: TextInputSemantics?,
        cornerRadius: CGFloat?,
        permanentId: String?
    ) -> Output? {
        switch result {
        case .success(let imageSnapshot):
            do {
                switch try redactor.redact(imageSnapshot, parentTextInput: textInput) {
                case .image(let image):
                    let resource = ImageSnapshotResource(image: image, format: imageSnapshot.resourceFormat)
                    guard !resource.calculateIdentifier().isEmpty else {
                        return nil
                    }
                    return Output(
                        wireframe: SRWireframe(
                            replayID: layerSnapshot.replayID,
                            imageSnapshot: imageSnapshot,
                            resource: resource,
                            permanentId: permanentId
                        ),
                        resource: resource
                    )
                case .placeholder(let color):
                    return Output(
                        wireframe: SRWireframe(
                            layerSnapshot: layerSnapshot,
                            backgroundColor: color,
                            cornerRadius: cornerRadius,
                            permanentId: permanentId
                        ),
                        resource: nil
                    )
                }
            } catch {
                return Output(
                    wireframe: SRWireframe(
                        placeholderFor: layerSnapshot,
                        label: .redactedPlaceholder,
                        permanentId: permanentId
                    ),
                    resource: nil
                )
            }
        case .failure(.timedOut):
            return Output(
                wireframe: SRWireframe(
                    placeholderFor: layerSnapshot,
                    label: .timedOutPlaceholder,
                    permanentId: permanentId
                ),
                resource: nil
            )
        case .failure(.discarded):
            return nil
        }
    }
}

private extension String {
    static let hiddenPlaceholder = "Hidden"
    static let imagePlaceholder = "Image"
    static let contentImagePlaceholder = "Content Image"
    static let timedOutPlaceholder = "Timed out"
    static let redactedPlaceholder = "Redacted"
}
#endif
