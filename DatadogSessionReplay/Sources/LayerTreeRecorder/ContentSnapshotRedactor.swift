/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

#if os(iOS)
import Foundation
import QuartzCore
import UIKit

/// Redaction to apply to a rendered image snapshot.
internal enum ImageRedactionAction: Hashable {
    case none
    case redactText
    case placeholder
}

/// Redacted image or placeholder instruction.
internal enum ImageRedactionResult {
    case image(UIImage)
    case placeholder(UIColor)
}

/// Redacts text and images from rendered content snapshots, following their privacy levels.
internal struct ContentSnapshotRedactor {
    typealias TextInputSemantics = CALayerSnapshot.SemanticObservation.TextInputSemantics

    private let customTextViewClasses: [AnyClass]

    init(customTextViewClasses: [AnyClass] = []) {
        self.customTextViewClasses = customTextViewClasses
    }

    func redact(_ snapshot: ContentSnapshot, parentTextInput: TextInputSemantics?) throws -> ImageRedactionResult {
        switch redactionAction(for: snapshot, parentTextInput: parentTextInput) {
        case .none:
            return .image(snapshot.image)
        case .redactText:
            return .image(try snapshot.image.redactingText())
        case .placeholder:
            return .placeholder(snapshot.image.redactionColor)
        }
    }

    func redactionAction(for snapshot: ContentSnapshot, parentTextInput: TextInputSemantics?) -> ImageRedactionAction {
        if snapshot.hasLayerSemantics, snapshot.isImageLayer {
            return snapshot.imageLayerRedactionAction
        }

        if shouldRedactText(in: snapshot, parentTextInput: parentTextInput) {
            return .redactText
        }

        return .none
    }

    private func shouldRedactText(in snapshot: ContentSnapshot, parentTextInput: TextInputSemantics?) -> Bool {
        guard snapshot.hasLayerSemantics else {
            return false
        }

        if let parentTextInput, snapshot.isTextLayoutFragment {
            guard !parentTextInput.isEmpty else {
                return false
            }

            switch snapshot.textAndInputPrivacyLevel {
            case .maskSensitiveInputs:
                return parentTextInput.isSensitiveText
            case .maskAllInputs:
                return parentTextInput.isSensitiveText || parentTextInput.isEditable
            case .maskAll:
                return true
            }
        }

        return snapshot.textAndInputPrivacyLevel == .maskAll
            && (snapshot.isStaticText || snapshot.isCustomStaticText(customTextViewClasses))
    }
}

extension ContentSnapshot {
    var resourceFormat: ImageSnapshotResource.Format {
        isImageView || isImageLayer ? .webP : .png
    }
}

private extension ContentSnapshot {
    var isTextLayoutFragment: Bool {
        guard let delegateClass else {
            return false
        }
        return Classes.textLayoutFragmentView.map { delegateClass.isSubclass(of: $0) } == true
            || Classes.textViewCanvasView.map { delegateClass.isSubclass(of: $0) } == true
            || Classes.textFieldCanvasView.map { delegateClass.isSubclass(of: $0) } == true
    }

    var isStaticText: Bool {
        layerClass.isSubclass(of: CATextLayer.self) ||
        layerClassName.hasSuffix("CGDrawingLayer") ||
        layerClassName.hasSuffix("RBDrawingLayer") ||
        layerClassName.hasSuffix("UILabelLayer") ||
        delegateClass?.isSubclass(of: UILabel.self) == true ||
        delegateClassName?.hasSuffix("CGDrawingView") == true ||
        delegateClassName?.hasSuffix("RBDrawingView") == true
    }

    func isCustomStaticText(_ customTextViewClasses: [AnyClass]) -> Bool {
        guard let delegateClass else {
            return false
        }

        return customTextViewClasses.contains { delegateClass.isSubclass(of: $0) }
    }

    var isImageView: Bool {
        delegateClass?.isSubclass(of: UIImageView.self) == true
    }

    var isImageLayer: Bool {
        Classes.imageLayer.map { layerClass.isSubclass(of: $0) } == true
    }

    var imageLayerRedactionAction: ImageRedactionAction {
        switch imagePrivacyLevel {
        case .maskNone:
            return .none
        case .maskNonBundledOnly:
            guard let cgImage = image.cgImage else {
                return .placeholder
            }
            return cgImage.isLikelyBundled(scale: image.scale) ? .none : .placeholder
        case .maskAll:
            return .placeholder
        }
    }

    var layerClassName: String {
        NSStringFromClass(layerClass)
    }

    var delegateClassName: String? {
        delegateClass.map(NSStringFromClass)
    }
}

private enum Classes {
    static let textLayoutFragmentView: AnyClass? = NSClassFromString("_UITextLayoutFragmentView")
    static let textViewCanvasView: AnyClass? = NSClassFromString("_UITextViewCanvasView")
    static let textFieldCanvasView: AnyClass? = NSClassFromString("_UITextFieldCanvasView")
    static let imageLayer: AnyClass? = NSClassFromString("SwiftUI.ImageLayer")
}
#endif
