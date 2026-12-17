/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

#if os(iOS)
import DatadogInternal
import QuartzCore
import UIKit

@testable import DatadogSessionReplay

extension ContentSnapshot {
    static func mockAny(
        image: UIImage = UIImage(),
        frame: CGRect = .zero,
        layerClass: AnyClass = CALayer.self,
        delegateClass: AnyClass? = nil,
        hasLayerSemantics: Bool = true,
        textAndInputPrivacyLevel: TextAndInputPrivacyLevel = .maskAll,
        imagePrivacyLevel: ImagePrivacyLevel = .maskAll
    ) -> ContentSnapshot {
        ContentSnapshot(
            image: image,
            frame: frame,
            layerClass: layerClass,
            delegateClass: delegateClass,
            hasLayerSemantics: hasLayerSemantics,
            textAndInputPrivacyLevel: textAndInputPrivacyLevel,
            imagePrivacyLevel: imagePrivacyLevel
        )
    }
}

extension ContentSnapshotData {
    static func mockAny(
        snapshot: ContentSnapshot = .mockAny(),
        localRect: CGRect = .zero,
        bounds: CGRect = .zero,
        renderBounds: CGRect? = nil,
        dependencies: [CALayerReference] = [],
        excludesMask: Bool = false
    ) -> ContentSnapshotData {
        ContentSnapshotData(
            snapshot: snapshot,
            localRect: localRect,
            renderBounds: renderBounds ?? bounds,
            bounds: bounds,
            dependencies: dependencies,
            excludesMask: excludesMask
        )
    }
}

extension MaskSnapshot {
    static func mockAny(image: UIImage = UIImage()) -> MaskSnapshot {
        MaskSnapshot(image: image)
    }
}

extension MaskSnapshotData {
    static func mockAny(
        snapshot: MaskSnapshot = .mockAny(),
        bounds: CGRect = .zero,
        frame: CGRect = .zero,
        dependencies: [CALayerReference] = []
    ) -> MaskSnapshotData {
        MaskSnapshotData(snapshot: snapshot, bounds: bounds, frame: frame, dependencies: dependencies)
    }
}

extension UIImage {
    static func mockWith(color: UIColor) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 10, height: 10))
        return renderer.image { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 10, height: 10))
        }
    }
}

extension UIImage {
    /// Returns the alpha of the pixel at `x`, `y`, from 0 for transparent to 255 for opaque.
    func alpha(x: Int, y: Int) -> UInt8? {
        guard let cgImage else {
            return nil
        }

        var pixel = [UInt8](repeating: 0, count: 4)
        let drawn: Bool = pixel.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: 1,
                height: 1,
                bitsPerComponent: 8,
                bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else {
                return false
            }
            context.draw(cgImage, in: CGRect(x: -x, y: y - cgImage.height + 1, width: cgImage.width, height: cgImage.height))
            return true
        }
        return drawn ? pixel[3] : nil
    }
}
#endif
