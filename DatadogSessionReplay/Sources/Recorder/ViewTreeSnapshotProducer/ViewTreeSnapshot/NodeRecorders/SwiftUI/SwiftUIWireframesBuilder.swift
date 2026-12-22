/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

#if os(iOS)

import Foundation
import UIKit
import DatadogInternal
import SwiftUI

internal struct SwiftUIWireframesBuilder: NodeWireframesBuilder {
    internal struct Context {
        var frame: CGRect
        var clip: CGRect
        var tintColor: Color._Resolved?
        var textAndInputPrivacy: TextAndInputPrivacyLevel
        var imagePrivacy: ImagePrivacyLevel
        let builder: WireframesBuilder
    }

    let wireframeID: WireframeID
    let renderer: DisplayList.ViewUpdater
    /// Image renderer for drawings.
    let imageRenderer: ImageRenderer
    /// Resource builder for captured shapes.
    let shapeResourceBuilder: ShapeResourceBuilder
    /// Privacy level for masking text, unless overridden in the content.
    let textAndInputPrivacy: TextAndInputPrivacyLevel
    /// Flag that determines if font should be scaled.
    let fontScalingEnabled: Bool
    /// Privacy level for masking images, unless overridden in the content.
    let imagePrivacy: ImagePrivacyLevel
    /// The Hosting view attributes.
    let attributes: ViewAttributes

    var wireframeRect: CGRect {
        attributes.frame
    }

    func buildWireframes(with builder: WireframesBuilder) -> [SRWireframe] {
        let root = builder.createShapeWireframe(id: wireframeID, attributes: attributes)
        do {
            let list = try renderer.lastList.reflect()
            let context = Context(
                frame: attributes.frame,
                clip: attributes.clip,
                textAndInputPrivacy: textAndInputPrivacy,
                imagePrivacy: imagePrivacy,
                builder: builder
            )

            return [root] + buildWireframes(items: list.items, context: context)
        } catch {
            return [root]
        }
    }

    private func buildWireframes(items: [DisplayList.Item], context: Context) -> [SRWireframe] {
        items.reduce([]) { wireframes, item in
            switch item.value {
            case let .effect(effect, list):
                return wireframes + effectWireframe(item: item, effect: effect, list: list, context: context)
            case .content(let content):
                return wireframes + contentWireframe(item: item, content: content, context: context)
            case .unknown:
                return wireframes
            }
        }
    }

    private func effectWireframe(item: DisplayList.Item, effect: DisplayList.Effect, list: DisplayList, context: Context) -> [SRWireframe] {
        let viewInfo = renderer.viewCache.map[.init(id: .init(identity: item.identity))]

        // The view tree recorder replaces hidden content with a placeholder
        if viewInfo?.hide == true {
            return []
        }

        var context = context
        context.frame = context.convert(frame: item.frame)
        context.textAndInputPrivacy = viewInfo?.textAndInputPrivacy ?? context.textAndInputPrivacy
        context.imagePrivacy = viewInfo?.imagePrivacy ?? context.imagePrivacy

        switch effect {
        case let .clip(path, _):
            let clip = context.convert(frame: path.boundingRect)
            context.clip = context.clip.intersection(clip)

        case let .filter(.colorMultiply(color)):
            context.tintColor = color

        case .platformGroup:
            if let viewInfo {
                context.convert(to: viewInfo.frame)
            }

        case .identify, .filter, .unknown:
            break
        }

        return buildWireframes(items: list.items, context: context)
    }

    private func contentWireframe(item: DisplayList.Item, content: DisplayList.Content, context: Context) -> [SRWireframe] {
        contentWireframe(item: item, content: content, context: context).map { [$0] } ?? []
    }

    private func contentWireframe(item: DisplayList.Item, content: DisplayList.Content, context: Context) -> SRWireframe? {
        let viewInfo = renderer.viewCache.map[.init(id: .init(identity: item.identity))]

        var generator = XoshiroRandomNumberGenerator(seed: content.seed.value)
        let id: Int64 = .positiveRandom(using: &generator)

        switch content.value {
        case let .shape(path, color, fillStyle):
            // We treat shapes as bundled images
            if case .maskAll = context.imagePrivacy {
                return context.builder.createPlaceholderWireframe(
                    id: id,
                    frame: context.convert(frame: item.frame),
                    clip: context.clip,
                    label: "Image"
                )
            } else {
                let shapeResource = shapeResourceBuilder.shapeResource(
                    for: path,
                    color: color,
                    fillStyle: fillStyle,
                    size: item.frame.size
                )
                return context.builder.createImageWireframe(
                    id: id,
                    resource: shapeResource,
                    frame: context.convert(frame: item.frame),
                    clip: context.clip
                )
            }
        case let .text(view, _):
            let storage = view.text.storage
            let style = storage.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
            let foregroundColor = storage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor
            let font = storage.attribute(.font, at: 0, effectiveRange: nil) as? UIFont
            let truncationMode = style.flatMap { SRTextStyle.TruncationMode($0.lineBreakMode) }
            return context.builder.createTextWireframe(
                id: id,
                frame: context.convert(frame: item.frame),
                clip: context.clip,
                text: context.textAndInputPrivacy.staticTextObfuscator.mask(text: storage.string),
                textAlignment: style.map { .init(systemTextAlignment: $0.alignment, vertical: .top) },
                textColor: foregroundColor?.cgColor,
                font: font,
                fontScalingEnabled: fontScalingEnabled,
                truncationMode: truncationMode
            )
        case .color:
            return context.builder.createShapeWireframe(
                id: id,
                frame: context.convert(frame: item.frame),
                clip: context.clip,
                borderColor: viewInfo?.borderColor,
                borderWidth: viewInfo?.borderWidth,
                backgroundColor: viewInfo?.backgroundColor,
                cornerRadius: viewInfo?.cornerRadius,
                opacity: viewInfo?.alpha
            )
        case let .image(resolvedImage):
            switch resolvedImage.contents {
            case .cgImage(let cgImage):
                let shouldRecordImage = context.imagePrivacy.shouldRecordGraphicsImagePredicate(resolvedImage)
                if shouldRecordImage {
                    let imageResource = UIImageResource(
                        image: UIImage(
                            cgImage: cgImage,
                            scale: resolvedImage.scale,
                            orientation: .init(resolvedImage.orientation)
                        ),
                        tintColor: resolvedImage.maskColor?.uiColor
                    )
                    return context.builder.createImageWireframe(
                        id: id,
                        resource: imageResource,
                        frame: context.convert(frame: item.frame),
                        clip: context.clip
                    )
                } else {
                    return context.builder.createPlaceholderWireframe(
                        id: id,
                        frame: context.convert(frame: item.frame),
                        clip: context.clip,
                        label: context.imagePrivacy == .maskNonBundledOnly ? "Content Image" : "Image"
                    )
                }
            case .vectorImage(let vectorImage):
                let shouldRecordImage = context.imagePrivacy.shouldRecordGraphicsImagePredicate(resolvedImage)
                if shouldRecordImage {
                    guard
                        let bundle = vectorImage.bundle,
                        let image = UIImage(named: vectorImage.name, in: bundle, with: nil)
                    else {
                        // Report unknown image
                        fallthrough
                    }
                    let imageResource = UIImageResource(
                        image: image,
                        tintColor: resolvedImage.maskColor?.uiColor
                    )
                    return context.builder.createImageWireframe(
                        id: id,
                        resource: imageResource,
                        frame: context.convert(frame: item.frame),
                        clip: context.clip
                    )
                } else {
                    return context.builder.createPlaceholderWireframe(
                        id: id,
                        frame: context.convert(frame: item.frame),
                        clip: context.clip,
                        label: "Image"
                    )
                }
            case .unknown:
                return context.builder.createPlaceholderWireframe(
                    id: id,
                    frame: context.convert(frame: item.frame),
                    clip: context.clip,
                    label: "Unsupported image type"
                )
            }
        case let .drawing(drawing):
            // We treat `drawing` as bundled images
            if case .maskAll = context.imagePrivacy {
                return context.builder.createPlaceholderWireframe(
                    id: id,
                    frame: context.convert(frame: item.frame),
                    clip: context.clip,
                    label: "Image"
                )
            } else {
                if let image = imageRenderer.image(for: drawing) {
                    let imageResource = UIImageResource(
                        image: image,
                        tintColor: context.tintColor?.uiColor
                    )
                    return context.builder.createImageWireframe(
                        id: id,
                        resource: imageResource,
                        frame: context.convert(frame: item.frame),
                        clip: context.clip
                    )
                } else {
                    return context.builder.createPlaceholderWireframe(
                        id: id,
                        frame: context.convert(frame: item.frame),
                        clip: context.clip,
                        label: "Unsupported image type"
                    )
                }
            }
        case .platformView:
            return nil // Should be recorder by UIKit recorder
        case .unknown:
            return context.builder.createPlaceholderWireframe(
                id: id,
                frame: context.convert(frame: item.frame),
                clip: context.clip,
                label: "Unsupported SwiftUI component"
            )
        }
    }
}

internal extension SwiftUIWireframesBuilder.Context {
    func convert(frame: CGRect) -> CGRect {
        frame.offsetBy(
            dx: self.frame.minX,
            dy: self.frame.minY
        )
    }

    mutating func convert(to frame: CGRect) {
        self.frame = self.frame.offsetBy(
            dx: frame.minX,
            dy: frame.minY
        )
    }
}

internal extension ImagePrivacyLevel {
    var shouldRecordGraphicsImagePredicate: (_ graphicImage: GraphicsImage) -> Bool {
        switch self {
        case .maskNone: return { _ in true }
        case .maskNonBundledOnly:
            return { graphicImage in
                switch graphicImage.contents {
                case .cgImage(let cgImage):
                    return cgImage.isLikelyBundled(scale: graphicImage.scale)
                case .vectorImage:
                    return true
                case .unknown:
                    return false
                }
            }
        case .maskAll:
            return { _ in false }
        }
    }
}

#endif
