/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

#if os(iOS)
import DatadogInternal
import TestUtilities
import QuartzCore
import SwiftUI
import Testing
import UIKit

@_spi(Internal)
@testable import DatadogSessionReplay

@Suite(.datadogTesting)
@MainActor
struct CompositionTreeBuilderTests {
    @Test("Build creates background and content references for container")
    func buildCreatesBackgroundAndContentReferencesForContainer() throws {
        // Given
        let gradient = try #require(
            CALayerSnapshot.SemanticObservation.GradientSemantics(
                type: .axial,
                colors: [UIColor.white.cgColor, UIColor.black.cgColor],
                locations: nil,
                startPoint: CGPoint(x: 0.5, y: 0),
                endPoint: CGPoint(x: 0.5, y: 1)
            )
        )
        let contentSnapshot = CALayerSnapshot.mockWith(
            replayID: 3,
            absoluteFrame: CGRect(x: 10, y: 20, width: 100, height: 40),
            backgroundColor: UIColor.red.cgColor
        )
        let containerSnapshot = CALayerSnapshot.mockWith(
            replayID: 2,
            absoluteFrame: CGRect(x: 10, y: 20, width: 100, height: 40),
            observation: .init(semantics: .gradient(gradient)),
            sublayers: [contentSnapshot]
        )
        let root = CALayerSnapshot.mockRoot(sublayers: [containerSnapshot])
        let builder = CompositionTreeBuilder(
            root: root,
            webViewSlotIDs: [],
            embeddedContentSlots: [:],
            imageSnapshots: .init(),
            redactor: .init()
        )

        // When
        let output = builder.build()

        // Then
        #expect(output.compositionTree.root.children == [
            .init(id: containerSnapshot.replayID, type: .layer)
        ])

        let layer = try #require(
            output.compositionTree.layers?.first { $0.id == containerSnapshot.replayID }
        )
        #expect(layer.children == [
            .init(id: .init(namespace: .shape, replayID: containerSnapshot.replayID), type: .wireframe),
            .init(id: .init(namespace: .shape, replayID: contentSnapshot.replayID), type: .wireframe)
        ])
        #expect(output.wireframes.count == 2)
        #expect(output.resources.isEmpty)
    }

    @Test("Build creates fallback and content references for automatic capsule")
    func buildCreatesFallbackAndContentReferencesForAutomaticCapsule() throws {
        // Given
        let contentSnapshot = CALayerSnapshot.mockWith(
            replayID: 3,
            absoluteFrame: CGRect(x: 20, y: 30, width: 80, height: 40),
            backgroundColor: UIColor.red.cgColor
        )
        let capsuleSnapshot = CALayerSnapshot.mockWith(
            replayID: 2,
            absoluteFrame: CGRect(x: 10, y: 20, width: 100, height: 60),
            observation: .init(semantics: .visualEffect(.automaticCapsule)),
            sublayers: [contentSnapshot]
        )
        let root = CALayerSnapshot.mockRoot(sublayers: [capsuleSnapshot])
        let builder = CompositionTreeBuilder(
            root: root,
            webViewSlotIDs: [],
            embeddedContentSlots: [:],
            imageSnapshots: .init(),
            redactor: .init()
        )

        // When
        let output = builder.build()

        // Then
        let layer = try #require(
            output.compositionTree.layers?.first { $0.id == capsuleSnapshot.replayID }
        )
        #expect(layer.children == [
            .init(id: .init(namespace: .shape, replayID: capsuleSnapshot.replayID), type: .wireframe),
            .init(id: .init(namespace: .shape, replayID: contentSnapshot.replayID), type: .wireframe)
        ])
    }

    @Test(
        "Build uses recorded corners for platform glass",
        arguments: [
            CALayerSnapshot.CornerRadii(
                cornerRadius: 12,
                maskedCorners: [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            ),
            CALayerSnapshot.CornerRadii(
                topLeft: CGSize(width: 4, height: 4),
                topRight: CGSize(width: 8, height: 8),
                bottomLeft: CGSize(width: 12, height: 12),
                bottomRight: CGSize(width: 16, height: 16)
            )
        ]
    )
    func buildUsesRecordedCornersForPlatformGlass(cornerRadii: CALayerSnapshot.CornerRadii) throws {
        // Given
        let frame = CGRect(x: 10, y: 20, width: 100, height: 40)
        let content = CALayerSnapshot.mockWith(
            replayID: 3,
            absoluteFrame: frame,
            backgroundColor: UIColor.red.cgColor
        )
        let glass = CALayerSnapshot.mockWith(
            replayID: 2,
            absoluteFrame: frame,
            observation: .init(semantics: .visualEffect(.platformGlass)),
            cornerRadii: cornerRadii,
            masksToBounds: false,
            sublayers: [content]
        )
        let builder = CompositionTreeBuilder(
            root: .mockRoot(sublayers: [glass]),
            webViewSlotIDs: [],
            embeddedContentSlots: [:],
            imageSnapshots: .init(),
            redactor: .init()
        )

        // When
        let output = builder.build()

        // Then
        let layer = try #require(output.compositionTree.layers?.first { $0.id == glass.replayID })
        let clipPath = SwiftUI.Path(
            roundedRect: CGRect(origin: .zero, size: frame.size),
            cornerRadii: cornerRadii,
            cornerCurve: .circular
        ).dd.svgString
        #expect(glass.compositionTreeRepresentation(inheritedEffects: []) == .layer)
        #expect(layer.modifiers == [
            .compositionLayerClipModifier(value: .init(path: clipPath)),
            .compositionLayerShadowModifier(value: .init(
                color: hexString(from: UIColor.black.withAlphaComponent(0.125).cgColor)!,
                offsetX: 0,
                offsetY: 0,
                radius: 8
            ))
        ])
        #expect(layer.children == [
            .init(id: .init(namespace: .shape, replayID: glass.replayID), type: .wireframe),
            .init(id: .init(namespace: .shape, replayID: content.replayID), type: .wireframe)
        ])
        let background = try #require(output.wireframes.first)
        guard case .shapeWireframe(let wireframe) = background else {
            Issue.record("Expected a glass background wireframe")
            return
        }
        #expect(wireframe.shapeStyle == .init(
            backgroundColor: hexString(from: UIColor.systemBackground.cgColor),
            cornerRadius: cornerRadii.uniformCornerRadius.map(Double.init)
        ))
    }

    @Test(
        "Build clips glass groups and backdrops with nonuniform corners outside liquid lenses",
        arguments: [
            CALayerSnapshot.SemanticObservation.VisualEffect.glassGroup,
            .backdrop
        ],
        [
            CALayerSnapshot.CornerRadii(
                topLeft: CGSize(width: 18.5, height: 18.5),
                topRight: CGSize(width: 18.5, height: 18.5),
                bottomLeft: CGSize(width: 18.4, height: 18.4),
                bottomRight: CGSize(width: 18.4, height: 18.4)
            ),
            CALayerSnapshot.CornerRadii(
                topLeft: CGSize(width: 19.166666666666664, height: 19.166666666666664),
                topRight: CGSize(width: 19.166666666666664, height: 19.166666666666664),
                bottomLeft: CGSize(width: 19.16666666666666, height: 19.16666666666666),
                bottomRight: CGSize(width: 19.16666666666666, height: 19.16666666666666)
            )
        ]
    )
    func buildClipsNonuniformCornersOutsideLiquidLenses(
        visualEffect: CALayerSnapshot.SemanticObservation.VisualEffect,
        cornerRadii: CALayerSnapshot.CornerRadii
    ) throws {
        // Given
        let frame = CGRect(x: 10, y: 20, width: 58, height: 38)
        let glass = CALayerSnapshot.mockWith(
            replayID: 2,
            absoluteFrame: frame,
            observation: .init(semantics: .visualEffect(visualEffect), ignoresSublayers: true),
            cornerRadii: cornerRadii,
            masksToBounds: false
        )
        let builder = CompositionTreeBuilder(
            root: .mockRoot(sublayers: [glass]),
            webViewSlotIDs: [],
            embeddedContentSlots: [:],
            imageSnapshots: .init(),
            redactor: .init()
        )

        // When
        let output = builder.build()

        // Then
        #expect(output.compositionTree.root.children == [.init(id: glass.replayID, type: .layer)])
        let layer = try #require(output.compositionTree.layers?.first { $0.id == glass.replayID })
        let expectedPath = SwiftUI.Path(
            roundedRect: CGRect(origin: .zero, size: frame.size),
            cornerRadii: cornerRadii,
            cornerCurve: .circular
        ).dd.svgString
        #expect(layer.modifiers == [.compositionLayerClipModifier(value: .init(path: expectedPath))])
        #expect(layer.children == [
            .init(id: .init(namespace: .shape, replayID: glass.replayID), type: .wireframe)
        ])
        #expect(output.wireframes.count == 1)
        let background = try #require(output.wireframes.first)
        guard case .shapeWireframe(let wireframe) = background else {
            Issue.record("Expected a glass background wireframe")
            return
        }
        #expect(wireframe.shapeStyle == .init(
            backgroundColor: hexString(from: UIColor.systemBackground.cgColor),
            cornerRadius: nil
        ))
        #expect(output.resources.isEmpty)
    }

    @Test("Build adds a shadow to glass groups only inside liquid lenses", arguments: [true, false])
    func buildAddsGlassGroupShadowsInsideLiquidLenses(hasUniformCorners: Bool) throws {
        // Given
        let frame = CGRect(x: 10, y: 20, width: 58, height: 38)
        let bottomRadius: CGFloat = hasUniformCorners ? 18.5 : 18.4
        let cornerRadii = CALayerSnapshot.CornerRadii(
            topLeft: CGSize(width: 18.5, height: 18.5),
            topRight: CGSize(width: 18.5, height: 18.5),
            bottomLeft: CGSize(width: bottomRadius, height: bottomRadius),
            bottomRight: CGSize(width: bottomRadius, height: bottomRadius)
        )
        let observation = CALayerSnapshot.SemanticObservation(
            semantics: .visualEffect(.glassGroup),
            ignoresSublayers: true
        )
        let thumb = CALayerSnapshot.mockWith(
            replayID: 2,
            absoluteFrame: frame,
            observation: observation,
            cornerRadii: cornerRadii
        )
        let outsideLensGlass = CALayerSnapshot.mockWith(
            replayID: 3,
            absoluteFrame: CGRect(x: 10, y: 100, width: 58, height: 38),
            observation: observation,
            cornerRadii: cornerRadii
        )
        let lens = CALayerSnapshot.mockWith(
            replayID: 4,
            absoluteFrame: frame,
            observation: .init(semantics: .visualEffect(.liquidLens)),
            sublayers: [.mockWith(replayID: 5, absoluteFrame: frame, sublayers: [thumb])]
        )
        let builder = CompositionTreeBuilder(
            root: .mockRoot(sublayers: [lens, outsideLensGlass]),
            webViewSlotIDs: [],
            embeddedContentSlots: [:],
            imageSnapshots: .init(),
            redactor: .init()
        )

        // When
        let output = builder.build()

        // Then
        let layer = try #require(output.compositionTree.layers?.first { $0.id == thumb.replayID })
        let expectedPath = SwiftUI.Path(
            roundedRect: CGRect(origin: .zero, size: frame.size),
            cornerRadii: cornerRadii,
            cornerCurve: .circular
        ).dd.svgString
        #expect(output.compositionTree.root.children.first == .init(id: lens.replayID, type: .layer))
        let clip = SRCompositionLayerModifier.compositionLayerClipModifier(value: .init(path: expectedPath))
        let expectedShadow = SRCompositionLayerModifier.compositionLayerShadowModifier(
            value: .init(color: "#00000020", offsetX: 0, offsetY: 0, radius: 8)
        )
        let expectedModifiers: [SRCompositionLayerModifier] = hasUniformCorners
            ? [expectedShadow]
            : [clip, expectedShadow]
        #expect(layer.modifiers == expectedModifiers)
        #expect(layer.children == [
            .init(id: .init(namespace: .shape, replayID: thumb.replayID), type: .wireframe)
        ])
        let background = try #require(output.wireframes.first { $0.id == Int64(namespace: .shape, replayID: thumb.replayID) })
        guard case .shapeWireframe(let shape) = background else {
            Issue.record("Expected a glass background")
            return
        }
        #expect(shape.shapeStyle == .init(
            backgroundColor: hexString(from: UIColor.systemBackground.cgColor),
            cornerRadius: hasUniformCorners ? 18.5 : nil
        ))
        let outsideLensModifiers = output.compositionTree.layers?
            .first { $0.id == outsideLensGlass.replayID }?.modifiers ?? []
        #expect(outsideLensModifiers == (hasUniformCorners ? [] : [clip]))
        #expect(output.wireframes.count == 2)
    }

    @Test("Build preserves descendant clipping for platform glass without corners")
    func buildPreservesDescendantClippingForPlatformGlassWithoutCorners() throws {
        // Given
        let frame = CGRect(x: 13, y: 305, width: 375, height: 560)
        let content = CALayerSnapshot.mockWith(
            replayID: 4,
            absoluteFrame: frame,
            observation: .init(semantics: .unsupported("Remote content"))
        )
        let cornerRadii = CALayerSnapshot.CornerRadii(
            cornerRadius: 34,
            maskedCorners: [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        )
        let container = CALayerSnapshot.mockWith(
            replayID: 3,
            absoluteFrame: frame,
            cornerRadii: cornerRadii,
            masksToBounds: true,
            sublayers: [content]
        )
        let glass = CALayerSnapshot.mockWith(
            replayID: 2,
            absoluteFrame: frame,
            observation: .init(semantics: .visualEffect(.platformGlass)),
            opacity: 0.5,
            sublayers: [container]
        )
        let builder = CompositionTreeBuilder(
            root: .mockRoot(sublayers: [glass]),
            webViewSlotIDs: [],
            embeddedContentSlots: [:],
            imageSnapshots: .init(),
            redactor: .init()
        )

        // When
        let output = builder.build()

        // Then
        let glassLayer = try #require(output.compositionTree.layers?.first { $0.id == glass.replayID })
        #expect(glassLayer.modifiers == [.compositionLayerOpacityModifier(value: .init(value: 0.5))])
        #expect(glassLayer.children == [.init(id: container.replayID, type: .layer)])

        let containerLayer = try #require(output.compositionTree.layers?.first { $0.id == container.replayID })
        let clipPath = SwiftUI.Path(
            roundedRect: CGRect(origin: .zero, size: frame.size),
            cornerRadii: cornerRadii,
            cornerCurve: .circular
        ).dd.svgString
        #expect(containerLayer.modifiers == [.compositionLayerClipModifier(value: .init(path: clipPath))])
        #expect(output.wireframes.count == 1)
        let wireframe = try #require(output.wireframes.first)
        guard case .placeholderWireframe(let placeholder) = wireframe else {
            Issue.record("Expected a remote content placeholder")
            return
        }
        #expect(placeholder.label == "Remote content")
    }

    @Test("Build creates composition layer for leaf with modifiers")
    func buildCreatesCompositionLayerForLeafWithModifiers() throws {
        // Given
        let rootLayer = CALayer()
        rootLayer.bounds = CGRect(x: 0, y: 0, width: 200, height: 100)

        let leafLayer = CALayer()
        leafLayer.frame = CGRect(x: 10, y: 20, width: 100, height: 40)
        leafLayer.backgroundColor = UIColor.red.cgColor
        leafLayer.opacity = 0.5
        rootLayer.addSublayer(leafLayer)

        let root = try #require(CALayerSnapshot(from: rootLayer, in: .mockAny()))
        let leaf = try #require(root.sublayers.first)
        let builder = CompositionTreeBuilder(
            root: root,
            webViewSlotIDs: [],
            embeddedContentSlots: [:],
            imageSnapshots: .init(),
            redactor: .init()
        )

        // When
        let output = builder.build()

        // Then
        #expect(output.compositionTree.root.children == [
            .init(id: leaf.replayID, type: .layer)
        ])

        let layer = try #require(output.compositionTree.layers?.first)
        #expect(layer.id == leaf.replayID)
        #expect(layer.children == [
            .init(id: .init(namespace: .shape, replayID: leaf.replayID), type: .wireframe)
        ])
        #expect(output.wireframes.count == 1)
    }

    @Test("Build composes grouped scroll pockets with the scroll content")
    func buildComposesGroupedScrollPocketsWithScrollContent() throws {
        // Given
        let content = CALayerSnapshot.mockWith(replayID: 6, backgroundColor: UIColor.red.cgColor)
        let topPocket = CALayerSnapshot.mockWith(
            replayID: 3,
            observation: .init(semantics: .visualEffect(.scrollPocket(.top)))
        )
        let bottomPocket = CALayerSnapshot.mockWith(
            replayID: 4,
            observation: .init(semantics: .visualEffect(.scrollPocket(.bottom)))
        )
        let group = CALayerSnapshot.mockWith(
            replayID: 2,
            observation: .init(semantics: .visualEffect(.scrollPocketGroup)),
            sublayers: [topPocket, bottomPocket]
        )
        let standalonePocket = CALayerSnapshot.mockWith(
            replayID: 5,
            observation: .init(semantics: .visualEffect(.scrollPocket(.top)))
        )
        let builder = CompositionTreeBuilder(
            root: .mockRoot(sublayers: [content, group, standalonePocket]),
            webViewSlotIDs: [],
            embeddedContentSlots: [:],
            imageSnapshots: .init(),
            redactor: .init()
        )

        // When
        let output = builder.build()

        // Then
        #expect(output.compositionTree.root.children == [
            .init(id: .init(namespace: .shape, replayID: content.replayID), type: .wireframe),
            .init(id: topPocket.replayID, type: .layer),
            .init(id: bottomPocket.replayID, type: .layer),
            .init(id: standalonePocket.replayID, type: .layer)
        ])
        let layers = try #require(output.compositionTree.layers).sorted { $0.id < $1.id }
        #expect(layers.map(\.id) == [topPocket.replayID, bottomPocket.replayID, standalonePocket.replayID])
        #expect(layers.allSatisfy { $0.compositeOperation == .destinationOut })
    }

    @Test("Build applies inherited visual effect to descendant wireframe")
    func buildAppliesInheritedVisualEffectToDescendantWireframe() throws {
        // Given
        let contentSnapshot = CALayerSnapshot.mockWith(
            replayID: 3,
            absoluteFrame: CGRect(x: 10, y: 20, width: 37, height: 24),
            backgroundColor: UIColor.white.cgColor
        )
        let liquidLensSnapshot = CALayerSnapshot.mockWith(
            replayID: 2,
            absoluteFrame: CGRect(x: 10, y: 20, width: 37, height: 24),
            observation: .init(semantics: .visualEffect(.liquidLens)),
            sublayers: [contentSnapshot]
        )
        let root = CALayerSnapshot.mockRoot(sublayers: [liquidLensSnapshot])
        let builder = CompositionTreeBuilder(
            root: root,
            webViewSlotIDs: [],
            embeddedContentSlots: [:],
            imageSnapshots: .init(),
            redactor: .init()
        )

        // When
        let output = builder.build()

        // Then
        let wireframe = try #require(output.wireframes.first { wireframe in
            guard case .shapeWireframe(let shapeWireframe) = wireframe else {
                return false
            }
            return shapeWireframe.id == Int64(namespace: .shape, replayID: contentSnapshot.replayID)
        })
        guard case .shapeWireframe(let shapeWireframe) = wireframe else {
            Issue.record("Expected a shape wireframe")
            return
        }

        #expect(shapeWireframe.shapeStyle?.cornerRadius == 12)
    }

    @Test("Build includes embedded content visibility state")
    func buildIncludesEmbeddedContentVisibilityState() throws {
        // Given
        let visibleReplayID: Int64 = 2
        let hiddenReplayID: Int64 = 3
        let visibleSnapshot = CALayerSnapshot.mockWith(
            replayID: visibleReplayID,
            absoluteFrame: CGRect(x: 10, y: 20, width: 30, height: 40),
            observation: .init(semantics: .embeddedContent(.init(slotID: "visible-slot")))
        )
        let builder = CompositionTreeBuilder(
            root: .mockRoot(sublayers: [visibleSnapshot]),
            webViewSlotIDs: [],
            embeddedContentSlots: [
                visibleReplayID: "visible-slot",
                hiddenReplayID: "hidden-slot"
            ],
            imageSnapshots: .init(),
            redactor: .init()
        )

        // When
        let output = builder.build()

        // Then
        let visibleWireframeID = Int64(namespace: .embeddedContent, replayID: visibleReplayID)
        let hiddenWireframeID = Int64(namespace: .embeddedContent, replayID: hiddenReplayID)
        #expect(output.compositionTree.root.children == [
            .init(id: visibleWireframeID, type: .wireframe)
        ])
        try #require(output.wireframes.count == 2)

        guard
            case .embeddedContentWireframe(let hiddenWireframe) = output.wireframes[0],
            case .embeddedContentWireframe(let visibleWireframe) = output.wireframes[1]
        else {
            Issue.record("Expected embedded content wireframes")
            return
        }

        #expect(hiddenWireframe.id == hiddenWireframeID)
        #expect(hiddenWireframe.slotId == "hidden-slot")
        #expect(hiddenWireframe.isVisible == false)
        #expect(visibleWireframe.id == visibleWireframeID)
        #expect(visibleWireframe.slotId == "visible-slot")
        #expect(visibleWireframe.isVisible == true)
    }

    @Test("Build computes heatmap identifiers from layer paths")
    func buildComputesHeatmapIdentifiersFromLayerPaths() throws {
        // Given
        let rootView = UIView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        rootView.accessibilityIdentifier = "root"

        let containerView = UIView(frame: CGRect(x: 10, y: 20, width: 80, height: 60))
        containerView.accessibilityIdentifier = "container"
        containerView.backgroundColor = .blue
        rootView.addSubview(containerView)

        let leafView = UIView(frame: CGRect(x: 10, y: 10, width: 40, height: 20))
        leafView.accessibilityIdentifier = "button"
        leafView.backgroundColor = .red
        containerView.addSubview(leafView)

        let root = try #require(
            CALayerSnapshot(from: rootView.layer, in: .mockAny(heatmapsEnabled: true))
        )
        let container = try #require(root.sublayers.first)
        let leaf = try #require(container.sublayers.first)
        let builder = CompositionTreeBuilder(
            root: root,
            webViewSlotIDs: [],
            embeddedContentSlots: [:],
            imageSnapshots: .init(),
            redactor: .init(),
            screenName: "Home",
            bundleIdentifier: "com.example.app"
        )

        // When
        let output = builder.build()

        // Then
        let containerIdentifier = HeatmapIdentifier(
            elementPath: ["root", "container"],
            screenName: "Home",
            bundleIdentifier: "com.example.app"
        )
        let leafIdentifier = HeatmapIdentifier(
            elementPath: ["root", "container", "button"],
            screenName: "Home",
            bundleIdentifier: "com.example.app"
        )
        #expect(output.heatmapIdentifiers == [
            container.layer.identifier: containerIdentifier,
            leaf.layer.identifier: leafIdentifier
        ])

        let containerWireframe = try #require(output.wireframes.first {
            $0.id == Int64(namespace: .shape, replayID: container.replayID)
        })
        let leafWireframe = try #require(output.wireframes.first {
            $0.id == Int64(namespace: .shape, replayID: leaf.replayID)
        })
        guard
            case .shapeWireframe(let containerShape) = containerWireframe,
            case .shapeWireframe(let leafShape) = leafWireframe
        else {
            Issue.record("Expected shape wireframes")
            return
        }
        #expect(containerShape.permanentId == containerIdentifier.rawValue)
        #expect(leafShape.permanentId == leafIdentifier.rawValue)
    }

    @Test("Build can be reused without accumulating output state")
    func buildCanBeReusedWithoutAccumulatingOutputState() throws {
        // Given
        let slotID = 42
        let hiddenSlotID = 43
        let frame = CGRect(x: 10, y: 20, width: 60, height: 40)
        let webViewSnapshot = CALayerSnapshot.mockWith(
            replayID: 2,
            absoluteFrame: frame,
            observation: .init(semantics: .webView(.init(slotID: slotID, slotFrame: frame)))
        )
        let root = CALayerSnapshot.mockRoot(sublayers: [webViewSnapshot])
        let builder = CompositionTreeBuilder(
            root: root,
            webViewSlotIDs: [slotID, hiddenSlotID],
            embeddedContentSlots: [:],
            imageSnapshots: .init(),
            redactor: .init()
        )

        // When
        let firstOutput = builder.build()
        let secondOutput = builder.build()

        // Then
        #expect(firstOutput.compositionTree.root.children == [
            .init(id: Int64(slotID), type: .wireframe)
        ])
        #expect(secondOutput.compositionTree.root.children == firstOutput.compositionTree.root.children)
        #expect(visibleWebViewSlotIDs(in: firstOutput.wireframes) == [String(slotID)])
        #expect(visibleWebViewSlotIDs(in: secondOutput.wireframes) == [String(slotID)])
        #expect(hiddenWebViewSlotIDs(in: firstOutput.wireframes) == [String(hiddenSlotID)])
        #expect(hiddenWebViewSlotIDs(in: secondOutput.wireframes) == [String(hiddenSlotID)])
        #expect(firstOutput.resources.isEmpty)
        #expect(secondOutput.resources.isEmpty)
    }

    private func visibleWebViewSlotIDs(in wireframes: [SRWireframe]) -> [String] {
        webViewSlotIDs(in: wireframes, isVisible: true)
    }

    private func hiddenWebViewSlotIDs(in wireframes: [SRWireframe]) -> [String] {
        webViewSlotIDs(in: wireframes, isVisible: false)
    }

    private func webViewSlotIDs(in wireframes: [SRWireframe], isVisible: Bool) -> [String] {
        wireframes.compactMap { wireframe in
            guard case .webviewWireframe(let value) = wireframe, value.isVisible == isVisible else {
                return nil
            }
            return value.slotId
        }
    }
}
#endif
