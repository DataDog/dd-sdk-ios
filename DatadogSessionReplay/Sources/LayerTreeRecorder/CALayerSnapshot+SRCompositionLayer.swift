/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

#if os(iOS)
import Foundation
import SwiftUI

extension CALayerSnapshot {
    /// Whether glass is approximated with a background, clip, and shadow.
    var requiresGlassApproximation: Bool {
        observation.semantics == .visualEffect(.automaticCapsule)
            || (observation.semantics == .visualEffect(.platformGlass) && cornerRadii != .zero)
    }

    /// Corner radii resolved from automatic capsule or platform glass semantics.
    var glassCornerRadii: CornerRadii? {
        switch observation.semantics {
        case .visualEffect(.automaticCapsule):
            return .init(
                cornerRadius: min(absoluteFrame.width, absoluteFrame.height) / 2,
                maskedCorners: [
                    .layerMinXMinYCorner,
                    .layerMaxXMinYCorner,
                    .layerMinXMaxYCorner,
                    .layerMaxXMaxYCorner
                ]
            )
        case .visualEffect(.platformGlass):
            return cornerRadii
        default:
            return nil
        }
    }

    enum CompositionTreeRepresentation: Equatable {
        case wireframe
        case layer
        case passthrough
    }

    /// How this snapshot contributes to its parent's composition tree.
    func compositionTreeRepresentation(
        inheritedEffects: [SemanticObservation.VisualEffect]
    ) -> CompositionTreeRepresentation {
        if observation.semantics == .visualEffect(.scrollPocketGroup) {
            // Pockets must composite with the scroll content in the same parent layer.
            return .passthrough
        }

        if isRoundedGlassGroupInLiquidLens(inheritedEffects: inheritedEffects) {
            // Liquid lens glass groups need a composition layer for their shadow.
            return .layer
        }

        if !sublayers.isEmpty
            || masksToBounds
            || opacity < 1
            || hasShadow
            || requiresGlassApproximation
            || requiresNonuniformCornerClip
            || compositionFilters.contains(where: { SRCompositionLayerModifier(filter: $0) != nil })
            || SRCompositionLayer.CompositeOperation(
                compositingFilter: compositingFilter,
                semantics: observation.semantics
            ) != nil {
            return .layer
        }

        return .wireframe
    }

    func modifiers(
        inheritedEffects: [SemanticObservation.VisualEffect],
        maskImageResourceID: String? = nil
    ) -> [SRCompositionLayerModifier] {
        var result: [SRCompositionLayerModifier] = []

        // Modifiers order determines the final appearance in the player

        // Clipping
        let clipModifier = self.clipModifier
        if let clipModifier {
            result.append(clipModifier)
        }

        // Filters
        result.append(
            contentsOf: compositionFilters.compactMap(SRCompositionLayerModifier.init(filter:))
        )

        // Bounds clipping also applies to the filtered content
        if masksToBounds, hasFilterDrawingOutsideClip, let clipModifier {
            result.append(clipModifier)
        }

        // Shadow
        if let shadowModifier = shadowModifier(inheritedEffects: inheritedEffects) {
            result.append(shadowModifier)
        }

        // Opacity
        if opacity < 1 {
            result.append(.compositionLayerOpacityModifier(value: .init(value: Double(opacity))))
        }

        // Mask
        if mask != nil, let maskImageResourceID {
            result.append(.compositionLayerMaskImageModifier(value: .init(resourceId: maskImageResourceID)))
        }

        return result
    }

    /// The filters the composition layer applies, which leave out a backdrop's blur.
    private var compositionFilters: [Filter] {
        // The backdrop wireframe stands in for the blurred content behind it, so blurring
        // the wireframe would only soften its edges
        guard observation.semantics == .visualEffect(.backdrop) else {
            return filters
        }

        return filters.filter {
            if case .gaussianBlur = $0 {
                return false
            }
            return true
        }
    }

    private var hasFilterDrawingOutsideClip: Bool {
        compositionFilters.contains(where: \.drawsOutsideClip)
    }

    /// Whether the replay applies this layer's mask after its filters, from a separate mask snapshot.
    ///
    /// Rendering a layer applies its mask, which is enough when the layer's filters stay inside it.
    /// A layer without sublayers whose filters draw outside the mask needs the mask applied after
    /// the filters instead, so its content snapshot must not include the mask. Private layers never
    /// export their mask, since a mask can carry content such as text shapes.
    var appliesMaskAfterFilters: Bool {
        mask != nil && sublayers.isEmpty && !isPrivate && hasFilterDrawingOutsideClip
    }

    func svgClipPath(using formatter: ClipPathFormatter = .shared) -> String? {
        guard requiresGlassApproximation || masksToBounds || requiresNonuniformCornerClip else {
            return nil
        }

        return formatter.svgString(
            for: absoluteFrame.size,
            cornerRadii: glassCornerRadii ?? cornerRadii,
            cornerCurve: cornerCurve
        )
    }

    private func isRoundedGlassGroupInLiquidLens(
        inheritedEffects: [SemanticObservation.VisualEffect]
    ) -> Bool {
        observation.semantics == .visualEffect(.glassGroup)
            && inheritedEffects.contains(.liquidLens)
            && cornerRadii != .zero
    }

    private var requiresNonuniformCornerClip: Bool {
        // Glass group and backdrop wireframes need a clip when one scalar radius cannot represent their corners
        switch observation.semantics {
        case .visualEffect(.glassGroup), .visualEffect(.backdrop):
            return cornerRadii.uniformCornerRadius == nil
        default:
            return false
        }
    }

    private var clipModifier: SRCompositionLayerModifier? {
        svgClipPath().map {
            .compositionLayerClipModifier(value: .init(path: $0))
        }
    }

    private func shadowModifier(
        inheritedEffects: [SemanticObservation.VisualEffect]
    ) -> SRCompositionLayerModifier? {
        let shadow: SRCompositionLayerShadowModifier? = if requiresGlassApproximation {
            .glassApproximation
        } else if !masksToBounds, hasShadow, let shadowColor {
            .init(
                color: shadowColor
                    .copy(alpha: shadowColor.alpha * CGFloat(shadowOpacity))
                    .flatMap(hexString(from:)) ?? .fallbackColor,
                offsetX: Double(shadowOffset.width),
                offsetY: Double(shadowOffset.height),
                path: shadowPath.map {
                    SwiftUI.Path($0)
                        .applying(.init(translationX: -bounds.minX, y: -bounds.minY))
                        .dd.svgString
                },
                radius: Double(shadowRadius)
            )
        } else if isRoundedGlassGroupInLiquidLens(inheritedEffects: inheritedEffects),
                  !masksToBounds {
            .glassApproximation
        } else {
            nil
        }

        return shadow.map {
            .compositionLayerShadowModifier(value: $0)
        }
    }
}

extension SRCompositionLayerShadowModifier {
    fileprivate static var glassApproximation: Self {
        .init(
            color: hexString(from: UIColor.black.withAlphaComponent(0.125).cgColor) ?? .fallbackColor,
            offsetX: 0,
            offsetY: 0,
            radius: 8
        )
    }
}

extension SRCompositionLayer.CompositeOperation {
    init?(
        compositingFilter: CALayerSnapshot.CompositingFilter?,
        semantics: CALayerSnapshot.SemanticObservation.Semantics
    ) {
        if case .visualEffect(.scrollPocket) = semantics {
            self = .destinationOut
            return
        }

        guard let compositingFilter else {
            return nil
        }

        switch compositingFilter {
        case .destinationIn:
            self = .destinationIn
        case .plusDarker:
            self = .plusDarker
        default:
            return nil
        }
    }
}

extension SRCompositionLayerModifier {
    fileprivate init?(filter: CALayerSnapshot.Filter) {
        switch filter {
        case .gaussianBlur(let radius):
            self = .compositionLayerGaussianBlurModifier(value: .init(radius: Double(radius)))
        case .colorMatrix(let colorMatrix):
            self = .compositionLayerColorMatrixModifier(value: .init(matrix: colorMatrix.values))
        case .vibrantColorMatrix(var colorMatrix):
            // Vibrant color matrices use compositor-specific alpha handling. We need to preserve
            // source alpha to avoid making transparent pixels opaque.
            colorMatrix.m41 = 0
            colorMatrix.m42 = 0
            colorMatrix.m43 = 0
            colorMatrix.m44 = 1
            colorMatrix.m45 = 0
            self = .compositionLayerColorMatrixModifier(value: .init(matrix: colorMatrix.values))
        case .saturate(let value):
            self = .compositionLayerSaturateModifier(value: .init(value: value))
        case .brightness(let value):
            self = .compositionLayerBrightnessBiasModifier(value: .init(value: value))
        case .multiplyColor(let color):
            guard let colorMatrix = CALayerSnapshot.ColorMatrix(multiplyColor: color) else {
                return nil
            }
            self = .compositionLayerColorMatrixModifier(value: .init(matrix: colorMatrix.values))
        case .unknown:
            return nil
        }
    }
}

extension CALayerSnapshot.ColorMatrix {
    fileprivate var values: [Double] {
        [
            m11, m12, m13, m14, m15,
            m21, m22, m23, m24, m25,
            m31, m32, m33, m34, m35,
            m41, m42, m43, m44, m45
        ].map(Double.init)
    }

    fileprivate init?(multiplyColor color: CGColor) {
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 1

        guard (UIColor(cgColor: color)).getRed(&r, green: &g, blue: &b, alpha: &a) else {
            return nil
        }

        self.init(
            m11: Float(r),
            m22: Float(g),
            m33: Float(b),
            m44: Float(a)
        )
    }
}
#endif
