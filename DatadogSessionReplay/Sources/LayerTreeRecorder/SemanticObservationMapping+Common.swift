/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

#if os(iOS)
import AVFoundation
import Foundation
import QuartzCore
import UIKit
import WebKit

@_spi(Internal)
import DatadogInternal

extension CALayerSnapshot.SemanticObservationMapping {
    static let embeddedContent = Self { layer, _, context in
        guard
            let view = layer.delegate as? UIView,
            let slotID = view.dd.sessionReplaySlotID
        else {
            return nil
        }

        context.embeddedContentViewCache.add(view)

        return .init(
            semantics: .embeddedContent(.init(slotID: slotID)),
            ignoresSublayers: true
        )
    }

    static let gradient = Self { layer, _, _ in
        guard let gradientLayer = layer as? CAGradientLayer else {
            return nil
        }

        // Leaf masks are preserved by falling back to a content snapshot.
        guard gradientLayer.mask == nil || gradientLayer.sublayers?.isEmpty == false else {
            return nil
        }

        guard
            gradientLayer.type == .axial,
            let gradient = CALayerSnapshot.SemanticObservation.GradientSemantics(gradientLayer: gradientLayer)
        else {
            return nil
        }

        return .init(semantics: .gradient(gradient))
    }

    static let activityIndicator = Self { layer, _, _ in
        guard layer.delegate is UIActivityIndicatorView else {
            return nil
        }

        return .init(semantics: .layer, ignoresSublayers: true)
    }

    static let label = Self { layer, _, _ in
        guard let label = layer.delegate as? UILabel, label.isTextWireframeRepresentable() else {
            // Labels that cannot be represented as a text wireframe fall through to layer semantics.
            return nil
        }

        return .init(semantics: .label(.init(label: label)), ignoresSublayers: true)
    }

    static let roundedRectShadow = Self { layer, _, _ in
        guard layer.isRoundedRectShadow else {
            return nil
        }

        return .init(
            semantics: .visualEffect(.compositorSupport),
            ignoresSublayers: true
        )
    }

    static let imageView = Self { layer, _, context in
        guard let view = layer.delegate as? UIView else {
            return nil
        }

        if let customImage = context.customImageSemantics?(view) {
            return .init(semantics: .image(.init(customImage: customImage)), ignoresSublayers: true)
        }

        guard let imageView = view as? UIImageView else {
            return nil
        }

        return .init(semantics: .image(.init(imageView: imageView)), ignoresSublayers: true)
    }

    static let textView = Self { layer, _, _ in
        guard let textView = layer.delegate as? UITextView else {
            return nil
        }

        return .init(semantics: .textInput(.init(textView: textView)))
    }

    static let textField = Self { layer, _, _ in
        guard let textField = layer.delegate as? UITextField else {
            return nil
        }

        return .init(
            semantics: .textInput(.init(textField: textField)),
            ignoresImagePrivacy: true
        )
    }

    static let webView = Self { layer, absoluteFrame, context in
        guard let webView = layer.delegate as? WKWebView else {
            return nil
        }

        context.webViewCache.add(webView)

        return .init(
            semantics: .webView(.init(webView: webView, absoluteFrame: absoluteFrame)),
            ignoresSublayers: true
        )
    }

    static let control = Self { layer, _, _ in
        guard layer.delegate is UIControl else {
            return nil
        }

        return .init(semantics: .layer, ignoresImagePrivacy: true)
    }

    static let progressView = Self { layer, _, _ in
        guard layer.delegate is UIProgressView else {
            return nil
        }

        return .init(semantics: .layer, ignoresImagePrivacy: true)
    }

    static let barBackground = Self { layer, _, _ in
        guard layer.isBarBackground else {
            return nil
        }

        return .init(semantics: .layer, ignoresImagePrivacy: true)
    }

    static let playerLayer = Self { layer, _, _ in
        guard layer is AVPlayerLayer else {
            return nil
        }

        return .init(
            semantics: .unsupported("Video"),
            ignoresSublayers: true
        )
    }

    static let captureVideoPreviewLayer = Self { layer, _, _ in
        guard layer is AVCaptureVideoPreviewLayer else {
            return nil
        }

        return .init(
            semantics: .unsupported("Camera preview"),
            ignoresSublayers: true
        )
    }

    static let sampleBufferDisplayLayer = Self { layer, _, _ in
        guard layer is AVSampleBufferDisplayLayer else {
            return nil
        }

        return .init(
            semantics: .unsupported("Video"),
            ignoresSublayers: true
        )
    }

    static let metalLayer = Self { layer, _, _ in
        guard layer is CAMetalLayer else {
            return nil
        }

        return .init(
            semantics: .unsupported("Metal"),
            ignoresSublayers: true
        )
    }

    static let layerHost = Self { layer, _, _ in
        guard layer.isHost else {
            return nil
        }

        return .init(
            semantics: .unsupported("Remote content"),
            ignoresSublayers: true
        )
    }
}

extension CALayerSnapshot.SemanticObservation.GradientSemantics {
    fileprivate init?(gradientLayer: CAGradientLayer) {
        guard let colorValues = gradientLayer.colors else {
            return nil
        }

        let colors = colorValues.compactMap(CGColor.safeCast)
        guard colors.count == colorValues.count else {
            return nil
        }

        let locations = gradientLayer.locations?.map { CGFloat(truncating: $0) }
        self.init(
            type: gradientLayer.type,
            colors: colors,
            locations: locations,
            startPoint: gradientLayer.startPoint,
            endPoint: gradientLayer.endPoint
        )
    }
}

extension CALayerSnapshot.SemanticObservation.LabelSemantics {
    fileprivate init(label: UILabel) {
        self.init(
            text: label.text,
            textColor: label.textColor,
            textAlignment: label.textAlignment,
            font: label.font,
            adjustsFontSizeToFitWidth: label.adjustsFontSizeToFitWidth,
            lineBreakMode: label.lineBreakMode
        )
    }
}

extension CALayerSnapshot.SemanticObservation.ImageSemantics {
    fileprivate init(imageView: UIImageView) {
        let image = imageView.isHighlighted ? imageView.highlightedImage ?? imageView.image : imageView.image

        self.init(
            hasContent: image != nil,
            isContextual: image?.isContextual ?? false
        )
    }

    fileprivate init(customImage: SessionReplay.Configuration.CustomImageSemantics) {
        self.init(hasContent: customImage.hasContent, isContextual: customImage.isBundled)
    }
}

extension CALayerSnapshot.SemanticObservation.TextInputSemantics {
    fileprivate init(textView: UITextView) {
        self.init(
            isSensitiveText: textView.dd.isSensitiveText,
            isEditable: textView.isEditable,
            isEmpty: textView.text?.isEmpty ?? true
        )
    }

    fileprivate init(textField: UITextField) {
        self.init(
            isSensitiveText: textField.dd.isSensitiveText,
            isEditable: true,
            isEmpty: textField.text?.isEmpty ?? true
        )
    }
}

extension CALayerSnapshot.SemanticObservation.WebViewSemantics {
    fileprivate init(webView: WKWebView, absoluteFrame: CGRect) {
        self.init(
            slotID: webView.hash,
            slotFrame: webView.sessionReplayContentFrame(from: absoluteFrame)
        )
    }
}
#endif
